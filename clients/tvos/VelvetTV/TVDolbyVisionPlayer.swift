import AVFoundation
import AVKit
import UIKit
@preconcurrency import VLCKitSPM

/// Release labels route possible Dolby Vision sources here, but a label or
/// HTTP MIME type alone cannot establish that the actual video is decodable.
enum TVDolbyVisionFormat {
    static func assetOptions(url: URL, headers: [String: String]) -> [String: Any] {
        var options: [String: Any] = [:]
        // Velvet's progressive /stream/<id> URLs have no file extension.
        // Don't force the MP4 parser on HLS playlists or unrelated URLs.
        if url.deletingLastPathComponent().lastPathComponent == "stream", url.pathExtension.isEmpty {
            options[AVURLAssetOverrideMIMETypeKey] = "video/mp4"
        }
        if let agent = headers.first(where: { $0.key.lowercased() == "user-agent" })?.value {
            options[AVURLAssetHTTPUserAgentKey] = agent
        }
        return options
    }

    static func supports(codec: String, configuration: Data?) -> Bool {
        guard ["dvh1", "dvhe", "hvc1", "hev1"].contains(codec) else { return false }
        // CoreMedia can report kCMVideoCodecType_DolbyVisionHEVC directly
        // without exposing its sample-description extension atoms.
        guard let configuration else { return codec == "dvh1" }
        let bytes = Array(configuration.prefix(5))
        guard bytes.count == 5, bytes[0] == 1 else { return false }
        // DOVIDecoderConfigurationRecord: profile is 7 bits. The low bits
        // of the next byte are RPU, enhancement-layer, base-layer flags.
        // Reject dual-layer (notably UHD Blu-ray profile 7) and missing RPUs.
        guard bytes[3] & 0x07 == 0x05 else { return false }
        switch bytes[2] >> 1 {
        case 5:
            // Profile 5 uses IPT and has no HEVC-compatible base layer.
            // A plain hvc1/hev1 tag can render green/purple even if a Dolby
            // atom is present, so require explicit Dolby sample signalling.
            return codec == "dvh1" || codec == "dvhe"
        case 8:
            // Only accept a declared HDR10, SDR or HLG compatible base.
            return [1, 2, 4].contains(bytes[4] >> 4)
        default:
            return false
        }
    }

    static func fourCC(_ subtype: FourCharCode) -> String {
        withUnsafeBytes(of: subtype.bigEndian) { String(decoding: $0, as: UTF8.self) }
    }

    // AVFoundation may recognize an MP4 audio track even when its lossless
    // TrueHD/MLP payload cannot reach Apple TV's audio output. E-AC-3 Atmos
    // and other natively playable multichannel tracks remain valid.
    static func supportsAudio(codecs: [String]) -> Bool {
        !codecs.contains { ["mlpa", "mlp ", "trhd", "dmlp"].contains($0.lowercased()) }
    }

    static func validatedCodec(_ description: CMFormatDescription) -> String? {
        let codec = fourCC(CMFormatDescriptionGetMediaSubType(description))
        let atoms = CMFormatDescriptionGetExtension(description,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        let configuration = atoms?["dvcC"] ?? atoms?["dvvC"]
        if let configuration, !(configuration is Data) { return nil }
        return supports(codec: codec, configuration: configuration as? Data) ? codec : nil
    }
}

/// AVPlayerLayer keeps the original HEVC bitstream and its dynamic metadata
/// on Apple's video path. The window may attach after the asset is prepared.
private final class TVDolbyVisionSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private weak var manager: AVDisplayManager?
    var criteria: AVDisplayCriteria? {
        didSet { updateDisplayMode() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDisplayMode()
    }

    private func updateDisplayMode() {
        if manager !== window?.avDisplayManager || criteria == nil {
            manager?.preferredDisplayCriteria = nil
            manager = nil
        }
        if let criteria, let current = window?.avDisplayManager {
            current.preferredDisplayCriteria = criteria
            manager = current
        }
    }
}

/// Adapts AVFoundation to PlayerEngine's existing state, track and time
/// events, so resume, watch history, next episode and failure recovery stay
/// in the same view model as ordinary playback.
@MainActor
final class TVDolbyVisionPlayer {
    private let asset: AVURLAsset
    private let surface = TVDolbyVisionSurface()
    private let player = AVPlayer()
    private let onState: (VLCMediaPlayerState) -> Void
    private let onTime: () -> Void
    private var preparation: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    private var notifications: [NSObjectProtocol] = []
    private var clock: Any?
    private var wantsPlayback = false
    private var stopped = false
    private var singleAudio: PlayerTrack?
    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?
    private(set) var stateNow: VLCMediaPlayerState = .opening
    private(set) var videoCodecs: [String] = []

