package ai.goalong.companion

import ai.goalong.companion.TinyHttpServer.Response
import ai.goalong.companion.data.BlockList
import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.data.LinkGate
import ai.goalong.companion.data.Pairing
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.data.Today
import ai.goalong.companion.work.NoticeRefresh
import ai.goalong.companion.work.NoticeStore
import ai.goalong.companion.work.RangeNoticeReceiver
import ai.goalong.companion.work.UsageUploadWorker
import android.Manifest
import android.app.Application
import android.app.NotificationManager
import android.app.PendingIntent
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Lot K : avis Android (une fois, réglables, seulement avec la permission) et lecture du worker. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NoticesTest {
    private val context = ApplicationProvider.getApplicationContext<Application>()
    private val notifications get() = shadowOf(context.getSystemService(NotificationManager::class.java)).allNotifications
    private val store = NoticeStore(context)
    private var server: TinyHttpServer? = null

    @After fun close() { server?.close() }

    private fun iso(minutes: Long): String =
        Instant.ofEpochMilli(System.currentTimeMillis() + minutes * 60_000).atZone(ZoneId.systemDefault()).toOffsetDateTime()
            .format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)

    private fun todayJson(rangeIn: Long, remaining: Long) = """
        {"day":"${LocalDate.now()}","totalActiveSeconds":5400,"devices":[],
         "lists":[
           {"id":"l1","name":"Sas de nuit","mode":"block","protection":"locked","activeNow":false,
            "nextRange":{"start":"${iso(rangeIn)}","end":"${iso(rangeIn + 480)}"}},
           {"id":"l2","name":"Vidéo","mode":"block","protection":"none","activeNow":false,
            "quota":{"limitSeconds":1800,"usedSecondsTotal":${1800 - remaining},"remainingSeconds":$remaining}},
           {"id":"l3","name":"Xcode","mode":"block","protection":"none","activeNow":false,
            "nextRange":{"start":"${iso(rangeIn)}","end":"${iso(rangeIn + 60)}"}}]}
    """

    private val listsJson = """
        {"lists":[
          {"id":"l1","name":"Sas de nuit","mode":"block","protection":"locked","ranges":[],"apps":[],"sites":["*"],"androidPackages":["com.android.chrome"]},
          {"id":"l2","name":"Vidéo","mode":"block","protection":"none","ranges":[],"apps":[],"sites":["youtube.com"],"androidPackages":["com.google.android.youtube"],"quotaSecondsPerDay":1800},
          {"id":"l3","name":"Xcode","mode":"block","protection":"none","ranges":[],"apps":["com.apple.dt.Xcode"],"sites":[],"androidPackages":[]}]}
    """

    private fun today(rangeIn: Long, remaining: Long): Today = GoalongJson.today(JSONObject(todayJson(rangeIn, remaining)))
    private val lists: List<BlockList> get() = GoalongJson.blockLists(JSONObject(listsJson))

    private fun allow() = shadowOf(context).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

    private fun pending(key: String): PendingIntent? = PendingIntent.getBroadcast(
        context, 0, RangeNoticeReceiver.intent(context, key), PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun titles() = notifications.map { it.extras.getString("android.title") ?: "" }

    @Test fun withoutThePermissionNothingIsPostedNorMarked() {
        shadowOf(context).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        NoticeRefresh.apply(context, today(rangeIn = 3, remaining = 120), lists)
        assertTrue(notifications.isEmpty())
        // Rien n’est marqué fait : l’avis partira quand la permission sera donnée.
        assertTrue(store.notified().isEmpty())
        // Le widget garde quand même la lecture.
        assertNotNull(store.snapshot)
    }

    @Test fun quotaAndCloseRangeArePostedOnceAndMacOnlyListsStaySilent() {
        allow()
        NoticeRefresh.apply(context, today(rangeIn = 3, remaining = 120), lists)
        val t = titles()
        assertEquals(2, t.size)
        assertTrue(t.any { it.startsWith("« Sas de nuit » commence à") })
        assertTrue(t.contains("« Vidéo » : plus que 2 min"))
        // Xcode ne bloque rien sur le téléphone : pas d’avis.
        assertFalse(t.any { it.contains("Xcode") })
        // Lecture suivante (15 min plus tard, ou app ouverte) : pas de doublon.
        NoticeRefresh.apply(context, today(rangeIn = 3, remaining = 60), lists)
        assertEquals(2, notifications.size)
    }

    @Test fun aLaterRangeGetsAnAlarmThatPostsOnce() {
        allow()
        NoticeRefresh.apply(context, today(rangeIn = 60, remaining = 900), lists)
        assertTrue(notifications.isEmpty())
        val key = store.scheduled.single()
        val pi = pending(key)
        assertNotNull(pi)
        val alarm = shadowOf(pi!!).savedIntent
        RangeNoticeReceiver().onReceive(context, alarm)
        assertTrue(titles().single().startsWith("« Sas de nuit » commence à"))
        // Deuxième déclenchement (ou lecture) : rien de plus.
        RangeNoticeReceiver().onReceive(context, alarm)
        NoticeRefresh.apply(context, today(rangeIn = 60, remaining = 900), lists)
        assertEquals(1, notifications.size)
    }

    @Test fun switchingRangeNoticesOffRemovesTheAlarm() {
        allow()
        NoticeRefresh.apply(context, today(rangeIn = 60, remaining = 900), lists)
        val key = store.scheduled.single()
        store.rangeEnabled = false
        NoticeRefresh.apply(context, today(rangeIn = 60, remaining = 120), lists, widget = false)
        assertTrue(store.scheduled.isEmpty())
        assertNull(pending(key))
        // L’avis de quota, lui, reste réglé à part.
        assertEquals(listOf("« Vidéo » : plus que 2 min"), titles())
        // Une alarme déjà partie ne dit rien si l’avis est coupé.
        val intent = RangeNoticeReceiver.intent(context, "range|l1|1").putExtra(RangeNoticeReceiver.EXTRA_KEY, "range|l1|1")
            .putExtra(RangeNoticeReceiver.EXTRA_START, System.currentTimeMillis() + 60_000)
        RangeNoticeReceiver().onReceive(context, intent)
        assertEquals(1, notifications.size)
    }

    @Test fun theWorkerReadsTodayAndListsForTheWidgetAndTheNotices() {
        allow()
        val s = TinyHttpServer {
            when (it.path) {
                "/v1/block-lists" -> Response(200, listsJson)
                "/v1/today" -> Response(200, todayJson(rangeIn = 60, remaining = 120))
                else -> Response(404, """{"error":"notFound","message":"?"}""")
            }
        }.also { server = it }
        val pairingStore = PairingStore(context, PlainSealer)
        pairingStore.save(Pairing("100.101.102.103", s.port, "jeton", "m1", "Mac", "0.6.90", 1L))
        val gate = LinkGate(allowDevHosts = false, vpn = FakeVpn { it.routeTo(s.port) })
        NoticeRefresh.fetchAndApply(context, pairingStore, gate)
        assertEquals(listOf("/v1/today", "/v1/block-lists"), s.requests.map { it.path })
        assertEquals(5400L, store.snapshot!!.totalActiveSeconds)
        assertEquals(1, store.scheduled.size)
        assertEquals(1, notifications.size)
    }

    @Test fun theWorkerRunsForNoticesEvenWhenUsageSendingIsOff() {
        val pairingStore = PairingStore(context, PlainSealer)
        pairingStore.save(Pairing("100.101.102.103", 1, "jeton", "m1", "Mac", "0.6.90", 1L))
        pairingStore.usageEnabled = false
        assertTrue(UsageUploadWorker.wanted(context, pairingStore))
        store.rangeEnabled = false
        store.quotaEnabled = false
        assertFalse(UsageUploadWorker.wanted(context, pairingStore))
        pairingStore.usageEnabled = true
        pairingStore.revoked = true
        assertFalse(UsageUploadWorker.wanted(context, pairingStore))
    }
}
