import Foundation
#if os(tvOS)
import AVFoundation
#endif

/// Preflight release labels before opening a stream. Only the native tvOS
/// player can verify the actual Dolby Vision track and render it safely.
struct TVVideoCompatibility: Equatable {
    let hdr10: Bool
    let hlg: Bool
    var dolbyVision = false

    func supports(title: String) -> Bool {
        let range = StreamTags.parse(title).first { $0.kind == .hdr }?.label
        switch range {
        case "Dolby Vision":
            // The on-device demuxer handles Matroska and disc sources, and
            // checks the actual video stream before setting display criteria.
            return dolbyVision
        case "HDR10+", "HDR10", "HDR": return hdr10
        default:
            if title.range(of: #"(?<![a-z0-9])hlg(?![a-z0-9])"#, options: [.regularExpression, .caseInsensitive]) != nil { return hlg }
            return true
        }
    }

    static func isDolbyCodec(_ code: String) -> Bool {
        ["dvhe", "dvh1", "dvav", "dva1"].contains(code.lowercased())
    }

    #if os(tvOS)
    static var connectedDisplay: TVVideoCompatibility {
        // eligibleForHDRPlayback replaces this API in tvOS 26, but collapses all
        // formats into one Boolean. Keep the format-level query for safe HLG/PQ
        // selection on the tvOS 17+ target; it still reports connected displays.
        let modes = AVPlayer.availableHDRModes
        return .init(hdr10: modes.contains(.hdr10), hlg: modes.contains(.hlg),
                     dolbyVision: modes.contains(.dolbyVision))
    }
    #endif
}
