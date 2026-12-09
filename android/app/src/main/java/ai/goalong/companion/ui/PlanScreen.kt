package ai.goalong.companion.ui

import ai.goalong.companion.data.DayPlan
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.DateRange
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.unit.dp

/** Place de la ligne : elle fixe la couleur de l'heure, la puce et le gris du texte. */
private enum class RowTone { NOW, TODAY, DONE, ASIDE }

private val LEAD_WIDTH = 60.dp

/**
 * « À faire » : le plan du jour du Mac, en lecture seule. Trois sections par état (en cours, aujourd'hui, faites),
 * puis ce qui est reporté ou abandonné. Rien ne se coche ni ne s'ouvre ici.
 */
@Composable
fun PlanScreen(state: UiState, vm: AppViewModel, contentPadding: PaddingValues) {
    val scheme = MaterialTheme.colorScheme
    val plan = state.plan
    val sections = remember(plan) { plan?.let(PlanLayout::sections) }
    LazyColumn(
        contentPadding = contentPadding,
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.padding(horizontal = 16.dp),
    ) {
        // Le reste a été lu, pas le plan : on le dit ici (le bandeau commun ne parle que d'une lecture entière en échec).
        state.planError?.let { error ->
            item {
                Notice(
                    "Le plan n’a pas pu être lu.",
                    tone = NoticeTone.NEUTRAL,
                    detail = error + (if (plan != null) " Ce qui suit date de la lecture d’avant." else ""),
                )
            }
        }
        if (plan == null || sections == null || sections.isEmpty && plan.intention.isNullOrBlank()) {
            item {
                when {
                    state.planError != null -> {}
                    !state.planLoaded -> LoadingOrEmpty(state)
                    else -> EmptyPlan()
                }
            }
            return@LazyColumn
        }
        item { PlanHeader(plan, sections) }
        section("En cours", sections.now, RowTone.NOW)
        if (sections.today.isNotEmpty()) {
            section("Aujourd’hui", sections.today, RowTone.TODAY)
        } else if (sections.now.isEmpty() && sections.done.isNotEmpty()) {
            item { SectionTitle("Aujourd’hui") }
            item {
                SectionCard {
                    Text("Tout est fait pour aujourd’hui.", style = MaterialTheme.typography.bodyLarge)
                }
            }
        }
        section("Faites", sections.done, RowTone.DONE)
        section("Reportées ou abandonnées", sections.aside, RowTone.ASIDE)
        item {
            Text(
                "Le plan se modifie dans Goalong sur le Mac. Ici, il se lit seulement.",
                style = MaterialTheme.typography.bodySmall,
                color = scheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
            )
        }
        item { Spacer(Modifier.height(8.dp)) }
    }
}

private fun LazyListScope.section(title: String, rows: List<PlanRow>, tone: RowTone) {
    if (rows.isEmpty()) return
    item(key = "t-$title") { SectionTitle(title + " · " + rows.size) }
    item(key = "c-$title") {
        SectionCard {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) { rows.forEach { PlanRowView(it, tone) } }
        }
    }
}

/** Le jour, l'intention et l'avancement. La pastille dit tout de suite que rien ne se modifie ici. */
@Composable
private fun PlanHeader(plan: DayPlan, sections: PlanSections) {
    val scheme = MaterialTheme.colorScheme
    val on = scheme.onPrimaryContainer
    SectionCard(container = scheme.primaryContainer) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(Format.dayTitle(plan.day), style = MaterialTheme.typography.labelLarge, color = on, modifier = Modifier.weight(1f))
            StatusPill("Lecture seule", on.copy(alpha = 0.10f), on)
        }
        val intention = plan.intention?.takeIf { it.isNotBlank() }
        Column {
            if (intention != null) Text("Intention du jour", style = MaterialTheme.typography.bodySmall, color = on)
            Text(intention ?: "Plan du jour", style = MaterialTheme.typography.titleLarge, color = on)
        }
        if (sections.countedItems > 0) {
            Column {
                Text(PlanLayout.progressText(sections.doneItems, sections.countedItems), style = MaterialTheme.typography.bodyMedium, color = on)
                Spacer(Modifier.height(6.dp))
                LinearProgressIndicator(
                    progress = { sections.doneItems.toFloat() / sections.countedItems },
                    modifier = Modifier.fillMaxWidth().height(6.dp),
                    color = scheme.primary,
                    trackColor = on.copy(alpha = 0.12f),
                    strokeCap = StrokeCap.Round,
                    drawStopIndicator = {},
                )
            }
        }
    }
}