    init(url: URL, headers: [String: String], host: UIView,
         onState: @escaping (VLCMediaPlayerState) -> Void, onTime: @escaping () -> Void) {
        self.onState = onState
        self.onTime = onTime
        asset = AVURLAsset(url: url, options: TVDolbyVisionFormat.assetOptions(url: url, headers: headers))
        surface.isUserInteractionEnabled = false
        surface.frame = host.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(surface)
        preparation = Task { [weak self] in
            do { try await self?.prepare() }
            catch { self?.finish(.error) }
        }
    }

    private func prepare() async throws {
        guard TVVideoCompatibility.connectedDisplay.dolbyVision else { return finish(.error) }
        let videos = try await asset.loadTracks(withMediaType: .video)
        // Avoid validating a secondary track and then playing a different one.
        guard videos.count == 1, let video = videos.first, try await video.load(.isPlayable),
              try await asset.load(.isPlayable) else { return finish(.error) }
        let formats = try await video.load(.formatDescriptions)
        let codecs = formats.compactMap(TVDolbyVisionFormat.validatedCodec)
        guard !codecs.isEmpty, codecs.count == formats.count else { return finish(.error) }

        let audio = try await asset.loadMediaSelectionGroup(for: .audible)
        if let audio {
            guard !playableOptions(audio).isEmpty else { return finish(.error) }
        } else {
            // A single muxed soundtrack can have no media-selection group.
            for track in try await asset.loadTracks(withMediaType: .audio) {
                guard try await track.load(.isEnabled), try await track.load(.isPlayable) else { continue }
                let formats = try await track.load(.formatDescriptions)
                let codecs = formats.map { TVDolbyVisionFormat.fourCC(CMFormatDescriptionGetMediaSubType($0)) }
                guard TVDolbyVisionFormat.supportsAudio(codecs: codecs) else { continue }
                let language = try? await track.load(.extendedLanguageTag)
                let name = language.flatMap { Locale.current.localizedString(forLanguageCode: $0) } ?? "Main audio"
                singleAudio = PlayerTrack(id: 0, name: name, codec: codecs.first, language: language)
                break
            }
            guard singleAudio != nil else { return finish(.error) }
        }
        let subtitles = try? await asset.loadMediaSelectionGroup(for: .legible)
        let criteria = try await asset.load(.preferredDisplayCriteria)
        try Task.checkCancellation()
        guard !stopped, TVVideoCompatibility.connectedDisplay.dolbyVision else { return finish(.error) }

        audioGroup = audio
        subtitleGroup = subtitles
        videoCodecs = codecs
        let item = AVPlayerItem(asset: asset)
        TVSubtitleStyle.apply(to: item)
        if let audio, let first = playableOptions(audio).first {
            let selected = item.currentMediaSelection.selectedMediaOption(in: audio)
            if !playableOptions(audio).contains(where: { $0 == selected }) { item.select(first, in: audio) }
        }
        observe(item)
        surface.criteria = criteria
        surface.videoLayer.player = player
        player.replaceCurrentItem(with: item)
        if wantsPlayback { player.play() }
        updateState()
    }

