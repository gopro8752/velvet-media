# Deferred work

## Backend-managed seasonal content

Move seasonal row definitions, schedules, ordering, content selections, and related presentation settings to the backend. Android/Shield, iOS, and Roku should fetch and refresh that configuration dynamically so seasonal content changes do not require client releases.

Preserve per-profile ownership of personal AI collections. Do not recreate the retired Monstober collection or automatically add a Disney Christmas episode collection. This is a future migration; it is not implemented by the current seasonal content update.

## Audio fallback by device capability

Let each client report the audio formats and channel layouts it can play on its current output. Prefer a compatible soundtrack in the same language, then have the backend convert only the audio to the best supported format and channel layout. Preserve the original video, synchronization, and seek behavior. Keep the original soundtrack available for receivers that support it. Verify actual output on hardware before claiming Atmos support.

## Shared stream failure history

Share playback failures through the backend so other clients can skip recently confirmed broken releases. Distinguish missing or corrupt data from device codec limitations, network interruptions, and account-specific failures. Expire and recheck failures, clear stale reports after success, and keep personal blocks separate. Use stable source identifiers without credentials or private URLs.
