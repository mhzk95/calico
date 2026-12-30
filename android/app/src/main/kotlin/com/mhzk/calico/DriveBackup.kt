package com.mhzk.calico

import android.content.Context
import android.content.Intent
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import com.google.android.gms.auth.GoogleAuthUtil
import com.google.android.gms.auth.api.signin.GoogleSignIn
import com.google.android.gms.auth.api.signin.GoogleSignInClient
import com.google.android.gms.auth.api.signin.GoogleSignInOptions
import com.google.android.gms.common.api.Scope
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.time.LocalDate
import java.util.concurrent.TimeUnit

internal object DriveBackup {
    private const val DRIVE_FILE_SCOPE = "https://www.googleapis.com/auth/drive.file"
    private val folderName get() = if (BuildConfig.DEBUG) "Calico Backups (Dev)" else "Calico Backups"
    private const val WORK_NAME = "calico.daily.drive.backup"
    private const val MAX_SNAPSHOTS = 30

    private fun prefs(context: Context) =
        context.getSharedPreferences("calico.drive", Context.MODE_PRIVATE)

    fun client(context: Context): GoogleSignInClient {
        val options = GoogleSignInOptions.Builder(GoogleSignInOptions.DEFAULT_SIGN_IN)
            .requestEmail()
            .requestScopes(Scope(DRIVE_FILE_SCOPE))
            .build()
        return GoogleSignIn.getClient(context, options)
    }

    fun signInIntent(context: Context): Intent = client(context).signInIntent

    fun signedInEmail(context: Context): String? {
        val account = GoogleSignIn.getLastSignedInAccount(context) ?: return null
        if (!GoogleSignIn.hasPermissions(account, Scope(DRIVE_FILE_SCOPE))) return null
        return account.email
    }

    fun status(context: Context, vault: Vault): Map<String, Any?> {
        val p = prefs(context)
        val email = signedInEmail(context)
        return mapOf(
            "signedIn" to (email != null),
            "email" to email,
            "enabled" to (email != null && vault.hasAutoBackupPassword()),
            "lastBackupAt" to p.getLong("lastBackupAt", 0L).takeIf { it > 0L },
            "lastError" to p.getString("lastError", null),
        )
    }

