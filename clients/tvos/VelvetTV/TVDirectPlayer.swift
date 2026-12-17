import AVFoundation
import Combine
import UIKit
import VelvetPlayback
@preconcurrency import VLCKitSPM

/// The route depends on the TV and receiver. Choose it before preparing the
/// session, when the current playback item can still be reporting stereo.
enum TVDirectPlaybackPolicy {
    static func loadOptions(headers: [String: String], display: TVVideoCompatibility,
                            maximumOutputChannels: Int) -> LoadOptions {
        LoadOptions(
            displayCriteriaOwner: .engine,
            httpHeaders: headers,
            forceDolbyVisionOnNonDVDisplay: false,
            dolbyVisionHandling: display.dolbyVision ? .automatic : .baseLayerOnly,
            // Aether checks seekability, HEVC hardware, FEL vs MEL and decode
            // budget. AVPlayer owns audio and timing while Metal composites
            // the enhancement layer. Late frames use the 8.1 picture.
            preferDualLayerDolbyVision: display.dolbyVision &&
                AetherEngine.OptionalComponent.dualLayerDolbyVision.isBuiltIn,
            dualLayerRoute: .avPlayerOutput,
            matchContentEnabled: true,
            panelPresentsDolbyVision: display.dolbyVision,
            audioBridgeMode: maximumOutputChannels > 2 ? .lossless : .surroundCompat,
            generatesBackgroundScrubPreviews: false,
            preferredAudioLanguages: ["en"],
            autoplay: false
        )
    }

    /// Profiles 5, 20 (2D base view as 5) and AV1 10.0 have no ordinary
    /// base picture. Aether needs a native DV route for these, including
    /// hardware AV1 decoding for 10.0. Never show their raw software output.
    static func acceptsDolbyVideo(profile: Int?, baseLayer: Int?, native: Bool,
                                  display: TVVideoCompatibility) -> Bool {
        let nativeDV = display.dolbyVision && native
        switch profile {
        case 5, 20: return nativeDV
        case 7:
            // Aether can also compose FEL on its software host, using
            // hardware HEVC decoding. Every Profile 7 has an HDR10 base.
            return display.dolbyVision || display.hdr10
        case 8, 10:
            if nativeDV { return true }
            switch baseLayer {
            case 1: return display.hdr10
            case 2: return true
            case 4: return display.hlg
            default: return false
            }
        default: return false
        }
    }

    static func milliseconds(_ seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0, seconds * 1000 < Double(Int64.max) else { return 0 }
        return Int64(seconds * 1000)
    }
}

/// Aether demuxes locally and feeds the native renderer. Incompatible audio
/// is decoded here on the Apple TV. Stream URLs, progress and recovery stay
/// owned by the same PlayerViewModel as the other playback paths.
@MainActor
final class TVDirectPlayer: TVPlaybackBackend {
    private let surface = AetherPlayerView()
    private let cover = UIView()
    private let captions = TVDirectCaptions()
    private let onState: (VLCMediaPlayerState) -> Void
    private let onTime: () -> Void
    private var engine: AetherEngine?
    private var observers: Set<AnyCancellable> = []
    private var preparation: Task<Void, Never>?
    private var pendingSeek: Task<Void, Never>?
    private var wantsPlayback = false
    private var stopped = false
    private var loaded = false
    private var dolbyProfile: Int?
    private var baseLayer: Int?
    private var protectedValues: [String] = []
    private(set) var videoCodecs: [String] = []
    private(set) var stateNow: VLCMediaPlayerState = .opening

