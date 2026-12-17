import XCTest
@testable import Velvet

final class TVDirectPlaybackPolicyTests: XCTestCase {
    private let dv = TVVideoCompatibility(hdr10: true, hlg: true, dolbyVision: true)
    private let hdr = TVVideoCompatibility(hdr10: true, hlg: false, dolbyVision: false)
    private let sdr = TVVideoCompatibility(hdr10: false, hlg: false, dolbyVision: false)

    func testRouteAwareAudioAndDisplaySetup() {
        let options = TVDirectPlaybackPolicy.loadOptions(
            headers: ["User-Agent": "Velvet fixture"], display: dv, maximumOutputChannels: 8)
        XCTAssertEqual(options.audioBridgeMode, .lossless)
        XCTAssertEqual(options.displayCriteriaOwner, .engine)
        XCTAssertTrue(options.matchContentEnabled)
        XCTAssertTrue(options.panelPresentsDolbyVision)
        XCTAssertFalse(options.forceDolbyVisionOnNonDVDisplay)
        XCTAssertEqual(options.dolbyVisionHandling, .automatic)
        // Also catches an Xcode project that silently dropped the package trait.
        XCTAssertTrue(options.preferDualLayerDolbyVision)
        XCTAssertEqual(options.dualLayerRoute, .avPlayerOutput)
        XCTAssertFalse(options.autoplay)
        XCTAssertEqual(options.httpHeaders["User-Agent"], "Velvet fixture")
        for channels in [0, 2] {
            let options = TVDirectPlaybackPolicy.loadOptions(
                headers: [:], display: hdr, maximumOutputChannels: channels)
            XCTAssertEqual(options.audioBridgeMode, .surroundCompat)
            XCTAssertEqual(options.dolbyVisionHandling, .baseLayerOnly)
            XCTAssertFalse(options.preferDualLayerDolbyVision)
            XCTAssertFalse(options.panelPresentsDolbyVision)
            XCTAssertFalse(options.forceDolbyVisionOnNonDVDisplay)
        }
    }

    func testNoProfileFiveThroughIncompatibleDisplayOrSoftwareFallback() {
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 5, baseLayer: 0, native: true, display: dv))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 5, baseLayer: 0, native: false, display: dv))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 5, baseLayer: 0, native: true, display: hdr))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: nil, baseLayer: nil, native: true, display: dv))
    }

    func testAdvancedProfilesRequireAnAppropriateRoute() {
        for profile in [10, 20] {
            XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(
                profile: profile, baseLayer: 0, native: true, display: dv))
            XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(
                profile: profile, baseLayer: 0, native: false, display: dv))
            XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(
                profile: profile, baseLayer: 0, native: true, display: hdr))
        }
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 10, baseLayer: 1, native: false, display: hdr))
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 10, baseLayer: 2, native: false, display: sdr))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 10, baseLayer: 4, native: false, display: hdr))
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 10, baseLayer: 4, native: false, display: dv))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 9, baseLayer: 1, native: true, display: dv))
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 7, baseLayer: 6, native: false, display: dv))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 7, baseLayer: 6, native: false, display: sdr))
    }

    func testAdvancedDolbySourcesBypassProgressiveMP4FastPath() {
        for title in ["Movie.DV.P7.FEL.mp4", "Movie.DVHE.07.06.mov", "Movie.DoVi.Profile.7.mp4",
                      "Movie.DV.MEL.mp4", "Movie.DV10.AV1.mp4", "Movie.dav1.mp4", "Movie.DV.P20.mov"] {
            XCTAssertEqual(TVPlaybackRoute.select(title), .direct, title)
        }
        XCTAssertEqual(TVPlaybackRoute.select("Movie.DV.P5.mp4"), .native)
        XCTAssertEqual(TVPlaybackRoute.select("Movie.DV.7.1.mp4"), .native)
        XCTAssertEqual(TVPlaybackRoute.select("Mel.1080p.mp4"), .vlc)
        XCTAssertEqual(TVPlaybackRoute.select("Movie.DV.P8.1.mov"), .native)
    }

    func testBaseLayerIsCheckedAgainstDisplay() {
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 7, baseLayer: 6, native: true, display: dv))
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 7, baseLayer: 6, native: true, display: hdr))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 7, baseLayer: 6, native: true, display: sdr))
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 8, baseLayer: 1, native: true, display: hdr))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 8, baseLayer: 4, native: true, display: hdr))
        XCTAssertTrue(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 8, baseLayer: 2, native: true, display: sdr))
        XCTAssertFalse(TVDirectPlaybackPolicy.acceptsDolbyVideo(profile: 8, baseLayer: nil, native: true, display: sdr))
    }

    func testClockHandlesUnresolvedAndCorruptTimelineValues() {
        XCTAssertEqual(TVDirectPlaybackPolicy.milliseconds(11.75), 11_750)
        for value in [Double.nan, .infinity, .greatestFiniteMagnitude, -4, 0] {
            XCTAssertEqual(TVDirectPlaybackPolicy.milliseconds(value), 0)
        }
    }
}
