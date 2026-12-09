package ai.goalong.companion

import ai.goalong.companion.data.GoalongJson
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GoalongJsonTest {
    @Test fun todayWithListsQuotaAndPause() {
        val json = """
        {"day":"2026-12-09","totalActiveSeconds":11520,"unknownField":true,
         "devices":[{"id":"mac","name":"MacBook","platform":"mac","activeSeconds":8000,"asOf":"2026-12-09T14:00:00+01:00"},
                    {"id":"pixel-11","name":"Pixel 11","platform":"android","activeSeconds":3520}],
         "lists":[
           {"id":"a","name":"Réseaux","mode":"block","protection":"password","activeNow":true,"activeUntil":"2026-12-09T18:00:00+01:00",
            "quota":{"limitSeconds":3600,"usedSecondsTotal":2100,"remainingSeconds":1500}},
           {"id":"b","name":"Nuit","mode":"block","protection":"locked","activeNow":false,
            "nextRange":{"start":"2026-12-09T22:30:00+01:00","end":"2026-12-10T07:00:00+01:00"}},
           {"id":"c","name":"Travail","mode":"allowOnly","protection":"password","activeNow":true,"pausedUntil":"2026-12-09T14:45:00+01:00"},
           {"id":"d","name":"Vidéo","mode":"block","protection":"none","activeNow":false,"quota":{"limitSeconds":1800,"usedSecondsTotal":1800,"remainingSeconds":0}}
         ]}
        """
        val today = GoalongJson.today(JSONObject(json))
        assertEquals("2026-12-09", today.day)
        assertEquals(11520L, today.totalActiveSeconds)
        assertEquals(2, today.devices.size)
        assertNull(today.devices[1].asOf)
        val (a, b, c, d) = today.lists
        assertTrue(a.isPassword && a.blockingNow)
        assertEquals(1500L, a.quota?.remainingSeconds)
        assertTrue(b.isLocked)
        assertFalse(b.blockingNow)
        assertEquals("2026-12-10T07:00:00+01:00", b.nextRange?.end)
        assertEquals("allowOnly", c.mode)
        assertFalse("une liste en pause ne bloque pas", c.blockingNow)
        assertTrue("quota atteint = bloque", d.blockingNow)
    }

    @Test fun blockListsWithIsoWeekdays() {
        val json = """{"lists":[{"id":"a","name":"Réseaux","mode":"block","protection":"password",
            "ranges":[{"weekdays":[1,2,3,4,5],"start":"09:00","end":"12:00"}],
            "apps":["com.apple.Safari"],"sites":["*.instagram.com","x.com"],"quotaSecondsPerDay":3600}]}"""
        val list = GoalongJson.blockLists(JSONObject(json)).single()
        assertEquals(listOf(1, 2, 3, 4, 5), list.ranges.single().weekdays)
        assertEquals(2, list.sites.size)
        assertEquals(3600L, list.quotaSecondsPerDay)
        assertEquals(emptyList<String>(), list.androidPackages)
    }

    @Test fun blockListsCarryTheAndroidPackagesOfTheMac() {
        val json = """{"lists":[{"id":"a","name":"Vidéo","mode":"block","protection":"none","ranges":[],"apps":[],
            "sites":["youtube.com"],"androidPackages":["com.google.android.youtube"],"quotaSecondsPerDay":1800}]}"""
        assertEquals(listOf("com.google.android.youtube"), GoalongJson.blockLists(JSONObject(json)).single().androidPackages)
    }

    @Test fun planShowShape() {
        val json = """{"schema":1,"day":"2026-12-09","intention":"Finir la liaison","revision":4,
          "items":[{"id":"i1","title":"Relire le diff","project":"Goalong","estimateMinutes":45,"status":"open","nextAction":"Ouvrir la PR"},
                   {"id":"i2","title":"Courses","status":"done"}],
          "agenda":{"timeZoneID":"Europe/Paris","slots":[
             {"id":"s2","title":"Sport","startMinute":1080,"endMinute":1140,"state":"planned"},
             {"id":"s1","title":"Travail profond","startMinute":540,"endMinute":660,"state":"active"}]},
          "processes":[{"id":"p1","title":"Lot B Android","agent":"Claude","status":"waitingForYou","question":"Installer ?"}],
          "agendaDiagnostics":{"conflicts":[],"unplaced":[]}}"""
        val plan = GoalongJson.plan(JSONObject(json))
        assertEquals("Finir la liaison", plan.intention)
        assertEquals(2, plan.items.size)
        assertEquals(45, plan.items[0].estimateMinutes)
        assertEquals(listOf("s1", "s2"), plan.agenda.map { it.id })
        assertEquals("waitingForYou", plan.processes.single().status)
        assertFalse(plan.isEmpty)
    }

    @Test fun planFromTheMacLink() {
        // Forme servie par le lot A (PhoneLinkService.planPayload) : agenda = tableau, heures « HH:MM ».
        val json = """{"day":"2026-12-09","revision":2,"intention":"Avancer",
          "items":[{"id":"i1","title":"Écrire","status":"open","doneWhen":"PR ouverte"}],
          "agenda":[{"id":"s1","title":"Bloc","start":"09:30","end":"11:00","state":"active","fixed":false,"itemId":"i1"},
                    {"id":"s2","title":"Nuit","start":"23:00","end":"24:00","state":"planned","fixed":true}],
          "processes":[{"id":"p1","title":"Agent","status":"waitingForYou","question":"OK ?"}]}"""
        val plan = GoalongJson.plan(JSONObject(json))
        assertEquals(570, plan.agenda[0].startMinute)
        assertEquals(660, plan.agenda[0].endMinute)
        assertEquals(1440, plan.agenda[1].endMinute)
        assertEquals("OK ?", plan.processes.single().question)
        // Lot I : la plage dit quelle action elle sert ; l'action dit quand elle est finie.
        assertEquals("i1", plan.agenda[0].itemId)
        assertNull(plan.agenda[1].itemId)
        assertEquals("PR ouverte", plan.items.single().doneWhen)
    }

    @Test fun overnightRange() {
        val l = GoalongJson.blockLists(JSONObject("""{"lists":[{"id":"a","name":"Nuit","mode":"block","protection":"locked",
            "ranges":[{"weekdays":[1],"start":"22:30","end":"07:00","protection":"locked"},{"weekdays":[2],"start":"20:00","end":"24:00"}]}]}""")).single()
        assertTrue(l.ranges[0].overnight)
        assertEquals("locked", l.ranges[0].protection)
        assertFalse(l.ranges[1].overnight)
    }

    @Test fun planMayBeWrapped() {
        val plan = GoalongJson.plan(JSONObject("""{"day":"2026-12-09","plan":{"items":[{"id":"x","title":"Un"}]}}"""))
        assertEquals("2026-12-09", plan.day)
        assertEquals("open", plan.items.single().status)
    }

    @Test fun errorBodyAndFallbacks() {
        val e = GoalongJson.error(503, """{"error":"disabled","message":"Liaison coupée."}""", null)
        assertEquals("disabled", e.code)
        assertEquals("Liaison coupée.", e.message)
        val f = GoalongJson.error(401, "<html>", null)
        assertEquals("unauthorized", f.code)
        assertTrue(f.message.contains("relié"))
    }

    @Test fun nullFieldsAreAbsent() {
        val l = GoalongJson.listToday(JSONObject("""{"id":"a","name":"A","mode":"block","protection":"password","activeNow":true,"pausedUntil":null,"quota":null}"""))
        assertNull(l.pausedUntil)
        assertNull(l.quota)
    }
}
