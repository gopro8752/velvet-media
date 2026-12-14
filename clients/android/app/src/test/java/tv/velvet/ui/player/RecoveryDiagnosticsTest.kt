package tv.velvet.ui.player

import org.junit.Assert.*
import org.junit.Test
import tv.velvet.data.streams.ExactRecoveryState

class RecoveryDiagnosticsTest {
    @Test fun indexedVerifiedTimeIsShownWithoutExposingRawServerStatus() {
        val text = recoveryDiagnosticText(ExactRecoveryState(enabled = true,
            status = "unexpected private upstream detail", verifiedAheadSeconds = 45.125))
        assertEquals("Monitoring\n45.1 s verified ahead", text)
        assertFalse(text.contains("private"))
    }

    @Test fun checkingAndDisabledStatesAreDistinct() {
        assertEquals("Waiting for recovery status from the backend.", recoveryDiagnosticText(null))
        assertEquals("Read-ahead is disabled on this backend.", recoveryDiagnosticText(ExactRecoveryState()))
        assertEquals("Checking ahead\nVerified time unavailable.", recoveryDiagnosticText(
            ExactRecoveryState(enabled = true, status = "checking")))
        assertEquals("Ahead verified\n60.0 s verified ahead", recoveryDiagnosticText(
            ExactRecoveryState(enabled = true, status = "verified", verifiedAheadSeconds = 60.0)))
    }

    @Test fun unknownOrInvalidTimeNeverLooksLikeVerifiedPlayback() {
        for (seconds in listOf(null, -1.0, Double.NaN, Double.POSITIVE_INFINITY)) {
            val text = recoveryDiagnosticText(ExactRecoveryState(enabled = true, status = "verified", verifiedAheadSeconds = seconds))
            assertTrue(text.contains("Verified time unavailable"))
            assertFalse(text.contains("Ahead verified"))
        }
    }
}
