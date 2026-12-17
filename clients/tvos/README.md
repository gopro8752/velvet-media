# Velvet for Apple TV

A native tvOS app with cinematic browsing, glass controls, and Siri Remote navigation. It shares Velvet's iOS data, synchronization, and playback engine; the interface is designed for television. Requires **tvOS 17.4 or later**. Apple TV 4K is the intended hardware.

This is the first Apple TV release. It is tested in the Apple TV simulator; physical Apple TV, receiver audio, HDR output, and provider DRM still need hardware verification. It does not include a public App Store listing or TestFlight invitation.

[![Velvet Apple TV details, with artwork, an expandable description, and cast](../../docs/screenshots/velvet-apple-tv-details.png)](../../docs/screenshots/velvet-apple-tv-details.png)

*Actual Apple TV simulator capture. Runtime artwork belongs to its respective owners.*

## Features

- Home artwork, Continue Watching, My List, discovery rows, search, and profiles.
- Movie and series details with an expandable five-line description, seasons, episodes, watched state, cast, and related titles.
- Personal AI categories with ordered or shuffled playback, mixed movies/shows/episodes, automatic continuation, and deletion. Creation uses the backend's configured AI connection. Siri dictation and iPhone keyboard entry use the native tvOS text field where available.
- Movie/episode playback with resume, ±10-second seek, previous/play/next controls, source selection, audio tracks, subtitles, and autoplay. Back closes an open options panel; otherwise it leaves playback and saves your position.
- Send to TV from the iPhone player. Open Velvet on Apple TV, use the same backend with sync enabled, and select a profile. Find the receiver name in Settings. The TV starts the phone’s exact release and reports success once playback advances at the requested position.
- Block the current release group for a show or the exact release for a movie, then continue through another source. Blocks are stored on this device.
- Shared source history, look-ahead heartbeats and admin playback reporting. Playback can be interrupted if an incomplete release needs a source switch.
- A timeline Live TV guide with search, profile favorites, program information, and channel switching.
- A Live Sports catalog and native playback through the backend's existing sports bridge. See the requirements below.

## Siri Remote

Press **Back** on Home, Search, Live TV, Live Sports, or Settings to show the floating dock. Press **Back** again or swipe up to return to the item you were browsing. On a details page, Back returns to the previous page.

Choose a profile to start watching. Hold **Select** on its tile to rename or delete it. Deleting a profile requires confirmation.

## Build and run in Simulator

