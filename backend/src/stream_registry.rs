//! The persistent registration identifies the original NZB. Only a working set
//! of these identities and parsed layouts belongs in memory. Keep these limits
//! separate from the decoded article cache, which has very different lifetimes.
use super::{BufferConfig, Loaded, StreamEntry, StreamState};
use crate::nzb::Segment;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

struct Slot {
    entry: Arc<StreamEntry>,
    last_used: Instant,
    protected_until: Instant,
    layout_bytes: usize,
}

pub(super) struct Registry {
    slots: HashMap<String, Slot>,
    layout_bytes: usize,
    max_bytes: usize,
    max_entries: usize,
    pressure_worker: bool,
}

// Release large vectors and their individual strings outside the registry lock.
#[derive(Default)]
struct Retired {
    entries: Vec<Arc<StreamEntry>>,
    layouts: Vec<Loaded>,
}

impl Registry {
    pub(super) fn new(config: &BufferConfig) -> Self {
        Self {
            slots: HashMap::new(),
            layout_bytes: 0,
            max_bytes: config.max_metadata_bytes.max(1),
            max_entries: config.max_resident_streams.clamp(1, 50_000),
            pressure_worker: false,
        }
    }

    pub(super) fn get(&self, sid: &str) -> Option<&Arc<StreamEntry>> {
        self.slots.get(sid).map(|s| &s.entry)
    }

    pub(super) fn lookup(&mut self, sid: &str) -> Option<Arc<StreamEntry>> {
        let slot = self.slots.get_mut(sid)?;
        slot.last_used = Instant::now();
        Some(slot.entry.clone())
    }

    pub(super) fn register(&mut self, sid: &str, url: &str) -> &Arc<StreamEntry> {
        let now = Instant::now();
        let slot = self.slots.entry(sid.to_owned()).or_insert_with(|| Slot {
            entry: StreamState::entry(url.to_owned()),
            last_used: now,
            protected_until: now,
            layout_bytes: 0,
        });
        slot.last_used = now;
        &slot.entry
    }

    /// Cover gaps between ranges/heartbeats and the advertised 90-second
    /// prepared fallback window, without creating cycles between alternates.
    pub(super) fn protect(&mut self, sid: &str, duration: Duration) {
        if let Some(slot) = self.slots.get_mut(sid) {
            let now = Instant::now();
            slot.last_used = now;
            slot.protected_until = slot.protected_until.max(now + duration);
        }
    }

    pub(super) fn charge(&mut self, sid: &str, bytes: usize) {
        if let Some(slot) = self.slots.get_mut(sid) {
            self.layout_bytes = self.layout_bytes - slot.layout_bytes + bytes;
            slot.layout_bytes = bytes;
        }
    }

    fn pressured(&self) -> bool {
        self.slots.len() > self.max_entries || self.layout_bytes > self.max_bytes
    }

    fn trim(&mut self) -> Retired {
        let mut retired = Retired::default();
        if !self.pressured() {
            return retired;
        }
        // A live HTTP body, a verification, playback indexing, an active load,
        // or an in-flight warm always owns an Arc. No new owner can appear
        // between this check and eviction: lookup takes this same mutex.
        let now = Instant::now();
        let mut idle: Vec<_> = self
            .slots
            .iter()
            .filter(|(_, s)| Arc::strong_count(&s.entry) == 1 && s.protected_until <= now)
            .filter(|(_, s)| self.slots.len() > self.max_entries || s.layout_bytes != 0)
            .map(|(id, s)| (s.last_used, id.clone()))
            .collect();
        idle.sort_unstable();
        for (_, sid) in idle {
            if !self.pressured() {
                break;
            }
            if self.slots.len() > self.max_entries {
                let slot = self.slots.remove(&sid).unwrap();
                self.layout_bytes -= slot.layout_bytes;
                retired.entries.push(slot.entry);
                continue;
            }
            // Under byte pressure keep the lightweight identity, ranked
            // recovery candidate list and temporary failure cooldowns.
            let slot = self.slots.get_mut(&sid).unwrap();
            if slot.layout_bytes == 0 {
                continue;
            }
            self.layout_bytes -= std::mem::take(&mut slot.layout_bytes);
            let entry = &slot.entry;
            retired.layouts.extend(entry.loaded.lock().unwrap().take());
            entry.startup.lock().unwrap().take();
            entry.verification_attempt.lock().unwrap().take();
            entry.buffer.lock().unwrap().verified = None;
        }
        retired
    }

