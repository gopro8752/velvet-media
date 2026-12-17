# Velvet for Android TV

Velvet is a remote-first media client built with Kotlin, Compose for TV, Media3, and GeckoView. It supports profiles, Continue Watching, lists, episode navigation, source and track selection, category queues, shuffle, playback handoff, and optional backend-powered live TV, sports, and AI categories.

This repository contains the client software, not a media library, provider subscription, API credential, or hosted backend. Configure services you are entitled to use. See the [repository setup](../../README.md) for the other components.

Home uses the familiar featured title, Continue Watching, My List and collection rows. Press Back to toggle the floating dock on browsing pages. From Details, Back returns to the previous page.

## First launch

Open **Settings** from the dock. Configure:

1. **Backend → Backend URL**: the base URL of your Velvet backend, for example `https://backend.example.com`. This configures metadata, streaming, and sync. TMDB requests go through your backend, so its TMDB key stays on the server.
2. **Backend → Token (optional)**: the backend's bearer token, if your server requires one. Use HTTPS for a backend reached over the internet.

Without a backend, **Metadata → Standalone TMDB API key** allows browsing with your own key. Connected clients never fall back to a local TMDB key.

Live TV, sports, AI categories, cross-device sync, and reporting depend on the matching backend capabilities and configuration. Configure upstream credentials on your own server. Neither the client nor this source distribution grants access to any third-party service.

The playback reporter sends title/profile/device information and measured playing/buffering time to the **configured Velvet backend**. It uses an app-install identifier and the backend token, sends asynchronously, and does not report media URLs or upstream credentials. Clearing the backend configuration disables reporting. See the server documentation before sharing a deployment with other people.

## Build

Install Rust via rustup, Android NDK 28.2.13676358, JDK 17 and the Android command-line tools or Android Studio. Gradle builds the [shared Rust core](../../backend/core/README.md) and JNI adapter for the selected architectures. The unit tests build a host copy of the same native library. Install Android SDK Platform 37.2 and the build tools requested by Gradle. Set `ANDROID_HOME` to your SDK directory, or create an untracked `local.properties` containing `sdk.dir=/path/to/android-sdk`.

```sh
export JAVA_HOME=/path/to/jdk-17
export ANDROID_HOME=/path/to/android-sdk
sdkmanager "ndk;28.2.13676358"
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
./gradlew :app:testStableDebugUnitTest :app:assembleStableRelease :app:lintStableRelease
node --test tests/sports-startup.test.cjs
```

Gradle downloads its pinned toolchain dependencies from the configured upstream repositories. The client supports Android 8.0/API 26 or newer. Release builds produce **unsigned** APKs for `arm64-v8a`, `armeabi-v7a`, and `x86_64` under `app/build/outputs/apk/stable/release/`. Choose the ABI supported by your device.

Sign and align release APKs using your own Android signing key and the Android SDK's `zipalign`/`apksigner` tools. Keep signing material and passwords outside the repository. Debug builds (`./gradlew :app:assembleStableDebug`) use your local Android debug key. No release signing key or publisher credentials are included.

To use [Velour](../../launcher/README.md), sign **both applications with the same certificate**. Velvet protects its launcher data provider and launch entry point with a signature permission. Independently signed copies cannot read that data. An existing installation signed with a different key cannot be updated by your build; use your own test device or app identifier while developing.

## Stream recovery

On Play and autoplay, Velvet keeps the best verified compatible release while
the server checks higher-ranked candidates. If the top choice is ready, it
can start immediately. A slower upgrade gets [up to two additional seconds](../../backend/core/README.md#startup-selection).
A previously selected release group only breaks ties in quality.

Source selection checks the connected display's HDR capabilities, including when
choosing automatic fallbacks, picking a source manually, or accepting Send to TV.
Dolby Vision releases are skipped on displays that do not report Dolby Vision;
an HDR label alongside DV is not proof of a compatible base layer. HDR10+ releases
can use their HDR10 base on an HDR10 display. The player also checks the actual
video format after loading, to catch missing release tags. This selects a compatible
source without video transcoding or tone mapping.

On compatible 2019 Shield setups, single-track Dolby Vision Profile 7 remuxes
can play using the base picture and Dolby Vision metadata. The Android player
relies on the device decoder. It does not reconstruct the full enhancement
layer or combine independent video tracks. A Dolby Vision indicator alone
cannot distinguish these cases.

**Playback options → Block this release** skips the current movie release and moves
to another available source, preserving playback position. Movie blocks are exact
release matches; TV blocks continue to apply to that release group for the show.
Both are saved on this device. **Reset blocked releases** reverses the blocks for
the current title, including when every source has been blocked.

The mainline app reports playback position, measured duration, buffered position,
a temporary session ID and a seek generation to the configured backend's
`/stream/:id/playback` endpoint. Leaving playback sends a stop. These reports
let the server check upcoming data and prepare an alternate source. Position
reports contain no title, profile or provider secret.

**Playback options → Stream recovery** shows the server's read-ahead status and
verified seconds ahead when the server has a reliable media-time index. An
unavailable estimate stays explicitly unavailable. The client and backend use
source failover without PAR2 repair. Different releases may have different
timing or audio.

On automatic starts with a viable untried alternative, the player can switch
after two seconds without metadata, buffer or playback progress. Manual
selection, seeks, resumes and Send to TV keep the normal startup allowance.
A verified alternative can be used without waiting for a new readiness check.

### Isolated development install

Build `./gradlew :app:testBetaDebugUnitTest :app:assembleBetaDebug` for **Velvet Beta**
(`tv.velvet.beta`, version suffix `-beta`). It has the same recovery functionality
as mainline, with separate preferences, profiles, launcher provider, and playback
receiver identity. Configure its backend at runtime. Stable Velour continues
opening stable Velvet. To build for one device architecture and save disk space,
add `-PvelvetAbis=arm64-v8a` (or another supported ABI) to a Gradle command.

## Source layout

| Directory | Purpose |
| --- | --- |
| `app/src/main/java/tv/velvet/data` | Catalog, backend, sync, profiles, telemetry, and launcher integration |
| `app/src/main/java/tv/velvet/ui` | TV navigation, browsing, settings, native and browser players |
| `app/src/main/assets/sports-startup` | Browser playback-start coordination |
| `app/src/test` | Unit tests and reduced metadata fixtures |
| `tests` | Browser startup logic tests |

The source is available under the repository's [custom license](../../LICENSE). It permits personal, noncommercial use subject to its terms; it is not an MIT/Apache license for the application. Third-party code and assets retain their own terms, described in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
