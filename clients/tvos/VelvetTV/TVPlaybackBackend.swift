import Foundation
@preconcurrency import VLCKitSPM

/// Progressive Dolby Vision MP4 can go straight to AVFoundation. A Matroska
/// demux or a TrueHD soundtrack needs a local bridge into Apple's media pipeline.
enum TVPlaybackRoute: Equatable {
    case vlc, native, direct

    static func select(_ title: String) -> Self {
        let tags = StreamTags.parse(title)
        if tags.contains(where: { $0.kind == .audioCodec && $0.label.hasPrefix("TrueHD") }) {
            return .direct
        }
        guard tags.contains(where: { $0.kind == .hdr && $0.label == "Dolby Vision" }) else {
            return .vlc
        }
        let progressive = title.range(of: #"(?i)\.(mp4|mov)(?:$|\s)"#, options: .regularExpression) != nil
        return progressive ? .native : .direct
    }
}

@MainActor
protocol TVPlaybackBackend: AnyObject {
    var stateNow: VLCMediaPlayerState { get }
    var isReadyForDisplay: Bool { get }
    var isPlayingNow: Bool { get }
    var positionMs: Int64 { get }
    var durationMs: Int64 { get }
    var videoCodecs: [String] { get }
    var audioTracks: [PlayerTrack] { get }
    var subtitleTracks: [PlayerTrack] { get }
    var currentAudioTrackId: Int { get }
    var currentSubtitleTrackId: Int { get }
    func selectAudioTrack(id: Int)
    func selectSubtitleTrack(id: Int)
    func play()
    func pause()
    func seek(toMs ms: Int64)
    func teardown()
}

extension TVDolbyVisionPlayer: TVPlaybackBackend {}
