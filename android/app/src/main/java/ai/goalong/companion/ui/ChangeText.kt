package ai.goalong.companion.ui

import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.ChangeStatus
import ai.goalong.companion.data.ListChange
import ai.goalong.companion.data.Protection
import ai.goalong.companion.data.WeeklyRange

/** Écran « Demander une modification » ouvert pour une liste. sent : nombre de demandes parties (le formulaire se referme). */
data class ChangeScreen(
    val listId: String,
    val listName: String,
    val busy: Boolean = false,
    val error: String? = null,
    val sent: Int = 0,
)

/**
 * Dernière demande de modification : appliquée tout de suite, en attente sur le Mac, ou finie
 * (acceptée, refusée, expirée, annulée, non appliquée) et pas encore écartée.
 */
data class ChangeTicket(
    val listId: String,
    val listName: String,
    /** Le changement en clair : « Retirer la plage lun.–ven. · 09:00–18:00 ». */
    val summary: String,
    val requestId: String?,
    /** Un état de ChangeStatus, ou LOST. */
    val status: String,
    /** En attente : heure où la fenêtre du Mac se ferme. */
    val deadlineMillis: Long? = null,
    /** Texte du Mac pour un état fini. */
    val message: String? = null,
    /** La demande a attendu la réponse du Mac (sinon : appliquée tout de suite). */
    val askedOnMac: Boolean = false,
    val cancelling: Boolean = false,
    /** Annulée depuis ce téléphone (le Mac dit « expired » dans les deux cas). */
    val cancelled: Boolean = false,
    /** La dernière lecture de l’état a échoué : ce qu’il faut en dire. */
    val readError: String? = null,
    /** Le suivi s’est arrêté (délai passé et Mac muet) : bouton « Relire ». */
    val stalled: Boolean = false,
) {
    val pending get() = status == ChangeStatus.PENDING
}

/** Textes et règles de l’écran « Demander une modification ». Pur Kotlin : testé sur la JVM. */
object ChangeText {
    /** Le Mac ne connaît plus la demande (404) : état propre au téléphone. */
    const val LOST = "lost"

    const val INTRO = "Ce qui renforce la limite est appliqué tout de suite. Ce qui l’affaiblit se valide sur votre Mac, " +
        "avec votre mot de passe : il ne passe jamais par ce téléphone."

    const val MIN_QUOTA_MINUTES = 5
    const val MAX_QUOTA_MINUTES = 720

    fun rangeLine(r: WeeklyRange): String =
        Format.weekdays(r.weekdays) + " · " + r.start + "–" + r.end + if (r.overnight) " le lendemain" else ""

    fun rangeProtection(protection: String?): String = when (protection) {
        Protection.PASSWORD -> "Avec mot de passe"
        Protection.LOCKED -> "Verrouillée"
        else -> "Sans mot de passe"
    }

    /** Le changement en clair, pour le suivi de la demande. */
    fun summary(change: ListChange, list: BlockList?): String = when (change) {
        is ListChange.AddRange ->
            "Ajouter la plage " + rangeLine(WeeklyRange(change.weekdays, change.start, change.end)) +
                if (change.protection == Protection.PASSWORD) " (avec mot de passe)" else ""
        is ListChange.RemoveRange ->
            list?.ranges?.firstOrNull { it.id == change.rangeId }?.let { "Retirer la plage " + rangeLine(it) } ?: "Retirer une plage"
        is ListChange.SetQuota -> {
            val next = change.quotaSecondsPerDay
            val old = list?.quotaSecondsPerDay
            when {
                next == null -> "Retirer le quota du jour"
                old != null -> "Quota du jour : " + Format.duration(next) + " au lieu de " + Format.duration(old)
                else -> "Quota du jour : " + Format.duration(next)
            }
        }
    }

