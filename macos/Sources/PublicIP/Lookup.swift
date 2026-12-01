import Darwin
import Foundation

struct PublicAddressLookup: Sendable {
    typealias Load = @Sendable (URL, TimeInterval) async throws -> (Data, URLResponse)
    private let load: Load

    init(load: Load? = nil) {
        self.load = load ?? Self.fetchData
    }

    private static func fetchData(from url: URL, timeout: TimeInterval) async throws -> (Data, URLResponse) {
        // A new session picks up the current system proxy and avoids reusing an old connection.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(from: url)
    }

    func fetch() async throws -> String {
        try Task.checkCancellation()
        do {
            return try await fetchAddress(from: URL(string: "https://api.ipify.org/")!, timeout: 8)
        } catch {
            // A route change cancels this lookup so its fallback does not run on the new route.
            try Task.checkCancellation()
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
            return try await fetchAddress(from: URL(string: "https://ipv4.icanhazip.com/")!, timeout: 4)
        }
    }

    private func fetchAddress(from url: URL, timeout: TimeInterval) async throws -> String {
        let (data, response) = try await load(url, timeout)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let address = Self.parse(data) else {
            throw URLError(.badServerResponse)
        }
        return address
    }

    func fetchLocation(for address: String) async throws -> AddressLocation {
        guard Self.parse(Data(address.utf8)) == address,
              let url = URL(string: "https://get.geojs.io/v1/ip/geo/\(address).json") else {
            throw URLError(.badURL)
        }
        let (data, response) = try await load(url, 8)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let location = AddressLocation.parse(data, for: address) else {
            throw URLError(.badServerResponse)
        }
        return location
    }

    static func parse(_ data: Data) -> String? {
        guard data.count <= 64,
              let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, !value.contains("\0") else { return nil }
        var address = in_addr()
        return inet_pton(AF_INET, value, &address) == 1 ? value : nil
    }
}

struct AddressLocation: Equatable, Sendable {
    let countryCode: String
    let detail: String

    static func parse(_ data: Data, for address: String) -> Self? {
        struct Payload: Decodable {
            let ip: String
            let country_code: String
            let country: String?
            let city: String?
            let region: String?
        }
        guard data.count <= 16_384, let info = try? JSONDecoder().decode(Payload.self, from: data),
              info.ip == address, info.country_code.utf8.count == 2,
              info.country_code.utf8.allSatisfy({ (65...90).contains($0) }),
              info.country_code != "XX" else { return nil }

        let locale = Locale(identifier: "zh_Hans")
        let country = locale.localizedString(forRegionCode: info.country_code)
            ?? info.country ?? info.country_code
        let area = [info.city, info.region].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0.caseInsensitiveCompare(info.country ?? country) != .orderedSame
                && $0.caseInsensitiveCompare(country) != .orderedSame }
        return Self(countryCode: info.country_code, detail: area.map { "\(country) · \($0)" } ?? country)
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
