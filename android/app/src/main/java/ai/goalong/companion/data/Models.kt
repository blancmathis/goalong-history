package ai.goalong.companion.data

/** Contenu du lien du QR (« goalong-link://pair?… ») ou de la saisie à la main. */
data class PairLink(val host: String, val port: Int, val code: String, val macName: String?)

data class PairResult(
    val deviceToken: String,
    val macId: String,
    val macName: String,
    val goalongVersion: String,
    val linkVersion: Int,
)

data class LinkedDevice(val id: String, val name: String, val lastSeen: String?)

data class MacStatus(
    val macName: String,
    val goalongVersion: String,
    val linkVersion: Int,
    val now: String,
    val timeZone: String,
    val device: LinkedDevice?,
)

data class DeviceToday(val id: String, val name: String, val platform: String, val activeSeconds: Long, val asOf: String?)

data class TimeRange(val start: String, val end: String)

data class Quota(val limitSeconds: Long, val usedSecondsTotal: Long, val remainingSeconds: Long)

data class ListToday(
    val id: String,
    val name: String,
    val mode: String,
    val protection: String,
    val activeNow: Boolean,
    val activeUntil: String?,
    val nextRange: TimeRange?,
    val quota: Quota?,
    val pausedUntil: String?,
) {
    val isPassword get() = protection == Protection.PASSWORD
    val isLocked get() = protection == Protection.LOCKED
    val quotaReached get() = quota != null && quota.remainingSeconds <= 0
    /** La liste bloque en ce moment (plage active ou quota atteint) et n’est pas en pause. */
    val blockingNow get() = (activeNow || quotaReached) && pausedUntil == null
}

data class Today(val day: String, val devices: List<DeviceToday>, val totalActiveSeconds: Long, val lists: List<ListToday>)

/** Jours ISO : 1 = lundi … 7 = dimanche. Heures « HH:MM » locales du Mac ; end <= start = finit le lendemain. */
data class WeeklyRange(val weekdays: List<Int>, val start: String, val end: String, val protection: String? = null) {
    val overnight get() = end != "24:00" && end <= start
}

data class BlockList(
    val id: String,
    val name: String,
    val mode: String,
    val protection: String,
    val ranges: List<WeeklyRange>,
    val apps: List<String>,
    val sites: List<String>,
    val quotaSecondsPerDay: Long?,
    /** Paquets Android qui tiennent lieu des apps et sites de la liste (table du Mac). Vide : Mac plus ancien, ou rien sur Android. */
    val androidPackages: List<String> = emptyList(),
)

data class RequestResult(val status: String, val pausedUntil: String?)

data class QuotaShare(val listId: String, val otherDevicesUsedSeconds: Long, val asOf: String?)

data class UsageUploadResult(val accepted: Boolean, val quotas: List<QuotaShare>)

data class PlanItem(
    val id: String,
    val title: String,
    val project: String?,
    val estimateMinutes: Int?,
    val status: String,
    val nextAction: String?,
    /** « Fini quand… » : ce qui dit que l’action est faite. */
    val doneWhen: String? = null,
)

/** Plage de l’agenda. itemId : l’action du plan que cette plage sert (absent pour un repère comme « Sport »). */
data class AgendaSlot(
    val id: String,
    val title: String,
    val startMinute: Int,
    val endMinute: Int,
    val state: String,
    val itemId: String? = null,
)

data class PlanProcess(
    val id: String,
    val title: String,
    val project: String?,
    val status: String,
    val question: String?,
)

data class DayPlan(
    val day: String,
    val intention: String?,
    val items: List<PlanItem>,
    val agenda: List<AgendaSlot>,
    val processes: List<PlanProcess>,
) {
    val isEmpty get() = items.isEmpty() && agenda.isEmpty() && processes.isEmpty() && intention.isNullOrBlank()
}

object ListMode { const val BLOCK = "block"; const val ALLOW_ONLY = "allowOnly" }
object Protection { const val NONE = "none"; const val PASSWORD = "password"; const val LOCKED = "locked" }

enum class RequestKind(val minutes: Int?) { PAUSE_5(5), PAUSE_15(15), STOP_ONCE(null) }

/** Erreur du contrat : { "error", "message", "retryAfterSeconds"? }, ou réseau (« unreachable »). */
class GoalongApiException(
    val code: String,
    override val message: String,
    val httpStatus: Int,
    val retryAfterSeconds: Int? = null,
    val remainingAttempts: Int? = null,
) : Exception(message)