    // Keep decoder diagnostics separate from the source track. A selected
    // 7.1 source does not prove the HDMI receiver can play eight channels.
    private(set) var failureKind: String?
    private(set) var bridgeMode = "surroundCompat"
    var audioDelivery: String { engine?.audioDelivery.rawValue ?? "none" }
    var activeAudioDecoder: String? { engine?.activeAudioDecoder }
    var selectedSourceCodec: String? { engine?.audioTracks.first { $0.id == currentAudioTrackId }?.codec }
    var outputChannelCount: Int { AVAudioSession.sharedInstance().outputNumberOfChannels }
    #if DEBUG && targetEnvironment(simulator)
    // Simulators expose stereo even for a simulated 7.1 HDMI receiver.
    var testMaximumOutputChannels: Int?
    var testVideoRoute: String { engine?.videoRoute.rawValue ?? "none" }
    var testNativeMuted: Bool? { engine?.currentAVPlayer.map { $0.isMuted || $0.volume == 0 } }
    #endif
    #if DEBUG
    func testDialogueTap() -> AsyncStream<AudioTapBuffer> {
        engine?.installAudioTap(channels: .dialogue) ?? AsyncStream { $0.finish() }
    }
    #endif

    init(url: URL, headers: [String: String], host: UIView,
         onState: @escaping (VLCMediaPlayerState) -> Void, onTime: @escaping () -> Void) {
        self.onState = onState
        self.onTime = onTime
        cover.backgroundColor = .black
        for view in [surface, captions, cover] {
            view.isUserInteractionEnabled = false
            view.frame = host.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.addSubview(view)
        }
        // Opaque Velvet stream IDs can appear in URL paths in upstream logs.
        let sensitive = headers.filter { ["authorization", "cookie"].contains($0.key.lowercased()) }.map(\.value)
        protectedValues = (sensitive + [url.lastPathComponent]).filter {
            $0.count >= 8 && EngineLog.registerSecret($0)
        }
        preparation = Task { [weak self] in
            do { try await self?.open(url: url, headers: headers) }
            catch is CancellationError { return }
            catch { self?.fail("open") }
        }
    }

    private func open(url: URL, headers: [String: String]) async throws {
        guard !stopped else { return }
        let engine = try AetherEngine()
        self.engine = engine
        // This is a bare player layer. TVPlayerSessionHost owns the audio
        // session until the whole playback screen closes, across source swaps.
        engine.nativeAudioSessionActivationEnabled = true
        engine.deactivatesAudioSessionOnStop = false
        engine.bind(view: surface)
        let maximumChannels = AVAudioSession.sharedInstance().maximumOutputNumberOfChannels
        #if DEBUG && targetEnvironment(simulator)
        let routeChannels = testMaximumOutputChannels ?? maximumChannels
        #else
        let routeChannels = maximumChannels
        #endif
        let options = TVDirectPlaybackPolicy.loadOptions(
            headers: headers, display: .connectedDisplay, maximumOutputChannels: routeChannels)
        bridgeMode = options.audioBridgeMode == .lossless ? "lossless" : "surroundCompat"
        observe(engine)
        let probe = try await engine.load(url: url, options: options)
        try Task.checkCancellation()
        guard !stopped else { return }
        if let probe {
            guard probe.videoWidth > 0, probe.videoHeight > 0 else { return fail("noVideo") }
            captions.videoSize = CGSize(width: Int(probe.videoWidth), height: Int(probe.videoHeight))
            videoCodecs = [probe.videoCodecName].compactMap { $0 }
        }
        if probe?.isDolbyVision == true || probe?.dvProfile != nil || engine.sourceDVProfile != nil {
            dolbyProfile = engine.sourceDVProfile ?? probe?.dvProfile ?? 0
            baseLayer = engine.sourceDVBLCompatID ?? probe?.dvBLCompatID
        }
        loaded = true
        guard compatible(engine) else { return }
        if wantsPlayback { engine.play() }
        updateState()
    }

