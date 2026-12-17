//! Milliseconds from monotonic clocks, never wall time. Players keep native
//! observations (e.g. VLC can report "playing" without advancing) and latch
//! the result once per buffering incident.
pub fn should_failover(
    now: i64,
    start: i64,
    last_progress: i64,
    retry_until: i64,
    established: bool,
    fast_startup: bool,
) -> bool {
    let stalled = now.saturating_sub(last_progress);
    let age = now.saturating_sub(start);
    if established {
        stalled >= 15_000 && (now >= retry_until || age >= 30_000)
    } else {
        // Only shorten a silent automatic load when another eligible release
        // exists. Once bytes or metadata arrive, allow the ordinary media
        // startup budget. Some large files need several seconds to index.
        let limit = if fast_startup && last_progress <= start {
            2_000
        } else {
            6_000
        };
        stalled >= limit || age >= 12_000
    }
}

/// Milliseconds until another cached readiness poll, or zero to commit.
/// Clients supply candidates in intrinsic quality order, after display,
/// episode and release filters. Only unknowns ahead of the best ready entry
/// can improve the choice. A lone unverified option can open directly.
pub fn startup_wait_ms(
    elapsed_ms: i64,
    since_ready_ms: i64,
    better_pending: i32,
    ready: bool,
) -> i64 {
    if better_pending <= 0 || (!ready && better_pending == 1) {
        return 0;
    }
    let remaining = 3_500 - elapsed_ms.clamp(0, 3_500);
    let budget = if ready {
        remaining.min(2_000 - since_ready_ms.clamp(0, 2_000))
    } else {
        remaining
    };
    budget.min(if elapsed_ms < 600 { 100 } else { 160 })
}

/// Shared resume, watch completion and seek-guard threshold. Unknown duration
/// is never completion. Widen before multiplying to handle bad metadata.
pub fn completed(position: i64, duration: i64) -> bool {
    duration > 0 && position >= 0 && position as i128 >= (duration as i128 * 95) / 100
}

pub fn count_rebuffer(buffering: bool, eligible: bool, played: bool, seeking: bool) -> bool {
    buffering && eligible && played && !seeking
}

/// Only opaque backend references can cross the handoff boundary. Native URL
/// parsers separately enforce origin, port, escaping, headers and credentials.
pub fn valid_stream_id(id: &str) -> bool {
    id.len() == 16
        && id
            .bytes()
            .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
}

pub fn valid_handoff_path(path: &str) -> bool {
    path.strip_prefix("/stream/").is_some_and(valid_stream_id)
}

