package com.v2a.converter.v2a

import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.PowerManager
import android.os.StatFs
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest

class MainActivity : AudioServiceActivity() {
    private val STORAGE_CHANNEL = "com.v2a.converter/storage"
    private val FG_CHANNEL = "com.v2a.converter/foreground_service"
    private val INTENT_CHANNEL = "com.v2a.converter/intent"
    private val UPDATER_CHANNEL = "com.v2a.converter/updater"

    private var fgMethodChannel: MethodChannel? = null
    private var intentMethodChannel: MethodChannel? = null
    private val pendingSharedFiles = mutableListOf<String>()
    private var cancelReceiverRegistered = false

    private val cancelBroadcastReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ConversionForegroundService.ACTION_CANCEL_BROADCAST) {
                fgMethodChannel?.invokeMethod("onCancelAllRequested", null)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractIncomingMedia(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val newPaths = extractIncomingMedia(intent)
        if (newPaths.isNotEmpty()) {
            intentMethodChannel?.invokeMethod("onSharedFiles", newPaths)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. Storage, MediaStore & Thermal Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStorageStats" -> {
                    try {
                        val pathArg = call.argument<String>("path")
                        val targetPath = if (!pathArg.isNullOrEmpty() && File(pathArg).exists()) {
                            File(pathArg)
                        } else {
                            Environment.getDataDirectory()
                        }

                        val stat = StatFs(targetPath.path)
                        val blockSize = stat.blockSizeLong
                        val totalBlocks = stat.blockCountLong
                        val availableBlocks = stat.availableBlocksLong

                        val totalBytes = totalBlocks * blockSize
                        val availableBytes = availableBlocks * blockSize
                        val usedBytes = (totalBytes - availableBytes).coerceAtLeast(0L)

                        result.success(
                            mapOf(
                                "totalBytes" to totalBytes,
                                "availableBytes" to availableBytes,
                                "usedBytes" to usedBytes
                            )
                        )
                    } catch (e: Exception) {
                        result.error("STORAGE_ERROR", e.message, null)
                    }
                }
                "getThermalStatus" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            val label = when (pm.currentThermalStatus) {
                                PowerManager.THERMAL_STATUS_NONE -> "Optimal"
                                PowerManager.THERMAL_STATUS_LIGHT -> "Warm"
                                PowerManager.THERMAL_STATUS_MODERATE -> "Moderate"
                                PowerManager.THERMAL_STATUS_SEVERE -> "Severe"
                                PowerManager.THERMAL_STATUS_CRITICAL,
                                PowerManager.THERMAL_STATUS_EMERGENCY,
                                PowerManager.THERMAL_STATUS_SHUTDOWN -> "Critical"
                                else -> "Optimal"
                            }
                            result.success(label)
                        } else {
                            result.success("Optimal")
                        }
                    } catch (_: Exception) {
                        result.success("Optimal")
                    }
                }
                "scanMediaFile" -> {
                    val path = call.argument<String>("path")
                    if (!path.isNullOrEmpty()) {
                        MediaScannerConnection.scanFile(this, arrayOf(path), null, null)
                    }
                    result.success(true)
                }
                "exportToPublicMusic" -> {
                    val srcPath = call.argument<String>("path")
                    if (srcPath.isNullOrEmpty()) {
                        result.error("ARG_ERROR", "Missing source path", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val exported = exportAudioToMediaStore(File(srcPath))
                        result.success(exported)
                    } catch (e: Exception) {
                        result.error("EXPORT_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 2. Foreground Service Channel
        fgMethodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FG_CHANNEL)
        fgMethodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startOrUpdateForegroundService" -> {
                    try {
                        val title = call.argument<String>("title") ?: "V2A Audio Studio"
                        val body = call.argument<String>("body") ?: "Converting audio..."
                        val progress = call.argument<Int>("progress") ?: 0
                        val svcIntent = Intent(this, ConversionForegroundService::class.java).apply {
                            action = ConversionForegroundService.ACTION_UPDATE
                            putExtra(ConversionForegroundService.EXTRA_TITLE, title)
                            putExtra(ConversionForegroundService.EXTRA_BODY, body)
                            putExtra(ConversionForegroundService.EXTRA_PROGRESS, progress)
                        }
                        ContextCompat.startForegroundService(this, svcIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("FG_ERROR", e.message, null)
                    }
                }
                "stopForegroundService" -> {
                    try {
                        val svcIntent = Intent(this, ConversionForegroundService::class.java).apply {
                            action = ConversionForegroundService.ACTION_STOP
                        }
                        startService(svcIntent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        if (!cancelReceiverRegistered) {
            val filter = IntentFilter(ConversionForegroundService.ACTION_CANCEL_BROADCAST)
            ContextCompat.registerReceiver(
                this,
                cancelBroadcastReceiver,
                filter,
                ContextCompat.RECEIVER_NOT_EXPORTED
            )
            cancelReceiverRegistered = true
        }

        // 3. Incoming Share Sheet / Open-With Intent Channel
        intentMethodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, INTENT_CHANNEL)
        intentMethodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedFiles" -> {
                    val copy = pendingSharedFiles.toList()
                    pendingSharedFiles.clear()
                    result.success(copy)
                }
                else -> result.notImplemented()
            }
        }

        // 4. GitHub Updater & APK Verification Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getDeviceAbis" -> {
                    result.success(Build.SUPPORTED_ABIS.toList())
                }
                "getInstalledPackageInfo" -> {
                    try {
                        val info = getOwnPackageInfo()
                        val certSha = extractCertSha256(info)
                        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            info.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            info.versionCode.toLong()
                        }
                        result.success(
                            mapOf(
                                "packageName" to packageName,
                                "versionName" to (info.versionName ?: ""),
                                "versionCode" to versionCode,
                                "signingCertSha256" to (certSha ?: "")
                            )
                        )
                    } catch (e: Exception) {
                        result.error("PKG_INFO_ERROR", e.message, null)
                    }
                }
                "verifyApkFile" -> {
                    val apkPath = call.argument<String>("apkPath")
                    if (apkPath.isNullOrEmpty()) {
                        result.error("ARG_ERROR", "Missing apkPath", null)
                        return@setMethodCallHandler
                    }
                    try {
                        result.success(verifyDownloadedApk(apkPath))
                    } catch (e: Exception) {
                        result.error("VERIFY_ERROR", e.message, null)
                    }
                }
                "canRequestPackageInstalls" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        result.success(packageManager.canRequestPackageInstalls())
                    } else {
                        result.success(true)
                    }
                }
                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                    }
                    result.success(true)
                }
                "installApk" -> {
                    val apkPath = call.argument<String>("apkPath")
                    if (apkPath.isNullOrEmpty()) {
                        result.error("ARG_ERROR", "Missing apkPath", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val apkFile = File(apkPath)
                        if (!apkFile.exists()) {
                            result.error("FILE_NOT_FOUND", "APK does not exist", null)
                            return@setMethodCallHandler
                        }
                        val contentUri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            apkFile
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(installIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("INSTALL_ERROR", e.message, null)
                    }
                }
                "openExternalUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrEmpty() || !url.startsWith("https://")) {
                        result.error("URL_ERROR", "Only HTTPS URLs are permitted", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(browserIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("URL_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun extractIncomingMedia(intent: Intent?): List<String> {
        if (intent == null) return emptyList()
        val action = intent.action ?: return emptyList()
        val uris = mutableListOf<Uri>()

        when (action) {
            Intent.ACTION_VIEW -> {
                intent.data?.let { uris.add(it) }
            }
            Intent.ACTION_SEND -> {
                val streamUri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (streamUri != null) uris.add(streamUri)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val list: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                if (list != null) uris.addAll(list)
            }
        }

        val resolvedPaths = mutableListOf<String>()
        for (uri in uris) {
            val resolved = resolveUriToReadablePath(uri)
            if (resolved != null) {
                resolvedPaths.add(resolved)
                if (!pendingSharedFiles.contains(resolved)) {
                    pendingSharedFiles.add(resolved)
                }
            }
        }
        return resolvedPaths
    }

    private fun resolveUriToReadablePath(uri: Uri): String? {
        if (uri.scheme == "file") {
            return uri.path
        }
        if (uri.scheme == "content") {
            try {
                val fileName = queryDisplayName(uri) ?: "shared_media_${System.currentTimeMillis()}"
                val importDir = File(cacheDir, "shared_imports")
                if (!importDir.exists()) importDir.mkdirs()

                val safeName = fileName.replace(RegExpSafePattern, "_")
                val destFile = File(importDir, "${System.currentTimeMillis()}_$safeName")
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(destFile).use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var read: Int
                        while (input.read(buffer).also { read = it } != -1) {
                            output.write(buffer, 0, read)
                        }
                    }
                }
                if (destFile.exists() && destFile.length() > 0) {
                    return destFile.absolutePath
                }
            } catch (_: Exception) {}
        }
        return null
    }

    private val RegExpSafePattern = Regex("[^a-zA-Z0-9._-]")

    private fun queryDisplayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) return cursor.getString(idx)
            }
        }
        return null
    }

    private fun exportAudioToMediaStore(sourceFile: File): String? {
        if (!sourceFile.exists()) return null
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            MediaScannerConnection.scanFile(this, arrayOf(sourceFile.absolutePath), null, null)
            return sourceFile.absolutePath
        }
        val mime = when (sourceFile.extension.lowercase()) {
            "mp3" -> "audio/mpeg"
            "m4a" -> "audio/mp4"
            "aac" -> "audio/aac"
            "wav" -> "audio/wav"
            "flac" -> "audio/flac"
            "ogg" -> "audio/ogg"
            "opus" -> "audio/opus"
            "aiff", "aif" -> "audio/aiff"
            else -> "audio/*"
        }
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, sourceFile.name)
            put(MediaStore.Audio.Media.MIME_TYPE, mime)
            put(MediaStore.Audio.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MUSIC}/V2A")
            put(MediaStore.Audio.Media.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values) ?: return null
        contentResolver.openOutputStream(uri)?.use { out ->
            FileInputStream(sourceFile).use { input ->
                input.copyTo(out, 64 * 1024)
            }
        }
        values.clear()
        values.put(MediaStore.Audio.Media.IS_PENDING, 0)
        contentResolver.update(uri, values, null, null)
        return uri.toString()
    }

    private fun getOwnPackageInfo(): PackageInfo {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageManager.getPackageInfo(
                packageName,
                PackageManager.GET_SIGNING_CERTIFICATES
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(
                packageName,
                PackageManager.GET_SIGNATURES
            )
        }
    }

    private fun verifyDownloadedApk(apkPath: String): Map<String, Any> {
        val file = File(apkPath)
        if (!file.exists() || file.length() < 1024) {
            return mapOf("valid" to false, "error" to "APK file is missing or corrupted")
        }

        val archiveInfo: PackageInfo? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageManager.getPackageArchiveInfo(
                apkPath,
                PackageManager.GET_SIGNING_CERTIFICATES
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageArchiveInfo(
                apkPath,
                PackageManager.GET_SIGNATURES
            )
        }

        if (archiveInfo == null) {
            return mapOf("valid" to false, "error" to "Downloaded file is not a valid Android APK package")
        }

        val apkPackage = archiveInfo.packageName ?: ""
        val matchesPackage = apkPackage == packageName
        val apkCertSha = extractCertSha256(archiveInfo)
        val installedCertSha = extractCertSha256(getOwnPackageInfo())
        val matchesCert = !apkCertSha.isNullOrEmpty() &&
            !installedCertSha.isNullOrEmpty() &&
            apkCertSha.equals(installedCertSha, ignoreCase = true)

        val apkVersionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            archiveInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            archiveInfo.versionCode.toLong()
        }

        return mapOf(
            "valid" to matchesPackage,
            "packageName" to apkPackage,
            "versionName" to (archiveInfo.versionName ?: ""),
            "versionCode" to apkVersionCode,
            "matchesPackage" to matchesPackage,
            "matchesCertificate" to matchesCert,
            "apkCertSha256" to (apkCertSha ?: ""),
            "installedCertSha256" to (installedCertSha ?: "")
        )
    }

    private fun extractCertSha256(pkgInfo: PackageInfo?): String? {
        if (pkgInfo == null) return null
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = pkgInfo.signingInfo ?: return null
            if (signingInfo.hasMultipleSigners()) signingInfo.apkContentsSigners else signingInfo.signingCertificateHistory
        } else {
            @Suppress("DEPRECATION")
            pkgInfo.signatures
        }
        val firstSig = signatures?.firstOrNull() ?: return null
        val digest = MessageDigest.getInstance("SHA-256").digest(firstSig.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }
    }

    override fun onDestroy() {
        if (cancelReceiverRegistered) {
            try {
                unregisterReceiver(cancelBroadcastReceiver)
            } catch (_: Exception) {}
            cancelReceiverRegistered = false
        }
        super.onDestroy()
    }
}
