package ai.goalong.companion.ui

import ai.goalong.companion.BuildConfig
import ai.goalong.companion.data.PairLinks
import ai.goalong.companion.work.UsageAccess
import android.content.ActivityNotFoundException
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AlertDialogDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import java.text.DateFormat
import java.util.Date
import java.util.Locale

@Composable
fun SettingsScreen(state: UiState, vm: AppViewModel, contentPadding: PaddingValues) {
    val scheme = MaterialTheme.colorScheme
    val context = LocalContext.current
    val pairing = state.pairing ?: return
    var confirmUnpair by remember { mutableStateOf(false) }

    LazyColumn(
        contentPadding = contentPadding,
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.padding(horizontal = 16.dp),
    ) {
        item { SectionTitle("Mac relié") }
        item {
            SectionCard {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    DeviceGlyph(DeviceKind.MAC)
                    Spacer(Modifier.width(14.dp))
                    Column(Modifier.weight(1f)) {
                        Text(state.status?.macName ?: pairing.macName, style = MaterialTheme.typography.titleLarge)
                        val version = state.status?.goalongVersion ?: pairing.goalongVersion
                        if (version.isNotBlank()) Text("Goalong $version", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
                    }
                }
                HorizontalDivider(color = scheme.outlineVariant)
                InfoLine("Adresse", pairing.host + (if (pairing.port != PairLinks.DEFAULT_PORT) ":" + pairing.port else ""))
                InfoLine("Relié le", DateFormat.getDateInstance(DateFormat.LONG, Locale.FRENCH).format(Date(pairing.pairedAtMillis)))
                state.status?.device?.let { d ->
                    if (d.name.isNotBlank()) InfoLine("Nom sur le Mac", d.name)
                    Format.clock(d.lastSeen)?.let { InfoLine("Dernier contact", it) }
                }
                state.lastRefreshMillis?.let { InfoLine("Dernière mise à jour", Format.ago(it)) }
            }
        }

        item { SectionTitle("Temps d’écran du téléphone") }
        item {
            SectionCard {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Envoyer au Mac", style = MaterialTheme.typography.titleMedium)
                        Text(
                            "Temps d’écran, déverrouillages et apps utilisées, toutes les 15 min, par Tailscale.",
                            style = MaterialTheme.typography.bodySmall,
                            color = scheme.onSurfaceVariant,
                        )
                    }
                    Spacer(Modifier.width(12.dp))
                    Switch(checked = state.usageEnabled, onCheckedChange = vm::setUsageEnabled)
                }
                if (state.usageEnabled) {
                    if (!state.usageAccess) {
                        Notice(
                            "Rien n’est envoyé pour l’instant : Android doit d’abord autoriser Goalong à lire l’usage des apps (Réglages › Accès aux données d’utilisation › Goalong).",
                            action = {
                                TextButton(onClick = {
                                    try { context.startActivity(UsageAccess.settingsIntent(context)) }
                                    catch (e: ActivityNotFoundException) { context.startActivity(UsageAccess.fallbackIntent()) }
                                }) { Text("Donner l’accès") }
                            },
                        )
                    } else {
                        val last = if (state.lastUploadMillis > 0) "Dernier envoi " + Format.ago(state.lastUploadMillis) else "Pas encore envoyé"
                        Text(last, style = MaterialTheme.typography.bodyMedium)
                        state.lastUploadError?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = scheme.error) }
                        OutlinedButton(onClick = vm::sendUsageNow, enabled = !state.uploadBusy) {
                            if (state.uploadBusy) {
                                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                                Spacer(Modifier.width(8.dp))
                            }
                            Text("Envoyer maintenant")
                        }
                    }
                }
            }
        }

        item { SectionTitle("Blocage") }
        item { GuardSettings(state, vm) }

        item { SectionTitle("Avis") }
        item { NoticeSettings(state, vm) }

        item { SectionTitle("Sécurité") }
        item {
            SectionCard {
                Text("Les échanges avec le Mac passent seulement par Tailscale, qui les chiffre. Si Tailscale est coupé sur ce téléphone, rien ne part.", style = MaterialTheme.typography.bodyMedium)
                Text("Votre mot de passe Goalong n’est jamais gardé sur ce téléphone. Il sert une fois, pour la demande en cours.", style = MaterialTheme.typography.bodyMedium)
                Text("Les limites se modifient sur le Mac. Ici, on les lit et on peut demander une pause.", style = MaterialTheme.typography.bodyMedium)
            }
        }

        item {
            OutlinedButton(
                onClick = { confirmUnpair = true },
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
                colors = ButtonDefaults.outlinedButtonColors(contentColor = scheme.error),
            ) { Text("Retirer la liaison") }
        }
        item {
            Text(
                "Goalong pour Android " + BuildConfig.VERSION_NAME,
                style = MaterialTheme.typography.bodySmall,
                color = scheme.onSurfaceVariant,
                modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
            )
        }
        item { Spacer(Modifier.height(8.dp)) }
    }

    if (confirmUnpair) {
        AlertDialog(
            onDismissRequest = { confirmUnpair = false },
            title = { Text(UNPAIR_TITLE) },
            text = { Text(unpairText(pairing.macName)) },
            confirmButton = { UnpairButton { confirmUnpair = false; vm.unpair() } },
            dismissButton = { TextButton(onClick = { confirmUnpair = false }) { Text("Annuler") } },
        )
    }
}

private const val UNPAIR_TITLE = "Retirer la liaison ?"

private fun unpairText(macName: String) =
    "Ce téléphone oubliera « $macName » et n’enverra plus son usage. " +
        "Retirez-le aussi sur le Mac : Goalong › Téléphone › appareils reliés."

@Composable
private fun UnpairButton(onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Button(onClick = onClick, colors = ButtonDefaults.buttonColors(containerColor = scheme.error, contentColor = scheme.onError)) { Text("Retirer") }
}

/**
 * Le dialogue « Retirer la liaison ? » dessiné dans l’écran, sur un voile. Sert aux captures : Robolectric
 * ne rend pas les fenêtres de dialogue. Même titre, même texte, mêmes boutons, mêmes formes M3.
 */
@Composable
fun UnpairPanel(macName: String) {
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.32f)), contentAlignment = Alignment.Center) {
        Surface(
            shape = AlertDialogDefaults.shape,
            color = AlertDialogDefaults.containerColor,
            tonalElevation = AlertDialogDefaults.TonalElevation,
            modifier = Modifier.padding(horizontal = 24.dp),
        ) {
            Column(Modifier.padding(24.dp)) {
                Text(UNPAIR_TITLE, style = MaterialTheme.typography.headlineSmall)
                Spacer(Modifier.height(16.dp))
                Text(unpairText(macName), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.height(24.dp))
                Row(Modifier.align(Alignment.End), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(onClick = {}) { Text("Annuler") }
                    UnpairButton {}
                }
            }
        }
    }
}

@Composable
private fun InfoLine(label: String, value: String) {
    Row {
        Text(label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.bodyMedium)
    }
}
