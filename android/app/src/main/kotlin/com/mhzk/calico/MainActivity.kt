package com.mhzk.calico

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.hardware.fingerprint.FingerprintManager
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.SystemClock
import android.provider.Settings
import android.view.WindowManager
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import com.google.android.gms.auth.api.signin.GoogleSignIn
import com.google.android.gms.common.api.ApiException
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterFragmentActivity() {
    private val paymentLocation = PaymentLocationRequest(this)
    private val worker = Vault.worker
    private val vault by lazy { Vault(applicationContext) }
    private val paymentAlerts by lazy { PaymentAlerts(applicationContext) }
    private lateinit var channel: MethodChannel
    private var authenticated = false
    private enum class DocumentMode { EXPORT, VERIFY, RESTORE }
    private data class DocumentRequest(val mode: DocumentMode, val reply: MethodChannel.Result)
    private data class BiometricRequest(
        val reply: MethodChannel.Result,
        val generation: Int,
        val signal: CancellationSignal = CancellationSignal(),
    )
    private val documentState by lazy { getSharedPreferences("calico.document", MODE_PRIVATE) }
    private val preferences by lazy { getSharedPreferences("calico.preferences", MODE_PRIVATE) }
    private var pausedAt: Long? = null
    private var pausedDuringBiometrics = false
    private val smsDraftListener: () -> Unit = {
        if (engineAttached && pausedAt == null) channel.invokeMethod("smsDraftsChanged", null)
    }
    private var smsPermissionReply: MethodChannel.Result? = null
    private val smsPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val reply = smsPermissionReply ?: return@registerForActivityResult
        smsPermissionReply = null
        if (granted) setSmsCapture(reply, true) else reply.success(false)
    }
    private var document: DocumentRequest? = null
    private var export: ByteArray? = null
    private var password: String? = null
    private var engineGeneration = 0
    private var engineAttached = false
    private var destroyed = false
    private val picker = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        documentSelected(it.resultCode, it.data)
    }
    private var prompt: BiometricRequest? = null
    private data class Share(val text: String?, val image: android.net.Uri?)
    private val shares = ArrayDeque<Share>()
    private var imageReply: MethodChannel.Result? = null
    private val imagePicker = registerForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        val reply = imageReply ?: return@registerForActivityResult
        imageReply = null
        if (uri == null) reply.success(null) else work(reply) {
            check(authenticated)
            CollectionImage.read(contentResolver, uri)
        }
    }
    private var paymentToReview: String? = null
    private var widgetAction: WidgetAction? = null
    private var alertPermissionReply: MethodChannel.Result? = null
    private val alertPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val reply = alertPermissionReply ?: return@registerForActivityResult
        alertPermissionReply = null
        if (granted) setPaymentAlerts(reply, true) else reply.success(false)
    }
    private var driveSignInReply: MethodChannel.Result? = null
    private val driveSignInLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { activityResult ->
        val reply = driveSignInReply ?: return@registerForActivityResult
        driveSignInReply = null
        try {
            val account = GoogleSignIn.getSignedInAccountFromIntent(activityResult.data).getResult(ApiException::class.java)
            reply.success(account.email)
        } catch (e: ApiException) {
            if (e.statusCode == com.google.android.gms.common.api.CommonStatusCodes.CANCELED || e.statusCode == 12501) {
                reply.success(null)
            } else {
                reply.error("drive_signin", "Google sign-in failed (${e.statusCode})", null)
            }
        } catch (e: Exception) {
            reply.error("drive_signin", e.message ?: "Google sign-in failed", null)
        }
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        engineAttached = true
        engineGeneration++
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        capture(intent)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "calico/device")
        channel.setMethodCallHandler { call, result ->
            val value = call.arguments as? String ?: ""
            when (call.method) {
                "status" -> work(result) {
                    mapOf("exists" to vault.exists(), "enabled" to vault.biometrics(),
                        "supported" to biometricsAvailable(),
                        "liteLock" to preferences.getBoolean("liteLock", false),
                        "smsCapture" to UpiSmsReceiver.enabled(this),
                        "paymentAlerts" to paymentAlerts.enabled(),
                        "widgetSpending" to ActionsWidget.showsSpending(this))
                }
                "create" -> work(result) {
                    val args = call.arguments as Map<*, *>
                    vault.create(args["pin"] as String, args["ledger"] as String)
                    ActionsWidget.refresh(this, vault)
                    authenticated = true
                    true
                }
                "unlock" -> work(result) {
                    authenticated = false
                    val ledger = vault.unlock(value)
                    authenticated = ledger != null
                    ledger
                }
                "lock" -> {
                    cancelBiometric()
                    work(result) { authenticated = false; true }
                }
                "save" -> work(result) {
                    check(authenticated)
                    val args = call.arguments as? Map<*, *>
                    vault.save(args?.get("ledger") as? String ?: value, args?.get("smsId") as? String)
                    val savedDraft = args?.get("smsId") != null
                    if (savedDraft) paymentAlerts.sync(vault)
                    if (savedDraft || ActionsWidget.showsSpending(this)) ActionsWidget.refresh(this, vault)
                    true
                }
                "lockMode" -> work(result) {
                    check(authenticated)
                    check(preferences.edit().putBoolean("liteLock", call.arguments == true).commit())
                    true
                }
                "smsCapture" -> {
                    if (call.arguments == true && !hasSmsPermission()) requestSmsPermission(result)
                    else setSmsCapture(result, call.arguments == true)
                }
                "paymentLocation" -> paymentLocation.request(result)
                "openLocationSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                        result.success(true)
                    } catch (_: android.content.ActivityNotFoundException) {
                        result.success(false)
                    }
                }
                "cancelPaymentLocation" -> { paymentLocation.cancel(); result.success(null) }
                "setDraftLocation" -> work(result) {
                    check(authenticated)
                    val args = call.arguments as Map<*, *>
                    vault.setDraftLocation(args["id"] as String, args["location"] as? Map<*, *>)
                    true
                }
                "smsDrafts" -> work(result) { check(authenticated); vault.smsDrafts() }
                "dismissSms" -> work(result) {
                    check(authenticated)
                    vault.dismissSms(value)
                    paymentAlerts.sync(vault)
                    ActionsWidget.refresh(this, vault)
                    true
                }
                "paymentCaptureStatus" -> work(result) {
                    check(authenticated)
                    PaymentApp.entries.associate { it.id to PaymentAppListener.selected(this, it) } +
                        ("access" to PaymentAppListener.hasAccess(this))
                }
                "setPaymentSource" -> work(result) {
                    check(authenticated)
                    val args = call.arguments as Map<*, *>
                    val app = PaymentApp.entries.first { it.id == args["source"] }
                    PaymentAppListener.setSelected(this, app, args["enabled"] == true)
                    true
                }
                "openNotificationAccess" -> openNotificationAccess(result)
                "paymentAlerts" -> changePaymentAlerts(result, call.arguments == true)
                "widgetSpending" -> work(result) {
                    check(authenticated)
                    ActionsWidget.setSpending(this, call.arguments == true)
                    ActionsWidget.refresh(this, vault)
                    true
                }
                "takeWidgetAction" -> {
                    result.success(widgetAction?.route)
                    widgetAction = null
                }
                "takePaymentReview" -> {
                    result.success(paymentToReview)
                    paymentToReview = null
                }
                "biometric" -> biometric(result, value == "enable")
                "disable" -> {
                    cancelBiometric()
                    work(result) { check(authenticated); vault.disableBiometrics(); true }
                }
                "export" -> pick(result, value, DocumentMode.EXPORT)
                "verifyBackup" -> pick(result, value, DocumentMode.VERIFY)
                "restore" -> pick(result, value, DocumentMode.RESTORE)
                "takeInterruptedBackup" -> {
                    val interrupted = document == null && documentState.getBoolean("pending", false)
                    if (interrupted) documentState.edit().remove("pending").apply()
                    result.success(interrupted)
                }
                "shared" -> {
                    val share = shares.removeFirstOrNull()
                    if (share == null) result.success(null) else work(result) {
                        check(authenticated)
                        mapOf("text" to share.text, "image" to share.image?.let { CollectionImage.read(contentResolver, it) })
                    }
                }
                "pickCollectionImage" -> {
                    if (imageReply != null) result.error("busy", null, null)
                    else {
                        imageReply = result
                        try { imagePicker.launch("image/*") } catch (_: android.content.ActivityNotFoundException) {
                            imageReply = null
                            result.error("unavailable", null, null)
                        }
                    }
                }
                "compressLinkArtwork" -> work(result) {
                    check(authenticated)
                    CollectionImage.artwork(call.arguments as ByteArray)
                }
                "openSavedLink" -> {
                    val uri = android.net.Uri.parse(value)
                    if (uri.scheme !in listOf("http", "https") || uri.host.isNullOrEmpty()) result.success(false)
                    else try {
                        startActivity(Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE))
                        result.success(true)
                    } catch (_: android.content.ActivityNotFoundException) { result.success(false) }
                }
                "appVersion" -> {
                    val info = packageManager.getPackageInfo(packageName, 0)
                    val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
                    result.success(mapOf("versionName" to (info.versionName ?: ""), "versionCode" to code.toInt()))
                }
                "updateCacheDir" -> result.success(File(cacheDir, "updates").apply { mkdirs() }.absolutePath)
                "updateRepo" -> result.success(preferences.getString("updateRepo", null))
                "setUpdateRepo" -> {
                    preferences.edit().putString("updateRepo", value.trim()).apply()
                    result.success(true)
                }
                "installApk" -> {
                    val args = call.arguments as Map<*, *>
                    val path = args["path"] as String
                    val expectedSha = (args["sha256"] as? String)?.lowercase()?.removePrefix("sha256:")
                    work(result) {
                        val file = File(path)
                        if (!file.exists()) return@work "missing"
                        if (!expectedSha.isNullOrBlank()) {
                            val digest = MessageDigest.getInstance("SHA-256")
                            file.inputStream().use { input ->
                                val buf = ByteArray(8192)
                                while (true) {
                                    val n = input.read(buf)
                                    if (n <= 0) break
                                    digest.update(buf, 0, n)
                                }
                            }
                            val actual = digest.digest().joinToString("") { "%02x".format(it) }
                            if (actual != expectedSha) return@work "checksum_mismatch"
                        }
                        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            runOnUiThread {
                                startActivity(
                                    Intent(
                                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                        Uri.parse("package:$packageName"),
                                    ),
                                )
                            }
                            return@work "permission_required"
                        }
                        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                        runOnUiThread {
                            startActivity(
                                Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                                },
                            )
                        }
                        "started"
                    }
                }
                "driveBackupStatus" -> work(result) { DriveBackup.status(this, vault) }
                "driveSignIn" -> {
                    if (driveSignInReply != null) result.error("busy", null, null)
                    else {
                        driveSignInReply = result
                        try {
                            driveSignInLauncher.launch(DriveBackup.signInIntent(this))
                        } catch (_: android.content.ActivityNotFoundException) {
                            driveSignInReply = null
                            result.error("unavailable", "Google Play Services unavailable", null)
                        }
                    }
                }
                "driveSignOut" -> {
                    DriveBackup.cancelDaily(this)
                    DriveBackup.client(this).signOut().addOnCompleteListener {
                        work(result) {
                            vault.clearAutoBackupPassword()
                            true
                        }
                    }
                }
                "enableDriveBackup" -> work(result) {
                    check(authenticated)
                    vault.setAutoBackupPassword(value)
                    DriveBackup.scheduleDaily(this)
                    DriveBackup.uploadNow(this, vault)
                }
                "disableDriveBackup" -> work(result) {
                    check(authenticated)
                    DriveBackup.cancelDaily(this)
                    vault.clearAutoBackupPassword()
                    true
                }
                "driveBackupNow" -> work(result) {
                    check(authenticated)
                    DriveBackup.uploadNow(this, vault)
                }
                "driveListBackups" -> work(result) { DriveBackup.listBackups(this) }
                "driveRestoreBackup" -> work(result) {
                    val args = call.arguments as Map<*, *>
                    val bytes = DriveBackup.downloadBackup(this, args["fileId"] as String)
                    BackupFormat.decode(args["password"] as String, bytes)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun capture(source: Intent?) {
        val requestedWidgetAction = WidgetAction.entries.firstOrNull { it.intentAction == source?.action }
        if (requestedWidgetAction != null) {
            widgetAction = requestedWidgetAction
            source?.action = null
        }
        if (source?.action == PaymentAlerts.REVIEW) {
            paymentToReview = source.getStringExtra(PaymentAlerts.DRAFT_ID)?.take(64)
            source.removeExtra(PaymentAlerts.DRAFT_ID)
        }
        if (source?.action == Intent.ACTION_SEND && (source.type?.startsWith("text/") == true || source.type?.startsWith("image/") == true)) {
            val text = source.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            @Suppress("DEPRECATION")
            val uri = if (source.type?.startsWith("image/") == true)
                (source.getParcelableExtra<android.net.Uri>(Intent.EXTRA_STREAM) ?: source.clipData?.let {
                    if (it.itemCount > 0) it.getItemAt(0).uri else null
                })?.takeIf { it.scheme == "content" && checkUriPermission(it, android.os.Process.myPid(),
                    android.os.Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED }
                else null
            if (!text.isNullOrBlank() || uri != null) shares.addLast(Share(text, uri))
            source.action = null
            source.removeExtra(Intent.EXTRA_TEXT)
            source.removeExtra(Intent.EXTRA_STREAM)
        }
    }

    override fun onPostResume() {
        super.onPostResume()
        window.decorView.post { paymentLocation.resume() }
    }

    override fun onPause() {
        paymentLocation.pause()
        pausedAt = SystemClock.elapsedRealtime()
        pausedDuringBiometrics = prompt != null
        if (PaymentDrafts.onChanged === smsDraftListener) PaymentDrafts.onChanged = null
        if (engineAttached) {
            channel.invokeMethod("background", null)
            cancelBiometric()
        }
        super.onPause()
    }

    override fun onResume() {
        val background = pausedAt
        pausedAt = null
        val expired = background != null && SystemClock.elapsedRealtime() - background >= 60_000 &&
            !preferences.getBoolean("liteLock", false)
        if (expired) {
            worker.execute { authenticated = false }
            if (engineAttached) channel.invokeMethod("sessionExpired", null)
        }
        super.onResume()
        PaymentDrafts.onChanged = smsDraftListener
        worker.execute { paymentAlerts.sync(vault) }
        if (engineAttached && background != null && !pausedDuringBiometrics) {
            channel.invokeMethod("offerBiometricUnlock", null)
        }
        if (!expired && engineAttached) dispatchLaunchAction()
    }

    private fun hasSmsPermission() =
        checkSelfPermission(Manifest.permission.RECEIVE_SMS) == PackageManager.PERMISSION_GRANTED

    private fun requestSmsPermission(reply: MethodChannel.Result) {
        if (smsPermissionReply != null) {
            reply.success(false)
            return
        }
        val generation = engineGeneration
        worker.execute {
            val allowed = authenticated
            deliver(generation) {
                if (allowed && smsPermissionReply == null) {
                    smsPermissionReply = reply
                    try {
                        smsPermission.launch(Manifest.permission.RECEIVE_SMS)
                    } catch (_: Exception) {
                        smsPermissionReply = null
                        reply.success(false)
                    }
                } else reply.success(false)
            }
        }
    }

    private fun setSmsCapture(reply: MethodChannel.Result, enabled: Boolean) = work(reply) {
        check(authenticated)
        check(preferences.edit().putBoolean("smsCapture", enabled).commit())
        true
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        capture(intent)
        if (engineAttached && pausedAt == null) dispatchLaunchAction()
    }

    private fun dispatchLaunchAction() {
        if (widgetAction != null) channel.invokeMethod("widgetAction", null)
        else if (paymentToReview != null) channel.invokeMethod("reviewPayment", null)
        else if (shares.isNotEmpty()) channel.invokeMethod("received", null)
    }

    private fun openNotificationAccess(result: MethodChannel.Result) {
        val generation = engineGeneration
        worker.execute {
            val allowed = authenticated
            deliver(generation) {
                result.success(allowed && runCatching {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                }.isSuccess)
            }
        }
    }

    private fun changePaymentAlerts(reply: MethodChannel.Result, enabled: Boolean) {
        if (!enabled || Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            setPaymentAlerts(reply, enabled)
            return
        }
        val generation = engineGeneration
        worker.execute {
            val allowed = authenticated
            deliver(generation) {
                if (!allowed || alertPermissionReply != null) {
                    reply.success(false)
                } else {
                    alertPermissionReply = reply
                    try {
                        alertPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
                    } catch (_: Exception) {
                        alertPermissionReply = null
                        reply.success(false)
                    }
                }
            }
        }
    }

    private fun setPaymentAlerts(reply: MethodChannel.Result, enabled: Boolean) = work(reply) {
        check(authenticated)
        val active = paymentAlerts.setEnabled(enabled)
        if (active) paymentAlerts.sync(vault)
        active
    }

    private fun deliver(generation: Int, reply: () -> Unit) {
        runOnUiThread {
            if (!destroyed && engineAttached && generation == engineGeneration) reply()
        }
    }

    private fun errorCode(error: Exception) = when (error) {
        is Vault.Locked -> "locked"
        is Vault.BiometricUnavailable -> "unavailable"
        is BackupFormat.Unsupported -> "backup_unsupported"
        is BackupFormat.Invalid -> "backup_invalid"
        is BackupFormat.AuthenticationFailed -> "backup_authentication"
        else -> "storage"
    }

    private fun work(result: MethodChannel.Result, task: () -> Any?) {
        if (!engineAttached || destroyed) return
        val generation = engineGeneration
        worker.execute {
            try {
                val response = task()
                deliver(generation) { result.success(response) }
            } catch (e: Exception) {
                deliver(generation) {
                    result.error(
                        errorCode(e),
                        if (e is Vault.Locked) null else e.message,
                        (e as? Vault.Locked)?.remainingMillis,
                    )
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun biometricsAvailable() = when {
        Build.VERSION.SDK_INT >= 30 -> getSystemService(BiometricManager::class.java)
            ?.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) ==
            BiometricManager.BIOMETRIC_SUCCESS
        Build.VERSION.SDK_INT == 29 -> getSystemService(BiometricManager::class.java)
            ?.canAuthenticate() == BiometricManager.BIOMETRIC_SUCCESS
        Build.VERSION.SDK_INT == 28 -> getSystemService(FingerprintManager::class.java)?.run {
            isHardwareDetected && hasEnrolledFingerprints()
        } == true
        else -> false
    }

    private fun biometric(result: MethodChannel.Result, enable: Boolean) {
        if (Build.VERSION.SDK_INT < 28 || prompt != null || !biometricsAvailable()) {
            result.error("unavailable", null, null)
            return
        }
        val request = BiometricRequest(result, engineGeneration)
        prompt = request
        worker.execute {
            try {
                if (request.signal.isCanceled) return@execute
                if (enable) check(authenticated)
                val operation = vault.beginBiometric(enable)
                deliver(request.generation) {
                    if (prompt === request) showBiometric(request, operation, enable)
                }
            } catch (_: Exception) {
                deliver(request.generation) { finishBiometric(request, unavailable = true) }
            }
        }
    }

    @android.annotation.TargetApi(28)
    private fun showBiometric(request: BiometricRequest, operation: Vault.BiometricOperation, enable: Boolean) {
        try {
            val builder = BiometricPrompt.Builder(this)
                .setTitle(if (enable) "Enable Calico biometrics" else "Unlock Calico")
                .setNegativeButton("Cancel", mainExecutor) { _, _ ->
                    finishBiometric(request)
                }
            if (Build.VERSION.SDK_INT >= 30) {
                builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            }
            builder.build().authenticate(BiometricPrompt.CryptoObject(operation.cipher), request.signal,
                mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(response: BiometricPrompt.AuthenticationResult) {
                    if (prompt !== request) return
                    worker.execute {
                        try {
                            if (request.signal.isCanceled) return@execute
                            if (enable) check(authenticated)
                            val value = vault.finishBiometric(operation, checkNotNull(response.cryptoObject?.cipher))
                            if (!enable && !request.signal.isCanceled) authenticated = true
                            deliver(request.generation) { finishBiometric(request, value) }
                        } catch (_: Exception) {
                            deliver(request.generation) {
                                finishBiometric(request, unavailable = true)
                            }
                        }
                    }
                }

                override fun onAuthenticationError(code: Int, message: CharSequence) {
                    val cancelled = code == BiometricPrompt.BIOMETRIC_ERROR_CANCELED ||
                        code == BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED
                    finishBiometric(request, unavailable = !cancelled)
                }
            })
        } catch (_: Exception) {
            finishBiometric(request, unavailable = true)
        }
    }

    private fun finishBiometric(request: BiometricRequest, value: Any? = null, unavailable: Boolean = false) {
        if (prompt !== request) return
        prompt = null
        if (unavailable) request.reply.error("unavailable", null, null)
        else request.reply.success(value)
    }

    private fun cancelBiometric() {
        val request = prompt ?: return
        finishBiometric(request)
        request.signal.cancel()
    }

    private fun pick(result: MethodChannel.Result, pass: String, mode: DocumentMode) {
        if (document != null) {
            result.error("busy", null, null)
            return
        }
        val request = DocumentRequest(mode, result)
        document = request
        val generation = engineGeneration
        worker.execute {
            try {
                val snapshot = when (mode) {
                    DocumentMode.EXPORT -> {
                        check(authenticated)
                        vault.backup(pass)
                    }
                    DocumentMode.RESTORE -> {
                        check(!vault.exists())
                        null
                    }
                    DocumentMode.VERIFY -> {
                        check(authenticated)
                        null
                    }
                }
                deliver(generation) {
                    try {
                        // Keep only a non-sensitive marker across process death.
                        // The snapshot and passphrase live in memory.
                        check(documentState.edit().putBoolean("pending", true).commit())
                        export = snapshot
                        password = if (snapshot == null) pass else null
                        val saving = mode == DocumentMode.EXPORT
                        picker.launch(Intent(
                            if (saving) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT
                        ).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = if (saving) "application/octet-stream" else "*/*"
                            if (saving) putExtra(Intent.EXTRA_TITLE, "Calico-${System.currentTimeMillis()}.calico")
                        })
                    } catch (e: Exception) {
                        finishDocument(request, error = e)
                    }
                }
            } catch (e: Exception) {
                deliver(generation) { finishDocument(request, error = e) }
            }
        }
    }

    private fun finishDocument(request: DocumentRequest, value: Any? = null, error: Exception? = null) {
        if (document !== request) return
        document = null
        export = null
        password = null
        documentState.edit().remove("pending").apply()
        if (error == null) request.reply.success(value)
        else request.reply.error(errorCode(error), null, null)
    }

    private fun documentSelected(status: Int, data: Intent?) {
        val request = document ?: return
        if (!engineAttached || destroyed) return
        val uri = data?.data
        if (status != RESULT_OK || uri == null) {
            finishDocument(request)
            return
        }
        val generation = engineGeneration
        val bytes = export
        val pass = password
        export = null
        password = null
        worker.execute {
            try {
                require(uri.scheme == "content")
                val response = if (request.mode == DocumentMode.EXPORT) {
                    checkNotNull(contentResolver.openOutputStream(uri, "wt")).use {
                        it.write(checkNotNull(bytes))
                        it.flush()
                    }
                    true
                } else {
                    if (request.mode == DocumentMode.RESTORE) check(!vault.exists())
                    val output = ByteArrayOutputStream()
                    checkNotNull(contentResolver.openInputStream(uri)).use { input ->
                        val chunk = ByteArray(8192)
                        while (true) {
                            val count = input.read(chunk)
                            if (count < 0) break
                            if (output.size() + count > BackupFormat.MAX_BYTES) throw BackupFormat.Invalid()
                            output.write(chunk, 0, count)
                        }
                    }
                    BackupFormat.decode(checkNotNull(pass), output.toByteArray())
                }
                deliver(generation) { finishDocument(request, value = response) }
            } catch (e: Exception) {
                deliver(generation) { finishDocument(request, error = e) }
            } finally {
                bytes?.fill(0)
            }
        }
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        engineAttached = false
        engineGeneration++
        if (::channel.isInitialized) channel.setMethodCallHandler(null)
        prompt?.signal?.cancel()
        prompt = null
        smsPermissionReply = null
        alertPermissionReply = null
        driveSignInReply = null
        document = null
        export?.fill(0)
        export = null
        password = null
        paymentLocation.cancel()
        super.cleanUpFlutterEngine(engine)
    }

    override fun onDestroy() {
        destroyed = true
        if (PaymentDrafts.onChanged === smsDraftListener) PaymentDrafts.onChanged = null
        prompt?.signal?.cancel()
        prompt = null
        super.onDestroy()
    }
}