Install Rust with rustup for [Velvet Core](../../backend/core/README.md). The tvOS simulator requires Apple Silicon. Install Xcode 27 or newer with the tvOS SDK and a tvOS simulator runtime, plus [XcodeGen](https://github.com/yonaskolb/XcodeGen). From this directory:

```sh
rustup target add aarch64-apple-tvos aarch64-apple-tvos-sim
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate
xcodebuild -project VelvetTV.xcodeproj -scheme VelvetTV \
  -destination 'generic/platform=tvOS Simulator' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
open VelvetTV.xcodeproj
```

Choose an Apple TV 4K simulator and Run. If needed, install its runtime in Xcode's Components settings or run `xcodebuild -downloadPlatform tvOS`. The generated project and dependency resolution are checked in; regenerating requires XcodeGen. The repository defaults to unsigned builds and contains no signing team or credentials.

The tvOS target compiles shared files from `../ios/Velvet`, so keep both directories when cloning or copying the source. It uses the pinned VLCKitSPM 3.6.0 tvOS framework, not the iOS binary.

## Install on your Apple TV 4K

1. Put the Mac and Apple TV on the same local network. On Apple TV open **Settings → Remotes and Devices → Remote App and Devices**.
2. Pair the Apple TV in Xcode's Device Hub / Manage Devices (older Xcode: **Window → Devices and Simulators**), using the code shown on the television. [Apple's device instructions](https://developer.apple.com/documentation/xcode/building-and-running-an-app).
3. Open `VelvetTV.xcodeproj`. For the **VelvetTV** target, select your own development team and unique bundle identifier. In Build Settings enable **Code Signing Allowed** and **Code Signing Required**, set the signing identity to **Apple Development**, and enable automatic signing. Keep these changes local; regenerating the project restores the unsigned defaults.
4. Choose the paired Apple TV as the run destination and press Run. Follow any device-side developer prompts Xcode presents.
5. In Velvet's Settings enter your backend URL and optional access token, save, then choose your profile. Use a URL that the Apple TV can reach; `localhost` would refer to the Apple TV itself.

Simulator apps cannot be copied onto physical Apple TV. A physical installation needs its own signed build. For continued distribution to friends, use your own development/ad-hoc provisioning or TestFlight setup. Personal Team provisioning has short expiration periods and needs periodic rebuilding; see [Apple's account overview](https://developer.apple.com/help/account/basics/about-your-developer-account/).

## Backend and playback requirements

**Metadata and AI:** TMDB and AI credentials stay on your backend. The app has no built-in server address, API key, Spectrum session, or Codex login. Device-entered connection settings remain local preferences. Use HTTPS when connecting outside a trusted LAN.

**Admin reporting:** update the backend from this release to accept the `tvos` reporting platform. Older backends can still serve playback but reject Apple TV telemetry.

**Live TV** uses the existing `/live/channels`, guide, tune, and revocable session APIs. In Simulator, you can browse the guide, manage favorites, and play clear HLS. Selecting a protected channel opens its program details. FairPlay playback requires a physical Apple TV and a current provider session with access to the channel.

**Live Sports:** tvOS does not include the iOS embedded-web player. The app submits catalog event/source IDs to `/sports/tune`; the browser bridge configured under `[live_tv]` with `enabled=true` and `upstream_url` produces a native playback session. An existing sports catalog alone is not enough. The backend bridge has its own capacity/latency costs and must be configured separately; see [backend setup](../../backend/README.md). The app displays the backend's error when that bridge is unavailable.

**Dolby Vision.** Turn on Match Dynamic Range on Apple TV and check that your TV and receiver support Dolby Vision. Velvet can send compatible single-layer Profile 5 and 8 MP4 or MOV files to AVFoundation. Matroska, TrueHD and advanced profiles use [AetherEngine 7.82.0](https://github.com/superuser404notfound/AetherEngine/tree/7.82.0) on the Apple TV. The local VelvetPlayback package enables the engine’s DualLayerDolbyVision trait across project regeneration.

On Dolby Vision displays the engine can combine both layers of a seekable Profile 7 FEL movie when the hardware can decode them in real time. It prefers AVPlayer for audio and timing and Metal for the picture. Profile 7 MEL and releases over the decode budget can use single-layer 8.1. A compatible HDR10 base can play on HDR10 displays when the release passes source filtering. The dual-layer route still needs verification on physical Apple TV hardware. A Dolby Vision badge alone cannot confirm enhancement-layer playback.

Aether can present the 2D view of Profile 20 as Profile 5. AV1 Profile 10.0 needs hardware AV1 decoding and a native Dolby Vision route. For 10.1, 10.2 and 10.4 Velvet also accepts compatible HDR10, SDR and HLG base layers respectively. Playback moves on when a safe route is unavailable.

**Subtitles.** Native and direct players start at 3% of the screen or video height. VLC uses a 50% text scale across source changes and autoplay. Oversized picture-based dialogue in the direct player shrinks to fit while authored signs retain their placement. Text burned into the video remains part of the picture.

**Audio.** The Apple TV decodes TrueHD locally from the same source as the video. It requests a lossless multichannel bridge when the output advertises multichannel support, with a Dolby Digital Plus compatibility route for other equipment. The final speaker layout depends on tvOS and the HDMI connection. This preserves a surround mix on supported setups without TrueHD Atmos bitstream passthrough or its height objects. Compatible Dolby Digital Plus Atmos can play through the native path.

For ordinary non-Dolby Vision playback, if the local decoder cannot open a release, the VLC fallback can use an alternate track in the same language, preferring surround. A server-provided stereo PCM soundtrack remains the last compatibility option. If the source fails, Velvet attempts another release during ordinary playback. A phone transfer requires the exact source and returns control to the sender on failure.

**Playback dependencies.** Settings includes license notices and source links for the bundled media libraries. The project pins AetherEngine and keeps the FFmpeg frameworks dynamic. When upgrading either player, verify the app resolves FFmpeg symbols to AetherLibavcodec and rerun the TrueHD playback tests.

**Platform differences.** Apple TV uses the system Home screen. Velour is specific to Android TV. Top Shelf currently shows static Velvet branding.

## Tests

In separate terminals, start the generated-video recovery fixture and the synthetic UI catalog:

```sh
python3 ../ios/scripts/playback-recovery-fixture.py
python3 ../ios/scripts/audio-player-fixture.py
python3 scripts/ui-fixture.py
```

Then run the unit and remote-navigation UI tests on a named simulator:

```sh
xcodegen generate
xcodebuild test -project VelvetTV.xcodeproj -scheme VelvetTV \
  -destination 'platform=tvOS Simulator,name=Velvet Apple TV 4K' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO
```

Use the simulator name available on your Mac. The fixture scripts require FFmpeg. Tests cover category order, episode grouping, recovery limits, metadata credential boundaries, movie release identity, native sports session validation, deep links, and actual remote focus/navigation. Native playback tests use generated H.264/AAC and TrueHD fixtures and skip if their fixture server is absent. UI tests require the fixture on port 18886. Only Debug builds accept the loopback-only `VELVET_UI_FIXTURE` launch environment; Release builds contain no test backend override.

## Assets and licensing

The layered tvOS app icon and Top Shelf assets use Velvet's existing vector mark. Regenerate them on macOS with `swift scripts/generate-brand.swift`. Outfit, Inter, and VLCKit retain their included license notices under the shared iOS resources. Runtime catalog artwork is not bundled. See the repository [license](../../LICENSE) before redistribution.
