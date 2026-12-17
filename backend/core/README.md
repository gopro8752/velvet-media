# Velvet Core

This workspace contains deterministic policy shared by the Rust server, Android TV, iPhone, iPad and Apple TV. It has no third-party Rust dependencies. The server links the library directly. Swift imports the C module in `ffi/include`. Kotlin calls the same static library through `ffi/android.c`, including in JVM tests. Roku receives the resulting order and readiness through the existing server API.

| Code | Responsibility |
| --- | --- |
| `src/release.rs` | Release tags and a stable priority key. Readiness, 2D, preference, resolution, remux, HDR and audio precede the full-width size tie breaker. |
| `src/episode.rs` | Backend title normalization, year disambiguation and episode coordinates. |
| `src/playback.rs` | Switch budgets, stall deadlines, display format policy, progress completion, timestamp conflict resolution, rebuffer accounting, stream path and local host validation, receiver position tolerance. |
| `src/buffer.rs` | Backend read-ahead windows, bounded fetches and probe scheduling. |
| `ffi/` | The only native pointer boundary. UTF-8 inputs are borrowed for the call. No allocator or player object crosses it. |

Players own their callbacks, actual codecs and display inspection. They also keep platform-specific media selection, session and queue state, network transports, storage, and some title-matching and presentation logic. The core supplies decisions to those systems. The server owns session and source history.

## Startup selection

The resolver checks sources concurrently. The clients sort eligible releases by quality before comparing cached readiness. A ready source starts immediately if no strictly better eligible candidate is unresolved. Otherwise the client holds that source as a fallback and polls only the higher-ranked contenders. The shared timing policy allows up to two seconds after the first usable result and 3.5 seconds overall for readiness, whichever expires first. These limits exclude search, network delivery and decoder startup.

The automatic choice is the highest-ranked verified option at the cutoff. Without one, the player can try an unverified entry directly. A previous release group only breaks a true quality tie. Manual selections, exact handoffs and the shorter mid-play recovery path remain separate. An opening that passes a check can still have missing data later.

## Build requirements

Use current stable Rust with rustup. Build client projects in their original folders so relative paths resolve. Generated libraries stay in build output.

- Apple builds use XcodeGen and Xcode. The tvOS simulator needs Apple Silicon. Set the developer directory to the full Xcode installation.
- Android builds use JDK 17 and NDK 28.2.13676358 on macOS or Linux. Install the targets you build. The default build includes the three Android targets below. JVM tests compile a host JNI bridge using the system C compiler.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
rustup target add aarch64-apple-tvos aarch64-apple-tvos-sim
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
```

For Intel iOS simulator builds add `x86_64-apple-ios`. The client build scripts use Cargo in locked, offline mode after the targets are installed.

## Repeatable checks

Run inside this folder.

```sh
cargo test --workspace --locked
cargo run --locked --release --example ranking
```

The ranking example alternates the original comparator with the cached priority key, checks the entire output for equality, warms both paths and records 100 sorts of 140 synthetic names each. On one Apple Silicon development Mac, median times were 6.185 ms and 0.340 ms respectively. These timings cover sorting only.

For metadata pressure, run the two ignored backend tests in separate processes.

```sh
cd ..
cargo test --locked metadata_pressure_retain_all -- --ignored --nocapture
cargo test --locked metadata_pressure_defaults -- --ignored --nocapture
```

A local comparison used 8,192 identities, 512 layouts and 4,194,304 segment IDs. Retaining every layout kept 288.05 MiB of layout data. The default idle budget kept 127.71 MiB. Median peak resident memory across three separate test runs fell from 315.16 MiB to 150.73 MiB. The control uses the same data structures with retention limits lifted. It excludes media payloads, previous duplicate manifests and production traffic.

These checks isolate sorting and metadata retention. Neither times a real provider or measures total playback latency.