    /** Quatre chiffres tapés (« 0900 ») → « 09:00 », ou null. La fin accepte « 24:00 ». */
    fun clock(digits: String, end: Boolean = false): String? {
        if (digits.length != 4 || digits.any { it !in '0'..'9' }) return null
        val hour = digits.substring(0, 2).toInt()
        val minute = digits.substring(2).toInt()
        val ok = minute < 60 && (hour < 24 || (end && hour == 24 && minute == 0))
        return if (ok) digits.substring(0, 2) + ":" + digits.substring(2) else null
    }

    /** Ce qui manque à la nouvelle plage, ou null si elle peut partir. */
    fun rangeProblem(days: Set<Int>, startDigits: String, endDigits: String): String? {
        if (days.none { it in 1..7 }) return "Choisissez au moins un jour."
        if (startDigits.length < 4 || endDigits.length < 4) return "Tapez le début et la fin en 4 chiffres : 0900 pour 09:00."
        val start = clock(startDigits) ?: return "Début : une heure de 00:00 à 23:59."
        val end = clock(endDigits, end = true) ?: return "Fin : une heure de 00:00 à 24:00."
        // Début = fin voudrait dire 24 h de blocage : trop facile à faire par erreur.
        if (start == end) return "Le début et la fin sont identiques. Pour une journée entière : 00:00 à 24:00."
        return null
    }

    fun addRange(days: Set<Int>, startDigits: String, endDigits: String, protection: String): ListChange.AddRange? {
        if (rangeProblem(days, startDigits, endDigits) != null) return null
        return ListChange.AddRange(
            weekdays = days.filter { it in 1..7 }.sorted(),
            start = clock(startDigits) ?: return null,
            end = clock(endDigits, end = true) ?: return null,
            protection = if (protection == Protection.PASSWORD) Protection.PASSWORD else Protection.NONE,
        )
    }

    /** Ce qui est écrit sous la nouvelle plage avant l’envoi. */
    fun addHint(change: ListChange.AddRange): String =
        rangeLine(WeeklyRange(change.weekdays, change.start, change.end)) + ". Une plage en plus renforce la limite : elle est ajoutée tout de suite." +
            if (change.protection == Protection.PASSWORD) " Elle ne se retirera qu’avec votre mot de passe, sur le Mac." else ""

    /** Un mot de passe protège la liste : l’affaiblir se valide sur le Mac. */
    fun guarded(list: BlockList): Boolean =
        list.protection == Protection.PASSWORD || list.ranges.any { it.protection == Protection.PASSWORD }

    fun removeNeedsMac(range: WeeklyRange, listProtection: String): Boolean = (range.protection ?: listProtection) == Protection.PASSWORD

    fun removeHint(range: WeeklyRange, listProtection: String): String =
        if (removeNeedsMac(range, listProtection)) {
            "Retirer cette plage affaiblit la limite : vous validerez sur votre Mac, avec votre mot de passe."
        } else {
            "Cette plage est sans mot de passe : elle est retirée tout de suite, sauf si le Mac la protège autrement."
        }

    /** Pas : 5 min sous 1 h, 15 min jusqu’à 3 h, 30 min ensuite. Bornes : 5 min et 12 h. */
    fun nextQuota(minutes: Int, up: Boolean): Int {
        val step = when {
            minutes < 60 || (minutes == 60 && !up) -> 5
            minutes < 180 || (minutes == 180 && !up) -> 15
            else -> 30
        }
        val next = if (up) (minutes / step + 1) * step else (minutes - 1) / step * step
        return next.coerceIn(MIN_QUOTA_MINUTES, MAX_QUOTA_MINUTES)
    }

    /** Le quota est un temps permis : le monter ou le créer affaiblit, le baisser renforce. */
    fun quotaWeakens(currentSeconds: Long?, draftMinutes: Int): Boolean = currentSeconds == null || draftMinutes * 60L > currentSeconds

