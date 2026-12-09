package ai.goalong.companion.ui

import ai.goalong.companion.data.DeviceToday
import ai.goalong.companion.data.GoalongApi
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.ListToday
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.unit.dp

@Composable
fun TodayScreen(state: UiState, vm: AppViewModel, contentPadding: PaddingValues) {
    val scheme = MaterialTheme.colorScheme
    val today = state.today
    LazyColumn(
        contentPadding = contentPadding,
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.padding(horizontal = 16.dp),
    ) {
        if (today == null) {
            item { LoadingOrEmpty(state) }
            return@LazyColumn
        }
        item {
            SectionCard(container = scheme.primaryContainer) {
                Text(Format.dayTitle(today.day), style = MaterialTheme.typography.labelLarge, color = scheme.onPrimaryContainer)
                Text(Format.duration(today.totalActiveSeconds), style = MaterialTheme.typography.displaySmall, color = scheme.onPrimaryContainer)
                val withMac = today.devices.any { isMacDevice(it) }
                Text(
                    if (withMac) "d'écran aujourd'hui, Mac et appareils" else "d'écran aujourd'hui sur tes appareils",
                    style = MaterialTheme.typography.bodyMedium,
                    color = scheme.onPrimaryContainer,
                )
                state.lastRefreshMillis?.let {
                    Text("Mis à jour " + Format.ago(it), style = MaterialTheme.typography.bodySmall, color = scheme.onPrimaryContainer)
                }
            }
        }
        if (today.devices.isEmpty()) {
            item {
                Notice("Aucun usage de téléphone reçu aujourd'hui. Active « Envoyer au Mac » dans Réglages.")
            }
        } else {
            item { SectionTitle("Par appareil") }
            item {
                SectionCard {
                    val max = today.devices.maxOf { it.activeSeconds }.coerceAtLeast(1)
                    today.devices.sortedByDescending { it.activeSeconds }.forEach { DeviceRow(it, max) }
                }
            }
        }
        val notable = today.lists.filter { it.blockingNow || it.pausedUntil != null || it.quota != null }
        item { SectionTitle("Limites") }
        item {
            SectionCard {
                if (notable.isEmpty()) {
                    Text("Aucune limite active pour l'instant.", style = MaterialTheme.typography.bodyMedium, color = scheme.onSurfaceVariant)
                } else {
                    notable.forEach { ListSummaryRow(it) }
                }
                TextButton(onClick = { vm.selectTab(Tab.LIMITS) }, modifier = Modifier.align(Alignment.End)) { Text("Voir les limites") }
            }
        }
        item { Spacer(Modifier.height(8.dp)) }
    }
}

