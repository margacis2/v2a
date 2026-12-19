package com.v2a.converter.v2a

import android.app.Activity
import android.app.ActivityManager
import android.app.PictureInPictureParams
import android.app.RecoverableSecurityException
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.IntentSender
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRecorder
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Rational
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val REQ_MEDIA_PERMS = 9101
        private const val REQ_SAF_PICK_DOCS = 9102
        private const val REQ_SAF_PICK_SUB = 9103
        private const val REQ_SAF_PICK_TREE = 9104
        private const val REQ_DELETE_MEDIA = 9105
        private const val REQ_MIC_PERM = 9106
        private const val RECORDER_CHANNEL = "com.v2a.converter/recorder"
    }

    private val STORAGE_CHANNEL = "com.v2a.converter/storage"
    private val FG_CHANNEL = "com.v2a.converter/foreground_service"
    private val INTENT_CHANNEL = "com.v2a.converter/intent"
    private val UPDATER_CHANNEL = "com.v2a.converter/updater"
    private val MEDIA_CHANNEL = "com.v2a.converter/media"

    private var fgMethodChannel: MethodChannel? = null
    private var intentMethodChannel: MethodChannel? = null
    private var mediaMethodChannel: MethodChannel? = null
    private val pendingSharedMedia = mutableListOf<Map<String, Any?>>()
    private var cancelReceiverRegistered = false
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingMicPermResult: MethodChannel.Result? = null
    private var activeRecorder: MediaRecorder? = null
    private var activeRecordingPath: String? = null
    private var isRecorderPaused: Boolean = false
    private var pendingSafResult: MethodChannel.Result? = null
    private var pendingSafRequestCode: Int = 0
    private var pendingDeleteResult: MethodChannel.Result? = null
    private var pendingDeleteUris: List<String> = emptyList()
    private var lastCpuTotal: Long = 0L
    private var lastCpuIdle: Long = 0L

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
        val newItems = extractIncomingMedia(intent)
        if (newItems.isNotEmpty()) {
            intentMethodChannel?.invokeMethod("onSharedMedia", newItems)
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        mediaMethodChannel?.invokeMethod("onPipChanged", isInPictureInPictureMode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == REQ_MEDIA_PERMS) {
            val cb = pendingPermResult
            pendingPermResult = null
            cb?.success(MediaStorageHelper.checkMediaPermissions(this))
            return
        }
        if (requestCode == REQ_MIC_PERM) {
            val cb = pendingMicPermResult
            pendingMicPermResult = null
            val granted = ContextCompat.checkSelfPermission(
                this,
                android.Manifest.permission.RECORD_AUDIO
            ) == PackageManager.PERMISSION_GRANTED
            cb?.success(granted)
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == pendingSafRequestCode &&
            (requestCode == REQ_SAF_PICK_DOCS || requestCode == REQ_SAF_PICK_SUB || requestCode == REQ_SAF_PICK_TREE)
        ) {
            val cb = pendingSafResult
            val req = pendingSafRequestCode
            pendingSafResult = null
            pendingSafRequestCode = 0

            if (resultCode != Activity.RESULT_OK || data == null) {
                when (req) {
                    REQ_SAF_PICK_DOCS -> cb?.success(emptyList<Map<String, Any?>>())
                    else -> cb?.success(null)
                }
                return
            }

            when (req) {
                REQ_SAF_PICK_DOCS -> {
                    val items = mutableListOf<Map<String, Any?>>()
                    val clip = data.clipData
                    if (clip != null && clip.itemCount > 0) {
                        for (i in 0 until clip.itemCount) {
                            clip.getItemAt(i).uri?.let { u ->
                                tryTakePersistableRead(u)
                                items.add(MediaStorageHelper.inspectContentUriMetadata(this, u))
                            }
                        }
                    } else {
                        data.data?.let { u ->
                            tryTakePersistableRead(u)
                            items.add(MediaStorageHelper.inspectContentUriMetadata(this, u))
                        }
                    }
                    cb?.success(items)
                }
                REQ_SAF_PICK_SUB -> {
                    val uri = data.data
                    if (uri != null) {
                        tryTakePersistableRead(uri)
                        cb?.success(MediaStorageHelper.inspectContentUriMetadata(this, uri))
                    } else {
                        cb?.success(null)
                    }
                }
                REQ_SAF_PICK_TREE -> {
                    val uri = data.data
                    if (uri != null) {
                        MediaStorageHelper.persistSafTreeUri(this, uri)
                        cb?.success(uri.toString())
                    } else {
                        cb?.success(null)
                    }
                }
            }
            return
        }
        if (requestCode == REQ_DELETE_MEDIA) {
            val cb = pendingDeleteResult
            val uris = pendingDeleteUris
            pendingDeleteResult = null
            pendingDeleteUris = emptyList()
            if (resultCode == Activity.RESULT_OK) {
                cb?.success(mapOf("deleted" to uris, "failed" to emptyList<String>()))
            } else {
                cb?.success(mapOf("deleted" to emptyList<String>(), "failed" to uris))
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun tryTakePersistableRead(uri: Uri) {
        try {
            contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION
            )
        } catch (_: Exception) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Register Native Media3 PlayerView Factory
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "com.v2a.converter/native_video_player",
            NativeVideoPlayerFactory(flutterEngine.dartExecutor.binaryMessenger)
        )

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
                "getDeviceResourceMetrics" -> {
                    try {
                        val pathArg = call.argument<String>("path")
                        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                        val memInfo = ActivityManager.MemoryInfo()
                        am.getMemoryInfo(memInfo)

                        val pssBytes = try {
                            val pids = intArrayOf(Process.myPid())
                            val infos = am.getProcessMemoryInfo(pids)
                            if (infos.isNotEmpty()) infos[0].totalPss.toLong() * 1024L else 0L
                        } catch (_: Exception) {
                            0L
                        }
                        val appMemBytes = if (pssBytes > 0L) pssBytes else Debug.getNativeHeapAllocatedSize()

                        val cpuPercent: Double? = try {
                            val statLine = File("/proc/stat").bufferedReader().use { it.readLine() }
                            if (statLine != null && statLine.startsWith("cpu ")) {
                                val parts = statLine.trim().split(Regex("\\s+")).drop(1).mapNotNull { it.toLongOrNull() }
                                if (parts.size >= 4) {
                                    val idle = parts[3] + (parts.getOrNull(4) ?: 0L)
                                    val total = parts.sum()
                                    val pct = if (lastCpuTotal > 0L && total > lastCpuTotal) {
                                        val dTotal = (total - lastCpuTotal).toDouble()
                                        val dIdle = (idle - lastCpuIdle).coerceAtLeast(0L).toDouble()
                                        (((dTotal - dIdle) / dTotal) * 100.0).coerceIn(0.0, 100.0)
                                    } else null
                                    lastCpuTotal = total
                                    lastCpuIdle = idle
                                    pct
                                } else null
                            } else null
                        } catch (_: Exception) {
                            null
                        }

                        val batteryIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
                        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
                        val batteryPct = if (level >= 0 && scale > 0) ((level * 100.0) / scale).toInt() else null
                        val tempTenths = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE) ?: Int.MIN_VALUE
                        val batteryTempC = if (tempTenths != Int.MIN_VALUE && tempTenths > -500 && tempTenths < 1500) {
                            tempTenths / 10.0
                        } else null

                        val thermal = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            when (pm.currentThermalStatus) {
                                PowerManager.THERMAL_STATUS_NONE -> "Normal"
                                PowerManager.THERMAL_STATUS_LIGHT -> "Warm"
                                PowerManager.THERMAL_STATUS_MODERATE -> "Moderate"
                                PowerManager.THERMAL_STATUS_SEVERE -> "Severe"
                                PowerManager.THERMAL_STATUS_CRITICAL,
                                PowerManager.THERMAL_STATUS_EMERGENCY,
                                PowerManager.THERMAL_STATUS_SHUTDOWN -> "Critical"
                                else -> "Normal"
                            }
                        } else "Normal"

                        val targetPath = if (!pathArg.isNullOrEmpty() && File(pathArg).exists()) {
                            File(pathArg)
                        } else {
                            Environment.getDataDirectory()
                        }
                        val stat = StatFs(targetPath.path)
                        val totalStorage = stat.blockCountLong * stat.blockSizeLong
                        val availStorage = stat.availableBlocksLong * stat.blockSizeLong

                        result.success(
                            mapOf(
                                "totalRamBytes" to memInfo.totalMem,
                                "availableRamBytes" to memInfo.availMem,
                                "lowMemory" to memInfo.lowMemory,
                                "appMemoryBytes" to appMemBytes,
                                "cpuUsagePercent" to cpuPercent,
                                "cpuArch" to (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"),
                                "cpuCores" to Runtime.getRuntime().availableProcessors(),
                                "batteryLevel" to batteryPct,
                                "batteryTempC" to batteryTempC,
                                "thermalStatus" to thermal,
                                "totalStorageBytes" to totalStorage,
                                "availableStorageBytes" to availStorage
                            )
                        )
                    } catch (e: Exception) {
                        result.error("METRICS_ERROR", e.message, null)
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
                    MediaStorageHelper.ioExecutor.execute {
                        try {
                            val exported = exportAudioToMediaStore(File(srcPath))
                            mainHandler.post { result.success(exported) }
                        } catch (e: Exception) {
                            mainHandler.post { result.error("EXPORT_ERROR", e.message, null) }
                        }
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
                "getInitialSharedMedia" -> {
                    val copy = pendingSharedMedia.toList()
                    pendingSharedMedia.clear()
                    result.success(copy)
                }
                "getInitialSharedFiles" -> {
                    val copy = pendingSharedMedia.mapNotNull {
                        (it["filePath"] as? String) ?: (it["contentUri"] as? String)
                    }
                    pendingSharedMedia.clear()
                    result.success(copy)
                }
                else -> result.notImplemented()
            }
        }

        // 4. Media Permissions, MediaStore, SAF, PiP & Brightness Channel
        mediaMethodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_CHANNEL)
        mediaMethodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "checkMediaPermissions" -> {
                    result.success(MediaStorageHelper.checkMediaPermissions(this))
                }
                "requestMediaPermissions" -> {
                    if (pendingPermResult != null) {
                        result.success(MediaStorageHelper.checkMediaPermissions(this))
                        return@setMethodCallHandler
                    }
                    val includeNotifications = call.argument<Boolean>("includeNotifications") ?: false
                    MediaStorageHelper.markPermissionsAsked(this)
                    pendingPermResult = result
                    ActivityCompat.requestPermissions(
                        this,
                        MediaStorageHelper.getRequiredPermissionsForRequest(includeNotifications),
                        REQ_MEDIA_PERMS
                    )
                }
                "openAppSettings" -> {
                    MediaStorageHelper.openAppPermissionSettings(this)
                    result.success(true)
                }
                "queryMediaStore" -> {
                    val category = call.argument<String>("category") ?: "all"
                    val offset = call.argument<Int>("offset") ?: 0
                    val limit = call.argument<Int>("limit") ?: 60
                    val bucket = call.argument<String>("bucket")
                    val query = call.argument<String>("query")
                    MediaStorageHelper.ioExecutor.execute {
                        val list = MediaStorageHelper.queryMediaStore(
                            this, category, offset, limit, bucket, query
                        )
                        mainHandler.post { result.success(list) }
                    }
                }
                "queryMediaFolders" -> {
                    MediaStorageHelper.ioExecutor.execute {
                        val list = MediaStorageHelper.queryMediaFolders(this)
                        mainHandler.post { result.success(list) }
                    }
                }
                "getOrCreateThumbnail" -> {
                    val uri = call.argument<String>("uri") ?: ""
                    val isVideo = call.argument<Boolean>("isVideo") ?: true
                    val modSec = (call.argument<Number>("modifiedSec"))?.toLong() ?: 0L
                    if (uri.isEmpty()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    MediaStorageHelper.ioExecutor.execute {
                        val path = MediaStorageHelper.getOrCreateThumbnail(this, uri, isVideo, modSec)
                        mainHandler.post { result.success(path) }
                    }
                }
                "checkUriAvailability" -> {
                    val uri = call.argument<String>("uri") ?: ""
                    if (uri.isEmpty()) {
                        result.success("missing")
                        return@setMethodCallHandler
                    }
                    MediaStorageHelper.ioExecutor.execute {
                        val status = MediaStorageHelper.checkUriAvailability(this, uri)
                        mainHandler.post { result.success(status) }
                    }
                }
                "pickSafDocuments" -> {
                    if (pendingSafResult != null) {
                        result.error("BUSY", "Picker already active", null)
                        return@setMethodCallHandler
                    }
                    val allowMultiple = call.argument<Boolean>("allowMultiple") ?: true
                    val mimeFilter = call.argument<String>("mimeType") ?: "*/*"
                    @Suppress("UNCHECKED_CAST")
                    val extraMimes = call.argument<List<String>>("mimeTypes")
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mimeFilter
                        if (!extraMimes.isNullOrEmpty()) {
                            putExtra(Intent.EXTRA_MIME_TYPES, extraMimes.toTypedArray())
                        }
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, allowMultiple)
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    pendingSafResult = result
                    pendingSafRequestCode = REQ_SAF_PICK_DOCS
                    startActivityForResult(intent, REQ_SAF_PICK_DOCS)
                }
                "pickSafSubtitle" -> {
                    if (pendingSafResult != null) {
                        result.error("BUSY", "Picker already active", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(
                            Intent.EXTRA_MIME_TYPES,
                            arrayOf(
                                "application/x-subrip",
                                "text/vtt",
                                "text/plain",
                                "text/x-ssa",
                                "application/octet-stream"
                            )
                        )
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    pendingSafResult = result
                    pendingSafRequestCode = REQ_SAF_PICK_SUB
                    startActivityForResult(intent, REQ_SAF_PICK_SUB)
                }
                "pickSafOutputDirectory" -> {
                    if (pendingSafResult != null) {
                        result.error("BUSY", "Picker already active", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    pendingSafResult = result
                    pendingSafRequestCode = REQ_SAF_PICK_TREE
                    startActivityForResult(intent, REQ_SAF_PICK_TREE)
                }
                "getPersistedSafOutputDirectory" -> {
                    result.success(MediaStorageHelper.getPersistedSafTreeUri(this))
                }
                "clearSafOutputDirectory" -> {
                    getSharedPreferences("v2a_media_permissions", Context.MODE_PRIVATE)
                        .edit()
                        .remove("v2a_saf_output_tree_uri")
                        .apply()
                    result.success(true)
                }
                "writeFileToSafTree" -> {
                    val treeUri = call.argument<String>("treeUri")
                    val srcPath = call.argument<String>("sourcePath")
                    val targetName = call.argument<String>("targetName")
                    val mime = call.argument<String>("mimeType") ?: "audio/*"
                    if (treeUri.isNullOrEmpty() || srcPath.isNullOrEmpty() || targetName.isNullOrEmpty()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    MediaStorageHelper.ioExecutor.execute {
                        val outUri = MediaStorageHelper.writeFileToSafTree(
                            this, treeUri, File(srcPath), targetName, mime
                        )
                        mainHandler.post { result.success(outUri) }
                    }
                }
                "readTextFromUri" -> {
                    val uri = call.argument<String>("uri") ?: ""
                    MediaStorageHelper.ioExecutor.execute {
                        val text = MediaStorageHelper.readTextFromUri(this, uri)
                        mainHandler.post { result.success(text) }
                    }
                }
                "copyContentUriToTemp" -> {
                    val uri = call.argument<String>("uri") ?: ""
                    if (!uri.startsWith("content://")) {
                        result.success(uri)
                        return@setMethodCallHandler
                    }
                    MediaStorageHelper.ioExecutor.execute {
                        val path = copyUriToCacheTemp(Uri.parse(uri))
                        mainHandler.post { result.success(path) }
                    }
                }
                "overwriteSafUriFromFile" -> {
                    val uriStr = call.argument<String>("uri") ?: ""
                    val srcPath = call.argument<String>("sourcePath") ?: ""
                    if (!uriStr.startsWith("content://") || srcPath.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    MediaStorageHelper.ioExecutor.execute {
                        val ok = try {
                            val srcFile = File(srcPath)
                            if (!srcFile.exists()) {
                                false
                            } else {
                                contentResolver.openOutputStream(Uri.parse(uriStr), "wt")?.use { out ->
                                    FileInputStream(srcFile).use { input ->
                                        input.copyTo(out, 64 * 1024)
                                    }
                                }
                                true
                            }
                        } catch (_: Exception) {
                            false
                        }
                        mainHandler.post { result.success(ok) }
                    }
                }
                "deleteMediaUris" -> {
                    val refs = call.argument<List<String>>("uris") ?: emptyList()
                    if (refs.isEmpty()) {
                        result.success(mapOf("deleted" to emptyList<String>(), "failed" to emptyList<String>()))
                        return@setMethodCallHandler
                    }
                    val deleted = mutableListOf<String>()
                    val failed = mutableListOf<String>()
                    val mediaStorePending = mutableListOf<Uri>()
                    val mediaStoreRefs = mutableListOf<String>()

                    for (ref in refs) {
                        if (!ref.startsWith("content://")) {
                            try {
                                val f = File(ref)
                                val ok = !f.exists() || f.delete()
                                if (ok) deleted.add(ref) else failed.add(ref)
                            } catch (_: Exception) {
                                failed.add(ref)
                            }
                            continue
                        }
                        val u = Uri.parse(ref)
                        val isMediaStore = u.authority == MediaStore.AUTHORITY
                        if (isMediaStore && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            mediaStorePending.add(u)
                            mediaStoreRefs.add(ref)
                        } else {
                            try {
                                val doc = DocumentFile.fromSingleUri(this, u)
                                val ok = if (doc != null && DocumentsContract.isDocumentUri(this, u)) {
                                    doc.delete()
                                } else {
                                    contentResolver.delete(u, null, null) > 0
                                }
                                if (ok) deleted.add(ref) else failed.add(ref)
                            } catch (sec: SecurityException) {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && sec is RecoverableSecurityException) {
                                    mediaStorePending.add(u)
                                    mediaStoreRefs.add(ref)
                                } else {
                                    failed.add(ref)
                                }
                            } catch (_: Exception) {
                                failed.add(ref)
                            }
                        }
                    }

                    if (mediaStorePending.isNotEmpty()) {
                        if (pendingDeleteResult != null) {
                            failed.addAll(mediaStoreRefs)
                            result.success(mapOf("deleted" to deleted, "failed" to failed))
                            return@setMethodCallHandler
                        }
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                val pi = MediaStore.createDeleteRequest(contentResolver, mediaStorePending)
                                pendingDeleteResult = result
                                pendingDeleteUris = mediaStoreRefs
                                startIntentSenderForResult(pi.intentSender, REQ_DELETE_MEDIA, null, 0, 0, 0)
                                return@setMethodCallHandler
                            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                // API 29 RecoverableSecurityException fallback for first URI
                                try {
                                    contentResolver.delete(mediaStorePending.first(), null, null)
                                    deleted.addAll(mediaStoreRefs)
                                } catch (rse: RecoverableSecurityException) {
                                    pendingDeleteResult = result
                                    pendingDeleteUris = mediaStoreRefs
                                    startIntentSenderForResult(
                                        rse.userAction.actionIntent.intentSender,
                                        REQ_DELETE_MEDIA,
                                        null, 0, 0, 0
                                    )
                                    return@setMethodCallHandler
                                }
                            }
                        } catch (_: IntentSender.SendIntentException) {
                            failed.addAll(mediaStoreRefs)
                        } catch (_: Exception) {
                            failed.addAll(mediaStoreRefs)
                        }
                    }
                    result.success(mapOf("deleted" to deleted, "failed" to failed))
                }
                "isPipSupported" -> {
                    val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                    result.success(supported)
                }
                "enterPipMode" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        try {
                            val w = (call.argument<Number>("width")?.toInt() ?: 16).coerceAtLeast(1)
                            val h = (call.argument<Number>("height")?.toInt() ?: 9).coerceAtLeast(1)
                            val rawRatio = w.toDouble() / h.toDouble()
                            val rational = when {
                                rawRatio > 2.35 -> Rational(235, 100)
                                rawRatio < 0.45 -> Rational(45, 100)
                                else -> Rational(w, h)
                            }
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(rational)
                                .build()
                            result.success(enterPictureInPictureMode(params))
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "getBrightness" -> {
                    result.success(window.attributes.screenBrightness.toDouble())
                }
                "setBrightness" -> {
                    val b = call.argument<Number>("brightness")?.toFloat() ?: -1f
                    val lp = window.attributes
                    lp.screenBrightness = if (b < 0f) -1f else b.coerceIn(0.02f, 1.0f)
                    window.attributes = lp
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // 5. GitHub Updater & APK Verification Channel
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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, RECORDER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "hasMicPermission" -> {
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        android.Manifest.permission.RECORD_AUDIO
                    ) == PackageManager.PERMISSION_GRANTED
                    result.success(granted)
                }
                "requestMicPermission" -> {
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        android.Manifest.permission.RECORD_AUDIO
                    ) == PackageManager.PERMISSION_GRANTED
                    if (granted) {
                        result.success(true)
                    } else {
                        pendingMicPermResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(android.Manifest.permission.RECORD_AUDIO),
                            REQ_MIC_PERM
                        )
                    }
                }
                "getMicInfo" -> {
                    try {
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val inputs = am.getDevices(AudioManager.GET_DEVICES_INPUTS)
                        val names = inputs.map { d ->
                            val label = d.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Device Mic"
                            "$label (${d.type})"
                        }.distinct()
                        val sampleRates = inputs.flatMap { it.sampleRates.toList() }.distinct().sorted()
                        result.success(mapOf(
                            "inputs" to names,
                            "sampleRates" to sampleRates,
                            "hasMic" to packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE),
                        ))
                    } catch (e: Exception) {
                        result.success(mapOf("inputs" to emptyList<String>(), "sampleRates" to emptyList<Int>(), "hasMic" to true))
                    }
                }
                "startRecording" -> {
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        android.Manifest.permission.RECORD_AUDIO
                    ) == PackageManager.PERMISSION_GRANTED
                    if (!granted) {
                        result.error("NO_MIC_PERM", "Microphone permission required", null)
                        return@setMethodCallHandler
                    }
                    val outPath = call.argument<String>("outputPath")
                    val sampleRate = call.argument<Int>("sampleRate") ?: 48000
                    val bitrate = call.argument<Int>("bitrateBps") ?: 192000
                    val channels = call.argument<Int>("channels") ?: 1
                    val voiceRecognition = call.argument<Boolean>("noiseSuppression") ?: false
                    if (outPath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "outputPath is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        activeRecorder?.release()
                        val rec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            MediaRecorder(this)
                        } else {
                            @Suppress("DEPRECATION")
                            MediaRecorder()
                        }
                        rec.setAudioSource(
                            if (voiceRecognition) MediaRecorder.AudioSource.VOICE_COMMUNICATION
                            else MediaRecorder.AudioSource.MIC
                        )
                        rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                        rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                        rec.setAudioSamplingRate(sampleRate)
                        rec.setAudioEncodingBitRate(bitrate)
                        rec.setAudioChannels(channels.coerceIn(1, 2))
                        rec.setOutputFile(outPath)
                        rec.prepare()
                        rec.start()
                        activeRecorder = rec
                        activeRecordingPath = outPath
                        isRecorderPaused = false
                        result.success(true)
                    } catch (e: Exception) {
                        activeRecorder?.release()
                        activeRecorder = null
                        result.error("REC_START_ERR", e.message, null)
                    }
                }
                "pauseRecording" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && activeRecorder != null && !isRecorderPaused) {
                            activeRecorder?.pause()
                            isRecorderPaused = true
                        }
                        result.success(isRecorderPaused)
                    } catch (e: Exception) {
                        result.error("REC_PAUSE_ERR", e.message, null)
                    }
                }
                "resumeRecording" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && activeRecorder != null && isRecorderPaused) {
                            activeRecorder?.resume()
                            isRecorderPaused = false
                        }
                        result.success(!isRecorderPaused)
                    } catch (e: Exception) {
                        result.error("REC_RESUME_ERR", e.message, null)
                    }
                }
                "stopRecording" -> {
                    val rec = activeRecorder
                    val path = activeRecordingPath
                    activeRecorder = null
                    activeRecordingPath = null
                    isRecorderPaused = false
                    if (rec == null) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    try {
                        rec.stop()
                    } catch (_: Exception) {}
                    try {
                        rec.release()
                    } catch (_: Exception) {}
                    result.success(path)
                }
                "getAmplitude" -> {
                    val amp = try {
                        activeRecorder?.maxAmplitude ?: 0
                    } catch (_: Exception) {
                        0
                    }
                    result.success(amp)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun extractIncomingMedia(intent: Intent?): List<Map<String, Any?>> {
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

        val resolvedItems = mutableListOf<Map<String, Any?>>()
        for (uri in uris) {
            if (uri.scheme == "file" && !uri.path.isNullOrEmpty()) {
                val f = File(uri.path!!)
                val item = mapOf<String, Any?>(
                    "contentUri" to uri.toString(),
                    "filePath" to f.absolutePath,
                    "displayName" to f.name,
                    "sizeBytes" to if (f.exists()) f.length() else 0L
                )
                resolvedItems.add(item)
                if (pendingSharedMedia.none { it["contentUri"] == item["contentUri"] }) {
                    pendingSharedMedia.add(item)
                }
            } else if (uri.scheme == "content") {
                tryTakePersistableRead(uri)
                val info = MediaStorageHelper.inspectContentUriMetadata(this, uri)
                // Only avoid unnecessary copy: keep primary contentUri and filePath if readable.
                // Some non-MediaStore share providers only grant transient read permission without file path;
                // FFmpegKit/ExoPlayer can still open content:// directly if valid.
                resolvedItems.add(info)
                if (pendingSharedMedia.none { it["contentUri"] == info["contentUri"] }) {
                    pendingSharedMedia.add(info)
                }
            }
        }
        return resolvedItems
    }

    private fun copyUriToCacheTemp(uri: Uri): String? {
        return try {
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
            if (destFile.exists() && destFile.length() > 0) destFile.absolutePath else null
        } catch (_: Exception) {
            null
        }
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
        mainHandler.removeCallbacksAndMessages(null)
        if (cancelReceiverRegistered) {
            try {
                unregisterReceiver(cancelBroadcastReceiver)
            } catch (_: Exception) {}
            cancelReceiverRegistered = false
        }
        super.onDestroy()
    }
}