    /// Only pinning may cause temporary overflow. Retry after the last viewer
    /// releases a response, even if there is no further traffic. A weak handle
    /// cannot keep a server or its providers alive through shutdown.
    pub(super) fn prune(registry: &Arc<Mutex<Self>>) {
        let mut guard = registry.lock().unwrap();
        if !guard.pressured() {
            return;
        }
        let retired = guard.trim();
        let schedule = guard.pressured() && !guard.pressure_worker;
        if schedule {
            guard.pressure_worker = true;
        }
        drop(guard);
        drop(retired);
        if !schedule {
            return;
        }
        let Ok(runtime) = tokio::runtime::Handle::try_current() else {
            registry.lock().unwrap().pressure_worker = false;
            return;
        };
        let weak = Arc::downgrade(registry);
        runtime.spawn(async move {
            loop {
                tokio::time::sleep(Duration::from_secs(1)).await;
                let Some(registry) = weak.upgrade() else {
                    return;
                };
                let mut guard = registry.lock().unwrap();
                let retired = guard.trim();
                let done = !guard.pressured();
                if done {
                    guard.pressure_worker = false;
                }
                drop(guard);
                drop(retired);
                if done {
                    return;
                }
            }
        });
    }
}

fn segments_size(segments: &Vec<Segment>) -> usize {
    segments.capacity() * std::mem::size_of::<Segment>()
        + segments
            .iter()
            .map(|s| s.message_id.capacity())
            .sum::<usize>()
}

/// Count owned vector capacities and string allocations once when publishing,
/// never on the read path. Parsed manifests do not survive layout construction.
pub(super) fn layout_size(layout: &Loaded) -> usize {
    let mut bytes = std::mem::size_of::<Loaded>()
        + layout.extents.capacity() * std::mem::size_of::<crate::archive::Extent>()
        + layout.ext_media_start.capacity() * std::mem::size_of::<u64>();
    for extent in layout.extents.iter() {
        bytes += extent.group.capacity() + segments_size(&extent.segments);
    }
    bytes
}

#[cfg(test)]
mod tests {
    use super::super::{serve, HeaderMap, Path, State, StatusCode};
    use super::*;
    use crate::{archive::Extent, pool::Pool};

    fn state(bytes: usize, entries: usize) -> StreamState {
        let db = crate::db::open(":memory:").unwrap();
        crate::sync::migrate(&db.lock().unwrap()).unwrap();
        StreamState::with_recovery(
            Pool::new(&[]),
            reqwest::Client::new(),
            db,
            BufferConfig {
                max_metadata_bytes: bytes,
                max_resident_streams: entries,
                ..Default::default()
            },
            String::new(),
        )
    }

    fn publish(st: &StreamState, sid: &str) {
        publish_layout(st, sid, 64);
    }

    fn publish_layout(st: &StreamState, sid: &str, count: u32) {
        let entry = st.lookup(sid).unwrap();
        let total_size = u64::from(count) * 100;
        let layout = Loaded {
            extents: Arc::new(vec![Extent {
                segments: Arc::new(
                    (1..=count)
                        .map(|number| Segment {
                            number,
                            bytes: 100,
                            message_id: format!("{sid}-{number}"),
                        })
                        .collect(),
                ),
                group: "testing".into(),
                part_size: 100,
                data_start: 0,
                data_len: total_size,
            }]),
            ext_media_start: Arc::new(vec![0]),
            total_size,
            complete: Some(true),
        };
        let weight = layout_size(&layout);
        *entry.loaded.lock().unwrap() = Some(layout);
        st.streams.lock().unwrap().charge(sid, weight);
        Registry::prune(&st.streams);
    }

    // Optional local comparison. Run separately to avoid sharing allocator
    // state, e.g. cargo test --locked metadata_pressure_defaults -- --ignored --nocapture
    // and repeat with metadata_pressure_retain_all. For peak RSS, run the
    // compiled test binary directly under time so rustc is not measured.
    //
    // This compares retained layouts and resident IDs alone, with identical
    // input and no segment payloads. The unbounded control models the previous
    // lifetime policy without charging for its duplicate parsed manifests.
    fn metadata_pressure(retain_all: bool) {
        let cfg = BufferConfig::default();
        let st = if retain_all {
            state(usize::MAX, 50_000)
        } else {
            state(cfg.max_metadata_bytes, cfg.max_resident_streams)
        };
        for batch in 0..64 {
            let urls: Vec<_> = (0..128)
                .map(|i| format!("http://fixture.invalid/{batch}/{i}"))
                .collect();
            let ids = st.register_many(&urls.iter().map(String::as_str).collect::<Vec<_>>());
            for sid in ids.iter().take(8) {
                publish_layout(&st, sid, 8192);
            }
        }
        let registry = st.streams.lock().unwrap();
        let layouts = registry
            .slots
            .values()
            .filter(|s| s.layout_bytes != 0)
            .count();
        let bytes = registry.layout_bytes;
        let resident = registry.slots.len();
        println!("metadata pressure: retain_all={retain_all} registered=8192 opened=512 segments=4194304 resident={resident} layouts={layouts} retained_layout_bytes={bytes}");
        if retain_all {
            assert_eq!((resident, layouts), (8192, 512));
        } else {
            assert!(resident <= cfg.max_resident_streams);
            assert!(bytes <= cfg.max_metadata_bytes);
            assert!((1..512).contains(&layouts));
        }
    }

