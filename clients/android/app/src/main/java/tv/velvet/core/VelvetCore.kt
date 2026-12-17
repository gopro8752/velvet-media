package tv.velvet.core

/** Native playback policy, loaded identically by the player and JVM tests. */
internal object VelvetCore {
    init { System.loadLibrary("velvet_core") }

    external fun acceptUpdate(incoming: Long, local: Long): Boolean
    external fun allowSwitch(established: Boolean, attempts: Int, maximum: Int, hasCandidate: Boolean): Boolean
    external fun handoffPosition(position: Long, target: Long, playing: Boolean, seeking: Boolean): Boolean
    external fun rank(title: ByteArray, quality: ByteArray, preferred: ByteArray, readiness: Int): Int
    external fun startupWaitMs(elapsedMs: Long, sinceReadyMs: Long, betterPending: Int, ready: Boolean): Long
    external fun failover(nowMs: Long, startMs: Long, lastProgressMs: Long, retryUntilMs: Long, established: Boolean, fastStartup: Boolean): Boolean
    external fun completed(positionMs: Long, durationMs: Long): Boolean
    external fun rebuffer(buffering: Boolean, eligible: Boolean, played: Boolean, seeking: Boolean): Boolean
    external fun display(dv: Boolean, pq: Boolean, hlg: Boolean, screenDv: Boolean, screenPq: Boolean, screenHlg: Boolean): Boolean
    external fun localOrigin(host: ByteArray): Boolean
    external fun validPath(path: ByteArray): Boolean
}
