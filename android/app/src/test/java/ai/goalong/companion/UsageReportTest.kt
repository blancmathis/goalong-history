package ai.goalong.companion

import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.DeviceIdentity
import ai.goalong.companion.data.ListPackages
import ai.goalong.companion.data.UsageEvent
import ai.goalong.companion.data.UsageEventType as T
import ai.goalong.companion.data.UsageReportBuilder
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime

class UsageReportTest {
    private val zone = ZoneId.of("Europe/Paris")
    private val now = at(2026, 12, 9, 15, 0)
    private val device = DeviceIdentity("4f1c2a8e-0000-4000-8000-000000000001", "Pixel 11")

    private fun at(y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int = 0) =
        ZonedDateTime.of(y, mo, d, h, mi, s, 0, zone).toInstant().toEpochMilli()

    private fun ev(t: Long, type: Int, pkg: String? = null) = UsageEvent(t, type, pkg)

    /** Un évènement avant la fenêtre : l'historique couvre les 8 jours. */
    private val coverage = ev(at(2026, 12, 1, 23, 0), T.SCREEN_NON_INTERACTIVE)

    private fun build(vararg events: UsageEvent): JSONObject =
        UsageReportBuilder(zone, now).build(events.toList(), device) { if (it == "com.a") "App A" else null }

    private fun day(report: JSONObject, day: String): JSONObject {
        val days = report.getJSONArray("days")
        for (i in 0 until days.length()) if (days.getJSONObject(i).getString("day") == day) return days.getJSONObject(i)
        throw AssertionError("jour $day absent")
    }

    private fun appSeconds(d: JSONObject, pkg: String): Long {
        val apps = d.getJSONArray("apps")
        for (i in 0 until apps.length()) if (apps.getJSONObject(i).getString("package") == pkg) return apps.getJSONObject(i).getLong("seconds")
        return 0
    }

    @Test fun envelopeFollowsContract1() {
        val r = build(coverage)
        assertEquals(1, r.getInt("schema"))
        assertEquals("android", r.getJSONObject("device").getString("platform"))
        assertEquals(device.id, r.getJSONObject("device").getString("id"))
        assertEquals("Europe/Paris", r.getString("timeZone"))
        assertEquals("2026-12-09T15:00:00+01:00", r.getString("generatedAt"))
        assertEquals(8, r.getJSONArray("days").length())
        assertTrue(UsageReportBuilder.isValidDeviceId(device.id))
        val today = day(r, "2026-12-09")
        assertEquals(0, today.getJSONArray("listUsage").length())
        assertEquals(0, today.getJSONArray("sites").length())
    }

    private fun listSeconds(d: JSONObject): Map<String, Long> {
        val lists = d.getJSONArray("listUsage")
        return (0 until lists.length()).associate { lists.getJSONObject(it).getString("listId") to lists.getJSONObject(it).getLong("seconds") }
    }

