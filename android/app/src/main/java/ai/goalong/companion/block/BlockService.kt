package ai.goalong.companion.block

import ai.goalong.companion.data.BlockDecision
import ai.goalong.companion.data.BlockRules
import ai.goalong.companion.data.GuardSnapshot
import ai.goalong.companion.data.PairingStore
import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import java.lang.ref.WeakReference

/**
 * Service d’accessibilité de Goalong (lot Q). Il lit une seule chose : le nom du paquet de l’app qui passe au
 * premier plan (évènement « fenêtre changée »). Jamais le contenu de l’écran (canRetrieveWindowContent=false),
 * jamais de frappe, rien n’est envoyé. Si l’app est couverte par une liste du Mac à cette heure, il ouvre
 * l’écran de blocage par-dessus.
 */
class BlockService : AccessibilityService() {
    private val main = Handler(Looper.getMainLooper())
    private var foreground: String? = null
    private var lastShown: String? = null
    private var lastShownAt = 0L
    private var snapshot: GuardSnapshot? = null
    private var essentials: Set<String> = BlockRules.ESSENTIALS
    private var ignored: Set<String> = emptySet()
    private var usageCache: Pair<Long, Map<String, Long?>> = 0L to emptyMap()

    private val tick = object : Runnable {
        override fun run() {
            evaluate(fromTick = true)
            main.postDelayed(this, TICK_MILLIS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        reload()
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        current = WeakReference(this)
        reload()
        main.postDelayed(tick, TICK_MILLIS)
    }

    override fun onDestroy() {
        main.removeCallbacks(tick)
        if (current?.get() === this) current = null
        super.onDestroy()
    }

    override fun onInterrupt() = Unit

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString() ?: return
        // Clavier, barre d’état, volet : passent devant l’app sans la remplacer.
        if (pkg in ignored) return
        foreground = pkg
        evaluate(fromTick = false)
    }

    /** Règles relues (lecture du Mac, réglage changé). */
    private fun reload() {
        snapshot = GuardStore(this).snapshot
        essentials = GuardEnv.essentials(this)
        ignored = GuardEnv.imePackages(this) + setOf("com.android.systemui")
        usageCache = 0L to emptyMap()
    }

    private fun evaluate(fromTick: Boolean) {
        val pkg = foreground ?: return
        if (pkg == packageName) return
        val decision = decideNow(pkg) ?: run { lastShown = null; return }
        // Écran déjà montré pour cette app il y a moins de 2 s : pas de nouvelle ouverture (évènements en rafale).
        val now = SystemClock.elapsedRealtime()
        if (lastShown == pkg && now - lastShownAt < 2_000) return
        lastShown = pkg
        lastShownAt = now
        show(pkg, decision)
    }

    private fun decideNow(pkg: String): BlockDecision? {
        if (!GuardStore(this).enabled) return null
        val pairing = PairingStore(this)
        if (!pairing.paired || pairing.revoked) return null
        if (GuardEnv.folioActive(this)) return null
        val now = System.currentTimeMillis()
        return BlockRules.decide(snapshot, pkg, now, essentials) { l -> localUsed(l.packages, now) }
    }

    /** Temps local d’une liste à quota : relu au plus toutes les 30 s (lecture des évènements d’usage). */
    private fun localUsed(packages: Set<String>, now: Long): Long? {
        val key = packages.sorted().joinToString(",")
        val (at, map) = usageCache
        if (now - at < 30_000 && map.containsKey(key)) return map[key]
        val value = GuardEnv.localUsed(this, packages, now)
        usageCache = (if (now - at < 30_000) at else now) to (if (now - at < 30_000) map else emptyMap()) + (key to value)
        return value
    }

    private fun show(pkg: String, d: BlockDecision) {
        val intent = BlockActivity.intent(this, pkg, d)
        runCatching { startActivity(intent) }
    }

    companion object {
        /** Une plage qui commence pendant qu’on est dans l’app : vue au plus tard 20 s après. */
        const val TICK_MILLIS = 20_000L

        @Volatile private var current: WeakReference<BlockService>? = null

        /** Appelé quand la lecture du Mac ou le réglage change : le service relit et regarde l’app en cours. */
        fun rulesChanged() {
            val s = current?.get() ?: return
            s.main.post { s.reload(); s.evaluate(fromTick = true) }
        }

        /** Décision pour une app, hors du service (écran de blocage qui se vérifie). */
        fun decide(context: android.content.Context, pkg: String): BlockDecision? {
            if (!GuardStore(context).enabled) return null
            val pairing = PairingStore(context)
            if (!pairing.paired || pairing.revoked || GuardEnv.folioActive(context)) return null
            val now = System.currentTimeMillis()
            return BlockRules.decide(GuardStore(context).snapshot, pkg, now, GuardEnv.essentials(context)) { l ->
                GuardEnv.localUsed(context, l.packages, now)
            }
        }

        fun homeIntent(): Intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
}
