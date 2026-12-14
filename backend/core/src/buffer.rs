//! Pure planning rules. The caller owns clocks, admission, packet validation,
//! cache residency and cancellation. A planned window never implies readiness.

/// At 700 KiB per article this permits roughly 22 MiB in flight per viewer.
pub const MAX_IN_FLIGHT: usize = 32;

/// Keep one article in flight even with a very small remaining probe allowance.
/// The actual reader enforces the hard byte budget on emission.
pub fn in_flight_limit(budget: Option<u64>, article_limit: u64, part_size: u64) -> usize {
    match budget {
        None => MAX_IN_FLIGHT,
        Some(bytes) => {
            (bytes / article_limit.max(part_size).max(1)).clamp(1, MAX_IN_FLIGHT as u64) as usize
        }
    }
}

/// Last inclusive segment for an exclusive range end within a single extent.
/// Allow one extra segment for yEnc part offset drift, never past the volume.
pub fn last_segment(data_start: u64, requested_len: u64, part_size: u64, count: usize) -> usize {
    let last_byte = data_start.saturating_add(requested_len.saturating_sub(1));
    (last_byte / part_size.max(1))
        .saturating_add(1)
        .min(count.saturating_sub(1) as u64) as usize
}

pub fn probe_window(position_ms: u64, duration_ms: u64, target_seconds: u64) -> (f64, f64) {
    let start = position_ms as f64 / 1000.0;
    let end = start + target_seconds.clamp(5, 300) as f64;
    (
        start,
        if duration_ms > position_ms {
            end.min(duration_ms as f64 / 1000.0)
        } else {
            end
        },
    )
}

/// Avoid probing continuously. Known timestamps only qualify if their backing
/// bytes are still present, which the caller must check separately.
pub fn needs_probe(
    playing: bool,
    elapsed_seconds: Option<u64>,
    position_ms: u64,
    target_seconds: u64,
    verified: Option<(f64, f64)>,
) -> bool {
    if elapsed_seconds.is_some_and(|age| age < if playing { 8 } else { 30 }) {
        return false;
    }
    let position = position_ms as f64 / 1000.0;
    !verified.is_some_and(|(from, through)| {
        from <= position + 0.002 && through > position + target_seconds as f64 * 0.7
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prefetch_respects_budget_and_volume_boundary() {
        assert_eq!(in_flight_limit(None, 10, 20), 32);
        assert_eq!(in_flight_limit(Some(0), 10, 20), 1);
        assert_eq!(in_flight_limit(Some(99), 10, 20), 4);
        assert_eq!(in_flight_limit(Some(99), 20, 10), 4);
        assert_eq!(in_flight_limit(Some(u64::MAX), 10, 20), 32);
        assert_eq!(last_segment(0, 100, 100, 10), 1);
        assert_eq!(last_segment(20, 100, 100, 10), 2);
        assert_eq!(last_segment(20, 1000, 100, 10), 9);
    }

    #[test]
    fn probe_window_clips_to_media_and_uses_millisecond_precision() {
        assert_eq!(probe_window(1250, 0, 1), (1.25, 6.25));
        assert_eq!(probe_window(1250, 0, 600), (1.25, 301.25));
        assert_eq!(probe_window(1250, 1500, 90), (1.25, 1.5));
    }

    #[test]
    fn probe_throttles_and_verified_threshold_match_playback_state() {
        assert!(!needs_probe(true, Some(7), 0, 90, None));
        assert!(needs_probe(true, Some(8), 0, 90, None));
        assert!(!needs_probe(false, Some(29), 0, 90, None));
        assert!(needs_probe(false, Some(30), 0, 90, None));
        assert!(!needs_probe(true, None, 1000, 10, Some((1.002, 8.1))));
        assert!(needs_probe(true, None, 1000, 10, Some((1.003, 8.1))));
        assert!(needs_probe(true, None, 1000, 10, Some((1.0, 8.0))));
    }
}
