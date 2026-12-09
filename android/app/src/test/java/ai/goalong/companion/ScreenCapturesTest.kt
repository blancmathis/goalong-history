package ai.goalong.companion

import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.data.LinkedDevice
import ai.goalong.companion.data.MacStatus
import ai.goalong.companion.data.PairLink
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.ui.AppViewModel
import ai.goalong.companion.ui.GoalongContent
import ai.goalong.companion.ui.GoalongTheme
import ai.goalong.companion.ui.RequestDialog
import ai.goalong.companion.ui.Tab
import ai.goalong.companion.ui.UiState
import android.app.Application
import android.graphics.Bitmap
import ai.goalong.companion.ui.RequestPasswordPanel
import android.graphics.Canvas
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.test.junit4.createAndroidComposeRule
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
import java.time.format.DateTimeFormatter

/**
 * Rend chaque écran avec des données réalistes et l'enregistre en PNG (rendu natif Robolectric, taille Pixel).
 * Sert aussi de test de fumée : un écran qui plante fait échouer le test.
 * Dossier : propriété goalong.captures.dir, sinon build/captures.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], qualifiers = "w412dp-h915dp-xxhdpi")
class ScreenCapturesTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val outDir = File(System.getProperty("goalong.captures.dir") ?: "build/captures").apply { mkdirs() }
    private val vm by lazy { AppViewModel(ApplicationProvider.getApplicationContext<Application>()) }

    private fun at(hour: Int, minute: Int = 0, plusDays: Long = 0): String =
        ZonedDateTime.now().plusDays(plusDays).withHour(hour).withMinute(minute).withSecond(0).withNano(0)
            .format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)

    private val day = ZonedDateTime.now().toLocalDate().toString()

    private val pairing = Pairing("100.111.37.125", 47731, "jeton", "mac-1", "MacBook de Mathis", "0.6.90", System.currentTimeMillis() - 86_400_000L)

    private fun linkedState(tab: Tab): UiState {
        val today = GoalongJson.today(JSONObject("""
          {"day":"$day","totalActiveSeconds":9900,
           "devices":[{"id":"4f1c2a8e-0000-4000-8000-000000000001","name":"Pixel 11","platform":"android","activeSeconds":7920,"asOf":"${at(14, 31)}"},
                      {"id":"7d2e9b10-0000-4000-8000-000000000002","name":"iPad","platform":"ios","activeSeconds":1980,"asOf":"${at(12, 10)}"}],
           "lists":[
             {"id":"l1","name":"Réseaux sociaux","mode":"block","protection":"password","activeNow":true,"activeUntil":"${at(18)}",
              "quota":{"limitSeconds":3600,"usedSecondsTotal":2100,"remainingSeconds":1500}},
             {"id":"l3","name":"Travail profond","mode":"allowOnly","protection":"password","activeNow":true,"activeUntil":"${at(16, 30)}",
              "pausedUntil":"${at(14, 47)}"},
             {"id":"l2","name":"Sas de nuit","mode":"block","protection":"locked","activeNow":false,
              "nextRange":{"start":"${at(22, 30)}","end":"${at(7, 0, 1)}"}},
             {"id":"l4","name":"Vidéo","mode":"block","protection":"none","activeNow":false,
              "quota":{"limitSeconds":1800,"usedSecondsTotal":900,"remainingSeconds":900}}]}
        """))
        val lists = GoalongJson.blockLists(JSONObject("""
          {"lists":[
            {"id":"l1","name":"Réseaux sociaux","mode":"block","protection":"password","ranges":[{"weekdays":[1,2,3,4,5],"start":"09:00","end":"18:00"}],
             "apps":["com.twitter.twitter-mac"],"sites":["x.com","*.instagram.com"],"quotaSecondsPerDay":3600},
            {"id":"l2","name":"Sas de nuit","mode":"block","protection":"locked","ranges":[{"weekdays":[1,2,3,4,5,6,7],"start":"22:30","end":"07:00","protection":"locked"}],"apps":[],"sites":["*"]},
            {"id":"l3","name":"Travail profond","mode":"allowOnly","protection":"password","ranges":[{"weekdays":[1,2,3,4],"start":"14:00","end":"16:30"}],
             "apps":["com.microsoft.VSCode","com.apple.Terminal"],"sites":["github.com"]},
            {"id":"l4","name":"Vidéo","mode":"block","protection":"none","ranges":[],"apps":[],"sites":["youtube.com","netflix.com"],"quotaSecondsPerDay":1800}]}
        """))
        val plan = GoalongJson.plan(JSONObject("""
          {"schema":1,"day":"$day","intention":"Finir la liaison téléphone",
           "items":[{"id":"a1","title":"Relire le diff Android","project":"Goalong","estimateMinutes":45,"status":"open","nextAction":"Ouvrir les captures"},
                    {"id":"a2","title":"Répondre à Florent","estimateMinutes":15,"status":"done"},
                    {"id":"a3","title":"Préparer la démo","project":"Goalong","estimateMinutes":60,"status":"open"},
                    {"id":"a4","title":"Ranger les reçus","status":"moved","toDay":"2026-12-10"}],
           "agenda":[
             {"id":"s1","title":"Travail profond : liaison","start":"09:00","end":"11:00","state":"done","fixed":false},
             {"id":"s2","title":"Relire le diff Android","start":"14:00","end":"15:30","state":"active","fixed":false},
             {"id":"s3","title":"Sport","start":"18:00","end":"19:00","state":"planned","fixed":true}],
           "processes":[{"id":"p1","title":"Lot A : liaison Mac","agent":"Claude","project":"Goalong","status":"running"},
                        {"id":"p2","title":"Lot B : app Android","agent":"Claude","project":"Goalong","status":"waitingForYou","question":"Installer l'APK sur le Pixel ?"}]}
        """))
        return UiState(
            pairing = pairing,
            tab = tab,
            status = MacStatus("MacBook de Mathis", "0.6.90", 1, at(14, 32), "Europe/Paris", LinkedDevice("d1", "Pixel 11", at(14, 31))),
            today = today,
            blockLists = lists,
            plan = plan,
            planLoaded = true,
            lastRefreshMillis = System.currentTimeMillis() - 60_000,
            usageEnabled = true,
            usageAccess = true,
            lastUploadMillis = System.currentTimeMillis() - 4 * 60_000,
        )
    }

    private fun render(state: UiState, dark: Boolean = false) {
        compose.setContent { GoalongTheme(dark = dark) { GoalongContent(state, vm, onScan = {}) } }
        compose.waitForIdle()
    }

    private fun save(name: String, bitmap: Bitmap) {
        val file = File(outDir, "$name.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        assertTrue(file.length() > 1000)
    }

    /** Dessine toute la fenêtre dans une image (rendu natif Robolectric ; pas de PixelCopy). */
    private fun shot(name: String) {
        compose.waitForIdle()
        val view = compose.activity.window.decorView
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(bitmap))
        save(name, bitmap)
    }

    @Test fun relier() { render(UiState()); shot("01-relier") }

    @Test fun relierConfirmer() {
        render(UiState(pendingLink = PairLink("100.111.37.125", 47731, "K7MQ4XRT", "MacBook de Mathis")))
        shot("02-relier-confirmer")
    }

    @Test fun relierErreur() {
        render(UiState(pairError = "Code refusé : il est faux ou a expiré (10 min). Crée un nouveau code sur le Mac."))
        shot("03-relier-erreur")
    }

    @Test fun aujourdhui() { render(linkedState(Tab.TODAY)); shot("04-aujourdhui") }

    @Test fun limites() { render(linkedState(Tab.LIMITS)); shot("05-limites") }

    @Test fun pauseMotDePasse() {
        val base = linkedState(Tab.LIMITS)
        val list = base.today!!.lists.first()
        val dialog = RequestDialog(list, RequestKind.PAUSE_15, error = "Mot de passe faux. Attention aux majuscules. Encore 4 essais.")
        compose.setContent {
            GoalongTheme {
                Box {
                    GoalongContent(base, vm, onScan = {})
                    RequestPasswordPanel(dialog, vm, initialPassword = "Test123")
                }
            }
        }
        shot("06-pause-mot-de-passe")
    }

    @Test fun aFaire() { render(linkedState(Tab.PLAN)); shot("07-a-faire") }

    @Test fun reglages() { render(linkedState(Tab.SETTINGS)); shot("08-reglages") }

    @Test fun retireSurLeMac() {
        render(linkedState(Tab.TODAY).copy(revoked = true))
        shot("09-retire-sur-le-mac")
    }

    @Test fun macInjoignable() {
        render(linkedState(Tab.TODAY).copy(error = "Mac injoignable. Vérifie Tailscale sur ce téléphone, que le Mac est allumé et que « Liaison téléphone » est activée dans Goalong."))
        shot("10-mac-injoignable")
    }

    @Test fun limitesSombre() { render(linkedState(Tab.LIMITS), dark = true); shot("11-limites-sombre") }

    @Test fun aujourdhuiSombre() { render(linkedState(Tab.TODAY), dark = true); shot("12-aujourdhui-sombre") }
}
