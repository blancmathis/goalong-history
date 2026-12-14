package ai.goalong.companion.block

import ai.goalong.companion.MainActivity
import ai.goalong.companion.data.BlockDecision
import ai.goalong.companion.data.BlockReason
import ai.goalong.companion.ui.BlockInfo
import ai.goalong.companion.ui.BlockScreen
import ai.goalong.companion.ui.GoalongTheme
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.mutableStateOf

/**
 * Écran qui couvre une app bloquée. « Fermer l’app » ramène à l’écran d’accueil ; « Demander sur le Mac »
 * (liste « Mot de passe ») ouvre Goalong sur Limites, où le Mac vérifie le mot de passe. Il se ferme seul dès
 * que l’app n’est plus couverte (pause prise, plage finie).
 */
class BlockActivity : ComponentActivity() {
    private val info = mutableStateOf<BlockInfo?>(null)
    private var pkg: String? = null
    private val main = Handler(Looper.getMainLooper())
    private val recheck = object : Runnable {
        override fun run() {
            if (!stillBlocked()) return
            main.postDelayed(this, 5_000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        read(intent)
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            // Retour = quitter l’app bloquée, pas revenir dedans.
            override fun handleOnBackPressed() = closeApp()
        })
        setContent {
            GoalongTheme {
                info.value?.let { BlockScreen(it, onClose = ::closeApp, onAskMac = ::askMac) }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        read(intent)
    }

    override fun onResume() {
        super.onResume()
        main.removeCallbacks(recheck)
        if (stillBlocked()) main.postDelayed(recheck, 5_000)
    }

    override fun onPause() {
        main.removeCallbacks(recheck)
        super.onPause()
    }

    private fun read(intent: Intent?) {
        val p = intent?.getStringExtra(EXTRA_PACKAGE) ?: return
        pkg = p
        info.value = BlockInfo(
            appLabel = label(p),
            listId = intent.getStringExtra(EXTRA_LIST_ID) ?: "",
            listName = intent.getStringExtra(EXTRA_LIST_NAME) ?: "",
            mode = intent.getStringExtra(EXTRA_MODE) ?: "block",
            protection = intent.getStringExtra(EXTRA_PROTECTION) ?: "none",
            reason = runCatching { BlockReason.valueOf(intent.getStringExtra(EXTRA_REASON) ?: "") }.getOrDefault(BlockReason.RANGE),
            untilMillis = intent.getLongExtra(EXTRA_UNTIL, 0L).takeIf { it > 0 },
        )
    }

    /** Relit les règles : l’app n’est plus couverte → l’écran part, l’app revient. */
    private fun stillBlocked(): Boolean {
        val p = pkg ?: return false
        val d = BlockService.decide(this, p)
        if (d == null) { finish(); return false }
        info.value = info.value?.copy(listId = d.listId, listName = d.listName, mode = d.mode, protection = d.protection, reason = d.reason, untilMillis = d.untilMillis)
        return true
    }

    private fun label(p: String): String = runCatching {
        @Suppress("DEPRECATION")
        packageManager.getApplicationLabel(packageManager.getApplicationInfo(p, 0)).toString()
    }.getOrNull()?.takeIf { it.isNotBlank() } ?: p

    private fun closeApp() {
        runCatching { startActivity(BlockService.homeIntent()) }
        finish()
    }

    private fun askMac() {
        val listId = info.value?.listId ?: return
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .putExtra(MainActivity.EXTRA_ASK_LIST, listId),
        )
        finish()
    }

    companion object {
        const val EXTRA_PACKAGE = "goalong.block.package"
        const val EXTRA_LIST_ID = "goalong.block.listId"
        const val EXTRA_LIST_NAME = "goalong.block.listName"
        const val EXTRA_MODE = "goalong.block.mode"
        const val EXTRA_PROTECTION = "goalong.block.protection"
        const val EXTRA_REASON = "goalong.block.reason"
        const val EXTRA_UNTIL = "goalong.block.until"

        fun intent(context: Context, pkg: String, d: BlockDecision): Intent =
            Intent(context, BlockActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION or Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS)
                .putExtra(EXTRA_PACKAGE, pkg)
                .putExtra(EXTRA_LIST_ID, d.listId)
                .putExtra(EXTRA_LIST_NAME, d.listName)
                .putExtra(EXTRA_MODE, d.mode)
                .putExtra(EXTRA_PROTECTION, d.protection)
                .putExtra(EXTRA_REASON, d.reason.name)
                .putExtra(EXTRA_UNTIL, d.untilMillis ?: 0L)
    }
}