@Composable
private fun DeviceRow(d: DeviceToday, max: Long) {
    val scheme = MaterialTheme.colorScheme
    val isMac = isMacDevice(d)
    Row(verticalAlignment = Alignment.CenterVertically) {
        Monogram(
            if (isMac) "M" else d.name.firstOrNull()?.uppercase() ?: "T",
            if (isMac) scheme.tertiaryContainer else scheme.secondaryContainer,
            if (isMac) scheme.onTertiaryContainer else scheme.onSecondaryContainer,
        )
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(d.name, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                Text(Format.duration(d.activeSeconds), style = MaterialTheme.typography.titleMedium)
            }
            Spacer(Modifier.height(6.dp))
            LinearProgressIndicator(
                progress = { (d.activeSeconds.toFloat() / max).coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth().height(6.dp),
                color = if (isMac) scheme.tertiary else scheme.primary,
                trackColor = scheme.surfaceContainerHigh,
                strokeCap = StrokeCap.Round,
                drawStopIndicator = {},
            )
            Format.clock(d.asOf)?.let {
                Spacer(Modifier.height(4.dp))
                Text("Compté jusqu'à $it", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun ListSummaryRow(l: ListToday) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.weight(1f)) {
            Text(l.name, style = MaterialTheme.typography.titleMedium)
            Text(listStatusLine(l), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        ListStatusPill(l)
    }
}

private fun isMacDevice(d: DeviceToday) = d.platform == "mac" || d.platform == "macos" || d.id == "mac"

@Composable
fun LoadingOrEmpty(state: UiState) {
    SectionCard {
        val text = when {
            state.refreshing -> "Lecture des données du Mac…"
            // Le bandeau du dessus dit pourquoi ; ici, ce qui va se passer.
            state.error != null -> "Rien à afficher pour l’instant. Les données arriveront dès que le Mac répondra."
            else -> "Pas encore de données. Tirez vers le bas pour actualiser."
        }
        Text(text, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * Bandeau commun, au-dessus de chaque onglet.
 * - Appareil retiré sur le Mac : alerte, un seul bouton « Relier à nouveau ».
 * - Mac injoignable, Tailscale coupé, liaison coupée sur le Mac, trop de demandes : états normaux, bandeau gris,
 *   texte court ; les causes possibles sont au second niveau (« Pourquoi ? »).
 * - Autre erreur : alerte avec le message du Mac.
 */
@Composable
fun Banners(state: UiState, vm: AppViewModel, modifier: Modifier = Modifier) {
    val error = state.error
    if (state.revoked) {
        Notice(
            "« " + (state.pairing?.macName ?: "Le Mac") + " » a retiré ce téléphone. Relie-le à nouveau pour revoir ta journée et tes limites.",
            modifier = modifier,
            tone = NoticeTone.WARNING,
            action = { Button(onClick = vm::relink) { Text("Relier à nouveau") } },
        )
        return
    }
    if (error == null) return

    var why by rememberSaveable(state.errorCode) { mutableStateOf(false) }
    val waitSeconds = rememberWaitSeconds(state.errorRetryAtMillis)
    val last = if (state.today != null) state.lastRefreshMillis?.let { " Dernières données : " + Format.ago(it) + "." } ?: "" else ""
    val (text, causes) = when (state.errorCode) {
        "unreachable" -> ("Mac injoignable.$last") to
            "Le Mac est peut-être en veille ou éteint. Sinon : Tailscale est coupé sur le Mac, ou « Liaison téléphone » est coupée dans Goalong sur le Mac."
        LinkGate.VPN_OFF -> ("Tailscale est coupé sur ce téléphone.$last") to
            "Ouvre l'app Tailscale et active-la. Tant qu'elle est coupée, Goalong n'envoie rien et ne lit rien."
        LinkGate.VPN_NO_ROUTE -> ("Tailscale ne mène pas à ce Mac.$last") to
            "Vérifie que Tailscale est actif sur ce téléphone, et que le Mac est dans le même compte Tailscale."
        "disabled" -> ("La liaison téléphone est coupée sur le Mac.$last") to
            "Pour la remettre : sur le Mac, Goalong → Téléphone → activer la liaison."
        "throttled" -> ("Trop de demandes d'un coup." + (if (waitSeconds > 0) " " + Format.retryIn(waitSeconds, state.errorRetryAtMillis) else "") + last) to null
        // 503 tardif : le Mac a laissé attendre la demande plus de 10 s, puis l'a abandonnée.
        GoalongApi.BUSY -> ("Le Mac n'a pas répondu à temps.$last") to
            "Le Mac est occupé ou sort de veille. Réessaie dans un instant."
        else -> null to null
    }
    if (text == null) {
        Notice(error, modifier = modifier, tone = NoticeTone.WARNING, action = { TextButton(onClick = vm::refresh) { Text("Réessayer") } })
        return
    }
    Notice(
        text,
        modifier = modifier,
        tone = NoticeTone.NEUTRAL,
        detail = causes?.takeIf { why },
        action = {
            if (causes != null && !why) TextButton(onClick = { why = true }) { Text(if (state.errorCode == "unreachable") "Pourquoi ?" else "Que faire ?") }
            TextButton(onClick = vm::refresh, enabled = !state.refreshing && waitSeconds == 0L) { Text("Réessayer") }
        },
    )
}
