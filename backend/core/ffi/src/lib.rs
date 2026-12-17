//! C ABI for Velvet Core.
use std::borrow::Cow;
use std::os::raw::c_char;
use velvet_core::{playback, release};

/// # Safety
/// The caller must supply readable storage for the given length for this call.
unsafe fn text<'a>(ptr: *const c_char, len: usize) -> Cow<'a, str> {
    if ptr.is_null() || len == 0 {
        return Cow::Borrowed("");
    }
    String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(ptr.cast(), len) })
}

/// # Safety
/// Pointers refer to borrowed, immutable byte strings of the specified lengths.
#[no_mangle]
pub unsafe extern "C" fn velvet_rank(
    title: *const c_char,
    len: usize,
    quality: *const c_char,
    qlen: usize,
    preferred: *const c_char,
    plen: usize,
    ready: u8,
) -> u32 {
    unsafe {
        release::rank(
            &text(title, len),
            &text(quality, qlen),
            &text(preferred, plen),
            ready,
        )
    }
}

/// # Safety
/// Path is a borrowed, immutable byte string of the specified length.
#[no_mangle]
pub unsafe extern "C" fn velvet_handoff(path: *const c_char, len: usize) -> bool {
    unsafe { playback::valid_handoff_path(&text(path, len)) }
}

#[no_mangle]
pub extern "C" fn velvet_startup_wait_ms(
    elapsed_ms: i64,
    since_ready_ms: i64,
    better_pending: i32,
    ready: bool,
) -> i64 {
    playback::startup_wait_ms(elapsed_ms, since_ready_ms, better_pending, ready)
}

#[no_mangle]
pub extern "C" fn velvet_failover(
    now: i64,
    start: i64,
    progress: i64,
    retry: i64,
    established: bool,
    fast_startup: bool,
) -> bool {
    playback::should_failover(now, start, progress, retry, established, fast_startup)
}
#[no_mangle]
pub extern "C" fn velvet_completed(position: i64, duration: i64) -> bool {
    playback::completed(position, duration)
}
#[no_mangle]
pub extern "C" fn velvet_rebuffer(
    buffering: bool,
    eligible: bool,
    played: bool,
    seeking: bool,
) -> bool {
    playback::count_rebuffer(buffering, eligible, played, seeking)
}
#[no_mangle]
pub extern "C" fn velvet_display(
    dv: bool,
    pq: bool,
    hlg: bool,
    screen_dv: bool,
    screen_pq: bool,
    screen_hlg: bool,
) -> bool {
    playback::display_supports(dv, pq, hlg, screen_dv, screen_pq, screen_hlg)
}

/// # Safety
/// Host is a borrowed, immutable byte string of the specified length.
#[no_mangle]
pub unsafe extern "C" fn velvet_local_origin(host: *const c_char, len: usize) -> bool {
    unsafe { playback::local_origin(&text(host, len)) }
}

#[no_mangle]
pub extern "C" fn velvet_accept_update(incoming: i64, local: i64) -> bool {
    playback::accept_update(incoming, local)
}
#[no_mangle]
pub extern "C" fn velvet_allow_switch(
    established: bool,
    attempts: i32,
    maximum: i32,
    has_candidate: bool,
) -> bool {
    playback::allow_switch(established, attempts, maximum, has_candidate)
}
#[no_mangle]
pub extern "C" fn velvet_handoff_position(
    position: i64,
    target: i64,
    playing: bool,
    seeking: bool,
) -> bool {
    playback::handoff_position(position, target, playing, seeking)
}
