use super::*;
use std::sync::atomic::{AtomicUsize, Ordering};
use tokio::{io::{AsyncBufReadExt, AsyncWriteExt, BufReader}, net::TcpListener};

fn state(pool: Arc<Pool>) -> StreamState {
    let db=crate::db::open(":memory:").unwrap();
    crate::sync::migrate(&db.lock().unwrap()).unwrap();
    StreamState::new(pool,reqwest::Client::new(),db)
}

fn nzb(names:&[&str])->String {
    format!("<?xml version=\"1.0\"?><nzb xmlns=\"http://www.newzbin.com/DTD/2003/nzb\">{}</nzb>",names.iter().enumerate().map(|(i,name)|format!("<file subject=\"&quot;{name}&quot; yEnc\"><groups><group>fixture</group></groups><segments><segment bytes=\"100\" number=\"1\">fixture-{i}</segment></segments></file>")).collect::<String>())
}

async fn indexer(document:String, fail_first:bool)->(String,Arc<AtomicUsize>,tokio::task::JoinHandle<()>) {
    let listener=TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url=format!("http://{}/fixture.nzb",listener.local_addr().unwrap());
    let count=Arc::new(AtomicUsize::new(0)); let seen=count.clone();
    let task=tokio::spawn(async move {
        loop {
            let Ok((socket,_))=listener.accept().await else{return;};
            let mut socket=BufReader::new(socket);
            loop { let mut line=String::new(); if socket.read_line(&mut line).await.unwrap_or(0)==0 || line=="\r\n" {break;} }
            let attempt=seen.fetch_add(1,Ordering::Relaxed);
            let (status,body)=if fail_first && attempt==0 {("503 Service Unavailable","private upstream diagnostic")} else {("200 OK",document.as_str())};
            let response=format!("HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",body.len());
            let _=socket.get_mut().write_all(response.as_bytes()).await;
        }
    });
    (url,count,task)
}

async fn provider(data:Vec<u8>, missing:bool)->(crate::config::Provider,tokio::task::JoinHandle<()>) {
    provider_with_total(data, missing, None).await
}

async fn provider_with_total(data:Vec<u8>, missing:bool, total:Option<usize>)->(crate::config::Provider,tokio::task::JoinHandle<()>) {
    counted_provider(data, missing, total, Arc::new(AtomicUsize::new(0))).await
}

async fn counted_provider(data:Vec<u8>, missing:bool, total:Option<usize>, bodies:Arc<AtomicUsize>)->(crate::config::Provider,tokio::task::JoinHandle<()>) {
    let listener=TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port=listener.local_addr().unwrap().port();
    let task=tokio::spawn(async move {
        loop {
            let Ok((socket,_))=listener.accept().await else{return;}; let data=data.clone(); let bodies=bodies.clone();
            tokio::spawn(async move {
                let mut socket=BufReader::new(socket);
                socket.get_mut().write_all(b"200 fixture\r\n").await.unwrap();
                loop {
                    let mut line=String::new(); if socket.read_line(&mut line).await.unwrap_or(0)==0 {break;}
                    if line.starts_with("BODY") { bodies.fetch_add(1, Ordering::Relaxed); }
                    let absent = missing || (total.is_some() && line.contains("fixture-1"));
                    let response=if line.starts_with("AUTHINFO") {b"281 accepted\r\n".to_vec()}
                    else if line.starts_with("GROUP") {b"211 fixture\r\n".to_vec()}
                    else if line.starts_with("STAT") {if absent {b"430 missing\r\n".to_vec()}else{b"223 present\r\n".to_vec()}}
                    else if line.starts_with("BODY") && !absent {
                        let mut body=format!("222 body\r\n=ybegin part=1 line=128 size={} name=fixture.mp4\r\n=ypart begin=1 end={}\r\n",total.unwrap_or(data.len()),data.len()).into_bytes();
                        for b in &data {let v=b.wrapping_add(42);if matches!(v,0|10|13|61){body.push(b'=');body.push(v.wrapping_add(64));}else{body.push(v);}}
                        body.extend_from_slice(format!("\r\n=yend part=1 size={} pcrc32={:08x}\r\n.\r\n",data.len(),crate::yenc::crc32(&data)).as_bytes());body
                    } else {b"430 missing\r\n".to_vec()};
                    if socket.get_mut().write_all(&response).await.is_err(){break;}
                }
            });
        }
    });
    (crate::config::Provider{name:"fixture".into(),host:"127.0.0.1".into(),port,tls:false,username:"fixture".into(),password:"fixture".into(),max_connections:4},task)
}