    fun scheduleDaily(context: Context) {
        val request = PeriodicWorkRequestBuilder<DailyBackupWorker>(24, TimeUnit.HOURS)
            .setConstraints(
                Constraints.Builder()
                    .setRequiredNetworkType(NetworkType.CONNECTED)
                    .build(),
            )
            .build()
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            WORK_NAME,
            ExistingPeriodicWorkPolicy.KEEP,
            request,
        )
    }

    fun cancelDaily(context: Context) {
        WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
    }

    fun recordError(context: Context, message: String) {
        prefs(context).edit().putString("lastError", message).apply()
    }

    private fun accessToken(context: Context): String {
        val account = GoogleSignIn.getLastSignedInAccount(context)?.account
            ?: throw IllegalStateException("Not signed in to Google")
        return GoogleAuthUtil.getToken(context, account, "oauth2:$DRIVE_FILE_SCOPE")
    }

    fun uploadNow(context: Context, vault: Vault): Long {
        val bytes = vault.autoBackupBytes()
            ?: throw IllegalStateException("Auto-backup passphrase is not configured")
        val token = accessToken(context)
        val folderId = findOrCreateFolder(token)
        val name = "calico-${LocalDate.now()}.cal2"
        val existingId = findFileId(token, folderId, name)
        if (existingId != null) {
            patchMedia(token, existingId, bytes)
        } else {
            createMultipart(token, folderId, name, bytes)
        }
        pruneOldBackups(token, folderId)
        val now = System.currentTimeMillis()
        prefs(context).edit()
            .putLong("lastBackupAt", now)
            .remove("lastError")
            .apply()
        return now
    }

    fun listBackups(context: Context): List<Map<String, Any?>> {
        val token = accessToken(context)
        val folderId = findFolderId(token) ?: return emptyList()
        val query = "'$folderId' in parents and trashed = false"
        val url = "https://www.googleapis.com/drive/v3/files?q=${enc(query)}&orderBy=modifiedTime%20desc&fields=files(id,name,modifiedTime,size)&pageSize=30"
        val json = requestJson("GET", url, token)
        val files = json.optJSONArray("files") ?: JSONArray()
        return List(files.length()) { i ->
            val f = files.getJSONObject(i)
            mapOf(
                "id" to f.getString("id"),
                "name" to f.getString("name"),
                "modifiedTime" to f.optString("modifiedTime"),
                "size" to f.optString("size").toLongOrNull(),
            )
        }
    }

    fun downloadBackup(context: Context, fileId: String): ByteArray {
        val token = accessToken(context)
        val url = "https://www.googleapis.com/drive/v3/files/${enc(fileId)}?alt=media"
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            setRequestProperty("Authorization", "Bearer $token")
            connectTimeout = 15000
            readTimeout = 30000
        }
        try {
            if (conn.responseCode !in 200..299) {
                throw IllegalStateException("Drive download failed (${conn.responseCode})")
            }
            return conn.inputStream.use { it.readBytes() }
        } finally {
            conn.disconnect()
        }
    }

    private fun findFolderId(token: String): String? {
        val query = "name = '$folderName' and mimeType = 'application/vnd.google-apps.folder' and trashed = false"
        val url = "https://www.googleapis.com/drive/v3/files?q=${enc(query)}&fields=files(id)&pageSize=1"
        val files = requestJson("GET", url, token).optJSONArray("files") ?: return null
        return if (files.length() > 0) files.getJSONObject(0).getString("id") else null
    }

    private fun findOrCreateFolder(token: String): String {
        findFolderId(token)?.let { return it }
        val body = JSONObject()
            .put("name", folderName)
            .put("mimeType", "application/vnd.google-apps.folder")
            .toString()
        val created = requestJson("POST", "https://www.googleapis.com/drive/v3/files?fields=id", token, body)
        return created.getString("id")
    }

    private fun findFileId(token: String, folderId: String, name: String): String? {
        val query = "'$folderId' in parents and name = '$name' and trashed = false"
        val url = "https://www.googleapis.com/drive/v3/files?q=${enc(query)}&fields=files(id)&pageSize=1"
        val files = requestJson("GET", url, token).optJSONArray("files") ?: return null
        return if (files.length() > 0) files.getJSONObject(0).getString("id") else null
    }

    private fun patchMedia(token: String, fileId: String, bytes: ByteArray) {
        val url = "https://www.googleapis.com/upload/drive/v3/files/${enc(fileId)}?uploadType=media"
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "PATCH"
            doOutput = true
            setRequestProperty("Authorization", "Bearer $token")
            setRequestProperty("Content-Type", "application/octet-stream")
            connectTimeout = 15000
            readTimeout = 30000
        }
        try {
            conn.outputStream.use { it.write(bytes) }
            if (conn.responseCode !in 200..299) {
                throw IllegalStateException("Drive update failed (${conn.responseCode})")
            }
        } finally {
            conn.disconnect()
        }
    }

    private fun createMultipart(token: String, folderId: String, name: String, bytes: ByteArray) {
        val boundary = "calico_${System.currentTimeMillis()}"
        val meta = JSONObject()
            .put("name", name)
            .put("parents", JSONArray().put(folderId))
            .toString()
        val payload = ByteArrayOutputStream().apply {
            write("--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".toByteArray())
            write(meta.toByteArray(Charsets.UTF_8))
            write("\r\n--$boundary\r\nContent-Type: application/octet-stream\r\n\r\n".toByteArray())
            write(bytes)
            write("\r\n--$boundary--\r\n".toByteArray())
        }.toByteArray()
        val conn = (URL("https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart").openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            setRequestProperty("Authorization", "Bearer $token")
            setRequestProperty("Content-Type", "multipart/related; boundary=$boundary")
            connectTimeout = 15000
            readTimeout = 30000
        }
        try {
            conn.outputStream.use { it.write(payload) }
            if (conn.responseCode !in 200..299) {
                throw IllegalStateException("Drive upload failed (${conn.responseCode})")
            }
        } finally {
            conn.disconnect()
        }
    }

    private fun pruneOldBackups(token: String, folderId: String) {
        val query = "'$folderId' in parents and trashed = false"
        val url = "https://www.googleapis.com/drive/v3/files?q=${enc(query)}&orderBy=modifiedTime%20desc&fields=files(id)&pageSize=100"
        val files = requestJson("GET", url, token).optJSONArray("files") ?: return
        for (i in MAX_SNAPSHOTS until files.length()) {
            val id = files.getJSONObject(i).getString("id")
            val conn = (URL("https://www.googleapis.com/drive/v3/files/${enc(id)}").openConnection() as HttpURLConnection).apply {
                requestMethod = "DELETE"
                setRequestProperty("Authorization", "Bearer $token")
                connectTimeout = 15000
                readTimeout = 15000
            }
            try {
                conn.responseCode
            } finally {
                conn.disconnect()
            }
        }
    }

    private fun requestJson(method: String, url: String, token: String, body: String? = null): JSONObject {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            setRequestProperty("Authorization", "Bearer $token")
            connectTimeout = 15000
            readTimeout = 30000
            if (body != null) {
                doOutput = true
                setRequestProperty("Content-Type", "application/json; charset=UTF-8")
            }
        }
        try {
            if (body != null) {
                conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            }
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.bufferedReader()?.readText().orEmpty()
            if (code !in 200..299) {
                throw IllegalStateException("Drive API error ($code): $text")
            }
            return if (text.isEmpty()) JSONObject() else JSONObject(text)
        } finally {
            conn.disconnect()
        }
    }

    private fun enc(value: String): String = URLEncoder.encode(value, "UTF-8")
}
