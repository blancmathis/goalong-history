package ai.goalong.companion.ui

import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.ChangeStatus
import ai.goalong.companion.data.ListChange
import ai.goalong.companion.data.ListMode
import ai.goalong.companion.data.Protection
import ai.goalong.companion.data.WeeklyRange
import androidx.compose.foundation.background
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
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/** État du formulaire de « Demander une modification » (jamais enregistré). Les heures : chiffres tapés, sans « : ». */
class ChangeFormState(
    addOpen: Boolean = false,
    days: Set<Int> = setOf(1, 2, 3, 4, 5),
    start: String = "",
    end: String = "",
    protection: String = Protection.NONE,
    removing: String? = null,
    removingQuota: Boolean = false,
    /** Quota proposé au départ, en minutes (défaut : le quota actuel). */
    val quotaMinutes: Int? = null,
) {
    var addOpen by mutableStateOf(addOpen)
    var days by mutableStateOf(days)
    var start by mutableStateOf(start)
    var end by mutableStateOf(end)
    var protection by mutableStateOf(protection)

    /** Plage (id) dont le retrait attend sa confirmation. */
    var removing by mutableStateOf(removing)
    var removingQuota by mutableStateOf(removingQuota)

    fun closeAll() { addOpen = false; removing = null; removingQuota = false }
}

/**
 * « Demander une modification » d’une liste : ajouter ou retirer une plage, régler le quota du jour.
 * Le Mac décide : ce qui renforce est appliqué tout de suite, ce qui affaiblit une liste protégée se
 * valide sur le Mac. Aucun mot de passe ne se tape ici.
 */
@Composable
fun ChangeRequestScreen(state: UiState, vm: AppViewModel, contentPadding: PaddingValues, initialForm: ChangeFormState? = null) {
    val screen = state.change ?: return
    val scheme = MaterialTheme.colorScheme
    val list = state.blockLists.firstOrNull { it.id == screen.listId }
    val form = remember(screen.listId) { initialForm ?: ChangeFormState() }
    val ticket = state.ticket
    val waitSeconds = rememberWaitSeconds(state.changeRetryAtMillis)
    // Une demande à la fois : le Mac n’ouvre qu’une fenêtre.
    val enabled = !screen.busy && ticket?.pending != true
    // Demande partie : le formulaire se referme.
    LaunchedEffect(screen.sent) { if (screen.sent > 0) form.closeAll() }

    LazyColumn(
        contentPadding = contentPadding,
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.padding(horizontal = 16.dp),
    ) {
        item {
            Text(ChangeText.INTRO, style = MaterialTheme.typography.bodyMedium, color = scheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 4.dp))
        }
        if (ticket != null) item(key = "ticket") { ChangeTicketCard(ticket, vm) }
        val waitText = if (waitSeconds > 0) {
            Format.retryIn(waitSeconds, state.changeRetryAtMillis) + " Ce qui renforce la limite passe sans attendre."
        } else {
            null
        }
        val refusal = screen.error ?: waitText?.let { "Le Mac demande d’attendre avant d’ouvrir une nouvelle demande." }
        if (refusal != null) {
            item(key = "refusal") { Notice(refusal, tone = if (waitText != null) NoticeTone.NEUTRAL else NoticeTone.WARNING, detail = waitText) }
        }
        // Blocage en cours d’une liste protégée : le Mac refuse (403) ce qui l’affaiblit. Dit avant la demande.
        val live = state.today?.lists?.firstOrNull { it.id == screen.listId }
        if (live != null && live.activeNow && live.protection != Protection.NONE && screen.error == null) {
            item(key = "blocking") { Notice(ChangeText.BLOCKING_NOTE, tone = NoticeTone.NEUTRAL) }
        }
        if (screen.busy) {
            item(key = "busy") {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(horizontal = 4.dp)) {
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(8.dp))
                    Text("Envoi au Mac…", style = MaterialTheme.typography.bodyMedium, color = scheme.onSurfaceVariant)
                }
            }
        }
        if (list == null) {
            item { SectionCard { Text("Cette limite n’est plus sur le Mac.", style = MaterialTheme.typography.bodyLarge) } }
        } else {
            item(key = "ranges") { RangesCard(list, form, enabled, vm) }
            // Le quota du jour est celui d’une liste qui bloque.
            if (list.mode == ListMode.BLOCK || list.quotaSecondsPerDay != null) {
                item(key = "quota") { QuotaCard(list, form, enabled, vm) }
            }
        }
        item { Spacer(Modifier.height(8.dp)) }
    }
}

