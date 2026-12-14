package ai.goalong.companion.ui

import ai.goalong.companion.R
import ai.goalong.companion.data.PairLinks
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp

@Composable
fun PairScreen(state: UiState, vm: AppViewModel, onScan: () -> Unit, modifier: Modifier = Modifier) {
    val scheme = MaterialTheme.colorScheme
    @Suppress("DEPRECATION") val clipboard = LocalClipboardManager.current
    var address by rememberSaveable { mutableStateOf("") }
    var code by rememberSaveable { mutableStateOf("") }
    val scroll = rememberScrollState()
    // Une erreur s’affiche en haut : on remonte pour la montrer.
    LaunchedEffect(state.pairError) { if (state.pairError != null) scroll.animateScrollTo(0) }

    Column(
        modifier
            .fillMaxSize()
            .verticalScroll(scroll)
            .imePadding()
            .padding(horizontal = 24.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Spacer(Modifier.height(8.dp))
        Box(
            Modifier.size(72.dp).clip(RoundedCornerShape(22.dp)).background(scheme.primary),
            contentAlignment = Alignment.Center,
        ) {
            Image(painterResource(R.drawable.ic_launcher_foreground), contentDescription = null, modifier = Modifier.size(72.dp))
        }
        Text("Reliez ce téléphone au Mac", style = MaterialTheme.typography.headlineSmall)
        Text(
            "Goalong sur ce téléphone montre votre journée, vos limites et votre plan. Il envoie aussi le temps d’écran du téléphone à Goalong sur votre Mac.",
            style = MaterialTheme.typography.bodyLarge,
            color = scheme.onSurfaceVariant,
        )
        state.pairError?.let { Notice(it, tone = NoticeTone.WARNING) }

        val pending = state.pendingLink
        // QR lu : les trois étapes sont faites, il reste à confirmer.
        if (pending == null) {
            SectionCard {
                Step(1, "Activez Tailscale sur ce téléphone et sur le Mac, ou mettez-les sur le même Wi-Fi.")
                Step(2, "Sur le Mac : Goalong › Téléphone › Relier un téléphone.")
                Step(3, "Scannez le QR code, ou tapez l’adresse et le code affichés.")
            }
        }
        if (pending != null) {
            SectionCard(container = scheme.primaryContainer) {
                Text("Relier à « " + (pending.macName ?: "ce Mac") + " » ?", style = MaterialTheme.typography.titleLarge, color = scheme.onPrimaryContainer)
                Text(
                    "Adresse : " + pending.host + (if (pending.port != PairLinks.DEFAULT_PORT) ":" + pending.port else ""),
                    color = scheme.onPrimaryContainer,
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Code : ", color = scheme.onPrimaryContainer)
                    Text(
                        PairLinks.displayCode(pending.code),
                        color = scheme.onPrimaryContainer,
                        fontFamily = FontFamily.Monospace,
                        style = MaterialTheme.typography.titleMedium,
                    )
                }
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Button(onClick = { vm.confirmPair(pending) }, enabled = !state.pairBusy) {
                        if (state.pairBusy) {
                            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = scheme.onPrimary)
                            Spacer(Modifier.width(10.dp))
                        }
                        Text("Relier")
                    }
                    TextButton(onClick = vm::cancelLink, enabled = !state.pairBusy) { Text("Annuler") }
                }
            }
        } else {
            Button(onClick = onScan, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Scanner le QR code") }
            OutlinedButton(
                onClick = {
                    val text = clipboard.getText()?.text
                    if (text != null && text.trim().startsWith(PairLinks.SCHEME, ignoreCase = true)) vm.onLink(text)
                    else vm.onPasteMissing()
                },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Coller le lien copié") }

            Row(verticalAlignment = Alignment.CenterVertically) {
                HorizontalDivider(Modifier.weight(1f))
                Text("  ou à la main  ", style = MaterialTheme.typography.labelMedium, color = scheme.onSurfaceVariant)
                HorizontalDivider(Modifier.weight(1f))
            }

            OutlinedTextField(
                value = address,
                onValueChange = { address = it.filter { c -> c.isDigit() || c == '.' || c == ':' }.take(21) },
                label = { Text("Adresse Tailscale du Mac") },
                placeholder = { Text("100.x.y.z") },
                supportingText = { Text("Exemple : 100.x.y.z. Le Mac l’affiche avec le QR code. Par le Wi-Fi : scannez le QR, la saisie ne suffit pas.") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Next, autoCorrectEnabled = false),
                modifier = Modifier.fillMaxWidth(),
            )
            OutlinedTextField(
                value = code,
                onValueChange = { code = formatCodeInput(it) },
                label = { Text("Code (8 signes)") },
                placeholder = { Text("ABCD-EFGH") },
                singleLine = true,
                textStyle = MaterialTheme.typography.titleMedium.copy(fontFamily = FontFamily.Monospace),
                supportingText = { Text("Valable 10 minutes. Sans 0, O, 1 ni I.") },
                keyboardOptions = KeyboardOptions(
                    keyboardType = KeyboardType.Ascii,
                    capitalization = KeyboardCapitalization.Characters,
                    imeAction = ImeAction.Done,
                    autoCorrectEnabled = false,
                ),
                keyboardActions = KeyboardActions(onDone = { vm.manualPair(address, code) }),
                modifier = Modifier.fillMaxWidth(),
            )
            Button(
                onClick = { vm.manualPair(address, code) },
                enabled = !state.pairBusy && address.isNotBlank() && PairLinks.normalizeCode(code) != null,
                modifier = Modifier.fillMaxWidth(),
            ) {
                if (state.pairBusy) {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(10.dp))
                }
                Text("Relier")
            }
        }

        Text(
            "Les échanges avec le Mac sont chiffrés : par Tailscale, ou par le Wi-Fi avec le certificat du Mac vérifié (QR « Wi-Fi »). Sinon, rien ne part de ce téléphone. Votre mot de passe Goalong n’est jamais gardé ici.",
            style = MaterialTheme.typography.bodySmall,
            color = scheme.onSurfaceVariant,
        )
        Spacer(Modifier.height(8.dp))
    }
}

/** Majuscules, alphabet du code, tiret après 4 signes. */
internal fun formatCodeInput(raw: String): String {
    val allowed = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    val clean = raw.uppercase().filter { it in allowed }.take(8)
    return if (clean.length > 4) clean.substring(0, 4) + "-" + clean.substring(4) else clean
}

@Composable
private fun Step(n: Int, text: String) {
    val scheme = MaterialTheme.colorScheme
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(28.dp).clip(CircleShape).background(scheme.primaryContainer), contentAlignment = Alignment.Center) {
            Text(n.toString(), style = MaterialTheme.typography.labelLarge, color = scheme.onPrimaryContainer)
        }
        Spacer(Modifier.width(12.dp))
        Text(text, style = MaterialTheme.typography.bodyMedium)
    }
}
