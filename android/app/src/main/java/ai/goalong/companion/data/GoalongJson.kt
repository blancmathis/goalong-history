package ai.goalong.companion.data

import org.json.JSONArray
import org.json.JSONObject

/** Lecture des réponses du Mac (contrat « Liaison téléphone » v1). Champ inconnu : ignoré ; champ absent : valeur neutre. */
object GoalongJson {
    fun pair(o: JSONObject) = PairResult(
        deviceToken = o.reqString("deviceToken"),
        macId = o.str("macId") ?: "",
        macName = o.str("macName") ?: "Mac",
        goalongVersion = o.str("goalongVersion") ?: "",
        linkVersion = o.int("linkVersion") ?: 1,
    )

    fun status(o: JSONObject) = MacStatus(
        macName = o.str("macName") ?: "Mac",
        goalongVersion = o.str("goalongVersion") ?: "",
        linkVersion = o.int("linkVersion") ?: 1,
        now = o.str("now") ?: "",
        timeZone = o.str("timeZone") ?: "",
        device = o.optJSONObject("device")?.let {
            LinkedDevice(id = it.str("id") ?: "", name = it.str("name") ?: "", lastSeen = it.str("lastSeen"))
        },
    )

    fun today(o: JSONObject) = Today(
        day = o.str("day") ?: "",
        devices = o.objects("devices").map {
            DeviceToday(
                id = it.str("id") ?: "",
                name = it.str("name") ?: it.str("id") ?: "Appareil",
                platform = it.str("platform") ?: "",
                activeSeconds = it.long("activeSeconds") ?: 0,
                asOf = it.str("asOf"),
            )
        },
        totalActiveSeconds = o.long("totalActiveSeconds") ?: 0,
        lists = o.objects("lists").map { listToday(it) },
    )

    fun listToday(o: JSONObject) = ListToday(
        id = o.str("id") ?: "",
        name = o.str("name") ?: "Limite",
        mode = o.str("mode") ?: ListMode.BLOCK,
        protection = o.str("protection") ?: Protection.NONE,
        activeNow = o.optBoolean("activeNow", false),
        activeUntil = o.str("activeUntil"),
        nextRange = o.optJSONObject("nextRange")?.let { r ->
            val start = r.str("start"); val end = r.str("end")
            if (start != null && end != null) TimeRange(start, end) else null
        },
        quota = o.optJSONObject("quota")?.let { q ->
            val limit = q.long("limitSeconds") ?: 0
            val used = q.long("usedSecondsTotal") ?: 0
            Quota(limit, used, q.long("remainingSeconds") ?: (limit - used).coerceAtLeast(0))
        },
        pausedUntil = o.str("pausedUntil"),
        passwordId = o.str("passwordId"),
        passwordName = o.str("passwordName")?.takeIf { it.isNotBlank() },
        passwordIds = o.optJSONArray("passwordIds")?.strings() ?: emptyList(),
    )

    fun blockLists(o: JSONObject): List<BlockList> = o.objects("lists").map { l ->
        BlockList(
            id = l.str("id") ?: "",
            name = l.str("name") ?: "Limite",
            mode = l.str("mode") ?: ListMode.BLOCK,
            protection = l.str("protection") ?: Protection.NONE,
            ranges = l.objects("ranges").map { r ->
                WeeklyRange(
                    weekdays = r.optJSONArray("weekdays")?.ints() ?: emptyList(),
                    start = r.str("start") ?: "00:00",
                    end = r.str("end") ?: "24:00",
                    protection = r.str("protection"),
                    id = r.str("id")?.takeIf { it.isNotBlank() },
                    passwordId = r.str("passwordId"),
                    passwordName = r.str("passwordName")?.takeIf { it.isNotBlank() },
                )
            },
            apps = l.optJSONArray("apps")?.strings() ?: emptyList(),
            sites = l.optJSONArray("sites")?.strings() ?: emptyList(),
            quotaSecondsPerDay = l.long("quotaSecondsPerDay"),
            androidPackages = l.optJSONArray("androidPackages")?.strings() ?: emptyList(),
            passwordIds = l.optJSONArray("passwordIds")?.strings() ?: emptyList(),
        )
    }

    fun requestResult(o: JSONObject) = RequestResult(status = o.str("status") ?: "applied", pausedUntil = o.str("pausedUntil"))

    /** Corps « change » d’une demande de modification. Aucun mot de passe n’y entre jamais. */
    fun changeBody(change: ListChange): JSONObject = when (change) {
        is ListChange.AddRange -> JSONObject()
            .put("type", "addRange")
            .put("weekdays", JSONArray(change.weekdays.filter { it in 1..7 }.distinct().sorted()))
            .put("start", change.start)
            .put("end", change.end)
            .put("protection", change.protection)
        is ListChange.RemoveRange -> JSONObject().put("type", "removeRange").put("rangeId", change.rangeId)
        is ListChange.SetQuota -> JSONObject().put("type", "setQuota").put("quotaSecondsPerDay", change.quotaSecondsPerDay ?: JSONObject.NULL)
    }

    /** Réponse de POST /v1/requests (kind « change »), de GET /v1/requests/<id> et de …/cancel. */
    fun changeRequest(o: JSONObject) = ChangeRequest(
        requestId = o.str("requestId") ?: "",
        status = o.str("status") ?: "",
        secondsLeft = o.int("secondsLeft")?.coerceIn(0, 3600),
        message = o.str("message")?.takeIf { it.isNotBlank() },
        listId = o.str("listId"),
    )

