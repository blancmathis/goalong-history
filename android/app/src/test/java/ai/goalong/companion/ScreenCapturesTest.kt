package ai.goalong.companion

import ai.goalong.companion.data.ChangeStatus
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.LinkedDevice
import ai.goalong.companion.data.MacStatus
import ai.goalong.companion.data.PairLink
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.Protection
import ai.goalong.companion.data.RequestKind
import ai.goalong.companion.data.WeeklyRange
import ai.goalong.companion.ui.AppViewModel
import ai.goalong.companion.ui.ChangeFormState
import ai.goalong.companion.ui.ChangeScreen
import ai.goalong.companion.ui.ChangeText
import ai.goalong.companion.ui.ChangeTicket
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

    private fun render(state: UiState, dark: Boolean = false, form: ChangeFormState? = null) {
        compose.setContent { GoalongTheme(dark = dark) { GoalongContent(state, vm, onScan = {}, changeForm = form) } }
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

    // ---- Lot N : demander une modification d’une liste, et suivre la demande ----

    private val gamesRange = "9a000000-0000-4000-8000-000000000501"

    /**
     * « Jeux » : protégée par mot de passe, pas de blocage en cours. L’affaiblir se valide sur le Mac.
     * removed : la plage du week-end vient d’être retirée (demande acceptée).
     */
    private fun changeState(tab: Tab = Tab.LIMITS, listId: String? = "l5", removed: Boolean = false, quota: Long = 2700): UiState {
        val base = linkedState(tab)
        val games = GoalongJson.listToday(JSONObject("""
            {"id":"l5","name":"Jeux","mode":"block","protection":"password","activeNow":false,
             "nextRange":{"start":"${at(20, 0)}","end":"${at(21, 0)}"},
             "quota":{"limitSeconds":$quota,"usedSecondsTotal":600,"remainingSeconds":${quota - 600}}}
        """))
        val weekend = WeeklyRange(listOf(6, 7), "10:00", "12:00", Protection.PASSWORD, gamesRange)
        val evening = WeeklyRange(listOf(3), "20:00", "21:00", Protection.NONE, "9a000000-0000-4000-8000-000000000502")
        val lists = base.blockLists.map { l ->
            l.copy(ranges = l.ranges.mapIndexed { i, r -> r.copy(id = "9a000000-0000-4000-8000-0000000000" + l.id.last() + i, protection = r.protection ?: l.protection) })
        } + base.blockLists.first().copy(
            id = "l5", name = "Jeux", protection = Protection.PASSWORD, ranges = if (removed) listOf(evening) else listOf(weekend, evening),
            apps = listOf("com.valvesoftware.steam"), sites = emptyList(), quotaSecondsPerDay = quota,
        )
        val name = lists.firstOrNull { it.id == listId }?.name
        return base.copy(
            today = base.today!!.copy(lists = base.today!!.lists + games),
            blockLists = lists,
            change = if (listId != null && name != null) ChangeScreen(listId, name) else null,
        )
    }

    private fun ticket(status: String, summary: String = "Retirer la plage week-end · 10:00–12:00", asked: Boolean = true, message: String? = null, cancelled: Boolean = false) =
        ChangeTicket(
            listId = "l5", listName = "Jeux", summary = summary, requestId = "7B0D8024-4D51-4EC6-B43A-D6ED6C843FBC", status = status,
            deadlineMillis = if (status == ChangeStatus.PENDING) System.currentTimeMillis() + 272_000 else null,
            message = message, askedOnMac = asked, cancelled = cancelled,
        )

    private fun count(value: String) = compose.onAllNodesWithText(value, substring = true).fetchSemanticsNodes().size

    @Test fun limitesOuvrentLaDemande() {
        render(changeState(listId = null))
        // Chaque limite dont le détail est connu ouvre « Demander une modification ».
        assertTrue(count("Demander une modification") >= 1)
        compose.onNodeWithText("Sans mot de passe : modifiez-la sur le Mac.").assertDoesNotExist()
    }

    @Test fun modification() {
        render(changeState())
        text("Limite « Jeux »")
        text("Ce qui renforce la limite est appliqué tout de suite.")
        text("il ne passe jamais par ce téléphone")
        text("week-end · 10:00–12:00")
        text("mer. · 20:00–21:00")
        assertTrue(count("Retirer") >= 2)
        compose.onNodeWithText("Ajouter une plage").assertHasClickAction()
        text("Temps permis par jour : 45 min.")
        text("C’est le quota actuel.")
        // Rien à régler tant que le quota proposé est le quota actuel.
        compose.onNodeWithText("Régler ce quota").assertIsNotEnabled()
        // Aucun champ de mot de passe sur cet écran.
        compose.onNodeWithText("Mot de passe Goalong").assertDoesNotExist()
        shot("50-modification")
    }

    @Test fun modificationAjouterUnePlage() {
        render(changeState(), form = ChangeFormState(addOpen = true, start = "0900", end = "1800", protection = Protection.PASSWORD))
        text("Nouvelle plage")
        text("lun.–ven. · 09:00–18:00. Une plage en plus renforce la limite : elle est ajoutée tout de suite.")
        text("Elle ne se retirera qu’avec votre mot de passe, sur le Mac.")
        compose.onNodeWithText("Ajouter la plage").assertHasClickAction()
        shot("51-modification-ajouter-une-plage")
    }

    @Test fun modificationAjouterUnePlageIncomplete() {
        render(changeState(), form = ChangeFormState(addOpen = true, days = emptySet(), start = "09"))
        text("Choisissez au moins un jour.")
        compose.onNodeWithText("Ajouter la plage").assertIsNotEnabled()
    }

    @Test fun modificationRetirerUnePlage() {
        render(changeState(), form = ChangeFormState(removing = gamesRange))
        text("Retirer cette plage affaiblit la limite : vous validerez sur votre Mac, avec votre mot de passe.")
        compose.onNodeWithText("Demander le retrait").assertHasClickAction()
        compose.onNodeWithText("Garder la plage").assertHasClickAction()
        shot("52-modification-retirer-une-plage")
    }

    @Test fun modificationQuota() {
        render(changeState(), form = ChangeFormState(quotaMinutes = 60))
        text("Plus de temps permis : la limite est affaiblie, vous validerez sur votre Mac, avec votre mot de passe.")
        compose.onNodeWithText("Demander ce quota").assertHasClickAction()
        shot("53-modification-quota")
    }

    @Test fun modificationEnAttente() {
        compose.mainClock.autoAdvance = false
        render(changeState().copy(ticket = ticket(ChangeStatus.PENDING)))
        text("En attente sur votre Mac")
        text("« Jeux » · Retirer la plage week-end · 10:00–12:00")
        text("Validez sur votre Mac")
        text("Rien ne change avant.")
        text("Encore 4\u00A0min")
        compose.onNodeWithText("Annuler la demande").assertHasClickAction()
        // Une demande à la fois : le reste attend.
        compose.onNodeWithText("Ajouter une plage").assertIsNotEnabled()
        shot("54-modification-en-attente")
    }

    @Test fun modificationEnAttenteSombre() {
        compose.mainClock.autoAdvance = false
        render(changeState().copy(ticket = ticket(ChangeStatus.PENDING)), dark = true)
        shot("55-modification-en-attente-sombre")
    }

    @Test fun modificationAcceptee() {
        render(changeState(removed = true).copy(ticket = ticket(ChangeStatus.APPLIED)))
        text("Acceptée sur votre Mac")
        text("La limite est modifiée.")
        compose.onNodeWithText("OK").assertHasClickAction()
        assertTrue(count("week-end · 10:00–12:00") == 1)
        shot("56-modification-acceptee")
    }

    @Test fun modificationRefusee() {
        render(changeState().copy(ticket = ticket(ChangeStatus.DECLINED, message = "Refusé sur le Mac. Rien n’a changé.")))
        text("Refusée sur votre Mac")
        text("Refusé sur le Mac. Rien n’a changé.")
        shot("57-modification-refusee")
    }

    @Test fun modificationExpiree() {
        render(changeState().copy(ticket = ticket(ChangeStatus.EXPIRED, message = "Pas de réponse sur le Mac à temps. Rien n’a changé.")))
        text("Demande expirée")
        text("Pas de réponse sur le Mac à temps. Rien n’a changé.")
        shot("58-modification-expiree")
    }

    @Test fun modificationAnnulee() {
        render(changeState().copy(ticket = ticket(ChangeStatus.EXPIRED, message = "Demande annulée depuis le téléphone. Rien n’a changé.", cancelled = true)))
        // Le titre dit « annulée », pas « expirée » ; le texte du Mac suit.
        compose.onNodeWithText("Demande annulée").assertExists()
        text("Demande annulée depuis le téléphone. Rien n’a changé.")
        shot("59-modification-annulee")
    }

    @Test fun modificationAppliqueeToutDeSuite() {
        render(changeState(quota = 1800).copy(ticket = ticket(ChangeStatus.APPLIED, summary = "Quota du jour : 30 min au lieu de 45 min", asked = false)))
        text("Appliquée tout de suite")
        text("Rien à valider sur le Mac.")
        text("Temps permis par jour : 30 min.")
        shot("60-modification-appliquee-tout-de-suite")
    }

    @Test fun modificationNonAppliquee() {
        val message = "La liste a changé sur le Mac pendant la demande. Rien n’a été appliqué : relisez la liste, puis redemandez."
        render(changeState().copy(ticket = ticket(ChangeStatus.FAILED, message = message)))
        text("Acceptée, mais pas appliquée")
        text(message)
        shot("61-modification-non-appliquee")
    }

    @Test fun modificationRefus403() {
        // Blocage en cours : la liste ne s’affaiblit pas par ce chemin. Le Mac le dit, rien ne s’ouvre.
        val base = changeState(listId = "l1")
        val refusal = "« Réseaux sociaux » ne s’affaiblit pas par une demande : plage « Verrouillé » ou « Difficile », blocage en cours ou programme verrouillé. Rien n’a changé."
        render(base.copy(change = base.change!!.copy(error = refusal)))
        text("Limite « Réseaux sociaux »")
        text(refusal)
        assertTrue(base.ticket == null)
        shot("62-modification-refus-403")
    }

    @Test fun modificationPendantUnBlocage() {
        // Dit avant toute demande : pendant le blocage, seul ce qui renforce passe.
        render(changeState(listId = "l1"))
        text(ChangeText.BLOCKING_NOTE)
        compose.onNodeWithText("Ajouter une plage").assertHasClickAction()
        shot("68-modification-pendant-un-blocage")
    }

    @Test fun modificationListeVerrouillee() {
        // Plage « Verrouillé » : rien ne se retire, plus de temps permis ne se demande pas ; renforcer reste possible.
        render(changeState(listId = "l2"), form = ChangeFormState(quotaMinutes = 30))
        text("Limite « Sas de nuit »")
        text(ChangeText.LOCKED_NOTE)
        assertTrue(count("Retirer") == 0)
        text("impossible par une demande, elle a une plage verrouillée")
        compose.onNodeWithText("Régler ce quota").assertIsNotEnabled()
        compose.onNodeWithText("Ajouter une plage").assertHasClickAction()
        shot("69-modification-liste-verrouillee")
    }

    @Test fun modificationAttente429() {
        compose.mainClock.autoAdvance = false
        val base = changeState()
        val refusal = "Une autre demande est ouverte sur le Mac, ou une demande vient d’être refusée. Réessayez après l’attente."
        render(base.copy(change = base.change!!.copy(error = refusal), changeRetryAtMillis = System.currentTimeMillis() + 52_000))
        text(refusal)
        text("Réessayez dans 5")
        text("Ce qui renforce la limite passe sans attendre.")
        // L’attente ne bloque pas ce qui renforce.
        compose.onNodeWithText("Ajouter une plage").assertHasClickAction()
        shot("63-modification-attente-429")
    }

    @Test fun modificationMacInjoignablePendantLAttente() {
        compose.mainClock.autoAdvance = false
        render(changeState().copy(ticket = ticket(ChangeStatus.PENDING).copy(readError = "Mac injoignable.")))
        text("Mac injoignable. Nouvelle lecture dans un instant.")
        shot("64-modification-en-attente-mac-injoignable")
    }

    @Test fun limitesDemandeEnAttente() {
        compose.mainClock.autoAdvance = false
        render(changeState(listId = null).copy(ticket = ticket(ChangeStatus.PENDING)))
        // Écran quitté : la demande reste visible en haut de « Limites », avec « Annuler la demande ».
        text("En attente sur votre Mac")
        compose.onNodeWithText("Annuler la demande").assertHasClickAction()
        shot("65-limites-demande-en-attente")
    }

    @Test fun limitesDemandeRefusee() {
        render(changeState(listId = null).copy(ticket = ticket(ChangeStatus.DECLINED, message = "Refusé sur le Mac. Rien n’a changé.")))
        text("Refusée sur votre Mac")
        compose.onNodeWithText("OK").assertHasClickAction()
        shot("66-limites-demande-refusee")
    }

    @Test fun modificationSombre() { render(changeState(), dark = true, form = ChangeFormState(addOpen = true, start = "2230", end = "0700")); shot("67-modification-sombre") }

    @Test fun relierTailscaleCoupe() {
        render(UiState(pairError = LinkGate.VPN_OFF_MESSAGE))
        shot("24-relier-tailscale-coupe")
    }
}