@Composable
private fun RangesCard(list: BlockList, form: ChangeFormState, enabled: Boolean, vm: AppViewModel) {
    val scheme = MaterialTheme.colorScheme
    SectionCard {
        Text("Plages", style = MaterialTheme.typography.titleMedium)
        if (list.ranges.isEmpty()) {
            Text("Aucune plage pour le moment.", style = MaterialTheme.typography.bodyMedium, color = scheme.onSurfaceVariant)
        }
        list.ranges.forEach { r -> RangeRow(list, r, form, enabled, vm) }
        if (ChangeText.hasLockedRange(list)) {
            Text(ChangeText.LOCKED_NOTE, style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
        }
        if (form.addOpen) {
            AddRangeForm(form, enabled, vm)
        } else {
            OutlinedButton(onClick = { form.closeAll(); form.addOpen = true }, enabled = enabled, modifier = Modifier.fillMaxWidth()) {
                Text("Ajouter une plage")
            }
        }
    }
}

@Composable
private fun RangeRow(list: BlockList, range: WeeklyRange, form: ChangeFormState, enabled: Boolean, vm: AppViewModel) {
    val scheme = MaterialTheme.colorScheme
    val protection = range.protection ?: list.protection
    val id = range.id
    val locked = protection == Protection.LOCKED
    // Une plage verrouillée dans la liste : le Mac refuse tout retrait (il affaiblit la liste).
    val removable = id != null && !ChangeText.hasLockedRange(list)
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(ChangeText.rangeLine(range), style = MaterialTheme.typography.bodyLarge)
                Text(ChangeText.rangeProtection(protection), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            }
            when {
                locked -> Icon(Icons.Filled.Lock, contentDescription = null, tint = scheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
                id != null && removable && form.removing != id ->
                    TextButton(onClick = { form.closeAll(); form.removing = id }, enabled = enabled) { Text("Retirer") }
            }
        }
        when {
            id == null -> Text("Pour la retirer d’ici, mettez Goalong à jour sur le Mac.", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            id != null && removable && form.removing == id -> {
                Text(ChangeText.removeHint(range, list.protection), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                    TextButton(onClick = { form.removing = null }) { Text("Garder la plage") }
                    Button(onClick = { vm.submitChange(ListChange.RemoveRange(id)) }, enabled = enabled) {
                        Text(if (ChangeText.removeNeedsMac(range, list.protection)) "Demander le retrait" else "Retirer la plage")
                    }
                }
            }
        }
    }
}

private val DAY_LETTERS = listOf("L", "M", "M", "J", "V", "S", "D")
private val DAY_NAMES = listOf("lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche")

@Composable
private fun DayToggle(day: Int, selected: Boolean, enabled: Boolean, onToggle: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Box(
        Modifier
            .size(40.dp)
            .clip(CircleShape)
            .background(if (selected) scheme.primary else scheme.surfaceContainerHigh)
            .toggleable(value = selected, enabled = enabled, role = Role.Checkbox, onValueChange = { onToggle() })
            .semantics { contentDescription = DAY_NAMES[day - 1] },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            DAY_LETTERS[day - 1],
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            color = if (selected) scheme.onPrimary else scheme.onSurfaceVariant,
        )
    }
}

