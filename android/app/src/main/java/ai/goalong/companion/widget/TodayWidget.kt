package ai.goalong.companion.widget

import ai.goalong.companion.MainActivity
import ai.goalong.companion.R
import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.work.NoticeStore
import ai.goalong.companion.work.UsageUploadWorker
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews

/**
 * Widget « Aujourd’hui » : temps d’écran du jour, prochaine plage, quota restant. Il montre la dernière lecture
 * du Mac (travail de fond toutes les 15 min, ou app ouverte) ; il n’ouvre jamais le réseau lui-même.
 */
class TodayWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = views(context, text(context))
        ids.forEach { manager.updateAppWidget(it, views) }
    }

    override fun onEnabled(context: Context) {
        // Premier widget posé : la lecture toutes les 15 min doit tourner, même si l’envoi d’usage est coupé.
        UsageUploadWorker.sync(context)
        UsageUploadWorker.runSoon(context)
    }

    override fun onDisabled(context: Context) {
        UsageUploadWorker.sync(context)
    }

    companion object {
        fun hasInstances(context: Context): Boolean = runCatching {
            val manager = AppWidgetManager.getInstance(context) ?: return false
            manager.getAppWidgetIds(ComponentName(context, TodayWidget::class.java)).isNotEmpty()
        }.getOrDefault(false)

        fun updateAll(context: Context) {
            runCatching {
                val manager = AppWidgetManager.getInstance(context) ?: return
                val ids = manager.getAppWidgetIds(ComponentName(context, TodayWidget::class.java))
                if (ids.isEmpty()) return
                val views = views(context, text(context))
                ids.forEach { manager.updateAppWidget(it, views) }
            }
        }

        fun text(context: Context, nowMillis: Long = System.currentTimeMillis()): WidgetText {
            val pairing = PairingStore(context)
            return WidgetText.of(NoticeStore(context).snapshot, pairing.paired, pairing.revoked, nowMillis)
        }

        fun views(context: Context, t: WidgetText): RemoteViews {
            val v = RemoteViews(context.packageName, R.layout.widget_today)
            fun line(id: Int, value: String?) {
                v.setTextViewText(id, value ?: "")
                v.setViewVisibility(id, if (value == null) View.GONE else View.VISIBLE)
            }
            line(R.id.widget_updated, t.updated)
            line(R.id.widget_total, t.total)
            line(R.id.widget_total_label, t.totalLabel)
            line(R.id.widget_next, t.next)
            line(R.id.widget_quota, t.quota)
            line(R.id.widget_message, t.message)
            val open = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            v.setOnClickPendingIntent(
                R.id.widget_root,
                PendingIntent.getActivity(context, 1, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE),
            )
            return v
        }
    }
}
