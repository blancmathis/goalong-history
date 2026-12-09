package ai.goalong.companion.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
fun SectionCard(modifier: Modifier = Modifier, container: Color = MaterialTheme.colorScheme.surfaceContainerLowest, content: @Composable ColumnScope.() -> Unit) {
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = CardDefaults.cardColors(containerColor = container),
        elevation = CardDefaults.cardElevation(defaultElevation = 0.dp),
    ) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
    }
}

/** Titre de section. `action` : un lien à droite du titre (« Voir les limites »). */
@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier, action: String? = null, onAction: () -> Unit = {}) {
    val scheme = MaterialTheme.colorScheme
    if (action == null) {
        Text(text, style = MaterialTheme.typography.labelLarge, color = scheme.onSurfaceVariant, modifier = modifier.padding(start = 4.dp, top = 8.dp, bottom = 2.dp))
        return
    }
    // Toute la ligne se touche (cible large), sans la hauteur d'un bouton : même écart que les autres titres.
    Row(
        modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.small)
            .clickable(role = Role.Button, onClick = onAction)
            .padding(start = 4.dp, end = 4.dp, top = 10.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, style = MaterialTheme.typography.labelLarge, color = scheme.onSurfaceVariant, modifier = Modifier.weight(1f))
        Text(action, style = MaterialTheme.typography.labelLarge, color = scheme.primary)
    }
}

/** Pastille d’état : « Active », « En pause », … */
@Composable
fun StatusPill(text: String, container: Color, content: Color) {
    Box(
        Modifier
            .clip(RoundedCornerShape(50))
            .background(container)
            .padding(horizontal = 10.dp, vertical = 4.dp),
    ) {
        Text(text, style = MaterialTheme.typography.labelMedium, color = content, fontWeight = FontWeight.SemiBold)
    }
}

enum class DeviceKind(val label: String) { PHONE("Téléphone"), TABLET("Tablette"), MAC("Mac") }

/** Le Mac envoie « platform » (android, ios, web) : la tablette se reconnaît à son nom. */
fun deviceKind(platform: String, name: String, id: String = ""): DeviceKind = when {
    platform == "mac" || platform == "macos" || id == "mac" -> DeviceKind.MAC
    name.contains("ipad", ignoreCase = true) || name.contains("tab", ignoreCase = true) -> DeviceKind.TABLET
    else -> DeviceKind.PHONE
}

/** Icône au trait (pas d'icône de téléphone ni de tablette dans material-icons-core). */
private fun strokeIcon(name: String, vararg paths: String): ImageVector =
    ImageVector.Builder(name = name, defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f).apply {
        paths.forEach {
            addPath(
                pathData = addPathNodes(it),
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 1.8f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
        }
    }.build()

private val PhoneGlyph by lazy {
    strokeIcon("Téléphone", "M8.5 2.5 h7 a2 2 0 0 1 2 2 v15 a2 2 0 0 1 -2 2 h-7 a2 2 0 0 1 -2 -2 v-15 a2 2 0 0 1 2 -2 z", "M11 18.5 h2")
}
private val TabletGlyph by lazy {
    strokeIcon("Tablette", "M6 2.5 h12 a2 2 0 0 1 2 2 v15 a2 2 0 0 1 -2 2 h-12 a2 2 0 0 1 -2 -2 v-15 a2 2 0 0 1 2 -2 z", "M10.5 18.5 h3")
}
private val MacGlyph by lazy {
    strokeIcon("Mac", "M6 5 h12 a1.5 1.5 0 0 1 1.5 1.5 v8.5 h-15 v-8.5 a1.5 1.5 0 0 1 1.5 -1.5 z", "M2.5 18.5 h19")
}

/** Rond gris avec l'icône de l'appareil. Gris : l'ambre reste aux pauses, le vert aux états actifs. */
@Composable
fun DeviceGlyph(kind: DeviceKind) {
    val scheme = MaterialTheme.colorScheme
    Box(Modifier.size(40.dp).clip(CircleShape).background(scheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
        Icon(
            when (kind) { DeviceKind.PHONE -> PhoneGlyph; DeviceKind.TABLET -> TabletGlyph; DeviceKind.MAC -> MacGlyph },
            contentDescription = kind.label,
            tint = scheme.onSurfaceVariant,
            modifier = Modifier.size(22.dp),
        )
    }
}

/** Ton d’un bandeau : information (bleu), état normal à connaître (gris), alerte (rouge). */
enum class NoticeTone { INFO, NEUTRAL, WARNING }

/** Bandeau d’information ou d’alerte. `detail` : second niveau, en petit sous le texte. */
@Composable
fun Notice(
    text: String,
    modifier: Modifier = Modifier,
    tone: NoticeTone = NoticeTone.INFO,
    icon: ImageVector? = null,
    detail: String? = null,
    action: (@Composable () -> Unit)? = null,
) {
    val scheme = MaterialTheme.colorScheme
    val warning = tone == NoticeTone.WARNING
    val container = when (tone) {
        NoticeTone.WARNING -> scheme.errorContainer
        NoticeTone.NEUTRAL -> scheme.surfaceContainerHighest
        NoticeTone.INFO -> scheme.tertiaryContainer
    }
    val content = when (tone) {
        NoticeTone.WARNING -> scheme.onErrorContainer
        NoticeTone.NEUTRAL -> scheme.onSurface
        NoticeTone.INFO -> scheme.onTertiaryContainer
    }
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(containerColor = container, contentColor = content),
    ) {
        // Avec des boutons : ils portent déjà leur marge du bas.
        Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = if (action != null) 4.dp else 16.dp)) {
            Row(verticalAlignment = Alignment.Top) {
                Icon(icon ?: if (warning) Icons.Filled.Warning else Icons.Filled.Info, contentDescription = null, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(12.dp))
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(text, style = MaterialTheme.typography.bodyMedium)
                    if (detail != null) Text(detail, style = MaterialTheme.typography.bodySmall)
                }
            }
            if (action != null) {
                Spacer(Modifier.size(2.dp))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { action() }
            }
        }
    }
}