fn code(response:&Response)->&str {response.headers().get("x-velvet-stream-error").unwrap().to_str().unwrap()}

#[tokio::test]
async fn transient_indexer_failure_preserves_same_source_and_next_request_succeeds() {
    let original=(0..100).collect::<Vec<u8>>();
    let (p,pserver)=provider(original.clone(),false).await;
    let (url,count,server)=indexer(nzb(&["fixture.mp4"]),true).await;
    let st=state(Pool::new(&[p])); let sid=st.register(&url).await;
    let response=serve(State(st.clone()),Path(sid.clone()),HeaderMap::new()).await;
    assert_eq!(response.status(),StatusCode::SERVICE_UNAVAILABLE);assert_eq!(code(&response),"upstream_unavailable");
    assert_eq!(response.headers().get("retry-after").unwrap(),"1");
    let body=axum::body::to_bytes(response.into_body(),4096).await.unwrap();
    assert!(!String::from_utf8_lossy(&body).contains("private upstream"));
    assert!(!st.is_condemned(&url));assert!(!st.lookup(&sid).unwrap().unsupported());
    let response=serve(State(st.clone()),Path(sid.clone()),HeaderMap::new()).await;
    assert_eq!(response.status(),StatusCode::PARTIAL_CONTENT);
    assert!(response.headers().get("x-velvet-stream-error").is_none());
    assert_eq!(axum::body::to_bytes(response.into_body(),4096).await.unwrap().as_ref(),original);
    assert_eq!(count.load(Ordering::Relaxed),2);
    server.abort();pserver.abort();
}

#[tokio::test]
async fn structural_unsupported_source_is_ttl_cached_filtered_and_not_warmed_as_healthy() {
    let (url,count,server)=indexer(nzb(&["fixture.7z.001","fixture.7z.002"]),false).await;
    let st=state(Pool::new(&[]));let sid=st.register(&url).await;
    for _ in 0..3 {
        let response=serve(State(st.clone()),Path(sid.clone()),HeaderMap::new()).await;
        assert_eq!(response.status(),StatusCode::UNPROCESSABLE_ENTITY);assert_eq!(code(&response),"unsupported_archive");
    }
    assert_eq!(count.load(Ordering::Relaxed),1);
    assert!(st.is_condemned(&url));
    let health=st.health(&sid).unwrap();assert_eq!(health.status,"unsupported");assert_eq!(health.error_code,Some("unsupported_archive"));
    let current=st.register("http://fixture.invalid/current.nzb").await;
    st.set_recovery_candidates(&[current.clone(),sid.clone()]);
    let entry=st.lookup(&current).unwrap();entry.recovery.lock().unwrap().attempted=true;
    prepare_recovery_inner(&st,&current,&entry).await;
    assert_eq!(st.health(&current).unwrap().recovery.status,"unavailable");
    assert_eq!(count.load(Ordering::Relaxed),1,"proactive preparation must honor cached structural rejection");
    *st.lookup(&sid).unwrap().unsupported_at.lock().unwrap()=Some(std::time::Instant::now()-std::time::Duration::from_secs(301));
    assert!(!st.is_condemned(&url),"structural cache must expire rather than permanently poison source registration");
    assert_eq!(serve(State(st),Path(sid),HeaderMap::new()).await.status(),StatusCode::UNPROCESSABLE_ENTITY);
    assert_eq!(count.load(Ordering::Relaxed),2);server.abort();
}

#[tokio::test]
async fn raw_first_article_missing_is_distinct_from_transient_provider_unavailability() {
    let (p,pserver)=provider(vec![0;100],true).await;
    let (url,_,server)=indexer(nzb(&["fixture.mp4"]),false).await;
    let st=state(Pool::new(&[p]));let sid=st.register(&url).await;
    let response=serve(State(st),Path(sid),HeaderMap::new()).await;
    assert_eq!(response.status(),StatusCode::BAD_GATEWAY);assert_eq!(code(&response),"missing_articles");
    let unavailable=state(Pool::new(&[]));let sid=unavailable.register(&url).await;
    let response=serve(State(unavailable),Path(sid),HeaderMap::new()).await;
    assert_eq!(response.status(),StatusCode::SERVICE_UNAVAILABLE);assert_eq!(code(&response),"upstream_unavailable");
    server.abort();pserver.abort();
}

