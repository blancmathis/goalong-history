package ai.goalong.companion.ui

import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.ListMode
import ai.goalong.companion.data.ListToday
import ai.goalong.companion.data.Protection
import ai.goalong.companion.data.RequestKind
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AlertDialogDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import kotlinx.coroutines.delay

@Composable
fun LimitsScreen(state: UiState, vm: AppViewModel, contentPadding: PaddingValues) {
    val scheme = MaterialTheme.colorScheme
    val todayLists = state.today?.lists ?: emptyList()
    val byId = state.blockLists.associateBy { it.id }
    val known = todayLists.map { it.id }.toSet()
    val others = state.blockLists.filter { it.id !in known }
    // Après « trop d’essais » : l’attente est écrite sur chaque liste, les demandes sont bloquées.
    val waitSeconds = rememberWaitSeconds(state.requestRetryAtMillis)
    LazyColumn(
        contentPadding = contentPadding,
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier.padding(horizontal = 16.dp),
    ) {
        item {
            Text(
                "Lever une limite demande votre mot de passe Goalong, comme sur le Mac. Une limite verrouillée ne se lève pas.",
                style = MaterialTheme.typography.bodyMedium,
                color = scheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
        }
        // Demande de modification en attente sur le Mac, ou son résultat pas encore lu.
        state.ticket?.let { ticket -> item(key = "ticket") { ChangeTicketCard(ticket, vm) } }
        if (todayLists.isEmpty() && others.isEmpty()) {
            item {
                if (state.today == null) LoadingOrEmpty(state)
                else SectionCard { Text("Aucune limite sur le Mac.", style = MaterialTheme.typography.bodyLarge) }
            }
        }
        val ordered = todayLists.sortedWith(compareByDescending<ListToday> { it.blockingNow }.thenByDescending { it.pausedUntil != null }.thenBy { it.name })
        items(ordered, key = { it.id }) { list -> ListCard(list, byId[list.id], vm, waitSeconds, state.requestRetryAtMillis) }
        if (others.isNotEmpty()) {
            item { SectionTitle("Autres limites") }
            items(others, key = { "o-" + it.id }) { b -> OtherListCard(b, vm) }
        }
        item { Spacer(Modifier.height(8.dp)) }
    }
}

fun listStatusLine(l: ListToday): String {
    // L’état (« Active », « En pause ») est déjà dans la pastille : ici, seulement l’heure.
    Format.clock(l.pausedUntil)?.let { return "Reprend à $it" }
    if (l.quotaReached && !l.activeNow) return "Quota du jour atteint"
    if (l.activeNow) return Format.clock(l.activeUntil)?.let { "Jusqu’à $it" } ?: "Sans heure de fin"
    l.nextRange?.let { r ->
        val start = Format.clock(r.start); val end = Format.clock(r.end)?.substringAfterLast(' ')
        if (start != null) return "Prochaine plage : " + start + (end?.let { "–$it" } ?: "")
    }
    l.quota?.let { q -> return "Quota : " + Format.duration(q.usedSecondsTotal) + " sur " + Format.duration(q.limitSeconds) }
    return "Pas de plage pour le moment"
}

@Composable
fun ListStatusPill(l: ListToday) {
    val scheme = MaterialTheme.colorScheme
    when {
        l.pausedUntil != null -> StatusPill("En pause", scheme.secondaryContainer, scheme.onSecondaryContainer)
        l.blockingNow -> StatusPill("Active", scheme.primary, scheme.onPrimary)
        else -> StatusPill("Inactive", scheme.surfaceContainerHigh, scheme.onSurfaceVariant)
    }
}

/** Ce que fait la limite, d’après son contenu quand il est connu : « Bloque un site », « Bloque des apps »… */
internal fun modeText(mode: String, apps: Int? = null, sites: Int? = null, allSites: Boolean = false): String {
    val hasApps = apps == null || apps > 0
    val hasSites = sites == null || sites > 0
    // Motif « * » : tous les sites (ce n’est pas « un site »).
    if (allSites && mode != ListMode.ALLOW_ONLY) return if (apps != null && apps > 0) "Bloque des apps et tous les sites" else "Bloque tous les sites"
    if (mode == ListMode.ALLOW_ONLY) {
        return when {
            hasApps && hasSites -> "Autorise seulement quelques apps et sites"
            hasSites -> "Autorise seulement quelques sites"
            else -> "Autorise seulement quelques apps"
        }
    }
    return when {
        hasApps && hasSites -> "Bloque des apps et des sites"
        hasSites -> if (sites == 1) "Bloque un site" else "Bloque des sites"
        hasApps -> if (apps == 1) "Bloque une app" else "Bloque des apps"
        else -> "Ne bloque rien pour le moment"
    }
}

private fun modeText(mode: String, details: BlockList?) =
    modeText(mode, details?.apps?.size, details?.sites?.size, allSites = details?.sites?.contains("*") == true)

/** La protection, sur sa propre ligne. */
internal fun protectionText(p: String) = when (p) {
    Protection.PASSWORD -> "Se lève avec le mot de passe"
    Protection.LOCKED -> "Verrouillée"
    else -> "Sans protection"
}

/** Deux petites lignes sous le nom : ce que fait la limite, puis sa protection. */
@Composable
private fun ModeAndProtection(mode: String, protection: String, details: BlockList?) {
    val scheme = MaterialTheme.colorScheme
    Text(modeText(mode, details), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
    Text(protectionText(protection), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
}

@Composable
private fun ListCard(l: ListToday, details: BlockList?, vm: AppViewModel, waitSeconds: Long, retryAtMillis: Long?) {
    val scheme = MaterialTheme.colorScheme
    SectionCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(l.name, style = MaterialTheme.typography.titleLarge)
                ModeAndProtection(l.mode, l.protection, details)
            }
            ListStatusPill(l)
        }
        Text(listStatusLine(l), style = MaterialTheme.typography.bodyLarge)

        l.quota?.let { q ->
            val fraction = if (q.limitSeconds > 0) (q.usedSecondsTotal.toFloat() / q.limitSeconds).coerceIn(0f, 1f) else 1f
            Column {
                Row {
                    Text("Quota commun : " + Format.duration(q.usedSecondsTotal) + " sur " + Format.duration(q.limitSeconds), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                    Text(if (q.remainingSeconds > 0) "reste " + Format.duration(q.remainingSeconds) else "atteint", style = MaterialTheme.typography.labelLarge, color = if (q.remainingSeconds > 0) scheme.primary else scheme.error)
                }
                Spacer(Modifier.height(6.dp))
                LinearProgressIndicator(
                    progress = { fraction },
                    modifier = Modifier.fillMaxWidth().height(8.dp),
                    color = if (q.remainingSeconds > 0) scheme.primary else scheme.error,
                    trackColor = scheme.surfaceContainerHigh,
                    strokeCap = StrokeCap.Round,
                    drawStopIndicator = {},
                )
            }
        }

        details?.let { RangesText(it, l.protection) }

        when {
            l.pausedUntil != null -> {}
            !l.blockingNow -> {}
            l.isLocked -> Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Lock, contentDescription = null, tint = scheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text("Verrouillée : elle ne se lève pas avant la fin.", style = MaterialTheme.typography.bodyMedium, color = scheme.onSurfaceVariant)
            }
            l.twoPasswordsNow -> Text(
                "Bloquée par deux mots de passe à la fois : elle se lève sur le Mac.",
                style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant,
            )
            l.isPassword -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val canAsk = waitSeconds == 0L
                l.passwordName?.let {
                    Text("Avec le mot de passe « $it ».", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilledTonalButton(onClick = { vm.openRequest(l, RequestKind.PAUSE_5) }, enabled = canAsk, modifier = Modifier.weight(1f)) { Text("Pause 5 min") }
                    FilledTonalButton(onClick = { vm.openRequest(l, RequestKind.PAUSE_15) }, enabled = canAsk, modifier = Modifier.weight(1f)) { Text("Pause 15 min") }
                }
                OutlinedButton(onClick = { vm.openRequest(l, RequestKind.STOP_ONCE) }, enabled = canAsk, modifier = Modifier.fillMaxWidth()) { Text("Arrêter cette fois") }
                if (!canAsk) {
                    Text(
                        "Trop de mots de passe faux. " + Format.retryIn(waitSeconds, retryAtMillis),
                        style = MaterialTheme.typography.bodySmall,
                        color = scheme.onSurfaceVariant,
                    )
                }
            }
            else -> Text("Sans mot de passe : pas de pause depuis ce téléphone.", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
        }
        details?.let { ChangeLink(it, vm) }
    }
}

/** Ouvre « Demander une modification » : plages et quota du jour de cette liste. */
@Composable
private fun ChangeLink(list: BlockList, vm: AppViewModel) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
        TextButton(onClick = { vm.openChange(list.id) }) { Text("Demander une modification") }
    }
}

