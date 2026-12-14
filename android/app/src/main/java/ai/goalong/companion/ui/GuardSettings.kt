package ai.goalong.companion.ui

import ai.goalong.companion.block.GuardEnv
import ai.goalong.companion.data.ListMode
import ai.goalong.companion.data.NoticePlanner
import android.content.ActivityNotFoundException
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp

/** Textes du réglage « Bloquer sur ce téléphone » (purs, testés sur la JVM). */
object GuardText {
    const val TITLE = "Bloquer sur ce téléphone"
    const val SUBTITLE = "Couvre les apps des listes du Mac pendant leurs plages, quand leur quota est épuisé, et pendant un blocage lancé sur le Mac."
    const val FOLIO = "Folio est votre écran d’accueil et applique déjà les limites de Goalong. Goalong ne bloque pas en plus, pour éviter deux écrans de blocage."
    const val DISCLOSURE = "Dernière étape : allumez « Goalong » dans Réglages › Accessibilité. " +
        "Goalong lit seulement le nom de l’app qui s’ouvre, pour la couvrir si une liste la bloque. " +
        "Il ne lit ni l’écran, ni ce que vous tapez, et n’envoie rien."
    const val RESTRICTED = "Réglage grisé (« Paramètre restreint ») ? Ouvrez Infos sur l’appli › ⋮ › Autoriser les paramètres restreints, puis revenez ici."
    const val SERVICE_WITHOUT_SWITCH = "Le service d’accessibilité de Goalong est allumé, mais le blocage est coupé : rien n’est couvert. Vous pouvez éteindre le service dans Réglages › Accessibilité."
    const val QUOTA_WITHOUT_USAGE = "Quotas : sans l’accès aux données d’utilisation, Goalong suit le reste donné par le Mac, relu toutes les 15 min."

    fun active(lists: Int) = when (lists) {
        0 -> "Actif. Aucune liste du Mac ne touche ce téléphone pour l’instant."
        1 -> "Actif. 1 liste du Mac s’applique à ce téléphone."
        else -> "Actif. $lists listes du Mac s’appliquent à ce téléphone."
    }
}

@Composable
fun GuardSettings(state: UiState, vm: AppViewModel) {
    val scheme = MaterialTheme.colorScheme
    val context = LocalContext.current
    val phoneLists = state.blockLists.filter { NoticePlanner.touchesPhone(it) }
    SectionCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(GuardText.TITLE, style = MaterialTheme.typography.titleMedium)
                Text(GuardText.SUBTITLE, style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            }
            Spacer(Modifier.width(12.dp))
            Switch(checked = state.guardEnabled, onCheckedChange = vm::setGuardEnabled)
        }
        when {
            state.folioActive && state.guardEnabled -> Notice(GuardText.FOLIO)
            state.guardEnabled && !state.guardService -> {
                Notice(
                    GuardText.DISCLOSURE,
                    detail = GuardText.RESTRICTED,
                    action = {
                        TextButton(onClick = {
                            try { context.startActivity(GuardEnv.appInfoIntent(context)) } catch (e: ActivityNotFoundException) { }
                        }) { Text("Infos sur l’appli") }
                        TextButton(onClick = { runCatching { context.startActivity(GuardEnv.accessibilitySettingsIntent()) } }) {
                            Text("Ouvrir Accessibilité")
                        }
                    },
                )
            }
            state.guardEnabled -> {
                Text(GuardText.active(phoneLists.size), style = MaterialTheme.typography.bodyMedium)
                val quota = phoneLists.any { it.mode == ListMode.BLOCK && it.quotaSecondsPerDay != null }
                if (quota && !state.usageAccess) Text(GuardText.QUOTA_WITHOUT_USAGE, style = MaterialTheme.typography.bodySmall, color = scheme.onSurfaceVariant)
            }
            state.guardService -> Notice(GuardText.SERVICE_WITHOUT_SWITCH)
        }
    }
}
