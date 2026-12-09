package ai.goalong.companion

import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.data.LinkGate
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
import ai.goalong.companion.ui.UnpairPanel
import android.app.Application
import android.graphics.Bitmap
import ai.goalong.companion.ui.RequestPasswordPanel
import android.graphics.Canvas
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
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
 * Rend chaque écran avec des données réalistes et l’enregistre en PNG (rendu natif Robolectric, taille Pixel).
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
           "items":[{"id":"a1","title":"Relire le diff Android","project":"Goalong","estimateMinutes":45,"status":"open","nextAction":"Ouvrir les captures","doneWhen":"Revue écrite"},
                    {"id":"a2","title":"Répondre à Florent","estimateMinutes":15,"status":"done"},
                    {"id":"a3","title":"Préparer la démo","project":"Goalong","estimateMinutes":60,"status":"open"},
                    {"id":"a4","title":"Ranger les reçus","status":"moved","toDay":"2026-12-10"}],
           "agenda":[
             {"id":"s1","title":"Travail profond : liaison","start":"09:00","end":"11:00","state":"done","fixed":false},
             {"id":"s2","title":"Relire le diff Android","start":"14:00","end":"15:30","state":"active","fixed":false,"itemId":"a1"},
             {"id":"s3","title":"Sport","start":"18:00","end":"19:00","state":"planned","fixed":true}],
           "processes":[{"id":"p1","title":"Lot A : liaison Mac","project":"Goalong","status":"running"},
                        {"id":"p2","title":"Lot B : app Android","project":"Goalong","status":"waitingForYou","question":"Installer l’APK sur le Pixel ?"}]}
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

    private fun text(value: String) = compose.onNodeWithText(value, substring = true).assertExists()

    private fun panel(base: UiState, dialog: RequestDialog, password: String, dark: Boolean = false) {
        // Compte à rebours : l’horloge de test n’avance pas toute seule (sinon l’attente ne finit pas).
        compose.mainClock.autoAdvance = dialog.retryAtMillis == null
        compose.setContent {
            GoalongTheme(dark = dark) {
                Box {
                    GoalongContent(base, vm, onScan = {})
                    RequestPasswordPanel(dialog, vm, initialPassword = password)
                }
            }
        }
    }

    @Test fun relier() {
        render(UiState())
        text("Exemple : 100.x.y.z")
        text("Si Tailscale est coupé, rien ne part de ce téléphone")
        compose.onNodeWithText("47731", substring = true).assertDoesNotExist()
        shot("01-relier")
    }

    @Test fun relierConfirmer() {
        render(UiState(pendingLink = PairLink("100.111.37.125", 47731, "K7MQ4XRT", "MacBook de Mathis")))
        shot("02-relier-confirmer")
    }

    @Test fun relierErreur() {
        // Cas réel (journal du contrat) : 401 notPaired + essais restants.
        render(UiState(pairError = GoalongJson.defaultMessage("notPaired") + " Essais restants : 4."))
        shot("03-relier-erreur")
    }

    @Test fun aujourdhui() {
        render(linkedState(Tab.TODAY))
        text("Mis à jour il y a 1 min")
        compose.onNodeWithText("Voir les limites").assertHasClickAction()
        // Le plan en deux lignes sous les limites ; le détail est dans l'onglet.
        text("14:00 · Relire le diff Android")
        text("1 action faite sur 3 · 1 processus vous attend")
        compose.onNodeWithText("Voir le plan").assertHasClickAction()
        shot("04-aujourdhui")
    }

    @Test fun limites() {
        render(linkedState(Tab.LIMITS))
        // La protection a sa ligne ; « verrouillée » n’est écrit qu’une fois par limite.
        text("Autorise seulement quelques apps et sites")
        text("Bloque tous les sites")
        compose.onNodeWithText("tous les sites").assertDoesNotExist()
        assertTrue(compose.onAllNodesWithText("· verrouillée", substring = true).fetchSemanticsNodes().isEmpty())
        shot("05-limites")
    }

    @Test fun pauseMotDePasse() {
        val base = linkedState(Tab.LIMITS)
        val dialog = RequestDialog(base.today!!.lists.first(), RequestKind.PAUSE_15, error = "Mot de passe incorrect. Essais restants : 4.")
        panel(base, dialog, "Test123")
        text("Mot de passe incorrect. Essais restants : 4.")
        // Un seul message d’erreur : l’aide sur les majuscules se tait quand le Mac a répondu.
        compose.onNodeWithText("majuscules", substring = true).assertDoesNotExist()
        shot("06-pause-mot-de-passe")
    }

    @Test fun aFaire() {
        render(linkedState(Tab.PLAN))
        text("Lecture seule")
        // Reportée : hors du compte. La plage active et son action : une seule ligne, dans « En cours ».
        text("1 action faite sur 3")
        text("En cours · 3")
        text("Aujourd’hui · 2")
        assertTrue(compose.onAllNodesWithText("Relire le diff Android").fetchSemanticsNodes().size == 1)
        text("Attend votre réponse")
        shot("07-a-faire")
        // Rien ne se coche ni ne s’ouvre : aucune ligne du plan n’est cliquable.
        compose.onNodeWithText("Relire le diff Android").assertHasNoClickAction()
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Le plan se modifie dans Goalong sur le Mac", substring = true))
        text("Faites · 2")
        text("Reportées ou abandonnées · 1")
        shot("30-a-faire-suite")
    }

    @Test fun aFaireMacInjoignable() {
        // Le plan lu avant reste affiché, grisé ; le bandeau dit de quand il date.
        render(linkedState(Tab.PLAN).copy(error = "Mac injoignable.", errorCode = "unreachable"))
        text("Mac injoignable. Dernières données : il y a 1 min.")
        text("En cours · 3")
        shot("31-a-faire-mac-injoignable")
    }

    @Test fun aFaireMacInjoignableSansDonnees() {
        // Premier lancement sans réponse du Mac : rien à montrer, et on le dit.
        render(UiState(pairing = pairing, tab = Tab.PLAN, error = "Mac injoignable.", errorCode = "unreachable"))
        text("Mac injoignable.")
        text("Les données arriveront dès que le Mac répondra")
        compose.onNodeWithText("Pas de plan", substring = true).assertDoesNotExist()
        shot("32-a-faire-mac-injoignable-sans-donnees")
    }

    @Test fun aFaireToutEstFait() {
        val plan = GoalongJson.plan(JSONObject("""
          {"day":"$day","intention":"Finir la liaison téléphone",
           "items":[{"id":"a1","title":"Relire le diff Android","project":"Goalong","estimateMinutes":45,"status":"done"},
                    {"id":"a2","title":"Répondre à Florent","estimateMinutes":15,"status":"done"}],
           "agenda":[{"id":"s1","title":"Travail profond","start":"09:00","end":"11:00","state":"done","fixed":false,"itemId":"a1"}],
           "processes":[]}
        """))
        render(linkedState(Tab.PLAN).copy(plan = plan))
        text("2 actions faites sur 2")
        text("Tout est fait pour aujourd’hui.")
        shot("33-a-faire-tout-est-fait")
    }

    @Test fun aFairePlanIllisible() {
        // Le reste a été lu, pas le plan : pas de bandeau commun, le message est dans l’onglet.
        render(linkedState(Tab.PLAN).copy(planError = "Réponse illisible du Mac."))
        text("Le plan n’a pas pu être lu.")
        text("Ce qui suit date de la lecture d’avant.")
        shot("34-a-faire-plan-illisible")
    }

    @Test fun planAbsentSombre() {
        render(linkedState(Tab.PLAN).copy(plan = null, planLoaded = true), dark = true)
        shot("35-plan-absent-sombre")
    }

    @Test fun reglages() { render(linkedState(Tab.SETTINGS)); text("Dernier contact"); shot("08-reglages") }

    @Test fun retireSurLeMac() {
        render(linkedState(Tab.TODAY).copy(revoked = true, error = GoalongJson.defaultMessage("unauthorized"), errorCode = "unauthorized"))
        // Une seule étape, et les anciennes données ne sont plus montrées comme actuelles.
        compose.onNodeWithText("Relier à nouveau").assertHasClickAction()
        compose.onNodeWithText("Par appareil").assertDoesNotExist()
        shot("09-retire-sur-le-mac")
    }

    @Test fun macInjoignable() {
        render(linkedState(Tab.TODAY).copy(error = "Mac injoignable.", errorCode = "unreachable"))
        text("Mac injoignable. Dernières données : il y a 1 min.")
        compose.onNodeWithText("Pourquoi ?").assertHasClickAction()
        compose.onNodeWithText("Réessayer").assertHasClickAction()
        shot("10-mac-injoignable")
    }

    @Test fun limitesSombre() { render(linkedState(Tab.LIMITS), dark = true); shot("11-limites-sombre") }

    @Test fun aujourdhuiSombre() { render(linkedState(Tab.TODAY), dark = true); shot("12-aujourdhui-sombre") }

    @Test fun liaisonCoupeeSurLeMac503() {
        render(linkedState(Tab.LIMITS).copy(error = GoalongJson.defaultMessage("disabled"), errorCode = "disabled"))
        text("La liaison téléphone est coupée sur le Mac.")
        shot("13-liaison-coupee-503")
    }

    @Test fun tropDEssais429() {
        val base = linkedState(Tab.LIMITS)
        val dialog = RequestDialog(
            base.today!!.lists.first(), RequestKind.PAUSE_5,
            error = GoalongJson.defaultMessage("throttled"), retryAtMillis = System.currentTimeMillis() + 42_000,
        )
        panel(base, dialog, "test123")
        text("Réessayez dans 4")
        text("\u00A0s.")
        compose.onNodeWithText("Valider").assertIsNotEnabled()
        shot("14-trop-d-essais-429")
    }

    @Test fun planAbsent() {
        render(linkedState(Tab.PLAN).copy(plan = null, planLoaded = true))
        text("Pas de plan pour aujourd’hui")
        text("rien ne se crée depuis le téléphone")
        shot("15-plan-absent")
    }

    @Test fun accesUsageNonDonne() {
        render(linkedState(Tab.SETTINGS).copy(usageAccess = false, lastUploadMillis = 0))
        text("Rien n’est envoyé pour l’instant")
        compose.onNodeWithText("Donner l’accès").assertHasClickAction()
        shot("16-acces-usage-non-donne")
    }

    @Test fun aucunAppareil() {
        val base = linkedState(Tab.TODAY)
        render(base.copy(today = base.today!!.copy(devices = emptyList(), totalActiveSeconds = 0)))
        text("Aucun usage de téléphone reçu aujourd’hui")
        shot("17-aucun-appareil")
    }

    @Test fun tailscaleCoupe() {
        render(linkedState(Tab.TODAY).copy(error = LinkGate.VPN_OFF_MESSAGE, errorCode = LinkGate.VPN_OFF))
        text("Tailscale est coupé sur ce téléphone.")
        shot("18-tailscale-coupe")
    }

    @Test fun tropDeDemandes429() {
        compose.mainClock.autoAdvance = false
        render(
            linkedState(Tab.TODAY).copy(
                error = GoalongJson.defaultMessage("throttled"), errorCode = "throttled",
                errorRetryAtMillis = System.currentTimeMillis() + 30_000,
            ),
        )
        text("Réessayez dans ")
        compose.onNodeWithText("Réessayer").assertIsNotEnabled()
        shot("19-trop-de-demandes-429")
    }

    @Test fun relierSombre() { render(UiState(), dark = true); shot("20-relier-sombre") }

    @Test fun aFaireSombre() { render(linkedState(Tab.PLAN), dark = true); shot("21-a-faire-sombre") }

    @Test fun reglagesSombre() { render(linkedState(Tab.SETTINGS), dark = true); shot("22-reglages-sombre") }

    @Test fun pauseMotDePasseSombre() {
        val base = linkedState(Tab.LIMITS)
        panel(base, RequestDialog(base.today!!.lists.first(), RequestKind.PAUSE_15), "", dark = true)
        text("Attention aux majuscules")
        shot("23-pause-mot-de-passe-sombre")
    }

    @Test fun cinqMotsDePasseFaux24h() {
        // Journal 05:26Z : 5 mots de passe faux par 24 h et par appareil, puis attente jusqu’à 24 h.
        val base = linkedState(Tab.LIMITS)
        val retryAt = System.currentTimeMillis() + 86_280_000L
        val dialog = RequestDialog(base.today!!.lists.first(), RequestKind.PAUSE_15, error = AppViewModel.THROTTLED_TEXT, retryAtMillis = retryAt)
        panel(base.copy(requestRetryAtMillis = retryAt), dialog, "test123")
        text("Même le bon mot de passe doit attendre.")
        // L’attente est écrite dans le dialogue et sur la liste derrière lui.
        assertTrue(compose.onAllNodesWithText("Réessayez dans 23\u00A0h\u00A058 (demain ", substring = true).fetchSemanticsNodes().size >= 2)
        compose.onNodeWithText("Valider").assertIsNotEnabled()
        shot("25-cinq-mots-de-passe-faux-24h")
    }

    @Test fun limitesEnAttente() {
        compose.mainClock.autoAdvance = false
        render(linkedState(Tab.LIMITS).copy(requestRetryAtMillis = System.currentTimeMillis() + 86_280_000L))
        text("Trop de mots de passe faux. Réessayez dans 23\u00A0h\u00A058 (demain ")
        compose.onNodeWithText("Pause 5 min").assertIsNotEnabled()
        compose.onNodeWithText("Arrêter cette fois").assertIsNotEnabled()
        shot("26-limites-en-attente")
    }

    @Test fun retirerLaLiaison() {
        val base = linkedState(Tab.SETTINGS)
        compose.setContent { GoalongTheme { Box { GoalongContent(base, vm, onScan = {}); UnpairPanel(base.pairing!!.macName) } } }
        text("Retirer la liaison ?")
        text("Retirez-le aussi sur le Mac")
        shot("27-retirer-la-liaison")
    }

    @Test fun retirerLaLiaisonSombre() {
        val base = linkedState(Tab.SETTINGS)
        compose.setContent { GoalongTheme(dark = true) { Box { GoalongContent(base, vm, onScan = {}); UnpairPanel(base.pairing!!.macName) } } }
        text("Retirer la liaison ?")
        shot("28-retirer-la-liaison-sombre")
    }

    @Test fun macOccupe503() {
        render(linkedState(Tab.TODAY).copy(error = GoalongJson.defaultMessage(GoalongApi.BUSY), errorCode = GoalongApi.BUSY))
        text("Le Mac n’a pas répondu à temps. Dernières données : il y a 1 min.")
        compose.onNodeWithText("Réessayer").assertHasClickAction()
        shot("29-mac-occupe-503")
    }

    /** Lot K : une liste du téléphone (paquets Android) avec un quota, avis pas encore autorisés. */
    private fun noticeState(tab: Tab): UiState {
        val base = linkedState(tab)
        return base.copy(
            notificationsAllowed = false,
            blockLists = base.blockLists.map { if (it.id == "l1") it.copy(androidPackages = listOf("com.instagram.android")) else it },
        )
    }

    @Test fun aujourdhuiDemandeAvis() {
        render(noticeState(Tab.TODAY))
        text("Être prévenu sur ce téléphone ?")
        compose.onNodeWithText("Autoriser les avis").assertHasClickAction()
        compose.onNodeWithText("Plus tard").assertHasClickAction()
        shot("40-aujourdhui-demande-avis")
    }

    @Test fun aujourdhuiDemandeAvisSombre() { render(noticeState(Tab.TODAY), dark = true); shot("41-aujourdhui-demande-avis-sombre") }

    @Test fun aujourdhuiSansDemandeQuandEcartee() {
        render(noticeState(Tab.TODAY).copy(noticePromptDismissed = true))
        compose.onNodeWithText("Être prévenu sur ce téléphone ?").assertDoesNotExist()
    }

    @Test fun aujourdhuiSansDemandeQuandAutorise() {
        // Avis autorisés : la carte n’a plus de raison d’être.
        render(noticeState(Tab.TODAY).copy(notificationsAllowed = true))
        compose.onNodeWithText("Être prévenu sur ce téléphone ?").assertDoesNotExist()
    }

    @Test fun reglagesAvis() {
        render(noticeState(Tab.SETTINGS))
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Android n’affiche pas encore", substring = true))
        text("Avant une plage")
        text("Quota presque épuisé")
        compose.onNodeWithText("Autoriser").assertHasClickAction()
        shot("45-reglages-avis-a-autoriser")
    }

    @Test fun reglagesAvisSombre() {
        render(linkedState(Tab.SETTINGS).copy(quotaNotices = false), dark = true)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Un seul avis par plage", substring = true))
        shot("46-reglages-avis-sombre")
    }

    @Test fun relierTailscaleCoupe() {
        render(UiState(pairError = LinkGate.VPN_OFF_MESSAGE))
        shot("24-relier-tailscale-coupe")
    }
}
