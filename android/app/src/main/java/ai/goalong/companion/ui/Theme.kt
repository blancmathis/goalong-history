package ai.goalong.companion.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Vert Goalong (calme, « on avance ») et ambre pour les pauses. */
object GoalongColors {
    val Green = Color(0xFF1F6F5C)
    val Amber = Color(0xFFF2B33D)
    val Red = Color(0xFFB3261E)
}

private val Light = lightColorScheme(
    primary = GoalongColors.Green,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFCDEBDD),
    onPrimaryContainer = Color(0xFF07291F),
    secondary = Color(0xFF8C5A00),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFFFE1B0),
    onSecondaryContainer = Color(0xFF2E1B00),
    tertiary = Color(0xFF3F5F8C),
    tertiaryContainer = Color(0xFFD7E3FF),
    onTertiaryContainer = Color(0xFF0D1F3A),
    background = Color(0xFFF7F8F6),
    onBackground = Color(0xFF191C1B),
    surface = Color(0xFFF7F8F6),
    onSurface = Color(0xFF191C1B),
    surfaceVariant = Color(0xFFDDE5E0),
    onSurfaceVariant = Color(0xFF414945),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFF1F4F1),
    surfaceContainer = Color(0xFFEBEFEC),
    surfaceContainerHigh = Color(0xFFE5EAE6),
    surfaceContainerHighest = Color(0xFFDFE4E0),
    outline = Color(0xFF717975),
    outlineVariant = Color(0xFFC1C9C4),
    error = GoalongColors.Red,
    errorContainer = Color(0xFFF9DEDC),
    onErrorContainer = Color(0xFF410E0B),
)

private val Dark = darkColorScheme(
    primary = Color(0xFF8FD3BA),
    onPrimary = Color(0xFF003828),
    primaryContainer = Color(0xFF14513F),
    onPrimaryContainer = Color(0xFFCDEBDD),
    secondary = Color(0xFFF2C06B),
    onSecondary = Color(0xFF452B00),
    // Ambre sourd : les boutons « Pause » ne dominent pas l'écran sombre (revue, détail 11).
    secondaryContainer = Color(0xFF4A3A1C),
    onSecondaryContainer = Color(0xFFFFE1B0),
    tertiary = Color(0xFFAAC7FF),
    tertiaryContainer = Color(0xFF274774),
    onTertiaryContainer = Color(0xFFD7E3FF),
    background = Color(0xFF111413),
    onBackground = Color(0xFFE1E3E0),
    surface = Color(0xFF111413),
    onSurface = Color(0xFFE1E3E0),
    surfaceVariant = Color(0xFF414945),
    onSurfaceVariant = Color(0xFFC1C9C4),
    // Couleur des cartes : plus claire que le fond, comme en clair (pas d'élévation inversée).
    surfaceContainerLowest = Color(0xFF1A1E1C),
    surfaceContainerLow = Color(0xFF191C1B),
    surfaceContainer = Color(0xFF1D201F),
    surfaceContainerHigh = Color(0xFF272B29),
    surfaceContainerHighest = Color(0xFF323634),
    outline = Color(0xFF8B938E),
    outlineVariant = Color(0xFF414945),
    error = Color(0xFFF2B8B5),
    errorContainer = Color(0xFF8C1D18),
    onErrorContainer = Color(0xFFF9DEDC),
)

private val BaseType = Typography()
private val GoalongType = BaseType.copy(
    displaySmall = BaseType.displaySmall.copy(fontWeight = FontWeight.SemiBold, letterSpacing = (-0.5).sp),
    headlineMedium = BaseType.headlineMedium.copy(fontWeight = FontWeight.SemiBold),
    headlineSmall = BaseType.headlineSmall.copy(fontWeight = FontWeight.SemiBold),
    titleLarge = BaseType.titleLarge.copy(fontWeight = FontWeight.SemiBold),
    titleMedium = BaseType.titleMedium.copy(fontWeight = FontWeight.SemiBold),
    labelLarge = BaseType.labelLarge.copy(fontWeight = FontWeight.SemiBold),
)

private val GoalongShapes = Shapes(
    small = RoundedCornerShape(10.dp),
    medium = RoundedCornerShape(16.dp),
    large = RoundedCornerShape(24.dp),
)

@Composable
fun GoalongTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (dark) Dark else Light, typography = GoalongType, shapes = GoalongShapes, content = content)
}
