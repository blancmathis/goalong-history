package ai.goalong.companion

import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.ListToday
import ai.goalong.companion.data.NoticePlanner
import ai.goalong.companion.data.Quota
import ai.goalong.companion.data.TimeRange
import ai.goalong.companion.data.Today
import ai.goalong.companion.widget.WidgetSnapshot
import ai.goalong.companion.widget.WidgetText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime

/** Lot K : quels avis partent, et une seule fois ; textes du widget. Pur Kotlin. */
class NoticePlannerTest {
    private val zone = ZoneId.of("Europe/Paris")
    private val now = ZonedDateTime.of(2026, 12, 9, 14, 0, 0, 0, zone).toInstant().toEpochMilli()
    private fun iso(minutes: Long) = ZonedDateTime.ofInstant(java.time.Instant.ofEpochMilli(now + minutes * 60_000), zone).toOffsetDateTime().toString()

    private fun block(id: String, packages: List<String> = listOf("com.instagram.android"), mode: String = "block") =
        BlockList(id, id, mode, "password", emptyList(), emptyList(), emptyList(), null, packages)

    private fun list(
        id: String,
        next: Long? = null,
        remaining: Long? = null,
        active: Boolean = false,
        paused: Boolean = false,
        protection: String = "password",
    ) = ListToday(
        id, "Liste $id", "block", protection, active, null,
        next?.let { TimeRange(iso(it), iso(it + 120)) },
        remaining?.let { Quota(3600, 3600 - it, it) },
        if (paused) iso(10) else null,
    )

    private fun today(vararg l: ListToday) = Today("2026-12-09", emptyList(), 5400, l.toList())

    @Test fun aRangeThatTouchesThePhoneFiresFiveMinutesBefore() {
        val plan = NoticePlanner.plan(today(list("a", next = 30)), listOf(block("a")), now, emptySet())
        val n = plan.ranges.single()
        assertEquals(now + 25 * 60_000, n.fireAtMillis)
        assertEquals(NoticePlanner.rangeKey("a", now + 30 * 60_000 + 15_000), n.key)
    }

    @Test fun macOnlyListsMakeNoNotice() {
        // Liste qui ne bloque que des apps du Mac : l’avis du Mac suffit (pas de bruit sur le téléphone).
        val plan = NoticePlanner.plan(today(list("a", next = 30, remaining = 120)), listOf(block("a", packages = emptyList())), now, emptySet())
        assertTrue(plan.ranges.isEmpty() && plan.quotas.isEmpty())
        // Liste inconnue (block-lists illisible) : rien non plus.
        assertTrue(NoticePlanner.plan(today(list("a", next = 30)), emptyList(), now, emptySet()).ranges.isEmpty())
    }

    @Test fun allowOnlyListsTouchThePhoneEvenWithoutPackages() {
        val plan = NoticePlanner.plan(today(list("a", next = 3)), listOf(block("a", packages = emptyList(), mode = "allowOnly")), now, emptySet())
        // Moins de 5 min avant : l’heure de l’avis est passée, il part tout de suite.
        assertTrue(plan.ranges.single().fireAtMillis <= now)
    }

    @Test fun eachRangeAndEachQuotaOnlyOnce() {
        val t = today(list("a", next = 30), list("b", remaining = 240))
        val lists = listOf(block("a"), block("b"))
        val first = NoticePlanner.plan(t, lists, now, emptySet())
        val done = (first.ranges.map { it.key } + first.quotas.map { it.key }).toSet()
        val again = NoticePlanner.plan(t, lists, now + 60_000, done)
        assertTrue(again.ranges.isEmpty() && again.quotas.isEmpty())
        // Le lendemain, la même liste à quota peut prévenir de nouveau.
        assertEquals(1, NoticePlanner.plan(t.copy(day = "2026-12-10"), lists, now, done).quotas.size)
    }

    @Test fun quotaOnlyBetweenZeroAndFiveMinutes() {
        val lists = listOf(block("a"), block("b"), block("c"), block("d"))
        val plan = NoticePlanner.plan(
            today(list("a", remaining = 300), list("b", remaining = 301), list("c", remaining = 0), list("d", remaining = 60, active = true)),
            lists, now, emptySet(),
        )
        // b : pas encore ; c : déjà épuisé ; d : une plage bloque déjà la liste.
        assertEquals(listOf("a"), plan.quotas.map { it.listId })
        // En pause, le quota compte de nouveau.
        assertEquals(1, NoticePlanner.plan(today(list("d", remaining = 60, active = true, paused = true)), lists, now, emptySet()).quotas.size)
    }

    @Test fun startedRangesAndSwitchedOffNoticesSayNothing() {
        val t = today(list("a", next = -1, remaining = 60))
        assertTrue(NoticePlanner.plan(t, listOf(block("a")), now, emptySet()).ranges.isEmpty())
        val off = NoticePlanner.plan(today(list("a", next = 30, remaining = 60)), listOf(block("a")), now, emptySet(), ranges = false, quotas = false)
        assertTrue(off.ranges.isEmpty() && off.quotas.isEmpty())
    }

    @Test fun texts() {
        val start = now + 5 * 60_000
        assertEquals("« Sas de nuit » commence à 14:05", NoticePlanner.rangeTitle("Sas de nuit", start, zone, now))
        assertEquals(
            "Blocage jusqu’à demain 07:00. Verrouillé : il ne se lève pas.",
            NoticePlanner.rangeText(ZonedDateTime.of(2026, 12, 10, 7, 0, 0, 0, zone).toInstant().toEpochMilli(), "locked", zone, now),
        )
        assertEquals("« Vidéo » : plus que 4 min", NoticePlanner.quotaTitle("Vidéo", 240))
    }

    @Test fun widgetShowsTheNextRangeStillToComeAndTheSmallestQuota() {
        val t = today(list("a", next = 30), list("b", next = 90), list("c", remaining = 1500), list("d", remaining = 600))
        val snap = WidgetSnapshot.fromJson(WidgetSnapshot.from(t, now).toJson())!!
        val text = WidgetText.of(snap, paired = true, revoked = false, nowMillis = now + 60_000, zone = zone)
        assertEquals("1 h 30", text.total)
        assertEquals("Prochaine plage 14:30 · Liste a", text.next)
        assertEquals("Quota : reste 10 min · Liste d", text.quota)
        assertNull(text.message)
        // Plage a commencée : la suivante prend sa place.
        assertEquals("Prochaine plage 15:30 · Liste b", WidgetText.of(snap, true, false, now + 31 * 60_000, zone).next)
    }

    @Test fun widgetSaysWhenThereIsNothingToShow() {
        assertEquals(WidgetText.NOT_PAIRED, WidgetText.of(null, paired = false, revoked = false, nowMillis = now, zone = zone).message)
        assertEquals(WidgetText.REVOKED, WidgetText.of(null, paired = true, revoked = true, nowMillis = now, zone = zone).message)
        assertEquals(WidgetText.WAITING, WidgetText.of(null, paired = true, revoked = false, nowMillis = now, zone = zone).message)
        // Lecture d’hier : pas de chiffres faux.
        val old = WidgetSnapshot.from(today(list("a", remaining = 0)), now - 86_400_000)
        val text = WidgetText.of(old, true, false, now, zone)
        assertNull(text.total)
        assertTrue(text.message!!.startsWith("Pas encore de données aujourd’hui"))
        // Quota à zéro : « épuisé ».
        assertEquals("Quota épuisé · Liste a", WidgetText.of(WidgetSnapshot.from(today(list("a", remaining = 0)), now), true, false, now, zone).quota)
    }
}