    /** Lot G : « listUsage » du jour = temps au premier plan des paquets Android de chaque liste à quota. */
    @Test fun listUsageOfTodayAddsTheForegroundTimeOfTheListPackages() {
        val videos = "6f1d2c1e-1111-4a6b-9c3e-0a0000000004"
        val films = "6f1d2c1e-1111-4a6b-9c3e-0a0000000005"
        val lists = listOf(
            ListPackages(videos, setOf("com.google.android.youtube", "com.instagram.android")),
            ListPackages(films, setOf("com.netflix.mediaclient")),
        )
        val events = listOf(
            coverage,
            // Hier : 20 min de YouTube. Seul aujourd'hui porte « listUsage ».
            ev(at(2026, 12, 8, 20, 0), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 8, 20, 0, 1), T.ACTIVITY_RESUMED, "com.google.android.youtube"),
            ev(at(2026, 12, 8, 20, 20, 1), T.ACTIVITY_PAUSED, "com.google.android.youtube"),
            ev(at(2026, 12, 8, 20, 21), T.SCREEN_NON_INTERACTIVE),
            // Aujourd'hui : YouTube 10 min, une autre app 30 min, Instagram 5 min.
            ev(at(2026, 12, 9, 9, 0), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 9, 9, 0), T.ACTIVITY_RESUMED, "com.google.android.youtube"),
            ev(at(2026, 12, 9, 9, 10), T.ACTIVITY_PAUSED, "com.google.android.youtube"),
            ev(at(2026, 12, 9, 9, 10), T.ACTIVITY_RESUMED, "com.a"),
            ev(at(2026, 12, 9, 9, 40), T.ACTIVITY_PAUSED, "com.a"),
            ev(at(2026, 12, 9, 9, 40), T.ACTIVITY_RESUMED, "com.instagram.android"),
            ev(at(2026, 12, 9, 9, 45), T.ACTIVITY_PAUSED, "com.instagram.android"),
            ev(at(2026, 12, 9, 9, 46), T.SCREEN_NON_INTERACTIVE),
        )
        // maxApps = 1 : l'envoi réduit garde une seule app, « listUsage » compte quand même toutes les apps du jour.
        val r = UsageReportBuilder(zone, now).build(events, device, maxApps = 1, lists = lists) { null }
        val today = day(r, "2026-12-09")
        assertEquals(1, today.getJSONArray("apps").length())
        assertEquals(mapOf(videos to 900L, films to 0L), listSeconds(today))
        assertEquals(1200L, appSeconds(day(UsageReportBuilder(zone, now).build(events, device) { null }, "2026-12-08"), "com.google.android.youtube"))
        assertEquals(emptyMap<String, Long>(), listSeconds(day(r, "2026-12-08")))
        // Sans liste (Mac plus ancien) : vide, comme avant.
        assertEquals(0, day(build(coverage), "2026-12-09").getJSONArray("listUsage").length())
    }

    @Test fun onlyBlockListsWithAQuotaAndAndroidPackagesAreCounted() {
        fun list(id: String, mode: String = "block", quota: Long? = 1800, packages: List<String> = listOf("com.google.android.youtube")) =
            BlockList(id, "Liste", mode, "none", emptyList(), emptyList(), emptyList(), quota, packages)
        val good = "6f1d2c1e-1111-4a6b-9c3e-0a0000000004"
        val counted = ListPackages.from(
            listOf(
                list(good),
                list(good.uppercase()), // le même identifiant deux fois : le Mac refuserait tout l'envoi
                list("6f1d2c1e-1111-4a6b-9c3e-0a0000000001", mode = "allowOnly"),
                list("6f1d2c1e-1111-4a6b-9c3e-0a0000000002", quota = null),
                list("6f1d2c1e-1111-4a6b-9c3e-0a0000000003", packages = emptyList()),
                list("pas-un-uuid"),
            ),
        )
        assertEquals(listOf(ListPackages(good, setOf("com.google.android.youtube"))), counted)
    }

    @Test fun screenAppsHoursAndPickups() {
        val r = build(
            coverage,
            ev(at(2026, 12, 9, 9, 0), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 9, 9, 0, 1), T.KEYGUARD_HIDDEN),
            ev(at(2026, 12, 9, 9, 0, 5), T.ACTIVITY_RESUMED, "com.a"),
            ev(at(2026, 12, 9, 9, 30, 5), T.ACTIVITY_PAUSED, "com.a"),
            ev(at(2026, 12, 9, 9, 30, 5), T.ACTIVITY_RESUMED, "com.b"),
            ev(at(2026, 12, 9, 10, 10, 5), T.ACTIVITY_PAUSED, "com.b"),
            ev(at(2026, 12, 9, 10, 15), T.SCREEN_NON_INTERACTIVE),
        )
        val d = day(r, "2026-12-09")
        assertEquals(4500L, d.getLong("screenOnSeconds"))
        assertEquals(1, d.getInt("pickups"))
        assertEquals(1800L, appSeconds(d, "com.a"))
        assertEquals(2400L, appSeconds(d, "com.b"))
        val first = d.getJSONArray("apps").getJSONObject(0)
        assertEquals("com.b", first.getString("package"))
        assertEquals(1, first.getInt("opens"))
        val hours = d.getJSONArray("hours")
        assertEquals(9, hours.getJSONObject(0).getInt("hour"))
        assertEquals(3600L, hours.getJSONObject(0).getLong("seconds"))
        assertEquals(900L, hours.getJSONObject(1).getLong("seconds"))
        // Libellé présent seulement s'il est connu.
        val apps = d.getJSONArray("apps")
        val a = (0 until apps.length()).map { apps.getJSONObject(it) }.first { it.getString("package") == "com.a" }
        assertEquals("App A", a.getString("label"))
    }

    @Test fun intervalsAreSplitAtMidnight() {
        val r = build(
            coverage,
            ev(at(2026, 12, 8, 23, 30), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 8, 23, 30, 1), T.ACTIVITY_RESUMED, "com.a"),
            ev(at(2026, 12, 9, 0, 30, 1), T.ACTIVITY_PAUSED, "com.a"),
            ev(at(2026, 12, 9, 0, 30, 1), T.SCREEN_NON_INTERACTIVE),
        )
        assertEquals(1800L, day(r, "2026-12-08").getLong("screenOnSeconds"))
        assertEquals(1801L, day(r, "2026-12-09").getLong("screenOnSeconds"))
        assertEquals(1799L, appSeconds(day(r, "2026-12-08"), "com.a"))
        assertEquals(23, day(r, "2026-12-08").getJSONArray("hours").getJSONObject(0).getInt("hour"))
    }

    @Test fun openAppIsCountedUntilNow() {
        val r = build(
            coverage,
            ev(at(2026, 12, 9, 14, 49), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 9, 14, 50), T.ACTIVITY_RESUMED, "com.c"),
        )
        val d = day(r, "2026-12-09")
        assertEquals(600L, appSeconds(d, "com.c"))
        assertEquals(660L, d.getLong("screenOnSeconds"))
    }

    @Test fun activityChangeInsideOneAppIsNotANewOpen() {
        val r = build(
            coverage,
            ev(at(2026, 12, 9, 11, 0), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 9, 11, 0, 1), T.ACTIVITY_RESUMED, "com.a"),
            ev(at(2026, 12, 9, 11, 5), T.ACTIVITY_PAUSED, "com.a"),
            ev(at(2026, 12, 9, 11, 5, 1), T.ACTIVITY_RESUMED, "com.a"),
            ev(at(2026, 12, 9, 11, 10), T.ACTIVITY_PAUSED, "com.a"),
        )
        val apps = day(r, "2026-12-09").getJSONArray("apps")
        assertEquals(1, apps.getJSONObject(0).getInt("opens"))
    }

    @Test fun daysBeforeTheFirstEventAreNotSent() {
        val r = build(
            ev(at(2026, 12, 5, 10, 0), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 5, 10, 30), T.SCREEN_NON_INTERACTIVE),
        )
        val days = r.getJSONArray("days")
        assertEquals(listOf("2026-12-06", "2026-12-07", "2026-12-08", "2026-12-09"), (0 until days.length()).map { days.getJSONObject(it).getString("day") })
    }

    @Test fun invalidPackagesAreDropped() {
        val r = build(
            coverage,
            ev(at(2026, 12, 9, 12, 0), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 9, 12, 0), T.ACTIVITY_RESUMED, "bad package!"),
            ev(at(2026, 12, 9, 12, 10), T.SCREEN_NON_INTERACTIVE),
        )
        assertEquals(0, day(r, "2026-12-09").getJSONArray("apps").length())
    }

    @Test fun rebootWithoutShutdownDoesNotCountTheTimeOff() {
        val r = build(
            coverage,
            ev(at(2026, 12, 9, 9, 0), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 9, 9, 0, 5), T.ACTIVITY_RESUMED, "com.a"),
            // Dernier évènement avant la panne : com.b au premier plan, écran allumé. Pas de DEVICE_SHUTDOWN.
            ev(at(2026, 12, 9, 9, 10, 5), T.ACTIVITY_RESUMED, "com.b"),
            ev(at(2026, 12, 9, 13, 0), T.DEVICE_STARTUP),
            ev(at(2026, 12, 9, 13, 1), T.SCREEN_INTERACTIVE),
            ev(at(2026, 12, 9, 13, 1, 10), T.ACTIVITY_RESUMED, "com.a"),
            ev(at(2026, 12, 9, 13, 6, 10), T.ACTIVITY_PAUSED, "com.a"),
            ev(at(2026, 12, 9, 13, 7), T.SCREEN_NON_INTERACTIVE),
        )
        val d = day(r, "2026-12-09")
        assertEquals(600L + 300L, appSeconds(d, "com.a"))
        assertEquals(0L, appSeconds(d, "com.b"))
        // Écran : 09:00 → 09:10:05 (dernier évènement connu), puis 13:01 → 13:07. Pas les 4 h éteint.
        assertEquals(605L + 360L, d.getLong("screenOnSeconds"))
    }

    @Test fun theDaysSentStayInsideTheWindowTheMacAccepts() {
        // Contrat (journal 05:26Z) : le Mac accepte de aujourd'hui − 62 à aujourd'hui + 1, et 31 jours au plus.
        val days = build(coverage).getJSONArray("days")
        assertEquals(8, days.length())
        val sent = (0 until days.length()).map { java.time.LocalDate.parse(days.getJSONObject(it).getString("day")) }
        val today = java.time.LocalDate.of(2026, 12, 9)
        assertEquals(today, sent.max())
        assertEquals(today.minusDays(7), sent.min())
        assertTrue(sent.all { it >= today.minusDays(UsageReportBuilder.MAC_PAST_DAYS.toLong()) && it <= today.plusDays(1) })
        assertTrue(runCatching { UsageReportBuilder(zone, now, dayCount = 64) }.isFailure)
    }
}
