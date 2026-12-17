#if DEBUG
import VelvetPlayback
import AVFoundation
import UIKit
import VLCKitSPM
import XCTest
@testable import Velvet

/// Exercises the device-side media path directly. There is no stream repository,
/// server audio helper, or alternate track for a silent player to fall back to.
@MainActor
final class TVDirectAudioTests: XCTestCase {
    func testMatroskaTrueHDPlaysAndSeeksWithRealCenterChannel() async throws {
        try await exerciseTrueHD(main10: false)
    }

    func testHEVCMain10TrueHDSurroundAfterForwardAndBackwardSkip() async throws {
        try await exerciseTrueHD(main10: true)
    }

    private func exerciseTrueHD(main10: Bool) async throws {
        let base = URL(string: "http://127.0.0.1:18883")!
        let probe = URLRequest(url: base.appendingPathComponent("health"), timeoutInterval: 2)
        guard let (data, _) = try? await URLSession.shared.data(for: probe), data == Data("ok".utf8) else {
            throw XCTSkip("Start clients/ios/scripts/audio-player-fixture.py for the TrueHD integration test.")
        }
        let source = base.appendingPathComponent(main10 ? "stream/6666666666666666" : "stream/0123456789abcdef")
        if main10 {
            var request = URLRequest(url: source, timeoutInterval: 2)
            request.setValue("bytes=0-15", forHTTPHeaderField: "Range")
            let (_, response) = try await URLSession.shared.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 404 {
                throw XCTSkip("Use the current audio fixture with FFmpeg and libx265 for HEVC Main 10.")
            }
        }
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playback, mode: .moviePlayback)
        try audio.setActive(true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        controller.view.addSubview(host)
        window.makeKeyAndVisible()
        let player = TVDirectPlayer(url: source, headers: [:], host: host, onState: { _ in }, onTime: {})
        #if targetEnvironment(simulator)
        if main10 { player.testMaximumOutputChannels = 6 }
        #endif
        defer {
            player.teardown()
            window.isHidden = true
            previous?.makeKey()
        }

        player.play()
        try await waitForPlayback(player) {
            player.isReadyForDisplay && player.isPlayingNow && player.positionMs > 400 &&
                player.currentAudioTrackId >= 0 && player.activeAudioDecoder != nil
        }
        XCTAssertTrue((29_000...31_000).contains(player.durationMs))
        let selected = try XCTUnwrap(player.audioTracks.first { $0.id == player.currentAudioTrackId })
        XCTAssertEqual(player.selectedSourceCodec?.lowercased(), "truehd")
        XCTAssertEqual(selected.channelCount, 6)
        XCTAssertTrue(["bridged", "decoded"].contains(player.audioDelivery), diagnostics(player))

        player.seek(toMs: 15_000)
        try await waitForPlayback(player) {
            player.isPlayingNow && (14_000...21_000).contains(player.positionMs)
        }
        try await requireCenterAudio(player, sourceWindow: 13...24)
        if main10 {
            XCTAssertTrue(player.videoCodecs.contains { $0.lowercased() == "hevc" })
            #if targetEnvironment(simulator)
            XCTAssertEqual(player.bridgeMode, "lossless")
            if player.testVideoRoute == "loopback" {
                XCTAssertEqual(player.audioDelivery, "bridged", diagnostics(player))
            } else {
                XCTAssertEqual(player.testVideoRoute, "software", diagnostics(player))
                XCTAssertEqual(player.audioDelivery, "decoded", diagnostics(player))
            }
            #endif
            let target = player.positionMs - 10_000
            player.seek(toMs: target)
            try await waitForPlayback(player) {
                player.isPlayingNow && ((target - 1_000)...(target + 2_000)).contains(player.positionMs)
            }
            let seconds = Double(target) / 1_000
            try await requireCenterAudio(player, sourceWindow: (seconds - 2)...(seconds + 5))
        }
        XCTAssertEqual(player.currentAudioTrackId, selected.id)
        // A stereo simulator route can verify the multichannel bridge, but only
        // physical hardware with a suitable HDMI sink can verify speaker output.
        XCTAssertGreaterThan(player.outputChannelCount, 0)
        let result = XCTAttachment(string: diagnostics(player))
        result.name = "TrueHD center tone after seek"
        result.lifetime = .keepAlways
        add(result)
    }

    private func requireCenterAudio(_ player: TVDirectPlayer, sourceWindow: ClosedRange<Double>) async throws {
        let afterSeek = player.positionMs
        // Aether's dialogue tap reads the center channel after the local bridge.
        // With a stereo fold-down it reports .downmix instead. The generated
        // source plays a different frequency on every channel, 440 Hz on FC.
        let tap = player.testDialogueTap()
        var heardCenter = false
        let reader = Task { @MainActor in
            for await chunk in tap {
                guard !Task.isCancelled else { return }
                guard chunk.channels == .dialogue, sourceWindow.contains(chunk.sourceTime),
                      Self.containsCenterTone(chunk.buffer) else { continue }
                heardCenter = true
                return
            }
        }
        defer { reader.cancel() }
        try await waitForPlayback(player, seconds: 10) {
            heardCenter && player.positionMs >= afterSeek + 1_100 && player.isPlayingNow
        }
        #if targetEnvironment(simulator)
        if player.testVideoRoute == "loopback" {
            XCTAssertEqual(player.testNativeMuted, false, diagnostics(player))
        }
        #endif
    }

    private static func containsCenterTone(_ pcm: AVAudioPCMBuffer) -> Bool {
        let n = Int(pcm.frameLength)
        guard n >= 256, let samples = pcm.floatChannelData?[0] else { return false }
        let radians = 2 * Double.pi * 440 / pcm.format.sampleRate
        var sine = 0.0, cosine = 0.0, energy = 0.0
        for i in 0..<n {
            let sample = Double(samples[i])
            sine += sample * sin(Double(i) * radians)
            cosine += sample * cos(Double(i) * radians)
            energy += sample * sample
        }
        // Energy in the expected tone must dominate, independent of phase.
        return energy > Double(n) * 0.00001 &&
            2 * (sine * sine + cosine * cosine) > 0.8 * Double(n) * energy
    }

    private func diagnostics(_ player: TVDirectPlayer) -> String {
        var text = "state=\(player.stateNow.rawValue) failure=\(player.failureKind ?? "none") " +
        "positionMs=\(player.positionMs) durationMs=\(player.durationMs) " +
        "delivery=\(player.audioDelivery) decoder=\(player.activeAudioDecoder ?? "none") " +
        "mode=\(player.bridgeMode) routeChannels=\(player.outputChannelCount)"
        #if targetEnvironment(simulator)
        text += " route=\(player.testVideoRoute) muted=\(String(describing: player.testNativeMuted))"
        #endif
        return text
    }

    private func waitForPlayback(_ player: TVDirectPlayer, seconds: Int = 20,
                                 file: StaticString = #filePath, line: UInt = #line,
                                 until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !ready() {
            guard player.stateNow != .error, ContinuousClock.now < deadline else {
                XCTFail(diagnostics(player), file: file, line: line)
                throw PlaybackError.notReady
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private enum PlaybackError: Error { case notReady }
}
#endif
