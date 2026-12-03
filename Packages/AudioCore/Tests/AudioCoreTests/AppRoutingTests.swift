import CoreAudio
import XCTest
@testable import AudioCore

final class AppRoutingTests: XCTestCase {
    private let speakers = OutputDevice(
        id: 1, uid: "speakers", name: "MacBook Pro Speakers",
        transport: kAudioDeviceTransportTypeBuiltIn, hasHardwareVolume: true, hasHardwareMute: true
    )
    private let headphones = OutputDevice(
        id: 2, uid: "headphones", name: "External Headphones",
        transport: kAudioDeviceTransportTypeBuiltIn, hasHardwareVolume: true, hasHardwareMute: true
    )
    private let hdmi = OutputDevice(
        id: 3, uid: "hdmi", name: "Studio Display",
        transport: kAudioDeviceTransportTypeHDMI, hasHardwareVolume: false, hasHardwareMute: false
    )

    func testDefaultAppAtUnityWithSingleHardwareDeviceIsNotIntercepted() {
        let outputs = MixerModel.resolveOutputs(
            customDevice: nil,
            selected: [headphones],
            processDevice: nil,
            hasCustomVolumeOrMute: false,
            isActiveOrRecent: true,
            deviceGains: ["headphones": 1, "speakers": 1]
        )
        XCTAssertNil(outputs)
    }

    func testCustomOutputDifferentFromDefaultRedirectsEvenAtUnity() {
        let outputs = MixerModel.resolveOutputs(
            customDevice: speakers,
            selected: [headphones],
            processDevice: nil,
            hasCustomVolumeOrMute: false,
            isActiveOrRecent: false,
            deviceGains: ["headphones": 1, "speakers": 1]
        )
        XCTAssertEqual(outputs, [speakers])
    }

    func testCustomOutputSameAsSingleDefaultAtUnityIsNotIntercepted() {
        let outputs = MixerModel.resolveOutputs(
            customDevice: headphones,
            selected: [headphones],
            processDevice: nil,
            hasCustomVolumeOrMute: false,
            isActiveOrRecent: true,
            deviceGains: ["headphones": 1]
        )
        XCTAssertNil(outputs)
    }

    func testCustomOutputSameAsDefaultStillInterceptsWhenAppHasCustomVolume() {
        let outputs = MixerModel.resolveOutputs(
            customDevice: headphones,
            selected: [headphones],
            processDevice: nil,
            hasCustomVolumeOrMute: true,
            isActiveOrRecent: true,
            deviceGains: ["headphones": 1]
        )
        XCTAssertEqual(outputs, [headphones])
    }

    func testCustomOutputOverridesMultiDeviceSelection() {
        let outputs = MixerModel.resolveOutputs(
            customDevice: speakers,
            selected: [headphones, hdmi],
            processDevice: nil,
            hasCustomVolumeOrMute: false,
            isActiveOrRecent: true,
            deviceGains: ["headphones": 1, "speakers": 1, "hdmi": 1]
        )
        XCTAssertEqual(outputs, [speakers])
    }

    func testCustomOutputWithSoftwareGainInterceptsEvenWhenMatchingDefault() {
        let outputs = MixerModel.resolveOutputs(
            customDevice: hdmi,
            selected: [hdmi],
            processDevice: nil,
            hasCustomVolumeOrMute: false,
            isActiveOrRecent: true,
            deviceGains: ["hdmi": 0.5]
        )
        XCTAssertEqual(outputs, [hdmi])
    }

    func testNoCustomOutputFollowsMultiDeviceSelectionWhenActive() {
        let outputs = MixerModel.resolveOutputs(
            customDevice: nil,
            selected: [headphones, speakers],
            processDevice: nil,
            hasCustomVolumeOrMute: false,
            isActiveOrRecent: true,
            deviceGains: ["headphones": 1, "speakers": 1]
        )
        XCTAssertEqual(outputs, [headphones, speakers])
    }
}
