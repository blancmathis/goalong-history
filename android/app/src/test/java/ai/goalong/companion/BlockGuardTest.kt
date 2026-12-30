package ai.goalong.companion

import ai.goalong.companion.block.BlockActivity
import ai.goalong.companion.block.BlockService
import ai.goalong.companion.block.GuardStore
import ai.goalong.companion.data.BlockDecision
import ai.goalong.companion.data.BlockReason
import ai.goalong.companion.data.GuardList
import ai.goalong.companion.data.GuardSnapshot
import ai.goalong.companion.data.ListMode
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.Protection
import ai.goalong.companion.data.WeeklyRange
import android.app.Application
import android.content.Intent
import android.view.accessibility.AccessibilityEvent
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.LocalDate
import java.time.ZoneId

/** Le service et l’écran de blocage sur un Android simulé (Robolectric) : qui est couvert, quand l’écran part. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class BlockGuardTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val tiktok = "com.zhiliaoapp.musically"

    /** Une liste qui bloque TikTok toute la journée, tous les jours. */
    private fun rules(paused: Long? = null) = GuardSnapshot(
        System.currentTimeMillis(), LocalDate.now().toString(), ZoneId.systemDefault().id,
        listOf(GuardList("l1", "Réseaux sociaux", ListMode.BLOCK, Protection.PASSWORD,
            listOf(WeeklyRange(listOf(1, 2, 3, 4, 5, 6, 7), "00:00", "00:00")), setOf(tiktok), pausedUntilMillis = paused)),
    )

    @Before fun linked() {
        PairingStore(app, PlainSealer).save(Pairing("100.101.102.103", 47731, "jeton", "mac-1", "Mac", "0.6.90", 0))
        GuardStore(app).snapshot = rules()
    }

    private fun event(pkg: String) = AccessibilityEvent(AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED).apply { packageName = pkg }

    @Test fun reglageCoupeParDefautRienNEstCouvert() {
        assertFalse(GuardStore(app).enabled)
        val service = Robolectric.setupService(BlockService::class.java)
        service.onAccessibilityEvent(event(tiktok))
        assertNull(shadowOf(app).nextStartedActivity)
    }

    @Test fun appDUneListeCouverteParLEcranDeBlocage() {
        GuardStore(app).enabled = true
        val service = Robolectric.setupService(BlockService::class.java)
        service.onAccessibilityEvent(event("com.android.chrome"))
        assertNull(shadowOf(app).nextStartedActivity)
        service.onAccessibilityEvent(event(tiktok))
        val started = shadowOf(app).nextStartedActivity
        assertEquals(BlockActivity::class.java.name, started.component?.className)
        assertEquals(tiktok, started.getStringExtra(BlockActivity.EXTRA_PACKAGE))
        assertEquals(Protection.PASSWORD, started.getStringExtra(BlockActivity.EXTRA_PROTECTION))
    }

    @Test fun liaisonRetireeSurLeMacPlusRienNEstCouvert() {
        GuardStore(app).enabled = true
        PairingStore(app, PlainSealer).revoked = true
        val service = Robolectric.setupService(BlockService::class.java)
        service.onAccessibilityEvent(event(tiktok))
        assertNull(shadowOf(app).nextStartedActivity)
    }

    private fun blockIntent() = BlockActivity.intent(app, tiktok, BlockDecision("l1", "Réseaux sociaux", ListMode.BLOCK, Protection.PASSWORD, BlockReason.RANGE, null))

    @Test fun retourFermeLAppEtRevientALAccueil() {
        GuardStore(app).enabled = true
        val activity = Robolectric.buildActivity(BlockActivity::class.java, blockIntent()).setup().get()
        assertFalse(activity.isFinishing)
        activity.onBackPressedDispatcher.onBackPressed()
        val home = shadowOf(activity).nextStartedActivity
        assertEquals(Intent.ACTION_MAIN, home.action)
        assertTrue(home.hasCategory(Intent.CATEGORY_HOME))
        assertTrue(activity.isFinishing)
    }

    @Test fun ecranPartSeulQuandLaListeEstEnPause() {
        GuardStore(app).enabled = true
        GuardStore(app).snapshot = rules(paused = System.currentTimeMillis() + 15 * 60_000L)
        val activity = Robolectric.buildActivity(BlockActivity::class.java, blockIntent()).setup().get()
        assertTrue(activity.isFinishing)
    }
}
