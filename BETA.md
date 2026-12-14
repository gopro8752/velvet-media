# Test a second Velvet installation

Use a separate service and data volume. Keep credentials in private runtime configuration. Give the test service only the provider connections that are free alongside your existing installation.

## Configure the backend

```sh
git clone https://github.com/gopro8752/velvet-media.git
cd velvet-media/backend
mkdir -p beta-config
cp velvet.toml.example beta-config/velvet.toml
```

Set your providers and indexers in `beta-config/velvet.toml`. Reserve connection capacity for beta: a second process has its own pool, and both processes count against the same provider account limit. Start with a small budget such as four connections. The published configuration contains no account credentials.

Follow [the reliability guide](RECOVERY.md) to enable optional read-ahead. The shared source history works even when read-ahead is off.

Provide `VELVET_BETA_TOKEN`, `VELVET_BETA_PUBLIC_BASE_URL`, and `VELVET_TMDB_KEY` through a private `.env`. To allow LAN access, also set `VELVET_BETA_BIND_ADDRESS` to the appropriate host interface. Then:

```sh
docker compose -f compose.beta.yaml up -d --build
```

The example uses host port 8801 and an independent named data volume. Keep authentication and normal network protections in place. Optional Live TV, Live Sports, and AI categories still require their own setup; they are not needed to test source selection.

## Install the Android beta alongside Velvet

Install [the Android prerequisites](clients/android/README.md#build) and start from the repository root.

```sh
cd clients/android
./gradlew :app:assembleBetaDebug
adb install -r app/build/outputs/apk/beta/debug/app-beta-arm64-v8a-debug.apk
```

The app is named **Velvet Beta**, with package `tv.velvet.beta`. It has separate preferences, providers, permissions, and handoff identity. Configure its backend URL and token to point at the beta service. Regular Velvet remains installed. Velour continues to integrate with regular Velvet by default.

## Measure playback

Open **Reliability** at `/admin#recovery` on the test backend. The [admin guide](backend/README.md#playback-reliability) also explains how to display the report on a second dashboard. The [loopback verification](RECOVERY.md#local-verification) needs no provider account.

The Android flavor has a distinct package name. Apple builds use their existing identifiers. Use simulators or separate bundle identifiers to keep your current app installed.
