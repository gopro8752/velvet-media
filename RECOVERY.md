# Playback reliability in Velvet

The server remembers a source that fails a definitive check. Anyone using that backend benefits, even on a different profile, without sharing watch histories. This feature works with read-ahead turned off.

## What gets skipped

| Signal | Scope | Retry |
| --- | --- | --- |
| Confirmed missing or corrupt data after provider checks | Exact registered stream on this server | Seven days, subject to cache capacity |
| Temporary startup failure or deadline | Automatic probes for this source on this server | 30 seconds, cleared on restart |
| Unsupported archive structure | Loaded stream entry | Five minutes or eviction |
| Owner block in the backend database | Exact source | Until removed by the owner |
| Display, codec or user preference | The client making that choice | Other clients stay eligible |

The backend keeps up to 50,000 confirmed verdicts in RAM and restores the latest valid entries from SQLite on start. Transient probe cooldowns have a separate 4,096-entry budget. A source ID is derived from the exact NZB URL. A different URL, including a newly signed link, can require a new check. Two results with the same movie title may represent different releases. A client error alone cannot condemn a release.

An individual missing article can still be fetched from another configured provider by its exact message ID. If no provider can supply it, Velvet prepares another release and the client can resume near the same position. Releases can have different edits, timestamps or audio. The player may rebuffer. Velvet no longer runs PAR2 jobs, stages files for repair or reconstructs missing data. An old repair configuration has no effect.

## Setup

In the backend's private TOML file, adjust the existing section. The packaged example starts with speculative look-ahead disabled. Enabling it uses provider bandwidth and requires ffprobe, included in the container build.

```toml
[stream_buffer]
enabled = true
lookahead_seconds = 90
max_probe_bytes = 268435456
max_probe_seconds = 40
max_memory_bytes = 268435456
max_metadata_bytes = 134217728
max_resident_streams = 4096
heartbeat_timeout_seconds = 15
ffprobe_binary = "ffprobe"
```

The 90 seconds are a target. Verified time comes from packet timestamps and cached bytes. A seek invalidates the old window. The decoded segment cache and the idle metadata budget are separate. Active HTTP bodies, playback leases and jobs can temporarily exceed the metadata limit. An idle entry can be reconstructed from its registration. These settings do not cap total process memory.

## Admin dashboard

Open **Reliability** at `/admin#recovery`. Compare distinct sources rejected and skipped, affected sessions, manual and automatic switches per measured watch, buffering and seeks. A source skipped for three viewers is still one distinct source. A skip at discovery time may have no playback session. No estimate of seconds saved is reported.

## Local verification

From the backend directory, with Rust, Python 3 and FFmpeg installed, run these commands.

```sh
cargo test --locked
cargo build --locked
python3 tests/recovery_e2e.py --binary target/debug/velvet-backend
```

The test runs on loopback with generated media, two synthetic news servers and an isolated database. It checks byte identity, fallback providers, verified look-ahead, temporary failures, shared rejection, analytics and persistence across a server restart.

The test also reports median and 95th-percentile response time for 100 local HTTP requests to a known failed source after restart, following five warmup requests. This includes HTTP and test-client overhead. Each request must fail without another NZB download or provider check. The timing excludes the discovery of the original failure and startup of any replacement video.
