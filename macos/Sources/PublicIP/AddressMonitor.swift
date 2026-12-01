import Foundation
import Combine

@MainActor
final class AddressMonitor: ObservableObject {
    enum Interval: Int, CaseIterable, Hashable {
        case short = 30
        case standard = 60
        case long = 300

        var title: String {
            switch self {
            case .short: "30 秒"
            case .standard: "1 分钟"
            case .long: "5 分钟"
            }
        }
    }

    struct Result: Equatable {
        let address: String
        let checkedAt: Date
        var location: AddressLocation? = nil
    }

    struct Change: Equatable {
        var previous: Result
        var current: Result

        var detectedAt: Date { current.checkedAt }
    }

    enum State: Equatable {
        case waiting, checking, current, failed, offline
    }

    @Published private(set) var result: Result?
    @Published private(set) var lastChange: Change?
    @Published private(set) var isAddressHidden: Bool
    @Published private(set) var isLocationEnabled: Bool
    @Published private(set) var state: State = .waiting
    @Published private(set) var interval: Interval
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLocating = false
    @Published private(set) var isRefreshSlow = false
    @Published private(set) var showsRecentChange = false

    private let defaults: UserDefaults
    private let preference = "RefreshIntervalSeconds"
    private let locationPreference = "LocationEnabled"
    private let visibilityPreference = "HideIPAddress"
    private let fetch: @Sendable () async throws -> String
    private let locate: @Sendable (String) async throws -> AddressLocation
    private var locationTask: Task<Void, Never>?
    private var locationToken = UUID()
    private var locationRetryAfter: Date = .distantPast
    private var timer: Timer?
    private var request: Task<Void, Never>?
    private var slowNotice: Task<Void, Never>?
    private var changeNotice: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var canRetryEarly = true
    private var generation = 0
    private var networkAvailable: Bool?
    private var sleeping = false

    init(
        defaults: UserDefaults = .standard,
        fetch: (@Sendable () async throws -> String)? = nil,
        locate: (@Sendable (String) async throws -> AddressLocation)? = nil
    ) {
        self.defaults = defaults
        interval = Interval(rawValue: defaults.integer(forKey: preference)) ?? .standard
        isAddressHidden = defaults.bool(forKey: visibilityPreference)
        isLocationEnabled = defaults.bool(forKey: locationPreference)
        let lookup = PublicAddressLookup()
        self.fetch = fetch ?? { try await lookup.fetch() }
        self.locate = locate ?? { try await lookup.fetchLocation(for: $0) }
    }

    var isStale: Bool {
        result != nil && (state == .failed || state == .offline || state == .waiting)
    }

    func start() {
        restartTimer()
        refresh()
    }

    func selectInterval(_ selected: Interval) {
        guard selected != interval else { return }
        interval = selected
        defaults.set(selected.rawValue, forKey: preference)
        restartTimer()
    }

    func toggleAddressVisibility() {
        isAddressHidden.toggle()
        defaults.set(isAddressHidden, forKey: visibilityPreference)
    }

    func setLocationEnabled(_ enabled: Bool) {
        guard enabled != isLocationEnabled else { return }
        isLocationEnabled = enabled
        defaults.set(enabled, forKey: locationPreference)
        if enabled {
            if state == .current, let address = result?.address { refreshLocation(for: address) }
        } else {
            locationToken = UUID()
            locationTask?.cancel()
            locationTask = nil
            isLocating = false
            locationRetryAfter = .distantPast
            lastChange?.previous.location = nil
            lastChange?.current.location = nil
            result?.location = nil
        }
    }

    func refresh() {
        guard !sleeping, request == nil else { return }
        guard networkAvailable != false else {
            state = .offline
            return
        }
        retry?.cancel()
        retry = nil
        isRefreshing = true
        if result == nil { state = .checking }
        generation += 1
        let startedGeneration = generation
        request = Task { [weak self, fetch] in
            let address = try? await fetch()
            self?.complete(address: address, generation: startedGeneration)
        }
        slowNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.generation == startedGeneration else { return }
            self.isRefreshSlow = true
        }
    }

    func networkChanged(available: Bool) {
        let previous = networkAvailable
        networkAvailable = available
        guard !sleeping else { return }
        if available && previous == nil { return }
        routeChanged()
    }

    func proxySettingsChanged() {
        guard !sleeping else { return }
        routeChanged()
    }

    private func routeChanged() {
        invalidateRequest()
        canRetryEarly = true
        let available = networkAvailable != false
        state = available ? .waiting : .offline
        if available { refresh() }
    }

    func prepareForSleep() {
        sleeping = true
        timer?.invalidate()
        timer = nil
        invalidateRequest()
        state = .waiting
    }

    func wake() {
        sleeping = false
        restartTimer()
        canRetryEarly = true
        refresh()
    }

    private func invalidateRequest() {
        generation += 1
        request?.cancel()
        retry?.cancel()
        retry = nil
        finishRefresh()
    }

    private func finishRefresh() {
        request = nil
        slowNotice?.cancel()
        slowNotice = nil
        isRefreshing = false
        isRefreshSlow = false
    }

    private func complete(address: String?, generation startedGeneration: Int) {
        guard startedGeneration == generation else { return }
        finishRefresh()
        guard let address else {
            state = .failed
            if canRetryEarly {
                canRetryEarly = false
                retry = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self else { return }
                    self.retry = nil
                    self.refresh()
                }
            }
            return
        }
        canRetryEarly = true
        let previous = result
        if previous?.address != address {
            locationTask?.cancel()
            locationTask = nil
            locationRetryAfter = .distantPast
        }
        let observation = Result(
            address: address,
            checkedAt: .now,
            location: previous?.address == address ? previous?.location : nil
        )
        if let previous, previous.address != address {
            lastChange = Change(previous: previous, current: observation)
            showsRecentChange = true
            changeNotice?.cancel()
            changeNotice = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                self?.showsRecentChange = false
            }
        }
        result = observation
        state = .current
        refreshLocation(for: address)
    }

    private func refreshLocation(for address: String) {
        guard isLocationEnabled, locationTask == nil, Date.now >= locationRetryAfter else { return }
        let token = UUID()
        locationToken = token
        isLocating = true
        locationTask = Task { [weak self, locate] in
            let location = try? await locate(address)
            guard let self, self.isLocationEnabled, self.locationToken == token,
                  self.result?.address == address else { return }
            self.locationTask = nil
            self.isLocating = false
            self.locationRetryAfter = .now.addingTimeInterval(location == nil ? 300 : 3600)
            if let location {
                if self.lastChange?.current.address == address {
                    self.lastChange?.current.location = location
                }
                self.result?.location = location
            }
        }
    }

    private func restartTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: Double(interval.rawValue), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