    /** locked : la liste a une plage « Verrouillé » ; le Mac refuse (403) tout ce qui l’affaiblit par ce chemin. */
    fun quotaHint(currentSeconds: Long?, draftMinutes: Int, guarded: Boolean, locked: Boolean = false): String {
        val draft = draftMinutes * 60L
        val after = if (guarded) "vous validerez sur votre Mac, avec votre mot de passe." else "appliqué tout de suite si rien ne protège cette limite."
        return when {
            draft == currentSeconds -> "C’est le quota actuel."
            currentSeconds != null && draft < currentSeconds -> "Moins de temps permis : la limite est renforcée, appliqué tout de suite."
            locked -> "Plus de temps permis affaiblirait la limite : impossible par une demande, elle a une plage verrouillée."
            currentSeconds == null -> "Un quota donne du temps permis chaque jour : la limite est affaiblie, $after"
            else -> "Plus de temps permis : la limite est affaiblie, $after"
        }
    }

    /** Une plage « Verrouillé » : rien ne s’en retire et rien ne l’affaiblit par une demande (contrat : 403). */
    fun hasLockedRange(list: BlockList): Boolean =
        list.protection == Protection.LOCKED || list.ranges.any { it.protection == Protection.LOCKED }

    const val LOCKED_NOTE = "Cette limite a une plage verrouillée : rien ne s’en retire par une demande. Vous pouvez encore la renforcer."

    const val BLOCKING_NOTE = "Cette limite bloque en ce moment. Jusqu’à la fin du blocage, seules les demandes qui la renforcent passent."

    const val REMOVE_QUOTA_HINT = "Sans quota, il n’y a plus de temps permis par jour : la limite est renforcée, appliqué tout de suite. " +
        "Remettre un quota se validera sur votre Mac."

    /** Temps restant de la fenêtre du Mac : « 4 min 32 s », « 5 min », « 32 s ». */
    fun countdown(seconds: Long): String {
        val s = seconds.coerceAtLeast(0)
        val minutes = s / 60
        val rest = s % 60
        return when {
            minutes == 0L -> "$rest\u00A0s"
            rest == 0L -> "$minutes\u00A0min"
            else -> "$minutes\u00A0min\u00A0" + rest.toString().padStart(2, '0') + "\u00A0s"
        }
    }

    fun ticketTitle(t: ChangeTicket): String = when (t.status) {
        ChangeStatus.PENDING -> "En attente sur votre Mac"
        ChangeStatus.APPLIED -> if (t.askedOnMac) "Acceptée sur votre Mac" else "Appliquée tout de suite"
        ChangeStatus.DECLINED -> "Refusée sur votre Mac"
        ChangeStatus.EXPIRED -> if (t.cancelled) "Demande annulée" else "Demande expirée"
        ChangeStatus.FAILED -> "Acceptée, mais pas appliquée"
        LOST -> "Demande introuvable sur le Mac"
        else -> "Réponse inconnue du Mac"
    }

    fun ticketText(t: ChangeTicket): String = when (t.status) {
        ChangeStatus.PENDING ->
            "Validez sur votre Mac : la fenêtre « Demande de modification » y est ouverte. Tapez-y votre mot de passe Goalong, " +
                "puis « Accepter ». Rien ne change avant."
        ChangeStatus.APPLIED -> if (t.askedOnMac) "La limite est modifiée." else "La limite est modifiée. Rien à valider sur le Mac."
        ChangeStatus.DECLINED -> t.message ?: "Refusé sur le Mac. Rien n’a changé."
        ChangeStatus.EXPIRED -> t.message ?: if (t.cancelled) "Rien n’a changé." else "Pas de réponse sur le Mac à temps. Rien n’a changé."
        ChangeStatus.FAILED -> t.message ?: "Le Mac n’a pas pu appliquer le changement. Rien n’a changé."
        LOST -> "Le Mac ne connaît plus cette demande (Goalong a peut-être été relancé). La limite, relue à l’instant, dit si le changement est fait."
        else -> t.message ?: "Regardez la limite : elle dit si le changement est fait."
    }
}
