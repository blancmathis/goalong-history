package ai.goalong.companion

import ai.goalong.companion.data.GoalongJson
import ai.goalong.companion.widget.TodayWidget
import ai.goalong.companion.widget.WidgetSnapshot
import ai.goalong.companion.widget.WidgetText
import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

/** Lot K : le widget « Aujourd’hui » rendu comme sur l’écran d’accueil (RemoteViews appliquées), clair et sombre. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], qualifiers = "w412dp-h915dp-xxhdpi")
class WidgetCapturesTest {
    private val context = ApplicationProvider.getApplicationContext<Application>()
    private val outDir = File(System.getProperty("goalong.captures.dir") ?: "build/captures").apply { mkdirs() }

    private fun at(hour: Int, minute: Int = 0, plusDays: Long = 0): String =
        ZonedDateTime.now().plusDays(plusDays).withHour(hour).withMinute(minute).withSecond(0).withNano(0)
            .format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)

    /** Midi fixe : la plage de 22:30 est toujours à venir, quelle que soit l’heure du test. */
    private val noon = ZonedDateTime.now().withHour(12).withMinute(0).withSecond(0).withNano(0).toInstant().toEpochMilli()

    private fun snapshot(): WidgetSnapshot {
        val today = GoalongJson.today(JSONObject("""
          {"day":"2026-12-09","totalActiveSeconds":9900,"devices":[],
           "lists":[
             {"id":"l1","name":"Réseaux sociaux","mode":"block","protection":"password","activeNow":false,
              "quota":{"limitSeconds":3600,"usedSecondsTotal":2100,"remainingSeconds":1500}},
             {"id":"l2","name":"Sas de nuit","mode":"block","protection":"locked","activeNow":false,
              "nextRange":{"start":"${at(22, 30)}","end":"${at(7, 0, 1)}"}},
             {"id":"l4","name":"Vidéo","mode":"block","protection":"none","activeNow":false,
              "quota":{"limitSeconds":1800,"usedSecondsTotal":1560,"remainingSeconds":240}}]}
        """))
        return WidgetSnapshot.from(today, noon - 8 * 60_000)
    }

    private fun shot(name: String, text: WidgetText): View {
        val views = TodayWidget.views(context, text)
        val view = views.apply(context, FrameLayout(context))
        val density = context.resources.displayMetrics.density
        val w = (340 * density).toInt()
        val h = (150 * density).toInt()
        val pad = (20 * density).toInt()
        view.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY))
        view.layout(0, 0, w, h)
        val bitmap = Bitmap.createBitmap(w + 2 * pad, h + 2 * pad, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        // Fond d’écran d’accueil neutre autour du widget.
        canvas.drawColor(0xFF4E6470.toInt())
        canvas.translate(pad.toFloat(), pad.toFloat())
        view.draw(canvas)
        val file = File(outDir, "$name.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        assertTrue(file.length() > 1000)
        return view
    }

    private fun View.text(id: Int) = (findViewById<TextView>(id)).let { if (it.visibility == View.VISIBLE) it.text.toString() else null }

    @Test fun widget() {
        val view = shot("42-widget-aujourdhui", WidgetText.of(snapshot(), paired = true, revoked = false, nowMillis = noon))
        assertEquals("2 h 45", view.text(R.id.widget_total))
        assertEquals("Prochaine plage 22:30 · Sas de nuit", view.text(R.id.widget_next))
        assertEquals("Quota : reste 4 min · Vidéo", view.text(R.id.widget_quota))
        assertEquals(null, view.text(R.id.widget_message))
    }

    @Config(qualifiers = "+night")
    @Test fun widgetSombre() {
        shot("43-widget-aujourdhui-sombre", WidgetText.of(snapshot(), paired = true, revoked = false, nowMillis = noon))
    }

    @Test fun widgetNonRelie() {
        val view = shot("44-widget-non-relie", WidgetText.of(null, paired = false, revoked = false, nowMillis = noon))
        assertEquals(WidgetText.NOT_PAIRED, view.text(R.id.widget_message))
        assertEquals(null, view.text(R.id.widget_total))
    }
}