    #[test]
    #[ignore = "optional memory comparison with all synthetic layouts resident"]
    fn metadata_pressure_retain_all() {
        metadata_pressure(true);
    }

    #[test]
    #[ignore = "optional memory comparison with default idle limits"]
    fn metadata_pressure_defaults() {
        metadata_pressure(false);
    }

    #[tokio::test]
    async fn churn_bounds_layouts_and_identities_while_retaining_owned_work_and_restoring_cold_sids(
    ) {
        let st = state(32 * 1024, 128);
        let live_sid = st.register("http://fixture.invalid/live").await;
        let live = st.lookup(&live_sid).unwrap();
        publish(&st, &live_sid);
        let cold_url = "http://fixture.invalid/cold";
        let cold = st.register(cold_url).await;
        publish(&st, &cold);
        for batch in 0..20 {
            let urls: Vec<_> = (0..100)
                .map(|i| format!("http://fixture.invalid/{batch}/{i}"))
                .collect();
            let ids = st.register_many(&urls.iter().map(String::as_str).collect::<Vec<_>>());
            for id in ids.iter().take(20) {
                publish(&st, id);
            }
            let registry = st.streams.lock().unwrap();
            assert!(registry.slots.len() <= 128);
            assert!(registry.layout_bytes <= 32 * 1024);
            assert_eq!(
                registry.layout_bytes,
                registry
                    .slots
                    .values()
                    .map(|s| s.layout_bytes)
                    .sum::<usize>()
            );
            assert!(Arc::ptr_eq(registry.get(&live_sid).unwrap(), &live));
            assert!(live.loaded.lock().unwrap().is_some());
        }
        assert!(st.streams.lock().unwrap().get(&cold).is_none());
        let restored = st.lookup(&cold).unwrap();
        assert_eq!(restored.nzb_url, cold_url);
        assert!(restored.loaded.lock().unwrap().is_none());
    }

    #[tokio::test]
    async fn overdue_http_body_pins_layout_until_drop_even_without_more_traffic() {
        let st = state(1, 8);
        let sid = st.register("http://fixture.invalid/watching").await;
        publish(&st, &sid);
        let response = serve(State(st.clone()), Path(sid.clone()), HeaderMap::new()).await;
        assert_eq!(response.status(), StatusCode::PARTIAL_CONTENT);
        st.streams
            .lock()
            .unwrap()
            .slots
            .get_mut(&sid)
            .unwrap()
            .protected_until = Instant::now();
        Registry::prune(&st.streams);
        assert!(st.lookup(&sid).unwrap().loaded.lock().unwrap().is_some());
        drop(response);
        tokio::time::timeout(Duration::from_secs(4), async {
            while st.streams.lock().unwrap().pressure_worker {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .unwrap();
        assert!(st.lookup(&sid).unwrap().loaded.lock().unwrap().is_none());
        assert_eq!(st.streams.lock().unwrap().layout_bytes, 0);
    }

    #[tokio::test]
    async fn recovery_leases_cover_both_streams_and_expire() {
        let st = state(1, 1);
        let a = st.register("http://fixture.invalid/owner").await;
        st.streams
            .lock()
            .unwrap()
            .protect(&a, Duration::from_secs(90));
        publish(&st, &a);
        let b = st.register("http://fixture.invalid/backup").await;
        let lease = st.lookup(&b).unwrap();
        st.streams
            .lock()
            .unwrap()
            .protect(&b, Duration::from_secs(90));
        publish(&st, &b);
        drop(lease);
        Registry::prune(&st.streams);
        let mut registry = st.streams.lock().unwrap();
        for id in [&a, &b] {
            assert!(registry.get(id).unwrap().loaded.lock().unwrap().is_some());
            registry.slots.get_mut(id).unwrap().protected_until = Instant::now();
        }
        drop(registry);
        Registry::prune(&st.streams);
        let registry = st.streams.lock().unwrap();
        assert_eq!(registry.slots.len(), 1);
        assert_eq!(registry.layout_bytes, 0);
    }
}
