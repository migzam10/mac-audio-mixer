import XCTest
@testable import AudioCore

final class SettingsStoreTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suiteName = "mixer.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDefaultsAreEmpty() {
        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.appVolumes.isEmpty)
        XCTAssertTrue(store.appOutputs.isEmpty)
        XCTAssertTrue(store.mutedApps.isEmpty)
        XCTAssertTrue(store.selectedDevices.isEmpty)
        XCTAssertFalse(store.audioAccessConfirmed)
    }

    func testValuesSurviveANewStoreInstance() {
        let store = SettingsStore(defaults: defaults)
        store.appVolumes = ["com.apple.Music": 0.4]
        store.appOutputs = ["net.whatsapp.WhatsApp": "speakers"]
        store.mutedApps = ["com.google.Chrome"]
        store.ignoredApps = ["us.zoom.xos"]
        store.selectedDevices = ["speakers", "headphones"]
        store.softwareVolumes = ["hdmi": 0.6]
        store.softwareMutedDevices = ["hdmi"]
        store.audioAccessConfirmed = true

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.appVolumes["com.apple.Music"] ?? 0, 0.4, accuracy: 1e-6)
        XCTAssertEqual(reloaded.appOutputs, ["net.whatsapp.WhatsApp": "speakers"])
        XCTAssertEqual(reloaded.mutedApps, ["com.google.Chrome"])
        XCTAssertEqual(reloaded.ignoredApps, ["us.zoom.xos"])
        XCTAssertEqual(reloaded.selectedDevices, ["speakers", "headphones"], "el orden importa: el primero es el principal")
        XCTAssertEqual(reloaded.softwareVolumes["hdmi"] ?? 0, 0.6, accuracy: 1e-6)
        XCTAssertEqual(reloaded.softwareMutedDevices, ["hdmi"])
        XCTAssertTrue(reloaded.audioAccessConfirmed)
    }
}
