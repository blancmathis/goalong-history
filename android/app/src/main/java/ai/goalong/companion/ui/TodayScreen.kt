package ai.goalong.companion.ui

import ai.goalong.companion.data.DeviceToday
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
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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
        item { Banners(state, vm) }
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
                    (if (withMac) "d'écran aujourd'hui, Mac et téléphones" else "d'écran aujourd'hui sur tes téléphones") +
                        (state.lastRefreshMillis?.let { " · " + Format.ago(it) } ?: ""),
                    style = MaterialTheme.typography.bodyMedium,
                    color = scheme.onPrimaryContainer,
                )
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
        item { SectionTitle("Limites en ce moment") }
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
        if (state.refreshing) Text("Chargement depuis le Mac…", style = MaterialTheme.typography.bodyLarge)
        else Text("Pas encore de données. Tire vers le bas pour actualiser.", style = MaterialTheme.typography.bodyLarge)
    }
}

/** Bandeaux communs : appareil retiré, Mac injoignable. */
@Composable
fun Banners(state: UiState, vm: AppViewModel) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (state.revoked) {
            Notice(
                "Ce téléphone a été retiré sur le Mac. Retire la liaison ici, puis relie-le à nouveau.",
                warning = true,
                action = { TextButton(onClick = { vm.selectTab(Tab.SETTINGS) }) { Text("Réglages") } },
            )
        } else {
            state.error?.let { Notice(it, warning = true, action = { TextButton(onClick = vm::refresh) { Text("Réessayer") } }) }
        }
    }
}
