package tv.velvet

import org.junit.Assert.*
import org.junit.Test

class BuildIdentityTest {
    @Test fun exactRecoveryIsEnabledForEveryReleaseChannel() {
        assertTrue(BuildConfig.EXACT_RECOVERY)
    }

    @Test fun betaUsesSeparateInstallIdentity() {
        if (BuildConfig.RECOVERY_BETA) {
            assertEquals("tv.velvet.orbit.beta", BuildConfig.APPLICATION_ID)
            assertTrue(BuildConfig.VERSION_NAME.endsWith("-beta"))
        } else {
            assertEquals("tv.velvet.orbit", BuildConfig.APPLICATION_ID)
            assertFalse(BuildConfig.VERSION_NAME.endsWith("-beta"))
        }
    }
}