    private func observe(_ item: AVPlayerItem) {
        observations = [
            item.observe(\.status) { [weak self] _, _ in
                Task { @MainActor in self?.updateState() }
            },
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                Task { @MainActor in self?.updateState() }
            },
            surface.videoLayer.observe(\.isReadyForDisplay) { [weak self] _, _ in
                Task { @MainActor in self?.updateState() }
            }
        ]
        let center = NotificationCenter.default
        notifications = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.finish(.ended) }
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.finish(.error) }
            },
            center.addObserver(forName: .AVPlayerAvailableHDRModesDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    if !TVVideoCompatibility.connectedDisplay.dolbyVision { self?.finish(.error) }
                }
            }
        ]
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlayingNow else { return }
                self.onTime()
            }
        }
    }

    var isReadyForDisplay: Bool {
        !stopped && player.currentItem?.status == .readyToPlay && surface.videoLayer.isReadyForDisplay
    }
    var isPlayingNow: Bool { isReadyForDisplay && player.timeControlStatus == .playing }

    private func updateState() {
        guard !stopped else { return }
        if player.currentItem?.status == .failed || player.status == .failed { return finish(.error) }
        let state: VLCMediaPlayerState = !wantsPlayback ? .paused : (isPlayingNow ? .playing : .buffering)
        guard stateNow != state else { return }
        stateNow = state
        onState(state)
    }

    private func finish(_ state: VLCMediaPlayerState) {
        guard !stopped else { return }
        stopped = true
        player.pause()
        if state == .error {
            surface.videoLayer.player = nil
            surface.criteria = nil
        }
        stateNow = state
        onState(state)
    }

    func play() {
        guard !stopped else { return }
        wantsPlayback = true
        if player.currentItem != nil { player.play() }
        updateState()
    }

    func pause() {
        guard !stopped else { return }
        wantsPlayback = false
        player.pause()
        updateState()
    }

    private func milliseconds(_ time: CMTime) -> Int64 {
        time.isNumeric ? max(0, time.convertScale(1000, method: .roundTowardZero).value) : 0
    }
    var positionMs: Int64 { milliseconds(player.currentTime()) }
    var durationMs: Int64 { milliseconds(player.currentItem?.duration ?? .invalid) }
    func seek(toMs ms: Int64) {
        guard !stopped else { return }
        let target = CMTime(value: max(0, ms), timescale: 1000)
        let tolerance = CMTime(value: 1, timescale: 4)
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    private func playableOptions(_ group: AVMediaSelectionGroup?) -> [AVMediaSelectionOption] {
        guard let group else { return [] }
        return AVMediaSelectionGroup.playableMediaSelectionOptions(from: group.options).filter { option in
            option.mediaType != .audio || TVDolbyVisionFormat.supportsAudio(codecs:
                option.mediaSubTypes.map { TVDolbyVisionFormat.fourCC($0.uint32Value) })
        }
    }

    private func tracks(in group: AVMediaSelectionGroup?) -> [PlayerTrack] {
        playableOptions(group).enumerated().map { index, option in
            PlayerTrack(id: index, name: option.displayName, language: option.extendedLanguageTag)
        }
    }
    private func currentTrackId(in group: AVMediaSelectionGroup?) -> Int {
        guard let group, let option = player.currentItem?.currentMediaSelection.selectedMediaOption(in: group)
        else { return -1 }
        return playableOptions(group).firstIndex(of: option) ?? -1
    }
    private func select(id: Int, in group: AVMediaSelectionGroup?) {
        guard !stopped, let group else { return }
        let options = playableOptions(group)
        if id == -1 && group.allowsEmptySelection { player.currentItem?.select(nil, in: group) }
        else if options.indices.contains(id) { player.currentItem?.select(options[id], in: group) }
    }
    var audioTracks: [PlayerTrack] { singleAudio.map { [$0] } ?? tracks(in: audioGroup) }
    var subtitleTracks: [PlayerTrack] { tracks(in: subtitleGroup) }
    var currentAudioTrackId: Int { singleAudio?.id ?? currentTrackId(in: audioGroup) }
    var currentSubtitleTrackId: Int { currentTrackId(in: subtitleGroup) }
    func selectAudioTrack(id: Int) { select(id: id, in: audioGroup) }
    func selectSubtitleTrack(id: Int) { select(id: id, in: subtitleGroup) }

    func teardown() {
        stopped = true
        preparation?.cancel()
        preparation = nil
        observations.removeAll()
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications.removeAll()
        if let clock { player.removeTimeObserver(clock); self.clock = nil }
        surface.videoLayer.player = nil
        surface.removeFromSuperview()
        player.pause()
        player.replaceCurrentItem(with: nil)
        asset.cancelLoading()
    }
}
