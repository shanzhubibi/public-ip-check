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

@main struct Verify {
    @MainActor static func until(_ condition: () async -> Bool) async {
        let end = ContinuousClock.now + .seconds(4)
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
    }
}
