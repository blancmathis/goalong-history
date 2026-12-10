package ai.goalong.companion.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle

private data class TabSpec(val tab: Tab, val label: String, val title: String, val selected: ImageVector, val icon: ImageVector)

private val TABS = listOf(
    TabSpec(Tab.TODAY, "Aujourd’hui", "Aujourd’hui", Icons.Filled.Home, Icons.Outlined.Home),
    TabSpec(Tab.LIMITS, "Limites", "Limites", Icons.Filled.Lock, Icons.Outlined.Lock),
    TabSpec(Tab.PLAN, "À faire", "À faire", Icons.Filled.CheckCircle, Icons.Outlined.CheckCircle),
    TabSpec(Tab.SETTINGS, "Réglages", "Réglages", Icons.Filled.Settings, Icons.Outlined.Settings),
)

@Composable
fun GoalongRoot(vm: AppViewModel, onScan: () -> Unit) {
    val state by vm.state.collectAsStateWithLifecycle()
    GoalongContent(state, vm, onScan)
}

/** Tout l’écran pour un état donné (séparé pour les captures et les tests). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GoalongContent(state: UiState, vm: AppViewModel, onScan: () -> Unit, changeForm: ChangeFormState? = null) {
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(state.message) {
        state.message?.let { snackbar.showSnackbar(it); vm.consumeMessage() }
    }
    val scheme = MaterialTheme.colorScheme

    if (state.pairing == null) {
        Scaffold(snackbarHost = { SnackbarHost(snackbar) }, containerColor = scheme.background) { padding ->
            PairScreen(state, vm, onScan, Modifier.padding(padding))
        }
        return
    }

    val spec = TABS.first { it.tab == state.tab }
    val change = state.change
    // « Demander une modification » : un écran à part, avec retour. Appareil retiré : on revient au bandeau.
    if (change != null && !state.revoked) {
        BackHandler(onBack = vm::closeChange)
        Scaffold(
            containerColor = scheme.background,
            snackbarHost = { SnackbarHost(snackbar) },
            topBar = {
                TopAppBar(
                    title = {
                        Column {
                            Text("Demander une modification", style = MaterialTheme.typography.titleLarge)
                            Text("Limite « " + change.listName + " »", style = MaterialTheme.typography.labelMedium, color = scheme.onSurfaceVariant)
                        }
                    },
                    navigationIcon = {
                        IconButton(onClick = vm::closeChange) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Retour") }
                    },
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = scheme.background),
                )
            },
        ) { padding ->
            Box(Modifier.fillMaxSize().padding(padding)) {
                ChangeRequestScreen(state, vm, PaddingValues(top = 4.dp, bottom = 16.dp), changeForm)
            }
        }
    } else Scaffold(
        containerColor = scheme.background,
        snackbarHost = { SnackbarHost(snackbar) },
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text(spec.title, style = MaterialTheme.typography.titleLarge)
                        Text(
                            "Goalong · " + (state.status?.macName ?: state.pairing.macName),
                            style = MaterialTheme.typography.labelMedium,
                            color = scheme.onSurfaceVariant,
                        )
                    }
                },
                actions = {
                    IconButton(onClick = vm::refresh, enabled = !state.refreshing) {
                        Icon(Icons.Filled.Refresh, contentDescription = "Actualiser")
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = scheme.background),
            )
        },
        bottomBar = {
            NavigationBar(containerColor = scheme.surfaceContainerLow) {
                TABS.forEach { t ->
                    val selected = t.tab == state.tab
                    NavigationBarItem(
                        selected = selected,
                        onClick = { vm.selectTab(t.tab) },
                        icon = { Icon(if (selected) t.selected else t.icon, contentDescription = null) },
                        label = { Text(t.label) },
                        colors = NavigationBarItemDefaults.colors(indicatorColor = scheme.primaryContainer),
                    )
                }
            }
        },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = state.refreshing,
            onRefresh = vm::refresh,
            modifier = Modifier.fillMaxSize().padding(padding),
        ) {
            val inner = PaddingValues(top = 4.dp, bottom = 16.dp)
            val dataTab = state.tab != Tab.SETTINGS
            Column(Modifier.fillMaxSize()) {
                Banners(state, vm, Modifier.padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 8.dp))
                // Appareil retiré : les données d’une liaison morte ne sont plus montrées comme actuelles.
                if (!(state.revoked && dataTab)) {
                    // Dernière lecture en échec : ce qui reste à l’écran est grisé (le bandeau dit de quand il date).
                    Box(Modifier.weight(1f).alpha(if (state.stale && dataTab) 0.55f else 1f)) {
                        when (state.tab) {
                            Tab.TODAY -> TodayScreen(state, vm, inner)
                            Tab.LIMITS -> LimitsScreen(state, vm, inner)
                            Tab.PLAN -> PlanScreen(state, vm, inner)
                            Tab.SETTINGS -> SettingsScreen(state, vm, inner)
                        }
                    }
                }
            }
        }
    }

    state.dialog?.let { RequestPasswordDialog(it, vm) }

    state.pendingLink?.let { link ->
        AlertDialog(
            onDismissRequest = vm::cancelLink,
            title = { Text("Relier à un autre Mac ?") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(
                        "Ce téléphone est relié à « " + state.pairing.macName + " ». Le relier à « " +
                            (link.macName ?: link.host) + " » remplacera cette liaison.",
                    )
                    // Un refus du Mac (code faux, Mac injoignable…) s’affiche ici : l’écran « Relier » n’est pas visible.
                    state.pairError?.let { Text(it, color = scheme.error, style = MaterialTheme.typography.bodyMedium) }
                }
            },
            confirmButton = {
                Button(onClick = { vm.confirmPair(link) }, enabled = !state.pairBusy) {
                    if (state.pairBusy) {
                        CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = scheme.onPrimary)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(if (state.pairError != null && !state.pairBusy) "Réessayer" else "Remplacer")
                }
            },
            dismissButton = { TextButton(onClick = vm::cancelLink, enabled = !state.pairBusy) { Text("Annuler") } },
        )
    }
}
