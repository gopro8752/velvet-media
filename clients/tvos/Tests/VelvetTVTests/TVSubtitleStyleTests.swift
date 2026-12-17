import XCTest
import AVFoundation
import UIKit
@testable import Velvet

final class TVSubtitleStyleTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    @MainActor
    func testTextAndNativePlayerUseRelativeHeight() throws {
        XCTAssertEqual(TVSubtitleStyle.textSize(in: screen), 32.4, accuracy: 0.01)
        XCTAssertEqual(TVSubtitleStyle.textSize(in: CGRect(x: 0, y: 0, width: 3840, height: 2160)), 64.8, accuracy: 0.01)
        let item = AVPlayerItem(asset: AVMutableComposition())
        TVSubtitleStyle.apply(to: item)
        let attrs = try XCTUnwrap(item.textStyleRules?.first?.textMarkupAttributes)
        let size = try XCTUnwrap(attrs[kCMTextMarkupAttribute_BaseFontSizePercentageRelativeToVideoHeight as String] as? NSNumber)
        XCTAssertEqual(size.doubleValue, 3)
    }

    @MainActor
    func testVLCScaleSurvivesReplacingThePlayer() {
        let engine = PlayerEngine()
        defer { engine.teardown() }
        XCTAssertTrue(engine.player.libraryInstance === PlayerEngine.tvLibrary)
        let first = engine.player
        engine.stopPlayback()
        XCTAssertFalse(first === engine.player)
        XCTAssertTrue(engine.player.libraryInstance === PlayerEngine.tvLibrary)
    }

    func testDiscCaptionsDownsizeWithoutStretchingOrMovingSigns() {
        func frame(_ pos: CGRect, forced: Bool = false) -> CGRect {
            TVSubtitleStyle.bitmapFrame(position: pos, canvas: screen.size, pixels: .zero,
                                        video: screen, bounds: screen, forced: forced)
        }
        let big = CGRect(x: 0.1, y: 0.75, width: 0.8, height: 0.15)
        let fitted = frame(big)
        XCTAssertEqual(fitted.midX, screen.midX, accuracy: 0.01)
        XCTAssertEqual(fitted.maxY, screen.height * 0.9, accuracy: 0.01)
        XCTAssertLessThanOrEqual(fitted.height, 92)
        XCTAssertEqual(fitted.width / fitted.height, (0.8 * 1920) / (0.15 * 1080), accuracy: 0.01)
        XCTAssertEqual(frame(big, forced: true).height, 162, accuracy: 0.01)
        XCTAssertEqual(frame(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.15)).height, 162, accuracy: 0.01)
        XCTAssertEqual(frame(CGRect(x: 0.3, y: 0.8, width: 0.4, height: 0.04)).height, 43.2, accuracy: 0.01)
    }

    func testAnamorphicAndCroppedCanvasMapping() {
        let pos = CGRect(x: 0.25, y: 0.8, width: 0.5, height: 0.04)
        let dvd = CGSize(width: 720, height: 576)
        let wide = CGSize(width: 1920, height: 800)
        for (coded, canvas, video) in [(dvd, dvd, screen), (wide, screen.size, CGRect(x: 0, y: 140, width: 1920, height: 800))] {
            let frame = TVSubtitleStyle.bitmapFrame(position: pos, canvas: canvas, pixels: .zero, video: video,
                                                   bounds: screen, forced: false, coded: coded)
            XCTAssertEqual(frame.minY, 864, accuracy: 0.01)
            XCTAssertEqual(frame.height, 43.2, accuracy: 0.01)
        }
    }

    func testMissingCanvasUsesPixelAspectWithoutStretching() {
        let frame = TVSubtitleStyle.bitmapFrame(position: CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.15),
                                               canvas: .zero, pixels: CGSize(width: 700, height: 70),
                                               video: CGRect(x: 0, y: 140, width: 1920, height: 800),
                                               bounds: screen, forced: false)
        XCTAssertEqual(frame.width / frame.height, 10, accuracy: 0.01)
        XCTAssertLessThanOrEqual(frame.height, 92)
        XCTAssertTrue(screen.contains(frame))
    }
}
