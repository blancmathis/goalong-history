package ai.goalong.companion.ui

import ai.goalong.companion.data.AgendaSlot
import ai.goalong.companion.data.DayPlan
import ai.goalong.companion.data.PlanItem
import ai.goalong.companion.data.PlanProcess

enum class PlanRowKind { SLOT, ITEM, PROCESS }

/** Ce qu’une ligne attend de vous, ou son état quand le titre de la section ne le dit pas. Mots du Mac. */
enum class PlanBadge(val label: String, val needsYou: Boolean) {
    WAITING("Attend votre réponse", true),
    REVIEW("À relire", true),
    BLOCKED("À débloquer", true),
    QUEUED("À lancer", false),
    UNSCHEDULED("À replacer", false),
}

/** Une ligne de l’écran « À faire » : une plage de l’agenda, une action, ou un processus en parallèle. */
data class PlanRow(
    val key: String,
    val kind: PlanRowKind,
    val title: String,
    val startMinute: Int? = null,
    val endMinute: Int? = null,
    val meta: List<String> = emptyList(),
    val nextAction: String? = null,
    val doneWhen: String? = null,
    val question: String? = null,
    val badge: PlanBadge? = null,
)

/**
 * Le plan du jour rangé par état, pas par type :
 * - now (« En cours ») : la plage active, son action, les processus qui tournent ou qui vous attendent ;
 * - today (« Aujourd’hui ») : ce qui reste à faire ;
 * - done (« Faites ») ;
 * - aside : reporté, abandonné, annulé.
 */
data class PlanSections(
    val now: List<PlanRow>,
    val today: List<PlanRow>,
    val done: List<PlanRow>,
    val aside: List<PlanRow>,
    /** Actions faites, et actions qui comptent (faites + à faire ; pas les reportées ni les abandonnées). */
    val doneItems: Int,
    val countedItems: Int,
) {
    val isEmpty get() = now.isEmpty() && today.isEmpty() && done.isEmpty() && aside.isEmpty()
}

/** Range le plan de GET /v1/plan en sections. Pur Kotlin : testé sur la JVM. */
object PlanLayout {
    private enum class Section { NOW, TODAY, DONE, ASIDE }

    private fun sectionOf(i: PlanItem, activeItemIds: Set<String>) = when (i.status) {
        "done" -> Section.DONE
        "dropped", "moved" -> Section.ASIDE
        else -> if (i.id in activeItemIds) Section.NOW else Section.TODAY
    }

    private fun sectionOf(s: AgendaSlot) = when (s.state) {
        "active" -> Section.NOW
        "done" -> Section.DONE
        "skipped" -> Section.ASIDE
        else -> Section.TODAY
    }

    private fun sectionOf(p: PlanProcess) = when (p.status) {
        "running", "waitingForYou", "readyForReview", "failed" -> Section.NOW
        "done" -> Section.DONE
        "cancelled" -> Section.ASIDE
        else -> Section.TODAY
    }

    private fun itemMeta(i: PlanItem) = listOfNotNull(
        i.project?.takeIf { it.isNotBlank() },
        i.estimateMinutes?.takeIf { it > 0 }?.let { Format.duration(it * 60L) },
        when (i.status) { "moved" -> "reportée"; "dropped" -> "abandonnée"; else -> null },
    )

    fun sections(plan: DayPlan): PlanSections {
        val itemsById = plan.items.filter { it.id.isNotEmpty() }.associateBy { it.id }
        val activeItemIds = plan.agenda.filter { it.state == "active" }.mapNotNull { it.itemId }.toSet()
        val shownWithSlot = mutableSetOf<String>()
        val rows = mutableListOf<Pair<Section, PlanRow>>()

        // 1. Agenda, par heure ; une plage « à replacer » n’a plus d’heure valable : après les autres.
        plan.agenda.sortedBy { it.state == "unscheduled" }.forEachIndexed { index, s ->
            val section = sectionOf(s)
            // La plage et son action dans la même section : une seule ligne, avec l’heure et le détail de l’action.
            val item = s.itemId?.let(itemsById::get)?.takeIf { sectionOf(it, activeItemIds) == section && shownWithSlot.add(it.id) }
            val timed = s.state != "unscheduled"
            val open = item != null && item.status != "done" && section != Section.ASIDE
            val slotTitle = s.title.takeIf { it.isNotBlank() }
            rows += section to PlanRow(
                key = "s-" + s.id.ifEmpty { index.toString() },
                kind = PlanRowKind.SLOT,
                title = item?.title?.takeIf { it.isNotBlank() } ?: slotTitle ?: "Sans titre",
                startMinute = s.startMinute.takeIf { timed },
                endMinute = s.endMinute.takeIf { timed },
                meta = listOfNotNull(slotTitle?.takeIf { item != null && item.title.isNotBlank() && !it.equals(item.title, ignoreCase = true) }) +
                    (item?.let(::itemMeta) ?: emptyList()) +
                    listOfNotNull("reporté".takeIf { s.state == "skipped" }),
                nextAction = item?.nextAction?.takeIf { open && it.isNotBlank() },
                doneWhen = item?.doneWhen?.takeIf { open && section == Section.NOW && it.isNotBlank() },
                badge = PlanBadge.UNSCHEDULED.takeIf { !timed },
            )
        }

        // 2. Actions qui n’ont pas déjà leur ligne avec une plage, dans l’ordre du plan.
        plan.items.forEachIndexed { index, i ->
            if (i.id in shownWithSlot) return@forEachIndexed
            val section = sectionOf(i, activeItemIds)
            val open = section == Section.NOW || section == Section.TODAY
            rows += section to PlanRow(
                key = "i-" + i.id.ifEmpty { index.toString() },
                kind = PlanRowKind.ITEM,
                title = i.title.ifBlank { "Sans titre" },
                meta = itemMeta(i),
                nextAction = i.nextAction?.takeIf { open && it.isNotBlank() },
                doneWhen = i.doneWhen?.takeIf { section == Section.NOW && it.isNotBlank() },
            )
        }

        // 3. Processus en parallèle ; ceux qui vous attendent d’abord.
        val badges = mapOf("waitingForYou" to PlanBadge.WAITING, "readyForReview" to PlanBadge.REVIEW, "failed" to PlanBadge.BLOCKED, "queued" to PlanBadge.QUEUED)
        plan.processes.withIndex().sortedBy { (_, p) -> badges[p.status]?.needsYou != true }.forEach { (index, p) ->
            rows += sectionOf(p) to PlanRow(
                key = "p-" + p.id.ifEmpty { index.toString() },
                kind = PlanRowKind.PROCESS,
                title = p.title.ifBlank { "Sans titre" },
                meta = listOfNotNull("En parallèle", p.project?.takeIf { it.isNotBlank() }, "annulé".takeIf { p.status == "cancelled" }),
                question = p.question?.takeIf { p.status == "waitingForYou" && it.isNotBlank() },
                badge = badges[p.status],
            )
        }

        fun of(section: Section) = rows.filter { it.first == section }.map { it.second }
        return PlanSections(
            now = of(Section.NOW),
            today = of(Section.TODAY),
            done = of(Section.DONE),
            aside = of(Section.ASIDE),
            doneItems = plan.items.count { it.status == "done" },
            countedItems = plan.items.count { it.status != "dropped" && it.status != "moved" },
        )
    }

    /** « 1 action faite sur 4 », « 2 actions faites sur 4 ». */
    fun progressText(done: Int, total: Int) = "$done action" + (if (done > 1) "s faites" else " faite") + " sur $total"
}
