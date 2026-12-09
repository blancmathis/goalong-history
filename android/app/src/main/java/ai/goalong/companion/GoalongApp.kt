package ai.goalong.companion

import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.work.UsageUploadWorker
import android.app.Application

class GoalongApp : Application() {
    override fun onCreate() {
        super.onCreate()
        val store = PairingStore(this)
        if (store.load() != null && store.usageEnabled && !store.revoked) UsageUploadWorker.schedule(this)
    }
}