@Composable
private fun EmptyPlan() {
    val scheme = MaterialTheme.colorScheme
    SectionCard {
        Box(Modifier.size(48.dp).clip(CircleShape).background(scheme.primaryContainer), contentAlignment = Alignment.Center) {
            Icon(Icons.Outlined.DateRange, contentDescription = null, tint = scheme.onPrimaryContainer)
        }
        Text("Pas de plan pour aujourd’hui", style = MaterialTheme.typography.titleLarge)
        Text(
            "Préparez votre journée dans Goalong sur le Mac : Concentration › Plan du jour. Elle s’affichera ici.",
            style = MaterialTheme.typography.bodyMedium,
            color = scheme.onSurfaceVariant,
        )
        Text(
            "Cet écran se lit seulement : rien ne se crée depuis le téléphone.",
            style = MaterialTheme.typography.bodySmall,
            color = scheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun PlanRowView(r: PlanRow, tone: RowTone) {
    val scheme = MaterialTheme.colorScheme
    val muted = tone == RowTone.DONE || tone == RowTone.ASIDE
    Row(verticalAlignment = Alignment.Top) {
        Box(Modifier.width(LEAD_WIDTH)) {
            if (r.startMinute != null && r.endMinute != null) {
                Column {
                    Text(
                        Format.minuteOfDay(r.startMinute),
                        style = MaterialTheme.typography.titleMedium,
                        color = when { tone == RowTone.NOW -> scheme.primary; muted -> scheme.onSurfaceVariant; else -> scheme.onSurface },
                    )
                    Text(Format.minuteOfDay(r.endMinute), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
                }
            } else {
                // Une puce, pas une case : rien ne se coche ici (lecture seule).
                Box(Modifier.height(24.dp).width(20.dp), contentAlignment = Alignment.Center) {
                    when (tone) {
                        RowTone.NOW -> Box(Modifier.size(8.dp).clip(CircleShape).background(scheme.primary))
                        RowTone.TODAY -> Box(Modifier.size(7.dp).clip(CircleShape).background(scheme.onSurface))
                        RowTone.DONE -> Icon(Icons.Filled.Check, contentDescription = "Fait", tint = scheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
                        RowTone.ASIDE -> Box(Modifier.size(7.dp).border(1.5.dp, scheme.outline, CircleShape))
                    }
                }
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(r.title, style = MaterialTheme.typography.bodyLarge, color = if (muted) scheme.onSurfaceVariant else scheme.onSurface)
            if (r.meta.isNotEmpty()) Text(r.meta.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            // Texte gris, jamais vert ni souligné : ce n'est pas un lien.
            r.nextAction?.let { Text("Prochaine action : $it", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant) }
            r.doneWhen?.let { Text("Fini quand : $it", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant) }
            // La pastille sous le titre, pas à droite : « Attend votre réponse » ne serre pas le titre.
            r.badge?.let { b ->
                Box(Modifier.padding(top = 4.dp, bottom = 2.dp)) {
                    if (b.needsYou) StatusPill(b.label, scheme.secondaryContainer, scheme.onSecondaryContainer)
                    else StatusPill(b.label, scheme.surfaceContainerHigh, scheme.onSurfaceVariant)
                }
            }
            r.question?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = scheme.onSurface) }
        }
    }
}
