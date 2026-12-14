package ai.goalong.companion

import ai.goalong.companion.ui.AppViewModel
import ai.goalong.companion.ui.GoalongRoot
import ai.goalong.companion.ui.GoalongTheme
import ai.goalong.companion.ui.Tab
import ai.goalong.companion.work.GoalongNotifier
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning

class MainActivity : ComponentActivity() {
    private val vm: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handleIntent(intent)
        setContent {
            GoalongTheme {
                GoalongRoot(vm, onScan = ::scanQr)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        vm.onResume()
    }

    private fun handleIntent(intent: Intent?) {
        val data = intent?.data
        if (data != null && data.scheme == "goalong-link") vm.onLink(data.toString())
        // Avis « plage » ou « quota » touché : l’onglet Limites s’ouvre.
        if (intent?.getStringExtra(GoalongNotifier.EXTRA_TAB) == Tab.LIMITS.name) vm.selectTab(Tab.LIMITS)
        // Écran de blocage › « Demander sur le Mac ».
        intent?.getStringExtra(EXTRA_ASK_LIST)?.let { vm.askMac(it); intent.removeExtra(EXTRA_ASK_LIST) }
        // Build de test seulement : ouvrir un onglet (captures d’écran sur l’émulateur).
        if (BuildConfig.DEBUG) {
            intent?.getStringExtra("goalong.tab")?.let { name -> Tab.entries.firstOrNull { it.name == name }?.let(vm::selectTab) }
        }
    }

    companion object {
        /** Liste « Mot de passe » montrée par l’écran de blocage : Limites s’ouvre pour demander une pause au Mac. */
        const val EXTRA_ASK_LIST = "goalong.askList"
    }

    /** Scanner de Google Play services : l’image reste sur le téléphone, pas de permission caméra. */
    private fun scanQr() {
        val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
        GmsBarcodeScanning.getClient(this, options).startScan()
            .addOnSuccessListener { barcode ->
                val raw = barcode.rawValue
                if (raw != null) vm.onLink(raw) else vm.onScanError(null)
            }
            .addOnFailureListener { vm.onScanError(it.localizedMessage) }
    }
}
