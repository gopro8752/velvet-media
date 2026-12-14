//! Run with cargo run --locked --release --example ranking
use std::{hint::black_box, time::Instant};
use velvet_core::release::*;

fn main() {
    let formats = [
        "2160p.UHD.REMUX.DV.HDR10.HEVC.TrueHD.Atmos.7.1",
        "1080p.WEB-DL.H264.DD+.5.1",
        "720p.BluRay.x264.DTS",
        "2160p.WEB-DL.HDR10+.HEVC.DDP5.1",
        "1080p.3D.Half.SBS",
        "2160p.BluRay.DTS-HD.MA.7.1",
        "480p.AAC.2.0",
    ];
    let input: Vec<_> = (0..140u64)
        .map(|i| {
            let format = formats[(i * 17 % 7) as usize];
            (
                format!("Example.Series.S01E03.2025.{format}-TEAM{i}"),
                i * 123456789 % 8576543219,
            )
        })
        .collect();
    let mut reference = None;
    let mut samples = [Vec::new(), Vec::new()];
    for round in 0..110 {
        for mode in [round % 2, 1 - round % 2] {
            let mut batch: Vec<_> = black_box(&input)
                .iter()
                .map(|(s, b)| (s.as_str(), *b))
                .collect();
            let start = Instant::now();
            if mode == 0 {
                // Original backend implementation, with full scans inside each comparison.
                batch.sort_by(|&(a, sa), &(b, sb)| {
                    is_3d(a)
                        .cmp(&is_3d(b))
                        .then(quality_rank(b).cmp(&quality_rank(a)))
                        .then(is_remux(b).cmp(&is_remux(a)))
                        .then(hdr_rank(b).cmp(&hdr_rank(a)))
                        .then(audio_rank(b).cmp(&audio_rank(a)))
                        .then(sb.cmp(&sa))
                });
            } else {
                batch.sort_by_cached_key(|&(s, b)| sort_key(s, b));
            }
            let ms = start.elapsed().as_secs_f64() * 1000.0;
            if round >= 10 {
                samples[mode].push(ms);
            }
            assert_eq!(reference.get_or_insert_with(|| batch.clone()), &batch);
        }
    }
    for (i, v) in samples.iter_mut().enumerate() {
        v.sort_by(f64::total_cmp);
        println!(
            "{} | 140 sources | p50 {:.3} ms | p95 {:.3} ms",
            ["original", "core"][i],
            v[49],
            v[94]
        );
    }
}