@Composable
private fun RangesText(b: BlockList, shownProtection: String) {
    val scheme = MaterialTheme.colorScheme
    val lines = b.ranges.take(4).map { r ->
        // La protection d’une plage n’est écrite que si elle diffère de celle déjà affichée sous le nom.
        val own = r.protection?.takeIf { it != shownProtection }
        Format.weekdays(r.weekdays) + " · " + r.start + "–" + r.end + (if (r.overnight) " le lendemain" else "") +
            (if (own == Protection.LOCKED) " · verrouillée" else if (own == Protection.PASSWORD) " · mot de passe" else if (own == Protection.NONE) " · sans protection" else "")
    }
    val extra = b.ranges.size - lines.size
    if (lines.isEmpty() && b.quotaSecondsPerDay == null) return
    Column {
        lines.forEach { Text(it, style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant) }
        if (extra > 0) Text("et $extra autre(s) plage(s)", style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
        val content = listOfNotNull(
            b.apps.size.takeIf { it > 0 }?.let { "$it app" + if (it > 1) "s" else "" },
            // « * » : « Bloque tous les sites » est déjà écrit sous le nom.
            if ("*" in b.sites) null else b.sites.size.takeIf { it > 0 }?.let { "$it site" + if (it > 1) "s" else "" },
        )
        if (content.isNotEmpty()) Text(content.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
    }
}

@Composable
private fun OtherListCard(b: BlockList, vm: AppViewModel) {
    SectionCard {
        Text(b.name, style = MaterialTheme.typography.titleMedium)
        ModeAndProtection(b.mode, b.protection, b)
        RangesText(b, b.protection)
        ChangeLink(b, vm)
    }
}

/** Lot MP : le champ nomme le mot de passe que le Mac attend pour ce blocage (le nommé, sinon le général). */
internal fun passwordFieldLabel(list: ListToday) =
    list.passwordName?.let { "Mot de passe « $it »" } ?: "Mot de passe Goalong"

/** État du formulaire de mot de passe (jamais enregistré). */
class RequestFormState(initialPassword: String = "") {
    var password by mutableStateOf(initialPassword)
    var visible by mutableStateOf(false)
}

private fun requestTitle(kind: RequestKind) = when (kind) {
    RequestKind.PAUSE_5 -> "Pause de 5 min"
    RequestKind.PAUSE_15 -> "Pause de 15 min"
    RequestKind.STOP_ONCE -> "Arrêter cette fois"
}

/** Secondes d’attente restantes après « trop d’essais » (0 si on peut réessayer). */
@Composable
internal fun rememberWaitSeconds(retryAt: Long?): Long {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(retryAt) {
        while (retryAt != null && System.currentTimeMillis() < retryAt) {
            now = System.currentTimeMillis(); delay(500)
        }
        now = System.currentTimeMillis()
    }
    return retryAt?.let { ((it - now + 999) / 1000).coerceAtLeast(0) } ?: 0
}

@Composable
private fun RequestBody(dialog: RequestDialog, form: RequestFormState, canSubmit: Boolean, waitSeconds: Long, vm: AppViewModel) {
    val scheme = MaterialTheme.colorScheme
    val explain = when (dialog.kind) {
        RequestKind.STOP_ONCE -> "« " + dialog.list.name + " » s’arrête pour la plage en cours. Elle reviendra à la prochaine."
        else -> "« " + dialog.list.name + " » reprend toute seule après la pause."
    }
    // Une réponse du Mac est affichée : elle seule parle (un seul message d’erreur).
    val help: (@Composable () -> Unit)? = if (dialog.error != null) null else {
        {
            Text(
                if (form.password.any { it.isUpperCase() }) "Ce que vous avez tapé contient des majuscules : vérifiez-les."
                else "Attention aux majuscules : « Test123 » et « test123 » sont différents.",
            )
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(explain, style = MaterialTheme.typography.bodyMedium)
        OutlinedTextField(
            value = form.password,
            onValueChange = { form.password = it },
            label = { Text(passwordFieldLabel(dialog.list)) },
            singleLine = true,
            visualTransformation = if (form.visible) VisualTransformation.None else PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done, autoCorrectEnabled = false),
            keyboardActions = KeyboardActions(onDone = { if (canSubmit) vm.submitRequest(form.password) }),
            trailingIcon = { TextButton(onClick = { form.visible = !form.visible }) { Text(if (form.visible) "Masquer" else "Afficher") } },
            supportingText = help,
            isError = dialog.error != null,
            modifier = Modifier.fillMaxWidth(),
        )
        dialog.error?.let { Text(it, color = scheme.error, style = MaterialTheme.typography.bodyMedium) }
        if (waitSeconds > 0) Text(Format.retryIn(waitSeconds, dialog.retryAtMillis), style = MaterialTheme.typography.bodyMedium, color = scheme.onSurfaceVariant)
    }
}

@Composable
private fun ConfirmButton(dialog: RequestDialog, form: RequestFormState, canSubmit: Boolean, vm: AppViewModel) {
    Button(onClick = { vm.submitRequest(form.password) }, enabled = canSubmit) {
        if (dialog.busy) {
            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
            Spacer(Modifier.width(8.dp))
        }
        Text("Valider")
    }
}

/** Mot de passe pour une pause ou « Arrêter cette fois ». Le mot de passe n’est jamais gardé. */
@Composable
fun RequestPasswordDialog(dialog: RequestDialog, vm: AppViewModel) {
    val form = remember(dialog.list.id, dialog.kind) { RequestFormState() }
    val waitSeconds = rememberWaitSeconds(dialog.retryAtMillis)
    val canSubmit = !dialog.busy && form.password.isNotEmpty() && waitSeconds == 0L
    AlertDialog(
        onDismissRequest = { if (!dialog.busy) vm.dismissRequest() },
        title = { Text(requestTitle(dialog.kind)) },
        text = { RequestBody(dialog, form, canSubmit, waitSeconds, vm) },
        confirmButton = { ConfirmButton(dialog, form, canSubmit, vm) },
        dismissButton = { TextButton(onClick = vm::dismissRequest, enabled = !dialog.busy) { Text("Annuler") } },
        // Le mot de passe peut être affiché en clair : pas de capture d’écran ni d’aperçu de cette fenêtre.
        properties = DialogProperties(securePolicy = SecureFlagPolicy.SecureOn),
    )
}

/**
 * Le même dialogue dessiné dans l’écran, sur un voile. Sert aux captures : Robolectric ne rend pas
 * les fenêtres de dialogue. Même titre, même contenu, mêmes boutons, mêmes formes M3.
 */
@Composable
fun RequestPasswordPanel(dialog: RequestDialog, vm: AppViewModel, initialPassword: String = "") {
    val form = remember { RequestFormState(initialPassword) }
    val waitSeconds = rememberWaitSeconds(dialog.retryAtMillis)
    val canSubmit = !dialog.busy && form.password.isNotEmpty() && waitSeconds == 0L
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.32f)), contentAlignment = Alignment.Center) {
        Surface(
            shape = AlertDialogDefaults.shape,
            color = AlertDialogDefaults.containerColor,
            tonalElevation = AlertDialogDefaults.TonalElevation,
            modifier = Modifier.padding(horizontal = 24.dp),
        ) {
            Column(Modifier.padding(24.dp)) {
                Text(requestTitle(dialog.kind), style = MaterialTheme.typography.headlineSmall)
                Spacer(Modifier.height(16.dp))
                RequestBody(dialog, form, canSubmit, waitSeconds, vm)
                Spacer(Modifier.height(24.dp))
                Row(Modifier.align(Alignment.End), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(onClick = vm::dismissRequest) { Text("Annuler") }
                    ConfirmButton(dialog, form, canSubmit, vm)
                }
            }
        }
    }
}