/// Source flags represent *required* output characteristics determined by
/// the native container inspection. A mixed DV label requires DV until an
/// independently playable base layer has actually been verified.
pub fn display_supports(
    dv: bool,
    pq: bool,
    hlg: bool,
    screen_dv: bool,
    screen_pq: bool,
    screen_hlg: bool,
) -> bool {
    if dv {
        screen_dv
    } else if hlg {
        screen_hlg
    } else {
        !pq || screen_pq
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn quality_wait_only_applies_while_a_better_choice_is_possible() {
        assert_eq!(startup_wait_ms(0, 0, 0, true), 0);
        assert_eq!(startup_wait_ms(0, 0, 0, false), 0);
        assert_eq!(startup_wait_ms(0, 0, 1, false), 0);
        assert_eq!(startup_wait_ms(0, 0, 2, false), 100);
        assert_eq!(startup_wait_ms(200, 0, 1, true), 100);
        assert_eq!(startup_wait_ms(800, 200, 4, true), 160);
        assert_eq!(startup_wait_ms(2_400, 1_995, 3, true), 5);
        assert_eq!(startup_wait_ms(2_500, 2_000, 1, true), 0);
        assert_eq!(startup_wait_ms(3_499, 10, 2, true), 1);
        assert_eq!(startup_wait_ms(3_500, 0, 2, false), 0);
        assert_eq!(startup_wait_ms(i64::MAX, i64::MIN, 100, true), 0);
    }

    #[test]
    fn only_silent_automatic_starts_with_a_backup_take_the_short_path() {
        assert!(!should_failover(2_999, 1_000, 1_000, 0, false, true));
        assert!(should_failover(3_000, 1_000, 1_000, 0, false, true));
        assert!(!should_failover(3_000, 1_000, 1_000, 0, false, false));
        assert!(!should_failover(4_000, 1_000, 1_200, 0, false, true));
        assert!(should_failover(7_200, 1_000, 1_200, 0, false, true));
        assert!(!should_failover(7_200, 1_000, 1_000, 0, true, true));
    }

    #[test]
    fn hard_deadlines_override_drips_and_endless_retries() {
        assert!(!should_failover(5999, 0, 0, 0, false, false));
        assert!(should_failover(6000, 0, 0, i64::MAX, false, false));
        assert!(should_failover(12000, 0, 11999, 0, false, false));
        assert!(!should_failover(15000, 0, 0, 16000, true, false));
        assert!(should_failover(30000, 0, 0, i64::MAX, true, false));
        assert!(!should_failover(2, 40, 40, 0, false, false));
    }
    #[test]
    fn progress_and_rebuffering_exclude_unknown_and_seeks() {
        assert!(!completed(900, 0));
        assert!(!completed(949, 1000));
        assert!(completed(950, 1000));
        assert!(completed(i64::MAX, i64::MAX));
        assert!(!count_rebuffer(true, true, true, true));
        assert!(count_rebuffer(true, true, true, false));
        assert!(!count_rebuffer(true, true, false, false));
    }
    #[test]
    fn no_tokens_or_noncanonical_paths() {
        assert!(valid_handoff_path("/stream/abcdef0123456789"));
        for p in [
            "/stream/ABCDEF0123456789",
            "/stream/abcdef0123456789?x",
            "/stream/abcdef0123456789/",
            "/stream/%61bcdef0123456789",
        ] {
            assert!(!valid_handoff_path(p));
        }
    }
    #[test]
    fn no_unverified_dolby_base_layer() {
        assert!(!display_supports(true, true, false, false, true, true));
        assert!(display_supports(false, true, false, false, true, false));
        assert!(display_supports(false, false, false, false, false, false));
    }
}

/// A backend reached via its public base may accidentally advertise a local
/// streaming origin. No DNS, suffix guessing for public hosts, or redirects.
/// Callers must also verify the queried backend, path, and absence of credentials.
pub fn local_origin(host: &str) -> bool {
    use std::net::IpAddr;
    let h = host.to_ascii_lowercase();
    let h = h
        .strip_prefix('[')
        .and_then(|s| s.strip_suffix(']'))
        .unwrap_or(&h);
    if h == "localhost" || h.ends_with(".localhost") || h.ends_with(".local") {
        return true;
    }
    match h.parse::<IpAddr>().map(|addr| addr.to_canonical()) {
        Ok(IpAddr::V4(ip)) => {
            ip.is_private()
                || ip.is_loopback()
                || ip.is_link_local()
                || ip.is_unspecified()
                || matches!(ip.octets(), [100, 64..=127, _, _])
        }
        Ok(IpAddr::V6(ip)) => {
            ip.is_loopback()
                || ip.is_unspecified()
                || ip.is_unique_local()
                || ip.is_unicast_link_local()
        }
        _ => false,
    }
}

#[test]
fn local_only_literal_hosts() {
    for lan in [
        "localhost",
        "host.local",
        "127.0.0.1",
        "10.0.0.1",
        "100.64.1.1",
        "[::1]",
        "fe80::1",
        "::ffff:192.168.2.1",
    ] {
        assert!(local_origin(lan));
    }
    for public in [
        "example.test",
        "localhost.example.test",
        "100.63.255.255",
        "[2001:db8::1]",
        "127.0.0.1.evil",
    ] {
        assert!(!local_origin(public));
    }
}

/// Last-write-wins for profile, history and list synchronization. Equal
/// timestamps preserve the local record, including a local deletion.
pub fn accept_update(incoming: i64, local: i64) -> bool {
    incoming > local
}

/// Failed startup probes may walk the whole untried list. Sustained playback
/// activates a finite switch budget to avoid cycling through a bad scene.
pub fn allow_switch(established: bool, attempts: i32, maximum: i32, has_candidate: bool) -> bool {
    has_candidate && (!established || attempts < maximum)
}

/// The receiving device may start on an earlier keyframe. Allow for startup
/// latency, but never accept buffering or a seek that's still in progress.
pub fn handoff_position(position: i64, target: i64, playing: bool, seeking: bool) -> bool {
    playing
        && !seeking
        && target >= 0
        && position >= target.saturating_sub(2000).max(0)
        && position <= target.saturating_add(15000)
}

#[test]
fn session_boundaries() {
    assert!(!accept_update(1, 1));
    assert!(accept_update(2, 1));
    assert!(allow_switch(false, 9, 4, true));
    assert!(!allow_switch(true, 4, 4, true));
    assert!(!allow_switch(false, 0, 4, false));
    assert!(!handoff_position(1999, 4000, true, false));
    assert!(handoff_position(2000, 4000, true, false));
    assert!(!handoff_position(2000, 4000, true, true));
    assert!(handoff_position(i64::MAX, i64::MAX, true, false));
}
