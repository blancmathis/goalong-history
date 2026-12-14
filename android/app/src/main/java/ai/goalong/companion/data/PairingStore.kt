package ai.goalong.companion.data

import android.content.Context
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class Pairing(
    val host: String,
    val port: Int,
    val token: String,
    val macId: String,
    val macName: String,
    val goalongVersion: String,
    val pairedAtMillis: Long,
    /** Lien « Wi-Fi » (T-c1 P) : empreinte du certificat du Mac ; null par Tailscale. */
    val tls: String? = null,
)

/**
 * Liaison enregistrée sur le téléphone. Le jeton est chiffré par une clé AES du Keystore Android
 * (jamais exportable) ; rien n’est sauvegardé dans le cloud (allowBackup=false).
 */
class PairingStore(context: Context, private val sealer: TokenSealer = TokenCipher) {
    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences("goalong_link", Context.MODE_PRIVATE)

    /** Identifiant stable de ce téléphone pour le Mac (UUID minuscule : accepté par device-usage). */
    val deviceId: String
        get() = synchronized(ID_LOCK) {
            prefs.getString(KEY_DEVICE_ID, null) ?: UUID.randomUUID().toString().lowercase().also {
                prefs.edit().putString(KEY_DEVICE_ID, it).commit()
            }
        }

    val deviceName: String
        get() = runCatching { Settings.Global.getString(appContext.contentResolver, Settings.Global.DEVICE_NAME) }.getOrNull()
            ?.takeIf { it.isNotBlank() } ?: Build.MODEL ?: "Android"

    /** Une liaison est enregistrée (sans ouvrir le jeton : pas de Keystore). */
    val paired: Boolean get() = prefs.contains("host") && prefs.contains("token")

    fun load(): Pairing? {
        val host = prefs.getString("host", null) ?: return null
        val sealed = prefs.getString("token", null) ?: return null
        val token = sealer.open(sealed) ?: return null
        return Pairing(
            host = host,
            port = prefs.getInt("port", PairLinks.DEFAULT_PORT),
            token = token,
            macId = prefs.getString("macId", "") ?: "",
            macName = prefs.getString("macName", "Mac") ?: "Mac",
            goalongVersion = prefs.getString("goalongVersion", "") ?: "",
            pairedAtMillis = prefs.getLong("pairedAt", 0),
            tls = prefs.getString("tls", null)?.let { PinnedTls.normalize(it) },
        )
    }

    /** Peut lever (Keystore en panne) : rien n’est alors écrit. */
    fun save(p: Pairing) {
        val sealed = sealer.seal(p.token)
        prefs.edit()
            .putString("host", p.host)
            .putInt("port", p.port)
            .putString("token", sealed)
            .putString("macId", p.macId)
            .putString("macName", p.macName)
            .putString("goalongVersion", p.goalongVersion)
            .putLong("pairedAt", p.pairedAtMillis)
            .also { e -> if (p.tls != null) e.putString("tls", p.tls) else e.remove("tls") }
            .putBoolean("revoked", false)
            .remove("lastUpload").remove("lastUploadError")
            // Relier de nouveau remet à zéro, sur le Mac, le compteur de mots de passe faux de ce téléphone.
            .remove(KEY_REQUEST_RETRY_AT)
            // Une demande de modification appartient à la liaison qui l’a faite.
            .remove(KEY_PENDING_CHANGE)
            .apply()
    }

    fun clear() {
        prefs.edit()
            .remove("host").remove("port").remove("token").remove("macId").remove("macName")
            .remove("goalongVersion").remove("pairedAt").remove("revoked").remove("tls")
            .remove("lastUpload").remove("lastUploadError").remove(KEY_REQUEST_RETRY_AT)
            .remove(KEY_PENDING_CHANGE)
            .apply()
    }

    /** Le Mac a répondu 401 : appareil retiré sur le Mac. */
    var revoked: Boolean
        get() = prefs.getBoolean("revoked", false)
        set(value) = prefs.edit().putBoolean("revoked", value).apply()

    /**
     * Après « trop d’essais » sur une pause (429) : pas de nouvel essai avant cette heure, même avec le
     * bon mot de passe. Le Mac peut demander jusqu’à 24 h (5 mots de passe faux par 24 h et par appareil).
     * 0 = aucune attente. Gardé ici pour que l’attente reste affichée après un redémarrage de l’app.
     */
    var requestRetryAtMillis: Long
        get() = prefs.getLong(KEY_REQUEST_RETRY_AT, 0)
        set(value) {
            val e = prefs.edit()
            if (value > 0) e.putLong(KEY_REQUEST_RETRY_AT, value) else e.remove(KEY_REQUEST_RETRY_AT)
            e.apply()
        }

    /**
     * Demande de modification en attente sur le Mac. Gardée ici pour la retrouver si l’app est fermée
     * pendant l’attente (la fenêtre du Mac reste ouverte 300 s). Ni mot de passe, ni contenu de liste.
     */
    var pendingChange: StoredChange?
        get() = prefs.getString(KEY_PENDING_CHANGE, null)?.let { raw ->
            runCatching {
                val o = JSONObject(raw)
                StoredChange(o.getString("requestId"), o.getString("listId"), o.getString("listName"), o.getString("summary"), o.getLong("deadline"))
            }.getOrNull()
        }
        set(value) {
            val e = prefs.edit()
            if (value == null) {
                e.remove(KEY_PENDING_CHANGE)
            } else {
                val o = JSONObject().put("requestId", value.requestId).put("listId", value.listId)
                    .put("listName", value.listName).put("summary", value.summary).put("deadline", value.deadlineMillis)
                e.putString(KEY_PENDING_CHANGE, o.toString())
            }
            e.apply()
        }

    var usageEnabled: Boolean
        get() = prefs.getBoolean("usageEnabled", true)
        set(value) = prefs.edit().putBoolean("usageEnabled", value).apply()

    val lastUploadMillis: Long get() = prefs.getLong("lastUpload", 0)
    val lastUploadError: String? get() = prefs.getString("lastUploadError", null)

    fun recordUpload(ok: Boolean, error: String?) {
        val e = prefs.edit()
        if (ok) e.putLong("lastUpload", System.currentTimeMillis()).remove("lastUploadError") else e.putString("lastUploadError", error)
        e.apply()
    }

    private companion object {
        const val KEY_DEVICE_ID = "deviceId"
        const val KEY_REQUEST_RETRY_AT = "requestRetryAt"
        const val KEY_PENDING_CHANGE = "pendingChange"
        val ID_LOCK = Any()
    }
}

/** Demande de modification en attente : de quoi la suivre et la nommer à l’écran. */
data class StoredChange(val requestId: String, val listId: String, val listName: String, val summary: String, val deadlineMillis: Long)

/** Chiffre le jeton avant de l’écrire dans les préférences. */
interface TokenSealer {
    fun seal(plain: String): String
    fun open(sealed: String): String?
}

/** AES-256-GCM avec une clé du Keystore Android. */
internal object TokenCipher : TokenSealer {
    override fun seal(plain: String) = encrypt(plain)
    override fun open(sealed: String) = decrypt(sealed)

    private const val ALIAS = "goalong-device-token-v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val sealed = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(sealed, Base64.NO_WRAP)
    }

    fun decrypt(value: String): String? = runCatching {
        val (iv, sealed) = value.split(':', limit = 2).map { Base64.decode(it, Base64.NO_WRAP) }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
        String(cipher.doFinal(sealed), Charsets.UTF_8)
    }.getOrNull()
}
