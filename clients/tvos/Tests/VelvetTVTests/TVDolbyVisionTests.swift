import AVFoundation
import XCTest
@testable import Velvet

final class TVDolbyVisionTests: XCTestCase {
    private func configuration(profile: UInt8, flags: UInt8 = 5) -> Data {
        // DOVIDecoderConfigurationRecord with level 6 and single-layer RPU.
        Data([1, 0, profile << 1, (6 << 3) | flags, profile == 8 ? 0x10 : 0]) + Data(repeating: 0, count: 19)
    }

    func testOnlyAcceptsVerifiedSingleLayerDolbyVideo() {
        XCTAssertTrue(TVDolbyVisionFormat.supports(codec: "dvh1", configuration: configuration(profile: 5)))
        XCTAssertTrue(TVDolbyVisionFormat.supports(codec: "hvc1", configuration: configuration(profile: 8)))
        XCTAssertTrue(TVDolbyVisionFormat.supports(codec: "dvh1", configuration: nil))
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "hvc1", configuration: nil))
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "hvc1", configuration: configuration(profile: 5)))
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "hev1", configuration: configuration(profile: 5)))
        var profileEight = configuration(profile: 8)
        profileEight[4] = 0
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "hvc1", configuration: profileEight))
        profileEight[4] = 0x40
        XCTAssertTrue(TVDolbyVisionFormat.supports(codec: "hvc1", configuration: profileEight))
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "dvhe", configuration: configuration(profile: 7)))
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "dvh1", configuration: configuration(profile: 8, flags: 7)))
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "dvh1", configuration: configuration(profile: 5, flags: 1)))
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "dvh1", configuration: Data([1, 0])))
        XCTAssertFalse(TVDolbyVisionFormat.supports(codec: "avc1", configuration: configuration(profile: 5)))
    }

    func testReadsActualCoreMediaVideoDescription() throws {
        let extensions = [
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String:
                ["dvvC": configuration(profile: 8)]
        ] as CFDictionary
        var description: CMVideoFormatDescription?
        let result = CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_HEVC,
            width: 3840, height: 2160, extensions: extensions, formatDescriptionOut: &description)
        XCTAssertEqual(result, noErr)
        let verified = try XCTUnwrap(description)
        XCTAssertEqual(TVDolbyVisionFormat.validatedCodec(verified), "hvc1")
    }

    func testTrueHDOnlyCannotPassAudioCheckButCompatibleAtmosCan() {
        let trueHD = [["mlpa"], ["trhd"], ["MLP "], ["dmlp"]]
        XCTAssertTrue(trueHD.filter { TVDolbyVisionFormat.supportsAudio(codecs: $0) }.isEmpty)
        let mixed = trueHD + [["ec-3"], ["ac-3"], ["aac "]]
        XCTAssertEqual(mixed.filter { TVDolbyVisionFormat.supportsAudio(codecs: $0) },
                       [["ec-3"], ["ac-3"], ["aac "]])
        XCTAssertEqual(TVDolbyVisionFormat.fourCC(0x6d6c7061), "mlpa")
    }

    func testExtensionlessBackendURLsUseProgressiveMP4ParserOnlyForStreamPaths() {
        let source = URL(string: "https://example.invalid/stream/abcdef?session=example")!
        let options = TVDolbyVisionFormat.assetOptions(url: source, headers: ["User-Agent": "Player"])
        XCTAssertEqual(options[AVURLAssetOverrideMIMETypeKey] as? String, "video/mp4")
        XCTAssertEqual(options[AVURLAssetHTTPUserAgentKey] as? String, "Player")
        for path in ["stream/name.m3u8", "live/hls", "stream/name.mov"] {
            let url = URL(string: "https://example.invalid/\(path)")!
            XCTAssertNil(TVDolbyVisionFormat.assetOptions(url: url, headers: [:])[AVURLAssetOverrideMIMETypeKey])
        }
    }

    @MainActor
    func testNativeRoutingStopsAndIgnoresStaleAssetCallbacks() async {
        let engine = PlayerEngine()
        defer { engine.teardown() }
        var stateEvents = 0
        engine.onStateChanged = { _ in stateEvents += 1 }
        let url = URL(fileURLWithPath: "/no-media.mp4")
        engine.setMedia(url: url, headers: [:], hardwareDecoding: true, sourceTitle: "Film.DV.2160p.mp4")
        XCTAssertTrue(engine.usesAppleVideoPipeline)
        XCTAssertFalse(engine.isAppleVideoReady)
        engine.stopPlayback()
        XCTAssertFalse(engine.usesAppleVideoPipeline)
        await Task.yield()
        XCTAssertEqual(stateEvents, 0)
        engine.setMedia(url: url, headers: [:], hardwareDecoding: true, sourceTitle: "Film.HDR10.2160p.mp4")
        XCTAssertFalse(engine.usesAppleVideoPipeline)
    }

    @MainActor
    func testUnsupportedNativeSourceRequestsFailoverWithoutRendering() async {
        let engine = PlayerEngine()
        defer { engine.teardown() }
        let failed = expectation(description: "Route invalid DV through normal source recovery")
        engine.onStateChanged = { state in
            if state == .error { failed.fulfill() }
        }
        engine.setMedia(url: URL(fileURLWithPath: "/invalid-test-source.mp4"), headers: [:],
                        hardwareDecoding: true, sourceTitle: "Film.Dolby.Vision.2160p.mp4")
        engine.play()
        await fulfillment(of: [failed], timeout: 3)
        XCTAssertFalse(engine.isAppleVideoReady)
        XCTAssertFalse(engine.isPlayingNow)
    }
}
