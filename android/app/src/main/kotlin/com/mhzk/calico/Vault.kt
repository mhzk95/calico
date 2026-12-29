package com.mhzk.calico

import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import org.json.JSONObject
import org.json.JSONArray
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.time.YearMonth
import java.util.UUID
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import android.util.Base64

// All calls run on one worker. Only committed snapshots become visible to Flutter.
class Vault(context: Context) {
    internal companion object {
        private const val BIOMETRIC_KEY = "calico.biometric.v1"
        private const val BIOMETRIC_GRANT = "biometricGrant"
        private const val AUTO_BACKUP_KEY = "calico.autobackup.v1"
        private const val AUTO_BACKUP_PASSWORD = "autoBackupPassword"
        private val processBoot = UUID.randomUUID().toString()
        val worker = Executors.newSingleThreadExecutor()
    }

    private val file = AtomicFile(File(context.noBackupFilesDir, "calico.v1"))
    private val random = SecureRandom()
    private val pinBoot by lazy {
        val count = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        if (count >= 0) "boot:$count" else processBoot
    }
    private val keyStore by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }
    private val key by lazy {
        keyStore.getKey("calico.device", null) as? SecretKey ?: KeyGenerator
            .getInstance("AES", "AndroidKeyStore").run {
                init(KeyGenParameterSpec.Builder("calico.device",
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256).build())
                generateKey()
            }
    }

    private fun derive(password: String, salt: ByteArray): ByteArray {
        val spec = PBEKeySpec(password.toCharArray(), salt, 600000, 256)
        return try {
            SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
        } finally {
            spec.clearPassword()
        }
    }

    private fun seal(secret: SecretKey, data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secret)
        check(cipher.iv.size == 12)
        return cipher.iv + cipher.doFinal(data)
    }

    private fun open(secret: SecretKey, bytes: ByteArray): ByteArray {
        require(bytes.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secret, GCMParameterSpec(128, bytes, 0, 12))
        return cipher.doFinal(bytes, 12, bytes.size - 12)
    }

    private fun read() = JSONObject(String(open(key, file.readFully()), Charsets.UTF_8))
    private fun write(data: JSONObject) {
        val sealed = seal(key, data.toString().toByteArray())
        val stream = file.startWrite()
        try {
            stream.write(sealed)
            file.finishWrite(stream)
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
    }

    fun exists() = file.baseFile.exists() || File(file.baseFile.path + ".bak").exists()

    fun create(pin: String, ledger: String) {
        check(!exists())
        require(pin.matches(Regex("[0-9]{6}")))
        val salt = ByteArray(16).also(random::nextBytes)
        write(JSONObject()
            .put("salt", Base64.encodeToString(salt, Base64.NO_WRAP))
            .put("verifier", Base64.encodeToString(derive(pin, salt), Base64.NO_WRAP))
            .put("ledger", ledger))
    }

    fun unlock(pin: String): String? {
        val data = read()
        val now = SystemClock.elapsedRealtime()
        // Older releases used a 30-second wall-clock deadline at every stage.
        // Translate a saved deadline once without consulting the mutable clock.
        val previous = if (data.has("retry")) {
            PinThrottle(data.optInt("failures").coerceIn(0, 5), retryAt = data.optLong("retry"))
        } else {
            PinThrottle(data.optInt("failures").coerceIn(0, 10),
                data.optString("pinBoot"), data.optLong("pinRetryAt"))
        }
        val throttle = previous.forBoot(pinBoot, now)
        if (data.has("retry") || throttle != previous) writeThrottle(data, throttle)
        val remaining = throttle.remaining(now)
        if (remaining > 0) throw Locked(remaining)
        if (!pin.matches(Regex("[0-9]{6}"))) return null
        val salt = Base64.decode(data.getString("salt"), Base64.DEFAULT)
        val expected = Base64.decode(data.getString("verifier"), Base64.DEFAULT)
        if (!MessageDigest.isEqual(derive(pin, salt), expected)) {
            val failedAt = SystemClock.elapsedRealtime()
            val next = throttle.failed(pinBoot, failedAt)
            writeThrottle(data, next)
            val delay = next.remaining(SystemClock.elapsedRealtime())
            if (delay > 0) throw Locked(delay)
            return null
        }
        if (throttle.failures != 0 || data.has("biometric")) {
            data.remove("biometric")
            writeThrottle(data, PinThrottle())
        }
        return data.getString("ledger")
    }

    private fun writeThrottle(data: JSONObject, throttle: PinThrottle) {
        data.remove("retry")
        write(data.put("failures", throttle.failures).put("pinBoot", throttle.boot)
            .put("pinRetryAt", throttle.retryAt))
    }

    class Locked(val remainingMillis: Long) : Exception()
    class BiometricUnavailable : Exception()

    class BiometricOperation internal constructor(val cipher: Cipher, internal val grant: String?)

    fun biometrics() = exists() && read().has(BIOMETRIC_GRANT)

    fun disableBiometrics() {
        val data = read()
        data.remove("biometric")
        data.remove(BIOMETRIC_GRANT)
        write(data)
        keyStore.deleteEntry(BIOMETRIC_KEY)
    }

    @Suppress("DEPRECATION")
    fun beginBiometric(enable: Boolean): BiometricOperation {
        val data = read()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        if (enable) {
            check(!data.has(BIOMETRIC_GRANT))
            val spec = KeyGenParameterSpec.Builder(BIOMETRIC_KEY,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true)
            if (Build.VERSION.SDK_INT >= 30) {
                spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            } else {
                spec.setUserAuthenticationValidityDurationSeconds(-1)
            }
            val secret = KeyGenerator.getInstance("AES", "AndroidKeyStore").run {
                init(spec.build())
                generateKey()
            }
            cipher.init(Cipher.ENCRYPT_MODE, secret)
            return BiometricOperation(cipher, null)
        }

        val grant = data.optString(BIOMETRIC_GRANT)
        if (grant.isEmpty()) throw BiometricUnavailable()
        try {
            val secret = keyStore.getKey(BIOMETRIC_KEY, null) as? SecretKey
                ?: throw BiometricUnavailable()
            val bytes = Base64.decode(grant, Base64.DEFAULT)
            check(bytes.size == 12 + 32 + 16)
            cipher.init(Cipher.DECRYPT_MODE, secret, GCMParameterSpec(128, bytes, 0, 12))
        } catch (_: KeyPermanentlyInvalidatedException) {
            disableBiometrics()
            throw BiometricUnavailable()
        } catch (e: BiometricUnavailable) {
            disableBiometrics()
            throw e
        }
        return BiometricOperation(cipher, grant)
    }

    fun finishBiometric(operation: BiometricOperation, cipher: Cipher): Any {
        check(operation.cipher === cipher)
        val data = read()
        if (operation.grant == null) {
            check(!data.has(BIOMETRIC_GRANT))
            check(cipher.iv.size == 12)
            val grant = cipher.iv + cipher.doFinal(ByteArray(32).also(random::nextBytes))
            data.remove("biometric")
            write(data.put(BIOMETRIC_GRANT, Base64.encodeToString(grant, Base64.NO_WRAP)))
            return true
        }
        check(data.optString(BIOMETRIC_GRANT) == operation.grant)
        val bytes = Base64.decode(operation.grant, Base64.DEFAULT)
        cipher.doFinal(bytes, 12, bytes.size - 12).fill(0)
        return data.getString("ledger")
    }

    private fun drafts(data: JSONObject): List<JSONObject> {
        val rows = data.optJSONArray("smsDrafts") ?: return emptyList()
        return (0 until rows.length()).map(rows::getJSONObject)
    }

    private data class DraftSignal(val amount: Long, val received: Long, val source: String, val reference: String?) {
        fun possiblyMatches(other: DraftSignal): Boolean =
            source != other.source && amount == other.amount &&
                (reference == null || other.reference == null) &&
                received > 0 && other.received > 0 &&
                kotlin.math.abs(received - other.received) <= 10 * 60 * 1000L
    }

    private fun signal(row: JSONObject, details: JSONObject?) = DraftSignal(
        row.getLong("amount"),
        (details ?: row).optLong("received", row.optLong("received")),
        details?.optString("source").orEmpty().ifEmpty { "sms" },
        details?.optString("reference")?.takeIf { it.isNotEmpty() },
    )

    // Lock-screen notifications need only identifiers and count.
    internal fun paymentDraftIds() = drafts(read()).asReversed().map { it.getString("id") }

    fun smsDrafts(): List<Map<String, Any>> {
        val data = read()
        val pending = drafts(data).asReversed()
        if (pending.isEmpty()) return emptyList()
        val pendingSignals = pending.map { signal(it, it.optJSONObject("details")) }
        val saved = JSONObject(data.getString("ledger")).getJSONArray("entries")
        val savedSignals = (0 until saved.length()).mapNotNull { index ->
            val row = saved.getJSONObject(index)
            row.optJSONObject("sms")?.let { signal(row, it) }
        }
        return pending.mapIndexed { index, row ->
            val details = row.optJSONObject("details")
            val candidate = pendingSignals[index]
            val duplicate = pendingSignals.any(candidate::possiblyMatches) ||
                savedSignals.any(candidate::possiblyMatches)
            mapOf(
                "id" to row.getString("id"), "amount" to row.getLong("amount"),
                "received" to row.getLong("received"), "possibleDuplicate" to duplicate,
            ) + row.optJSONObject("location")?.let { loc ->
                mapOf("location" to loc.keys().asSequence().associateWith(loc::get))
            }.orEmpty() + details?.keys()?.asSequence()?.associateWith(details::getString).orEmpty()
        }
    }

    internal enum class DraftChange { ADDED, UPDATED, UNCHANGED }

    internal fun addPaymentDraft(id: String, alert: PaymentDraft, received: Long): DraftChange {
        if (!exists()) return DraftChange.UNCHANGED
        val data = read()
        val history = data.optJSONArray("smsSeen") ?: JSONArray()
        val seen = (0 until history.length()).map(history::getString)
        val pending = drafts(data)
        val details = JSONObject(alert.details)
        if (id in seen) {
            // If an app alert came first, use the bank SMS details in the same pending draft.
            val existing = pending.firstOrNull { it.getString("id") == id }
            val appSource = existing?.optJSONObject("details")?.has("source") == true
            if (existing == null || !appSource || details.has("source")) return DraftChange.UNCHANGED
            existing.put("details", details)
            write(data)
            return DraftChange.UPDATED
        }
        val row = JSONObject().put("id", id).put("amount", alert.amount)
            .put("received", received).put("details", details)
        write(data.put("smsDrafts", JSONArray((pending + row).takeLast(30)))
            .put("smsSeen", JSONArray((seen + id).takeLast(200))))
        return DraftChange.ADDED
    }

    fun setDraftLocation(id: String, location: Map<*, *>?) {
        val data = read()
        val row = drafts(data).first { it.getString("id") == id }
        if (location == null) row.remove("location") else row.put("location", JSONObject(location))
        write(data)
    }

    fun dismissSms(id: String) {
        val data = read()
        write(data.put("smsDrafts", JSONArray(drafts(data).filterNot { it.getString("id") == id })))
    }

    fun save(ledger: String, smsId: String? = null) {
        val data = read()
        if (smsId != null) {
            val pending = drafts(data)
            val remaining = pending.filterNot { it.getString("id") == smsId }
            check(remaining.size < pending.size)
            data.put("smsDrafts", JSONArray(remaining))
        }
        write(data.put("ledger", ledger))
    }

    internal fun monthlyWidgetSpending(month: YearMonth): Long {
        val entries = JSONObject(read().getString("ledger")).getJSONArray("entries")
        var total = 0L
        for (index in 0 until entries.length()) {
            val entry = entries.getJSONObject(index)
            val amount = entry.getLong("amount")
            if (amount < 0 && entry.isNull("destination") && entry.getString("date").startsWith("$month-")) {
                total = Math.subtractExact(total, amount)
            }
        }
        return total
    }

    // Export a committed snapshot. Verification does not write to the vault.
    fun backup(password: String): ByteArray =
        BackupFormat.encode(password, read().getString("ledger"))

    fun hasAutoBackupPassword(): Boolean =
        file.baseFile.exists() && read().optString(AUTO_BACKUP_PASSWORD).isNotEmpty()

    fun setAutoBackupPassword(password: String) {
        check(password.isNotEmpty())
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val secret = (keyStore.getKey(AUTO_BACKUP_KEY, null) as? SecretKey) ?: KeyGenerator
            .getInstance("AES", "AndroidKeyStore")
            .apply {
                init(
                    KeyGenParameterSpec.Builder(
                        AUTO_BACKUP_KEY,
                        KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                    )
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .setKeySize(256)
                        .build(),
                )
            }
            .generateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, secret) }
        val sealed = cipher.iv + cipher.doFinal(password.toByteArray(Charsets.UTF_8))
        val data = read()
        write(data.put(AUTO_BACKUP_PASSWORD, Base64.encodeToString(sealed, Base64.NO_WRAP)))
    }

    fun clearAutoBackupPassword() {
        if (!file.baseFile.exists()) return
        val data = read()
        if (data.has(AUTO_BACKUP_PASSWORD)) {
            data.remove(AUTO_BACKUP_PASSWORD)
            write(data)
        }
        runCatching {
            KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(AUTO_BACKUP_KEY)
        }
    }

    fun autoBackupBytes(): ByteArray? {
        if (!file.baseFile.exists()) return null
        val data = read()
        val encoded = data.optString(AUTO_BACKUP_PASSWORD)
        if (encoded.isEmpty() || !data.has("ledger")) return null
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val secret = keyStore.getKey(AUTO_BACKUP_KEY, null) as? SecretKey ?: return null
        val bytes = Base64.decode(encoded, Base64.DEFAULT)
        if (bytes.size <= 12) return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, secret, GCMParameterSpec(128, bytes, 0, 12))
        }
        val password = String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8)
        return BackupFormat.encode(password, data.getString("ledger"))
    }
}