#[tokio::test]
async fn unknown_stream_and_invalid_range_have_safe_machine_readable_responses() {
    let st=state(Pool::new(&[]));
    let response=serve(State(st.clone()),Path("ffffffffffffffff".into()),HeaderMap::new()).await;
    assert_eq!(response.status(),StatusCode::NOT_FOUND);assert_eq!(code(&response),"unknown_stream");
    let sid=st.register("http://fixture.invalid/source.nzb").await;
    *st.lookup(&sid).unwrap().loaded.lock().unwrap()=Some(Loaded{extents:Arc::new(vec![]),ext_media_start:Arc::new(vec![]),total_size:100,complete:Some(true)});
    let mut headers=HeaderMap::new();headers.insert(header::RANGE,"bytes=200-300".parse().unwrap());
    let response=serve(State(st),Path(sid),headers).await;
    assert_eq!(response.status(),StatusCode::RANGE_NOT_SATISFIABLE);assert_eq!(code(&response),"invalid_range");
}

#[test]
fn unreadable_or_truncated_archive_headers_are_never_classified_as_permanent() {
    use crate::{archive::RarError,sevenzip::SzError,stream_errors::archive_failure};
    for (rar,sz) in [(RarError::NoVolumes,SzError::Truncated),(RarError::Volume(0),SzError::NoFile),(RarError::Volume(0),SzError::MultiVolume),(RarError::NoVolumes,SzError::BadSig)] {
        assert_eq!(archive_failure(&rar,&sz,true),StreamError::UpstreamUnavailable);
    }
    assert_eq!(archive_failure(&RarError::NoVolumes,&SzError::MultiVolume,true),StreamError::UnsupportedArchive);
    assert_eq!(archive_failure(&RarError::NotStore,&SzError::NoFile,false),StreamError::UpstreamUnavailable);
    assert_eq!(archive_failure(&RarError::NoVolumes,&SzError::NoFile,false),StreamError::UpstreamUnavailable);
}

fn buffered_state(pool: Arc<Pool>) -> StreamState {
    let mut st = state(pool);
    st.buffer_config.enabled = true;
    st
}

#[tokio::test]
async fn unavailable_startup_is_short_lived_and_retryable() {
    // No providers can answer; unlike a unanimous 430 this is temporary.
    let (url, count, server) = indexer(nzb(&["fixture.mp4"]), false).await;
    let mut st = buffered_state(Pool::new_verified(&[], true));
    let sid = st.register(&url).await;
    assert!(tokio::time::timeout(std::time::Duration::from_secs(1), warm_startup(st.clone(), sid.clone())).await.unwrap().is_err());
    let readiness = st.source_readiness(&sid);
    assert_eq!(readiness.status, "unavailable");
    assert!(readiness.retry_after_seconds.is_some_and(|seconds| seconds <= 30));
    assert!(st.lookup(&sid).unwrap().loaded.lock().unwrap().is_none());
    for _ in 0..3 {
        let response = serve(State(st.clone()), Path(sid.clone()), HeaderMap::new()).await;
        assert_eq!(response.status(), StatusCode::SERVICE_UNAVAILABLE);
        assert_eq!(code(&response), "upstream_unavailable");
    }
    assert_eq!(count.load(Ordering::Relaxed), 1);
    assert!(!st.is_condemned(&url));
    assert!(warm_startup(st.clone(), sid.clone()).await.is_err());
    assert_eq!(count.load(Ordering::Relaxed), 1);
    *st.lookup(&sid).unwrap().preparation_failure.lock().unwrap() = Some((std::time::Instant::now()-std::time::Duration::from_secs(31), StreamError::UpstreamUnavailable));
    // Simulate expiry of the in-memory shared backoff as well.
    st.history = Arc::new(crate::source_history::SourceHistory::load(&st.db));
    assert_eq!(st.source_readiness(&sid).status, "unverified");
    assert!(warm_startup(st.clone(), sid.clone()).await.is_err());
    assert_eq!(count.load(Ordering::Relaxed), 2, "expired provider failures are retried");
    drop(st); server.abort();
}

#[tokio::test]
async fn confirmed_missing_first_article_rejects_repeated_requests() {
    let (p, pserver) = provider(vec![0;100], true).await;
    let (url, count, server) = indexer(nzb(&["fixture.mp4"]), false).await;
    let st = buffered_state(Pool::new_verified(&[p], true));
    let sid = st.register(&url).await;
    let response = serve(State(st.clone()), Path(sid.clone()), HeaderMap::new()).await;
    assert_eq!(response.status(), StatusCode::BAD_GATEWAY);
    assert_eq!(serve(State(st.clone()),Path(sid.clone()),HeaderMap::new()).await.status(),StatusCode::BAD_GATEWAY);
    assert_eq!(count.load(Ordering::Relaxed), 1);
    assert_eq!(st.health(&sid).unwrap().status, "unavailable");
    assert!(st.is_condemned(&url));
    drop(st); server.abort(); pserver.abort();
}

