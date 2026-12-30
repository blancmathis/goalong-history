package ai.goalong.companion

import ai.goalong.companion.data.BlockReason
import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.data.ListMode
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.Protection
import ai.goalong.companion.ui.AppViewModel
import ai.goalong.companion.ui.BlockInfo
import ai.goalong.companion.ui.BlockScreen
import ai.goalong.companion.ui.GoalongContent
import ai.goalong.companion.ui.GoalongTheme
import ai.goalong.companion.ui.GuardText
import ai.goalong.companion.ui.Tab
import ai.goalong.companion.ui.UiState
import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollToNode
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.time.ZonedDateTime

/** Captures du lot Q : écran de blocage et réglage « Bloquer sur ce téléphone » (70 à 79). */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], qualifiers = "w412dp-h915dp-xxhdpi")
class GuardCapturesTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val outDir = File(System.getProperty("goalong.captures.dir") ?: "build/captures").apply { mkdirs() }
    private val vm by lazy { AppViewModel(ApplicationProvider.getApplicationContext<Application>()) }
    private val now = ZonedDateTime.now().withHour(14).withMinute(10)
    private fun at(h: Int, plusDays: Long = 0) = now.plusDays(plusDays).withHour(h).withMinute(0).toInstant().toEpochMilli()

    private fun shot(name: String) {
        compose.waitForIdle()
        val view = compose.activity.window.decorView
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(bitmap))
        val file = File(outDir, "$name.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        assertTrue(file.length() > 1000)
    }

    private fun block(info: BlockInfo, dark: Boolean = false) {
        compose.setContent { GoalongTheme(dark = dark) { BlockScreen(info, onClose = {}, onAskMac = {}, nowMillis = now.toInstant().toEpochMilli()) } }
        compose.waitForIdle()
    }

    private val tiktok = BlockInfo("TikTok", "l1", "Réseaux sociaux", ListMode.BLOCK, Protection.PASSWORD, BlockReason.RANGE, at(18))

    @Test fun blocageMotDePasse() {
        block(tiktok)
        compose.onNodeWithText("TikTok est bloquée").assertExists()
        compose.onNodeWithText("Jusqu’à 18:00.").assertExists()
        compose.onNodeWithText("Fermer l’app").assertHasClickAction()
        compose.onNodeWithText("Demander sur le Mac").assertHasClickAction()
        shot("70-blocage-mot-de-passe")
    }

    @Test fun blocageVerrouille() {
        block(tiktok.copy(listName = "Sas de nuit", protection = Protection.LOCKED, untilMillis = at(7, 1)))
        compose.onNodeWithText("Jusqu’à demain 07:00.").assertExists()
        compose.onNodeWithText("Demander sur le Mac").assertDoesNotExist()
        shot("71-blocage-verrouille")
    }

    @Test fun blocageAutoriserSeulement() {
        block(BlockInfo("YouTube", "l3", "Travail profond", ListMode.ALLOW_ONLY, Protection.PASSWORD, BlockReason.RANGE, at(16)))
        compose.onNodeWithText("YouTube n’est pas permise en ce moment").assertExists()
        shot("72-blocage-autoriser-seulement")
    }

    @Test fun blocageQuotaEpuise() {
        block(BlockInfo("YouTube", "l4", "Vidéo", ListMode.BLOCK, Protection.NONE, BlockReason.QUOTA, at(0, 1)))
        compose.onNodeWithText("Le temps permis aujourd’hui est épuisé. Il revient demain.").assertExists()
        shot("73-blocage-quota-epuise")
    }

    @Test fun blocageSombre() { block(tiktok, dark = true); shot("74-blocage-sombre") }

    private val pairing = Pairing("100.101.102.103", 47731, "jeton", "mac-1", "MacBook de Mathis", "0.6.90", System.currentTimeMillis() - 86_400_000L)

    private val lists = GoalongJson.blockLists(JSONObject("""
      {"lists":[
        {"id":"l1","name":"Réseaux sociaux","mode":"block","protection":"password","ranges":[{"weekdays":[1,2,3,4,5],"start":"09:00","end":"18:00"}],
         "apps":[],"sites":["instagram.com"],"quotaSecondsPerDay":3600,"androidPackages":["com.instagram.android","com.zhiliaoapp.musically"]},
        {"id":"l2","name":"Sas de nuit","mode":"block","protection":"locked","ranges":[{"weekdays":[1,2,3,4,5,6,7],"start":"22:30","end":"07:00"}],
         "apps":[],"sites":["*"],"androidPackages":["com.google.android.youtube"]},
        {"id":"l5","name":"Apps Mac seulement","mode":"block","protection":"none","ranges":[],"apps":["com.apple.Music"],"sites":[]}]}
    """))

    private fun settings(state: UiState, dark: Boolean = false, usageAccess: Boolean = true) {
        val base = UiState(pairing = pairing, tab = Tab.SETTINGS, blockLists = lists, usageEnabled = true, usageAccess = true,
            lastUploadMillis = System.currentTimeMillis() - 4 * 60_000, lastRefreshMillis = System.currentTimeMillis() - 60_000)
        val s = base.copy(guardEnabled = state.guardEnabled, guardService = state.guardService, folioActive = state.folioActive, usageAccess = usageAccess)
        compose.setContent { GoalongTheme(dark = dark) { GoalongContent(s, vm, onScan = {}) } }
        compose.waitForIdle()
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(GuardText.TITLE))
        compose.waitForIdle()
    }

    @Test fun reglageCoupe() {
        settings(UiState())
        compose.onNodeWithText(GuardText.TITLE).assertExists()
        shot("75-reglage-blocage-coupe")
    }

    @Test fun reglageAccessibiliteADonner() {
        settings(UiState(guardEnabled = true))
        compose.onNodeWithText(GuardText.DISCLOSURE).assertExists()
        compose.onNodeWithText("Ouvrir Accessibilité").assertHasClickAction()
        shot("76-reglage-blocage-accessibilite")
    }

    @Test fun reglageActif() {
        settings(UiState(guardEnabled = true, guardService = true), usageAccess = false)
        compose.onNodeWithText(GuardText.active(2)).assertExists()
        compose.onNodeWithText(GuardText.QUOTA_WITHOUT_USAGE).assertExists()
        shot("77-reglage-blocage-actif")
    }

    @Test fun reglageFolio() {
        settings(UiState(guardEnabled = true, guardService = true, folioActive = true))
        compose.onNodeWithText(GuardText.FOLIO).assertExists()
        shot("78-reglage-blocage-folio")
    }

    @Test fun reglageSombre() { settings(UiState(guardEnabled = true), dark = true); shot("79-reglage-blocage-sombre") }
}
