//! Server evidence only. A local decoder, seek, user cancellation or TV format
//! rejection must never poison another viewer's source list.
use crate::db::Db;
use std::{
    collections::{BTreeSet, HashMap},
    sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};

const WEEK_MS: i64 = 7 * 86_400_000;
const CAPACITY: usize = 50_000;

// Amortize trimming the durable index across writes. Keep the hot read path
// free of database access, even after the backend has been up for weeks.
fn trim(db: &rusqlite::Connection, now: i64, capacity: usize) -> rusqlite::Result<()> {
    db.execute(
        "DELETE FROM bad_releases WHERE found_at <= ?1",
        [now - WEEK_MS],
    )?;
    db.execute(
        "DELETE FROM bad_releases WHERE sid IN (
            SELECT sid FROM bad_releases ORDER BY found_at DESC, sid LIMIT -1 OFFSET ?1
        )",
        [capacity],
    )?;
    Ok(())
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as i64
}

#[derive(Default)]
struct Expiry {
    records: HashMap<String, i64>,
    order: BTreeSet<(i64, String)>,
}
impl Expiry {
    fn remember(&mut self, sid: &str, until: i64, capacity: usize) {
        if let Some(previous) = self.records.insert(sid.to_string(), until) {
            self.order.remove(&(previous, sid.to_string()));
        }
        self.order.insert((until, sid.to_string()));
        while self.order.len() > capacity {
            if let Some((_, oldest)) = self.order.pop_first() {
                self.records.remove(&oldest);
            }
        }
    }
    fn remaining(&self, sid: &str, now: i64) -> Option<u64> {
        let ms = self.records.get(sid)?.saturating_sub(now);
        (ms > 0).then(|| (ms as u64).div_ceil(1000))
    }
}

/// Read once at startup. Only definitive failures are durable. Probe backoff is
/// independent so provider outages cannot evict confirmed entries.
#[derive(Default)]
pub struct SourceHistory {
    verified: Mutex<Expiry>,
    backoff: Mutex<Expiry>,
    writes: std::sync::atomic::AtomicUsize,
}
impl SourceHistory {
    pub fn load(db: &Db) -> Self {
        let history = Self::default();
        let now = now_ms();
        let read = || -> rusqlite::Result<()> {
            let db = db.lock().unwrap();
            trim(&db, now, CAPACITY)?;
            let mut q = db.prepare(
                "SELECT sid, found_at FROM bad_releases ORDER BY found_at DESC, sid LIMIT ?1",
            )?;
            let mut rows = q.query([CAPACITY])?;
            let mut verified = history.verified.lock().unwrap();
            while let Some(row) = rows.next()? {
                let found: i64 = row.get(1)?;
                let sid: String = row.get(0)?;
                verified.remember(&sid, found.min(now) + WEEK_MS, CAPACITY);
            }
            Ok(())
        };
        if let Err(err) = read() {
            tracing::warn!(%err,"Could not restore source history");
        }
        history
    }
    pub fn reject(&self, db: &Db, sid: &str, reason: &str) -> bool {
        let now = now_ms();
        {
            let mut verified = self.verified.lock().unwrap();
            if verified.remaining(sid, now).is_some() {
                return false;
            }
            verified.remember(sid, now + WEEK_MS, CAPACITY);
        }
        // Old schema requires nzb_url. Never duplicate a credential-bearing
        // indexer URL here. The opaque sid is the identity on every platform.
        let db = db.lock().unwrap();
        if let Err(err) = db.execute(
            "INSERT OR REPLACE INTO bad_releases (sid,nzb_url,reason,found_at) VALUES (?1,'',?2,?3)",
            rusqlite::params![sid,reason,now]) {
            tracing::warn!(%err,"Source failure saved in memory only");
        } else if self.writes.fetch_add(1, std::sync::atomic::Ordering::Relaxed) % 256 == 255 {
            if let Err(err) = trim(&db, now, CAPACITY) {
                tracing::warn!(%err,"Could not trim durable source history");
            }
        }
        true
    }
    pub fn back_off(&self, sid: &str) {
        self.backoff
            .lock()
            .unwrap()
            .remember(sid, now_ms() + 30_000, 4096);
    }
    pub fn confirmed(&self, sid: &str) -> Option<u64> {
        self.verified.lock().unwrap().remaining(sid, now_ms())
    }
    pub fn wait(&self, sid: &str) -> Option<u64> {
        self.confirmed(sid)
            .or_else(|| self.backoff.lock().unwrap().remaining(sid, now_ms()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bounded_and_refreshes_do_not_accumulate() {
        let mut cache = Expiry::default();
        cache.remember("a", 500, 2);
        cache.remember("a", 2000, 2);
        cache.remember("b", 1000, 2);
        cache.remember("c", 3000, 2);
        assert_eq!(cache.order.len(), 2);
        assert_eq!(cache.remaining("a", 1000), Some(1));
        assert_eq!(cache.remaining("a", 2000), None);
        assert_eq!(cache.remaining("b", 0), None);
    }
    #[test]
    fn long_running_server_trims_expired_and_excess_entries() {
        let db = crate::db::open(":memory:").unwrap();
        crate::sync::migrate(&db.lock().unwrap()).unwrap();
        let history = SourceHistory::load(&db);
        history.reject(&db, "old", "article_missing");
        db.lock()
            .unwrap()
            .execute("UPDATE bad_releases SET found_at=1", [])
            .unwrap();
        for i in 1..256 {
            history.reject(&db, &format!("entry-{i}"), "article_missing");
        }
        let db = db.lock().unwrap();
        let count = || {
            db.query_row("SELECT COUNT(*) FROM bad_releases", [], |row| {
                row.get::<_, i64>(0)
            })
            .unwrap()
        };
        assert_eq!(count(), 255);
        trim(&db, now_ms(), 4).unwrap();
        assert_eq!(count(), 4);
    }

    #[test]
    fn restart_restores_only_durable_verdicts_until_expiry() {
        let db = crate::db::open(":memory:").unwrap();
        crate::sync::migrate(&db.lock().unwrap()).unwrap();
        let h = SourceHistory::load(&db);
        h.reject(&db, "missing", "article_missing");
        h.back_off("timed-out");
        assert!(h.wait("timed-out").is_some());
        assert_eq!(h.confirmed("timed-out"), None);
        let h = SourceHistory::load(&db);
        assert_eq!(h.wait("timed-out"), None);
        assert!(h.confirmed("missing").is_some());
        assert_eq!(h.confirmed("other"), None);
        let conn = db.lock().unwrap();
        assert_eq!(
            conn.query_row("SELECT nzb_url FROM bad_releases", [], |r| r
                .get::<_, String>(0))
                .unwrap(),
            ""
        );
        conn.execute("UPDATE bad_releases SET found_at=?1", [now_ms() - WEEK_MS])
            .unwrap();
        drop(conn);
        assert_eq!(SourceHistory::load(&db).confirmed("missing"), None);
    }
}