    private func observe(_ engine: AetherEngine) {
        // Published properties signal in willSet. Read a coherent snapshot
        // on the following main queue turn, after each group of changes.
        Publishers.MergeMany([
            engine.$playbackPhase.map { _ in () }.eraseToAnyPublisher(),
            engine.$hasFirstFrameReadyForDisplay.map { _ in () }.eraseToAnyPublisher(),
            engine.$audioDelivery.map { _ in () }.eraseToAnyPublisher(),
            engine.$videoRoute.map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: .AVPlayerAvailableHDRModesDidChange)
                .map { _ in () }.eraseToAnyPublisher()
        ]).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updateState() }.store(in: &observers)

        engine.clock.$currentTime.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isReadyForDisplay else { return }
                self.updateCaptions()
                if self.isPlayingNow { self.onTime() }
            }.store(in: &observers)
        engine.$subtitleCues.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateCaptions() }.store(in: &observers)
    }

    private func compatible(_ engine: AetherEngine) -> Bool {
        if engine.audioDelivery == .droppedNoPipeline || engine.audioDelivery == .noAudioInSource {
            fail("noAudio")
            return false
        }
        if let dolbyProfile, !TVDirectPlaybackPolicy.acceptsDolbyVideo(
            profile: dolbyProfile, baseLayer: baseLayer,
            native: engine.videoRoute == .loopback || engine.videoRoute == .remoteBypass,
            display: .connectedDisplay) {
            fail("unsupportedVideo")
            return false
        }
        return true
    }

    private func updateState() {
        guard !stopped, let engine else { return }
        if case .error = engine.playbackPhase { return fail("playback") }
        guard loaded else { return }
        if case .ended = engine.playbackPhase {
            stopped = true
            transition(.ended)
            return
        }
        // During track reloads the old route is removed before its successor.
        guard engine.videoRoute != .none else { return transition(.buffering) }
        guard compatible(engine) else { return }
        cover.isHidden = isReadyForDisplay
        switch engine.playbackPhase {
        case .playing where isReadyForDisplay: transition(.playing)
        case .paused where !wantsPlayback || engine.isSessionReady: transition(.paused)
        default: transition(.buffering)
        }
    }

    private func transition(_ state: VLCMediaPlayerState) {
        guard stateNow != state else { return }
        stateNow = state
        onState(state)
    }

    private func fail(_ kind: String) {
        guard !stopped else { return }
        failureKind = engine?.errorInfo.map { String(describing: $0.kind) } ?? kind
        stopped = true
        cover.isHidden = false
        engine?.stop()
        transition(.error)
    }

    var isReadyForDisplay: Bool {
        !stopped && loaded && engine?.hasFirstFrameReadyForDisplay == true
    }
    var isPlayingNow: Bool { isReadyForDisplay && engine?.playbackPhase == .playing }
    var positionMs: Int64 { TVDirectPlaybackPolicy.milliseconds(engine?.currentTime ?? 0) }
    var durationMs: Int64 { TVDirectPlaybackPolicy.milliseconds(engine?.duration ?? 0) }

    func play() {
        guard !stopped else { return }
        wantsPlayback = true
        if loaded { engine?.play() } else { transition(.buffering) }
    }

    func pause() {
        guard !stopped else { return }
        wantsPlayback = false
        if loaded { engine?.pause() }
        transition(.paused)
    }

    func seek(toMs ms: Int64) {
        guard !stopped, let engine else { return }
        pendingSeek?.cancel()
        pendingSeek = Task { [weak self] in
            guard let self, !self.stopped, !Task.isCancelled else { return }
            await engine.seek(to: Double(max(0, ms)) / 1000)
        }
    }

    var audioTracks: [PlayerTrack] {
        (engine?.audioTracks ?? []).map { track in
            var name = track.name
            if track.isCommentary && !name.localizedCaseInsensitiveContains("commentary") { name += " · Commentary" }
            if track.isVisualImpaired && !name.localizedCaseInsensitiveContains("audio description") { name += " · Audio description" }
            // The shared VLC path uses trhd/mlp as a signal to open the
            // server audio converter. Aether handles these tracks locally.
            let lossless = ["truehd", "trhd", "mlpa", "mlp", "mlp "].contains(track.codec.lowercased())
            let codec = lossless ? "lpcm" : track.codec
            return PlayerTrack(id: track.id, name: name, codec: codec, language: track.language,
                               channelCount: track.channels)
        }
    }
    var subtitleTracks: [PlayerTrack] {
        (engine?.subtitleTracks ?? []).map { PlayerTrack(id: $0.id, name: $0.name, language: $0.language) }
    }
    var currentAudioTrackId: Int { engine?.activeAudioTrackIndex ?? -1 }
    var currentSubtitleTrackId: Int { engine?.activeSubtitleTrackIndex ?? -1 }

    func selectAudioTrack(id: Int) {
        guard !stopped, id != currentAudioTrackId, audioTracks.contains(where: { $0.id == id }) else { return }
        engine?.selectAudioTrack(index: id)
    }
    func selectSubtitleTrack(id: Int) {
        guard !stopped else { return }
        if id == -1 { engine?.clearSubtitle() }
        else if subtitleTracks.contains(where: { $0.id == id }) { engine?.selectSubtitleTrack(index: id) }
        updateCaptions()
    }

    private func updateCaptions() {
        guard !stopped, let engine else { return }
        let time = engine.sourceTime
        let active = engine.subtitleCues.filter { $0.startTime <= time && time < $0.endTime }
        if !active.isEmpty {
            let native = engine.nativePlayerLayer?.videoRect.size ?? .zero
            let display = native.width > 0 && native.height > 0 ? native : engine.softwareDisplaySize ?? .zero
            if captions.displaySize != display { captions.displaySize = display }
        }
        captions.display(active)
    }

    func teardown() {
        stopped = true
        preparation?.cancel()
        pendingSeek?.cancel()
        observers.removeAll()
        engine?.unbind(view: surface)
        engine?.stop()
        engine = nil
        surface.removeFromSuperview()
        captions.removeFromSuperview()
        cover.removeFromSuperview()
        protectedValues.forEach(EngineLog.unregisterSecret)
        protectedValues.removeAll()
    }
}

