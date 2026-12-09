package ai.goalong.companion.ui

import ai.goalong.companion.data.AgendaSlot
import ai.goalong.companion.data.PlanItem
import ai.goalong.companion.data.PlanProcess
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp

@Composable
fun PlanScreen(state: UiState, vm: AppViewModel, contentPadding: PaddingValues) {
    val scheme = MaterialTheme.colorScheme
    val plan = state.plan
    LazyColumn(
        contentPadding = contentPadding,
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.padding(horizontal = 16.dp),
    ) {
        if (plan == null || plan.isEmpty) {
            item {
                if (!state.planLoaded) LoadingOrEmpty(state)
                else SectionCard {
                    Text("Pas de plan pour aujourd'hui", style = MaterialTheme.typography.titleLarge)
                    Text("Prépare ta journée dans Goalong sur le Mac (Concentration → Plan du jour). Elle apparaîtra ici.", style = MaterialTheme.typography.bodyMedium, color = scheme.onSurfaceVariant)
                }
            }
            return@LazyColumn
        }
        item {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(horizontal = 4.dp)) {
                Icon(Icons.Filled.Lock, contentDescription = null, tint = scheme.onSurfaceVariant, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(8.dp))
                Text(
                    "Lecture seule. Ton plan se modifie dans Goalong sur le Mac.",
                    style = MaterialTheme.typography.bodySmall,
                    color = scheme.onSurfaceVariant,
                )
            }
        }
        plan.intention?.takeIf { it.isNotBlank() }?.let { intention ->
            item {
                SectionCard(container = scheme.primaryContainer) {
                    Text("Intention du jour", style = MaterialTheme.typography.labelLarge, color = scheme.onPrimaryContainer)
                    Text(intention, style = MaterialTheme.typography.titleLarge, color = scheme.onPrimaryContainer)
                }
            }
        }
        if (plan.agenda.isNotEmpty()) {
            item { SectionTitle("Agenda") }
            item { SectionCard { plan.agenda.forEach { SlotRow(it) } } }
        }
        if (plan.items.isNotEmpty()) {
            val done = plan.items.count { it.status == "done" }
            item { SectionTitle("À faire · $done fait" + (if (done > 1) "s" else "") + " sur " + plan.items.size) }
            item { SectionCard { plan.items.forEach { ItemRow(it) } } }
        }
        if (plan.processes.isNotEmpty()) {
            item { SectionTitle("Agents en parallèle") }
            item { SectionCard { plan.processes.forEach { ProcessRow(it) } } }
        }
        item { Spacer(Modifier.height(8.dp)) }
    }
}

private fun slotState(s: String) = when (s) {
    "active" -> "En cours"; "done" -> "Fait"; "skipped" -> "Reporté"; "unscheduled" -> "À replacer"; else -> "Prévu"
}

@Composable
private fun SlotRow(s: AgendaSlot) {
    val scheme = MaterialTheme.colorScheme
    val active = s.state == "active"
    val finished = s.state == "done" || s.state == "skipped"
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.width(64.dp)) {
            Text(Format.minuteOfDay(s.startMinute), style = MaterialTheme.typography.titleMedium, color = if (active) scheme.primary else scheme.onSurface)
            Text(Format.minuteOfDay(s.endMinute), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
        }
        Box(Modifier.width(3.dp).height(36.dp).clip(CircleShape).background(if (active) scheme.primary else scheme.outlineVariant))
        Spacer(Modifier.width(12.dp))
        Text(
            s.title,
            style = MaterialTheme.typography.bodyLarge,
            modifier = Modifier.weight(1f),
            color = if (finished) scheme.onSurfaceVariant else scheme.onSurface,
            textDecoration = if (s.state == "done") TextDecoration.LineThrough else null,
        )
        when {
            active -> StatusPill("En cours", scheme.primary, scheme.onPrimary)
            s.state != "planned" -> StatusPill(slotState(s.state), scheme.surfaceContainerHigh, scheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun ItemRow(i: PlanItem) {
    val scheme = MaterialTheme.colorScheme
    val done = i.status == "done"
    val gone = i.status == "dropped" || i.status == "moved"
    Row(verticalAlignment = Alignment.Top) {
        // Une puce, pas une case : rien ne se coche ici (lecture seule).
        Box(Modifier.padding(top = 3.dp).size(18.dp), contentAlignment = Alignment.Center) {
            when {
                done -> Icon(Icons.Filled.Check, contentDescription = "Fait", tint = scheme.onSurfaceVariant, modifier = Modifier.size(16.dp))
                gone -> Box(Modifier.size(7.dp).border(1.5.dp, scheme.outlineVariant, CircleShape))
                else -> Box(Modifier.size(7.dp).clip(CircleShape).background(scheme.onSurface))
            }
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                i.title,
                style = MaterialTheme.typography.bodyLarge,
                color = if (done || gone) scheme.onSurfaceVariant else scheme.onSurface,
                textDecoration = if (done || i.status == "dropped") TextDecoration.LineThrough else null,
            )
            val meta = listOfNotNull(
                i.project,
                i.estimateMinutes?.let { Format.duration(it * 60L) },
                when (i.status) { "moved" -> "déplacée"; "dropped" -> "abandonnée"; else -> null },
            )
            if (meta.isNotEmpty()) Text(meta.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            i.nextAction?.takeIf { !done && it.isNotBlank() }?.let {
                Text("Prochaine action : $it", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            }
        }
    }
}

private fun processStatus(s: String) = when (s) {
    "queued" -> "À lancer"; "running" -> "En cours"; "waitingForYou" -> "Attend ta réponse"; "readyForReview" -> "À relire"
    "done" -> "Terminé"; "failed" -> "À débloquer"; "cancelled" -> "Annulé"; else -> s
}

@Composable
private fun ProcessRow(p: PlanProcess) {
    val scheme = MaterialTheme.colorScheme
    val needsYou = p.status == "waitingForYou" || p.status == "readyForReview" || p.status == "failed"
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(p.title, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
            if (needsYou) StatusPill(processStatus(p.status), scheme.secondaryContainer, scheme.onSecondaryContainer)
            else if (p.status == "running") StatusPill(processStatus(p.status), scheme.primary, scheme.onPrimary)
            else StatusPill(processStatus(p.status), scheme.surfaceContainerHigh, scheme.onSurfaceVariant)
        }
        val meta = listOfNotNull(p.agent, p.project)
        if (meta.isNotEmpty()) Text(meta.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
        p.question?.takeIf { p.status == "waitingForYou" && it.isNotBlank() }?.let {
            Text("Question : $it", style = MaterialTheme.typography.bodySmall, color = scheme.secondary)
        }
    }
}
