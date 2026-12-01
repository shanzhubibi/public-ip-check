import Foundation

actor Probe {
    private(set) var calls = 0
    var address = "203.0.113.24"
    func read() -> String { address }
    func set(_ value: String) { address = value }
    func locate() async -> AddressLocation {
        calls += 1
        // Return a late result even after cancellation to exercise the generation guard.
        try? await Task.sleep(for: .milliseconds(150))
        return AddressLocation(countryCode: "SG", detail: "新加坡")
    }
}

actor RouteProbe {
    private(set) var calls = 0
    private var pending: [Int: CheckedContinuation<String, any Error>] = [:]
    func fetch() async throws -> String {
        calls += 1
        let call = calls
        return try await withCheckedThrowingContinuation { pending[call] = $0 }
    }

    func resolve(_ call: Int, _ result: Result<String, any Error>) {
        pending.removeValue(forKey: call)!.resume(with: result)
    }
}

actor LookupProbe {
    private var responses: [Result<String, URLError>]
    private(set) var hosts: [String] = []

    init(_ responses: [Result<String, URLError>]) {
        self.responses = responses
    }

    func load(_ url: URL) throws -> (Data, URLResponse) {
        hosts.append(url.host!)
        let address = try responses.removeFirst().get()
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data(address.utf8), response)
    }
}

@main struct Verify {
    @MainActor static func until(seconds: Int = 4, _ condition: () async -> Bool) async {
        let end = ContinuousClock.now + .seconds(seconds)
        while !(await condition()) {
            precondition(ContinuousClock.now < end, "Timed out")
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @MainActor static func main() async throws {
        let file = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let fixtures = try JSONSerialization.jsonObject(with: file) as! [String: [[String: Any]]]
        for row in fixtures["ipv4"]! {
            precondition(PublicAddressLookup.parse(Data((row["input"] as! String).utf8)) == row["expected"] as? String)
        }
        for row in fixtures["location"]! {
            let response = try JSONSerialization.data(withJSONObject: row["response"]!)
            precondition(AddressLocation.parse(response, for: row["address"] as! String)?.countryCode == row["expected"] as? String)
        }
        try await verifyLookupFallback()
        let suite = "PublicIPCheck.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = Probe()
        let monitor = AddressMonitor(defaults: defaults, fetch: { await probe.read() }, locate: { _ in await probe.locate() })
        monitor.start()
        await until { monitor.state == .current }
        let baselineCalls = await probe.calls
        precondition(!monitor.isLocationEnabled && baselineCalls == 0)
        monitor.setLocationEnabled(true)
        await until { await probe.calls == 1 }
        monitor.setLocationEnabled(false)
        try? await Task.sleep(for: .milliseconds(180))
        precondition(monitor.result?.location == nil)
        monitor.setLocationEnabled(true)
        await until { monitor.result?.location?.countryCode == "SG" }
        await probe.set("198.51.100.16")
        monitor.refresh()
        await until { monitor.lastChange?.current.address == "198.51.100.16" }
        monitor.setLocationEnabled(false)
        precondition(monitor.lastChange?.previous.location == nil && monitor.lastChange?.current.location == nil)
        monitor.toggleAddressVisibility()
        precondition(AddressMonitor(defaults: defaults).isAddressHidden)
        print("Mac: shared fixtures, consent, cancellation, change history, masking preference passed")

        let route = RouteProbe()
        let switching = AddressMonitor(defaults: defaults, fetch: { try await route.fetch() })
        switching.start()
        switching.networkChanged(available: true)
        await until { await route.calls == 1 }
        await route.resolve(1, .success("203.0.113.24"))
        await until { switching.state == .current }

        switching.refresh()
        await until { switching.isRefreshSlow }
        precondition(switching.result?.address == "203.0.113.24")
        switching.proxySettingsChanged()
        await until { await route.calls == 3 }
        precondition(switching.state == .waiting && !switching.isRefreshSlow)

        // A canceled lookup can still return. Its result must not overwrite the new request.
        await route.resolve(2, .success("192.0.2.9"))
        await route.resolve(3, .failure(URLError(.cannotConnectToHost)))
        await until { switching.state == .failed }
        precondition(switching.isStale && switching.result?.address == "203.0.113.24")
        await until(seconds: 7) { await route.calls == 4 }
        await route.resolve(4, .success("198.51.100.16"))
        await until { switching.result?.address == "198.51.100.16" }
        precondition(switching.showsRecentChange && !switching.isStale)
        precondition(switching.lastChange?.previous.address == "203.0.113.24")

        switching.networkChanged(available: false)
        switching.proxySettingsChanged()
        precondition(switching.state == .offline && !switching.isRefreshing)
        switching.networkChanged(available: true)
        await until { await route.calls == 5 }
        await route.resolve(5, .success("198.51.100.16"))
        await until { switching.state == .current }
        print("Mac: proxy change, slow lookup, canceled result rejection, early retry and reconnection passed")

    }

    private static func verifyLookupFallback() async throws {
        let primary = LookupProbe([.success("203.0.113.24")])
        let first = try await PublicAddressLookup(load: { url, _ in try await primary.load(url) }).fetch()
        let primaryHosts = await primary.hosts
        precondition(first == "203.0.113.24" && primaryHosts == ["api.ipify.org"])

        for failure in [URLError.Code.cannotConnectToHost, .timedOut] {
            let fallback = LookupProbe([.failure(URLError(failure)), .success("198.51.100.16")])
            let alternate = try await PublicAddressLookup(load: { url, _ in try await fallback.load(url) }).fetch()
            let hosts = await fallback.hosts
            precondition(alternate == "198.51.100.16" && hosts == ["api.ipify.org", "ipv4.icanhazip.com"])
        }

        let ipv6 = LookupProbe([.failure(URLError(.timedOut)), .success("2001:db8::12")])
        do {
            _ = try await PublicAddressLookup(load: { url, _ in try await ipv6.load(url) }).fetch()
            preconditionFailure("IPv6 fallback must not be shown as IPv4")
        } catch let error as URLError {
            precondition(error.code == .badServerResponse)
        }

        let cancelled = LookupProbe([.failure(URLError(.cancelled))])
        do {
            _ = try await PublicAddressLookup(load: { url, _ in try await cancelled.load(url) }).fetch()
            preconditionFailure("Cancellation must stop the lookup")
        } catch let error as URLError {
            let calledHosts = await cancelled.hosts
            precondition(error.code == .cancelled && calledHosts == ["api.ipify.org"])
        }
        print("Mac: automatic Cloudflare fallback, IPv6 rejection and cancellation passed")
    }
}