/// Draw decoded subtitle cues over Velvet's own surface. Bitmap subtitle
/// coordinates are normalized to the source canvas, including letterboxing.
private final class TVDirectCaptions: UIView {
    var videoSize = CGSize.zero { didSet { setNeedsLayout() } }
    var displaySize = CGSize.zero { didSet { setNeedsLayout() } }
    private let label = UILabel()
    private var images: [(UIImageView, SubtitleImage)] = []
    private var current: [SubtitleCue] = []

    func display(_ cues: [SubtitleCue]) {
        guard cues != current else { return }
        current = cues
        if label.superview == nil {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.textColor = .white
            label.shadowColor = .black
            label.shadowOffset = CGSize(width: 1, height: 2)
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOpacity = 1
            label.layer.shadowRadius = 3
            label.layer.shadowOffset = .zero
            addSubview(label)
        }
        var seen = Set<String>()
        label.text = cues.compactMap(\.text).filter { seen.insert($0).inserted }.joined(separator: "\n")
        images.forEach { $0.0.removeFromSuperview() }
        images = cues.compactMap { cue in
            guard case let .image(bitmap) = cue.body else { return nil }
            let image = UIImageView(image: UIImage(cgImage: bitmap.cgImage))
            addSubview(image)
            return (image, bitmap)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let aspect = displaySize.width > 0 && displaySize.height > 0 ? displaySize : videoSize
        let rect = aspect.width > 0 && aspect.height > 0 ? AVMakeRect(aspectRatio: aspect, insideRect: bounds) : bounds
        guard !bounds.isEmpty else { return }
        let width = bounds.width * 0.82
        let fontSize = TVSubtitleStyle.textSize(in: bounds)
        let limit = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        label.font = .systemFont(ofSize: fontSize, weight: .medium)
        var size = label.sizeThatFits(limit)
        // Fit long cues without dropping lines or truncating dialogue.
        if size.height > bounds.height * 0.14 {
            let ratio = max(0.75, bounds.height * 0.14 / size.height)
            label.font = .systemFont(ofSize: fontSize * ratio, weight: .medium)
            size = label.sizeThatFits(limit)
        }
        label.frame = CGRect(x: bounds.midX - width / 2, y: bounds.minY + bounds.height * 0.92 - size.height,
                             width: width, height: size.height)
        for (image, bitmap) in images {
            let pixels = CGSize(width: bitmap.cgImage.width, height: bitmap.cgImage.height)
            image.frame = TVSubtitleStyle.bitmapFrame(position: bitmap.position, canvas: bitmap.canvasSize,
                                                       pixels: pixels, video: rect, bounds: bounds,
                                                       forced: bitmap.isForced, coded: videoSize)
        }
    }
}