#[tokio::test]
async fn overlapping_startup_windows_reuse_one_checked_first_article() {
    let bodies = Arc::new(AtomicUsize::new(0));
    let (p, pserver) = counted_provider((0..100).collect(), false, None, bodies.clone()).await;
    let (url, loads, server) = indexer(nzb(&["fixture.mp4"]), false).await;
    let st = buffered_state(Pool::new_verified(&[p], true));
    let sid = st.register(&url).await;
    let attempts = (0..12).map(|_| warm_startup(st.clone(), sid.clone()));
    futures::future::try_join_all(attempts).await.unwrap();
    *st.lookup(&sid).unwrap().startup.lock().unwrap() = None;
    warm_startup(st.clone(), sid).await.unwrap();
    assert_eq!(loads.load(Ordering::Relaxed), 1);
    assert_eq!(bodies.load(Ordering::Relaxed), 1);
    server.abort();
    pserver.abort();
}

#[tokio::test]
async fn startup_readiness_and_full_warm_expire_when_actual_bytes_are_evicted() {
    let original = (0..100).collect::<Vec<u8>>();
    let (p, pserver) = provider(original, false).await;
    let (url, _, server) = indexer(nzb(&["fixture.mp4"]), false).await;
    let mut st = buffered_state(Pool::new_verified(&[p], true));
    st.cache = SegCache::new(128);
    let sid = st.register(&url).await;
    warm_startup(st.clone(), sid.clone()).await.unwrap();
    assert_eq!(st.source_readiness(&sid).status, "ready");
    assert_eq!(st.health(&sid).unwrap().startup.status, "ready");
    warm_head(st.clone(), sid.clone(), None).await.unwrap();
    st.cache.refresh("eviction", vec![0;128], 0);
    assert_eq!(st.source_readiness(&sid).status, "unverified");
    warm_head(st.clone(), sid.clone(), None).await.unwrap();
    assert_eq!(st.source_readiness(&sid).status, "ready", "an old warm timestamp cannot suppress fetching evicted bytes");
    // Re-populating an evicted ID with unchecked bytes does not renew proof.
    st.cache.refresh("eviction", vec![0;128], 0);
    st.cache.put("fixture-0", vec![0;100], 0);
    assert_eq!(st.source_readiness(&sid).status, "unverified");
    warm_startup(st.clone(), sid.clone()).await.unwrap();
    assert_eq!(st.cache.verified_end("fixture-0", 0), Some(100));
    // A resident ID with a wrong range cannot qualify as startup-ready.
    st.cache.refresh("fixture-0", vec![0;100], 100);
    assert_eq!(st.source_readiness(&sid).status, "unverified");
    warm_startup(st.clone(), sid.clone()).await.unwrap();
    assert_eq!(st.source_readiness(&sid).status, "ready");
    drop(st); server.abort(); pserver.abort();
}

#[tokio::test]
async fn confirmed_gap_during_warmup_rejects_the_next_range() {
    let original = (0..100).collect::<Vec<u8>>();
    let (p, pserver) = provider_with_total(original.clone(), false, Some(200)).await;
    let document = nzb(&["fixture.mp4"]).replace("</segments>", "<segment bytes=\"100\" number=\"2\">fixture-1</segment></segments>");
    let (url, _, server) = indexer(document, false).await;
    let st = buffered_state(Pool::new_verified(&[p], true));
    let sid = st.register(&url).await;
    let entry = st.lookup(&sid).unwrap();
    ensure_loaded(st.clone(), entry).await.unwrap();
    assert!(warm_startup(st.clone(), sid.clone()).await.is_err());
    assert_eq!(st.source_readiness(&sid).status, "unavailable");
    assert_eq!(st.health(&sid).unwrap().status, "incomplete");
    assert!(st.is_condemned(&url));
    let response = serve(State(st.clone()), Path(sid), HeaderMap::new()).await;
    assert_eq!(response.status(), StatusCode::BAD_GATEWAY);
    drop(st); server.abort(); pserver.abort();
}