/** « 0900 » s’affiche « 09:00 » : le « : » se place tout seul. */
private object ClockTransformation : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val digits = text.text
        if (digits.length <= 2) return TransformedText(text, OffsetMapping.Identity)
        val shown = digits.substring(0, 2) + ":" + digits.substring(2)
        val mapping = object : OffsetMapping {
            override fun originalToTransformed(offset: Int) = if (offset > 2) offset + 1 else offset
            override fun transformedToOriginal(offset: Int) = if (offset > 2) offset - 1 else offset
        }
        return TransformedText(AnnotatedString(shown), mapping)
    }
}

@Composable
private fun ClockField(label: String, digits: String, example: String, enabled: Boolean, modifier: Modifier, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = digits,
        onValueChange = { typed -> onChange(typed.filter { it in '0'..'9' }.take(4)) },
        label = { Text(label) },
        placeholder = { Text(example) },
        singleLine = true,
        enabled = enabled,
        visualTransformation = ClockTransformation,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
        modifier = modifier,
    )
}

@Composable
private fun AddRangeForm(form: ChangeFormState, enabled: Boolean, vm: AppViewModel) {
    val scheme = MaterialTheme.colorScheme
    val problem = ChangeText.rangeProblem(form.days, form.start, form.end)
    val change = ChangeText.addRange(form.days, form.start, form.end, form.protection)
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Nouvelle plage", style = MaterialTheme.typography.labelLarge, color = scheme.onSurfaceVariant)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            (1..7).forEach { day ->
                DayToggle(day, selected = day in form.days, enabled = enabled) {
                    form.days = if (day in form.days) form.days - day else form.days + day
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            ClockField("Début", form.start, "09:00", enabled, Modifier.weight(1f)) { form.start = it }
            ClockField("Fin", form.end, "18:00", enabled, Modifier.weight(1f)) { form.end = it }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = form.protection != Protection.PASSWORD,
                onClick = { form.protection = Protection.NONE },
                enabled = enabled,
                label = { Text("Sans mot de passe") },
            )
            FilterChip(
                selected = form.protection == Protection.PASSWORD,
                onClick = { form.protection = Protection.PASSWORD },
                enabled = enabled,
                label = { Text("Avec mot de passe") },
            )
        }
        Text(
            if (change != null) ChangeText.addHint(change) else problem ?: "",
            style = MaterialTheme.typography.bodySmall,
            color = scheme.onSurfaceVariant,
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            TextButton(onClick = { form.addOpen = false }) { Text("Annuler") }
            Button(onClick = { change?.let(vm::submitChange) }, enabled = enabled && change != null) { Text("Ajouter la plage") }
        }
    }
}

