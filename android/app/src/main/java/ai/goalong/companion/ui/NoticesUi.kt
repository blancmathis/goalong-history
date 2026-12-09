package ai.goalong.companion.ui

import ai.goalong.companion.data.NoticePlanner
import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp

/**
 * Demande d’afficher les avis, au moment où la personne en veut un (interrupteur, carte « Être prévenu ? ») :
 * la question d’Android tant qu’il la montre, sinon les réglages des avis de Goalong.
 */
@Composable
fun rememberNotificationRequest(vm: AppViewModel): () -> Unit {
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { vm.onNotificationPermission() }
    return {
        if (Build.VERSION.SDK_INT >= 33 && vm.canAskNotificationPermission()) {
            vm.noteNotificationPermissionAsked()
            launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try { context.startActivity(intent) } catch (e: ActivityNotFoundException) { /* rien de mieux à ouvrir */ }
        }
    }
}

/** La carte d’Aujourd’hui sert : avis voulus, pas autorisés, pas écartés, et une liste du téléphone a une plage ou un quota. */
fun showNoticePrompt(state: UiState): Boolean {
    if (!state.noticesBlocked || state.noticePromptDismissed) return false
    val today = state.today ?: return false
    val byId = state.blockLists.associateBy { it.id }
    return today.lists.any { l -> NoticePlanner.touchesPhone(byId[l.id]) && (l.nextRange != null || l.quota != null) }
}

const val NOTICE_PROMPT_TITLE = "Être prévenu sur ce téléphone ?"
const val NOTICE_PROMPT_TEXT =
    "Un avis 5 min avant une plage qui bloque des apps du téléphone, et quand un quota n’a plus que 5 min. Un seul par plage."

@Composable
fun NoticePromptCard(vm: AppViewModel) {
    val ask = rememberNotificationRequest(vm)
    SectionCard(container = MaterialTheme.colorScheme.secondaryContainer) {
        Text(NOTICE_PROMPT_TITLE, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSecondaryContainer)
        Text(NOTICE_PROMPT_TEXT, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSecondaryContainer)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Button(onClick = ask) { Text("Autoriser les avis") }
            TextButton(onClick = vm::dismissNoticePrompt) { Text("Plus tard") }
        }
    }
}

/** Section « Avis » des Réglages. */
@Composable
fun NoticeSettings(state: UiState, vm: AppViewModel) {
    val ask = rememberNotificationRequest(vm)
    SectionCard {
        NoticeSwitch(
            "Avant une plage",
            "5 min avant une plage qui bloque des apps de ce téléphone.",
            state.rangeNotices,
        ) { on -> vm.setRangeNotices(on); if (on && !state.notificationsAllowed) ask() }
        NoticeSwitch(
            "Quota presque épuisé",
            "Quand une liste à quota n’a plus que 5 min, Mac et téléphones compris.",
            state.quotaNotices,
        ) { on -> vm.setQuotaNotices(on); if (on && !state.notificationsAllowed) ask() }
        if (state.noticesBlocked) {
            Notice(
                "Android n’affiche pas encore les avis de Goalong.",
                action = { TextButton(onClick = ask) { Text("Autoriser") } },
            )
        } else if (state.rangeNotices || state.quotaNotices) {
            Text(
                "Un seul avis par plage, et un par quota et par jour. Le widget « Aujourd’hui » se met à jour en même temps.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun NoticeSwitch(title: String, detail: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Spacer(Modifier.width(12.dp))
        Switch(checked = checked, onCheckedChange = onChange)
    }
}