    fun usageUpload(o: JSONObject) = UsageUploadResult(
        accepted = o.optBoolean("accepted", false),
        quotas = o.objects("quotas").map {
            QuotaShare(listId = it.str("listId") ?: "", otherDevicesUsedSeconds = it.long("otherDevicesUsedSeconds") ?: 0, asOf = it.str("asOf"))
        },
    )

    /**
     * Plan du jour. Forme de « goalong plan show » : items, agenda.slots, processes ; la réponse peut aussi
     * l’envelopper dans « plan ». Lecture tolérante : la forme exacte est fixée côté Mac.
     */
    fun plan(raw: JSONObject): DayPlan {
        val o = raw.optJSONObject("plan") ?: raw
        val agendaObject = o.optJSONObject("agenda")
        val slots = (agendaObject?.objects("slots") ?: o.objects("agenda")).map { s ->
            AgendaSlot(
                id = s.str("id") ?: "",
                title = s.str("title") ?: "",
                startMinute = s.int("startMinute") ?: minuteOf(s.str("start")) ?: 0,
                endMinute = s.int("endMinute") ?: minuteOf(s.str("end")) ?: 0,
                state = s.str("state") ?: "planned",
                itemId = s.str("itemId")?.takeIf { it.isNotBlank() },
            )
        }.sortedBy { it.startMinute }
        return DayPlan(
            day = o.str("day") ?: raw.str("day") ?: "",
            intention = o.str("intention"),
            items = o.objects("items").map { i ->
                PlanItem(
                    id = i.str("id") ?: "",
                    title = i.str("title") ?: "",
                    project = i.str("project"),
                    estimateMinutes = i.int("estimateMinutes"),
                    status = i.str("status") ?: "open",
                    nextAction = i.str("nextAction"),
                    doneWhen = i.str("doneWhen"),
                )
            },
            agenda = slots,
            processes = o.objects("processes").map { p ->
                PlanProcess(
                    id = p.str("id") ?: "",
                    title = p.str("title") ?: "",
                    project = p.str("project"),
                    status = p.str("status") ?: "queued",
                    question = p.str("question"),
                )
            },
        )
    }

    /** Corps d’erreur du contrat ; repli sur un texte selon le statut HTTP. */
    fun error(httpStatus: Int, body: String?, retryAfterHeader: String?): GoalongApiException {
        val o = body?.let { runCatching { JSONObject(it) }.getOrNull() }
        val code = o?.str("error") ?: when (httpStatus) {
            400 -> "badRequest"; 401 -> "unauthorized"; 403 -> "locked"; 404 -> "notFound"
            413 -> "tooLarge"; 429 -> "throttled"; 503 -> "disabled"; else -> "server"
        }
        val retry = o?.int("retryAfterSeconds") ?: retryAfterHeader?.trim()?.toIntOrNull()
        val remaining = o?.int("remainingAttempts") ?: o?.int("attemptsLeft")
        val message = o?.str("message")?.takeIf { it.isNotBlank() } ?: defaultMessage(code)
        return GoalongApiException(code, message, httpStatus, retry, remaining)
    }

    fun defaultMessage(code: String) = when (code) {
        "unauthorized" -> "Ce téléphone n’est plus relié à ce Mac. Reliez-le à nouveau."
        "notPaired" -> "Code inconnu ou expiré. Créez un nouveau code sur le Mac."
        "badRequest" -> "Demande refusée par le Mac."
        "notFound" -> "Introuvable sur le Mac."
        "locked" -> "Cette limite est verrouillée : elle ne se lève pas avant la fin."
        "wrongPassword" -> "Mot de passe incorrect."
        "throttled" -> "Trop d’essais. Attendez un peu avant de réessayer."
        "disabled" -> "La liaison téléphone est coupée dans Goalong sur le Mac."
        "tooLarge" -> "Envoi trop grand : le Mac le refuse."
        "busy", "timedOut" -> "Le Mac n’a pas répondu à temps. Rien n’a été appliqué : vous pouvez réessayer."
        else -> "Le Mac a répondu par une erreur."
    }

    /** « 09:30 » → 570 ; « 24:00 » → 1440. */
    fun minuteOf(clock: String?): Int? {
        val m = clock?.let { Regex("""^(\d{1,2}):(\d{2})$""").find(it.trim()) } ?: return null
        val h = m.groupValues[1].toInt(); val min = m.groupValues[2].toInt()
        return if (h in 0..24 && min in 0..59 && h * 60 + min <= 1440) h * 60 + min else null
    }

    // ---- petits outils ----
    internal fun JSONObject.str(key: String): String? =
        if (has(key) && !isNull(key)) opt(key)?.toString() else null

    internal fun JSONObject.reqString(key: String): String =
        str(key)?.takeIf { it.isNotEmpty() } ?: throw GoalongApiException("badResponse", "Réponse incomplète du Mac ($key).", 200)

    internal fun JSONObject.long(key: String): Long? =
        if (has(key) && !isNull(key)) (opt(key) as? Number)?.toLong() ?: opt(key)?.toString()?.toDoubleOrNull()?.toLong() else null

    internal fun JSONObject.int(key: String): Int? = long(key)?.toInt()

    internal fun JSONObject.objects(key: String): List<JSONObject> {
        val array = optJSONArray(key) ?: return emptyList()
        return (0 until array.length()).mapNotNull { array.optJSONObject(it) }
    }

    internal fun JSONArray.strings(): List<String> = (0 until length()).mapNotNull { i -> if (isNull(i)) null else opt(i)?.toString() }
    internal fun JSONArray.ints(): List<Int> = (0 until length()).mapNotNull { i -> (opt(i) as? Number)?.toInt() }
}