@Composable
private fun QuotaCard(list: BlockList, form: ChangeFormState, enabled: Boolean, vm: AppViewModel) {
    val scheme = MaterialTheme.colorScheme
    val current = list.quotaSecondsPerDay
    // Quota changé sur le Mac (ou appliqué à l’instant) : le réglage repart de la nouvelle valeur.
    var draft by remember(list.id, current) {
        mutableIntStateOf((form.quotaMinutes ?: ((current ?: 1800L) / 60).toInt()).coerceIn(1, ChangeText.MAX_QUOTA_MINUTES))
    }
    val guarded = ChangeText.guarded(list)
    val locked = ChangeText.hasLockedRange(list)
    // Liste à plage verrouillée : le Mac refuse tout ce qui l’affaiblit, donc plus de temps permis.
    val refused = locked && ChangeText.quotaWeakens(current, draft)
    SectionCard {
        Text("Quota du jour", style = MaterialTheme.typography.titleMedium)
        Text(
            if (current != null) "Temps permis par jour : " + Format.duration(current) + "." else "Pas de quota du jour pour cette limite.",
            style = MaterialTheme.typography.bodyMedium,
            color = scheme.onSurfaceVariant,
        )
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedButton(
                onClick = { draft = ChangeText.nextQuota(draft, up = false) },
                enabled = enabled && draft > ChangeText.MIN_QUOTA_MINUTES,
                modifier = Modifier.semantics { contentDescription = "Moins de temps" },
            ) { Text("−", style = MaterialTheme.typography.titleLarge) }
            Text(
                Format.duration(draft * 60L),
                style = MaterialTheme.typography.headlineSmall,
                textAlign = TextAlign.Center,
                modifier = Modifier.weight(1f),
            )
            OutlinedButton(
                onClick = { draft = ChangeText.nextQuota(draft, up = true) },
                enabled = enabled && draft < ChangeText.MAX_QUOTA_MINUTES,
                modifier = Modifier.semantics { contentDescription = "Plus de temps" },
            ) { Text("+", style = MaterialTheme.typography.titleLarge) }
        }
        if (form.removingQuota && current != null) {
            Text(ChangeText.REMOVE_QUOTA_HINT, style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                TextButton(onClick = { form.removingQuota = false }) { Text("Garder le quota") }
                Button(onClick = { vm.submitChange(ListChange.SetQuota(null)) }, enabled = enabled) { Text("Retirer le quota") }
            }
        } else {
            Text(ChangeText.quotaHint(current, draft, guarded, locked), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                if (current != null) {
                    TextButton(onClick = { form.closeAll(); form.removingQuota = true }, enabled = enabled) { Text("Retirer le quota") }
                }
                Spacer(Modifier.weight(1f))
                Button(onClick = { vm.submitChange(ListChange.SetQuota(draft * 60L)) }, enabled = enabled && draft * 60L != current && !refused) {
                    Text(if (ChangeText.quotaWeakens(current, draft) && guarded) "Demander ce quota" else "Régler ce quota")
                }
            }
        }
    }
}

/**
 * Suivi de la dernière demande : en attente sur le Mac (temps restant, « Annuler la demande »), puis son
 * résultat. Affiché dans l’écran de la demande et en haut de « Limites ».
 */
@Composable
fun ChangeTicketCard(ticket: ChangeTicket, vm: AppViewModel, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    val (container, content) = when (ticket.status) {
        ChangeStatus.PENDING -> scheme.tertiaryContainer to scheme.onTertiaryContainer
        ChangeStatus.APPLIED -> scheme.primaryContainer to scheme.onPrimaryContainer
        ChangeStatus.DECLINED, ChangeStatus.FAILED -> scheme.errorContainer to scheme.onErrorContainer
        else -> scheme.surfaceContainerHighest to scheme.onSurface
    }
    val left = rememberWaitSeconds(ticket.deadlineMillis.takeIf { ticket.pending })
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(containerColor = container, contentColor = content),
    ) {
        Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(ChangeText.ticketTitle(ticket), style = MaterialTheme.typography.titleMedium)
            Text("« " + ticket.listName + " » · " + ticket.summary, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
            Text(ChangeText.ticketText(ticket), style = MaterialTheme.typography.bodyMedium)
            if (ticket.pending) {
                if (left > 0) {
                    Text("Encore " + ChangeText.countdown(left) + ".", style = MaterialTheme.typography.labelLarge)
                    LinearProgressIndicator(
                        progress = { (left.toFloat() / ChangeStatus.WINDOW_SECONDS).coerceIn(0f, 1f) },
                        modifier = Modifier.fillMaxWidth().height(6.dp),
                        color = content,
                        trackColor = content.copy(alpha = 0.18f),
                        strokeCap = StrokeCap.Round,
                        drawStopIndicator = {},
                    )
                } else {
                    Text("Le délai est passé : lecture de la réponse du Mac…", style = MaterialTheme.typography.labelLarge)
                }
                ticket.readError?.let {
                    Text(
                        if (ticket.stalled) "$it L’état de la demande n’a pas pu être lu." else "$it Nouvelle lecture dans un instant.",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                    if (ticket.stalled) TextButton(onClick = vm::recheckChange) { Text("Relire") }
                    TextButton(onClick = vm::cancelChange, enabled = !ticket.cancelling) { Text("Annuler la demande") }
                }
            } else {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = vm::dismissTicket) { Text("OK") }
                }
            }
        }
    }
}
