#pragma once
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
// Strings are borrowed for this call only. Lengths are bytes, not characters.
uint32_t velvet_rank(const char *title, size_t length, const char *quality, size_t qlength, const char *preferred, size_t plength, uint8_t readiness);
int64_t velvet_startup_wait_ms(int64_t elapsed_ms, int64_t since_ready_ms, int32_t better_pending, bool ready);
bool velvet_failover(int64_t now, int64_t start, int64_t progress, int64_t retry_until, bool established, bool fast_startup);
bool velvet_completed(int64_t position, int64_t duration);
bool velvet_rebuffer(bool buffering, bool eligible, bool played, bool seeking);
bool velvet_display(bool dv, bool pq, bool hlg, bool screen_dv, bool screen_pq, bool screen_hlg);
bool velvet_handoff(const char *path, size_t length);
bool velvet_local_origin(const char *host, size_t length);
bool velvet_accept_update(int64_t incoming, int64_t local);
bool velvet_allow_switch(bool established, int32_t attempts, int32_t maximum, bool has_candidate);
bool velvet_handoff_position(int64_t position, int64_t target, bool playing, bool seeking);