#[tokio::test]
async fn bulk_readiness_is_authenticated_bounded_and_never_probes_sources() {
    let st = state(Pool::new(&[]));
    let sid = st.register("http://fixture.invalid/private-source.nzb").await;
    st.lookup(&sid).unwrap().failed_preparation(StreamError::UpstreamUnavailable);
    let app = crate::sync::router(st.db.clone(), "fixture-token".into(), None, st.clone(), "http://fixture.invalid".into());
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = format!("http://{}/streams/readiness",listener.local_addr().unwrap());
    let server = tokio::spawn(async move { axum::serve(listener,app).await.unwrap(); });
    let client = reqwest::Client::new();
    let body = serde_json::json!({"streamIds":[sid,"0000000000000000"]}).to_string();
    let unauthorized = client.post(&address).header("content-type","application/json").body(body.clone()).send().await.unwrap();
    assert_eq!(unauthorized.status(),StatusCode::UNAUTHORIZED);
    let request = |body:String| client.post(&address).header("authorization","Bearer fixture-token").header("content-type","application/json").body(body);
    let response = request(body).send().await.unwrap();
    assert_eq!(response.status(),StatusCode::OK);
    assert_eq!(response.headers()[header::CACHE_CONTROL],"no-store");
    let value:serde_json::Value = serde_json::from_slice(&response.bytes().await.unwrap()).unwrap();
    assert_eq!(value["streams"][&sid]["status"],"unavailable");
    assert_eq!(value["streams"]["0000000000000000"]["status"],"unverified");
    assert!(!value.to_string().contains("private-source"));
    assert!(st.lookup(&sid).unwrap().loaded.lock().unwrap().is_none(), "cache query must not fetch NZB or articles");
    for ids in [vec![sid.clone(),sid],vec!["../unsafe".into()],(0..257).map(|index|format!("{index:016x}")).collect()] {
        let response = request(serde_json::json!({"streamIds":ids}).to_string()).send().await.unwrap();
        assert_eq!(response.status(),StatusCode::BAD_REQUEST);
    }
    let response = request(format!("{{\"streamIds\":[],\"oversized\":\"{}\"}}","x".repeat(17000))).send().await.unwrap();
    assert_eq!(response.status(),StatusCode::PAYLOAD_TOO_LARGE);
    server.abort();
}

#[tokio::test]
async fn startup_admission_deadline_is_temporarily_shared_and_retryable() {
    async fn check(provider_gate: bool) {
        use crate::pool::{background_admission_tests::gated_provider, DecodedFetch};
        let (secondary, release, entered, _, server) = gated_provider(2).await;
        let mut primary_server = None;
        let providers = if provider_gate {
            let (mut primary, task) = crate::pool::verified_fixtures::provider(Default::default()).await;
            primary.max_connections = 4;
            primary_server = Some(task);
            vec![primary, secondary]
        } else { vec![secondary] };
        let pool = Pool::new_verified(&providers, true);
        let blocker_pool = pool.clone();
        let blocker = tokio::spawn(async move {
            blocker_pool.fetch_decoded_background("", "blocked-startup").await
        });
        tokio::time::timeout(std::time::Duration::from_secs(1), async {
            while entered.load(Ordering::SeqCst) == 0 { tokio::task::yield_now().await; }
        }).await.unwrap();
        let (url, _, indexer_server) = indexer(nzb(&["fixture.mp4"]), false).await;
        let mut st = buffered_state(pool);
        let sid = st.register(&url).await;
        // Exercise warm_startup's own ten-second deadline while its BODY is
        // queued, with a saturated primary and then a smaller saturated fallback.
        let result = tokio::time::timeout(std::time::Duration::from_secs(12),
            warm_startup(st.clone(), sid.clone())).await.unwrap();
        assert!(result.is_err());
        assert_eq!(entered.load(Ordering::SeqCst), 1, "queued source must not issue BODY");
        assert_eq!(st.source_readiness(&sid).status, "unavailable");
        assert!(st.source_readiness(&sid).retry_after_seconds.is_some_and(|s| s <= 30));
        assert!(st.lookup(&sid).unwrap().preparation_failure().is_none());
        assert!(!st.is_condemned(&url));
        assert!(st.lookup(&sid).unwrap().loaded.lock().unwrap().is_none());
        release.add_permits(1);
        assert!(matches!(blocker.await.unwrap(), DecodedFetch::Found(_)));
        assert!(warm_startup(st.clone(), sid.clone()).await.is_err(), "backoff held across viewers");
        st.history = Arc::new(crate::source_history::SourceHistory::load(&st.db));
        warm_startup(st.clone(), sid.clone()).await.unwrap();
        assert_eq!(st.source_readiness(&sid).status, "ready", "capacity expiry must not poison the next attempt");
        drop(st);
        server.abort();
        indexer_server.abort();
        if let Some(task) = primary_server { task.abort(); }

    }
    tokio::join!(check(false), check(true));
}
