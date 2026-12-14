package ai.goalong.companion

import ai.goalong.companion.data.PairingStore
import ai.goalong.companion.work.UsageUploadWorker
import android.app.Application

class GoalongApp : Application() {
    override fun onCreate() {
        super.onCreate()
        // Envoi de l’usage, avis ou widget : le travail toutes les 15 min tourne si l’un d’eux sert.
        // Sans liaison, rien à lancer ni à arrêter (et WorkManager n’est pas touché au démarrage).
        if (PairingStore(this).paired) UsageUploadWorker.sync(this)
    }
}
