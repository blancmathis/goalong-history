package ai.goalong.companion.ui

import ai.goalong.companion.data.BlockReason
import ai.goalong.companion.data.ListMode
import ai.goalong.companion.data.Protection
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Ce que l’écran de blocage montre. */
data class BlockInfo(
    val appLabel: String,
    val listId: String,
    val listName: String,
    val mode: String,
    val protection: String,
    val reason: BlockReason,
    val untilMillis: Long?,
)

/** Textes de l’écran de blocage (purs, testés sur la JVM). Au « vous », comme Goalong sur le Mac. */
object BlockText {
    fun title(i: BlockInfo) = if (i.mode == ListMode.ALLOW_ONLY) i.appLabel + " n’est pas permise en ce moment" else i.appLabel + " est bloquée"

    fun list(i: BlockInfo) = if (i.mode == ListMode.ALLOW_ONLY) {
        "Pendant « " + i.listName + " », seules les apps de cette liste s’ouvrent."
    } else {
        "Liste « " + i.listName + " »"
    }

    fun until(i: BlockInfo, nowMillis: Long = System.currentTimeMillis(), zone: ZoneId = ZoneId.systemDefault()): String {
        if (i.reason == BlockReason.QUOTA) return "Le temps permis aujourd’hui est épuisé. Il revient demain."
        val end = i.untilMillis ?: return "Jusqu’à la fin du blocage sur le Mac."
        return "Jusqu’à " + clock(end, nowMillis, zone) + "."
    }

    fun protection(i: BlockInfo) = when (i.protection) {
        Protection.PASSWORD -> "Pour une pause, demandez-la au Mac : il vérifie votre mot de passe de blocage."
        Protection.LOCKED -> "Cette liste est verrouillée : elle ne se lève pas avant la fin."
        else -> "Les limites se règlent dans Goalong sur le Mac."
    }

    /** « 18:00 », « demain 07:00 », ou « lundi 09:00 ». */
    fun clock(millis: Long, nowMillis: Long, zone: ZoneId): String {
        val t = Instant.ofEpochMilli(millis).atZone(zone)
        val today = Instant.ofEpochMilli(nowMillis).atZone(zone).toLocalDate()
        val hm = t.format(DateTimeFormatter.ofPattern("HH:mm", Locale.FRENCH))
        return when (t.toLocalDate()) {
            today -> hm
            today.plusDays(1) -> "demain $hm"
            else -> t.format(DateTimeFormatter.ofPattern("EEEE", Locale.FRENCH)) + " " + hm
        }
    }
}

@Composable
fun BlockScreen(info: BlockInfo, onClose: () -> Unit, onAskMac: () -> Unit, nowMillis: Long = System.currentTimeMillis()) {
    val scheme = MaterialTheme.colorScheme
    Surface(color = scheme.surface, modifier = Modifier.fillMaxSize()) {
        Column(
            Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 28.dp, vertical = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Box(Modifier.size(88.dp).background(scheme.primaryContainer, CircleShape), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Lock, contentDescription = null, tint = scheme.onPrimaryContainer, modifier = Modifier.size(40.dp))
            }
            Spacer(Modifier.height(28.dp))
            Text(BlockText.title(info), style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
            Spacer(Modifier.height(8.dp))
            Text(BlockText.list(info), style = MaterialTheme.typography.bodyLarge, color = scheme.onSurfaceVariant, textAlign = TextAlign.Center)
            Spacer(Modifier.height(20.dp))
            Text(BlockText.until(info, nowMillis), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            Spacer(Modifier.height(8.dp))
            Text(BlockText.protection(info), style = MaterialTheme.typography.bodyMedium, color = scheme.onSurfaceVariant, textAlign = TextAlign.Center)
            Spacer(Modifier.height(36.dp))
            Button(onClick = onClose, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Fermer l’app") }
            if (info.protection == Protection.PASSWORD) {
                Spacer(Modifier.height(12.dp))
                OutlinedButton(onClick = onAskMac, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Demander sur le Mac") }
            }
        }
    }
}
