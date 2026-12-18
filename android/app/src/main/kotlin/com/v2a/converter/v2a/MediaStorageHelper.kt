package com.v2a.converter.v2a

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Size
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.documentfile.provider.DocumentFile
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

object MediaStorageHelper {
    private const val PREFS_NAME = "v2a_media_permissions"
    private const val KEY_ASKED_BEFORE = "media_perm_asked"
    private const val KEY_SAF_TREE_URI = "v2a_saf_output_tree_uri"

    val ioExecutor = Executors.newFixedThreadPool(2)

    fun checkMediaPermissions(activity: Activity): Map<String, Any> {
        val prefs = activity.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val hasAskedBefore = prefs.getBoolean(KEY_ASKED_BEFORE, false)
        val sdk = Build.VERSION.SDK_INT

        var videoGranted = false
        var audioGranted = false
        var partialVisual = false
        var rationale = false

        when {
            sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> {
                videoGranted = ContextCompat.checkSelfPermission(
                    activity, Manifest.permission.READ_MEDIA_VIDEO
                ) == PackageManager.PERMISSION_GRANTED
                audioGranted = ContextCompat.checkSelfPermission(
                    activity, Manifest.permission.READ_MEDIA_AUDIO
                ) == PackageManager.PERMISSION_GRANTED
                partialVisual = ContextCompat.checkSelfPermission(
                    activity, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
                ) == PackageManager.PERMISSION_GRANTED
                rationale = (!videoGranted && ActivityCompat.shouldShowRequestPermissionRationale(
                    activity, Manifest.permission.READ_MEDIA_VIDEO
                )) || (!audioGranted && ActivityCompat.shouldShowRequestPermissionRationale(
                    activity, Manifest.permission.READ_MEDIA_AUDIO
                ))
            }
            sdk >= Build.VERSION_CODES.TIRAMISU -> {
                videoGranted = ContextCompat.checkSelfPermission(
                    activity, Manifest.permission.READ_MEDIA_VIDEO
                ) == PackageManager.PERMISSION_GRANTED
                audioGranted = ContextCompat.checkSelfPermission(
                    activity, Manifest.permission.READ_MEDIA_AUDIO
                ) == PackageManager.PERMISSION_GRANTED
                rationale = (!videoGranted && ActivityCompat.shouldShowRequestPermissionRationale(
                    activity, Manifest.permission.READ_MEDIA_VIDEO
                )) || (!audioGranted && ActivityCompat.shouldShowRequestPermissionRationale(
                    activity, Manifest.permission.READ_MEDIA_AUDIO
                ))
            }
            else -> {
                val readLegacy = ContextCompat.checkSelfPermission(
                    activity, Manifest.permission.READ_EXTERNAL_STORAGE
                ) == PackageManager.PERMISSION_GRANTED
                videoGranted = readLegacy
                audioGranted = readLegacy
                rationale = !readLegacy && ActivityCompat.shouldShowRequestPermissionRationale(
                    activity, Manifest.permission.READ_EXTERNAL_STORAGE
                )
            }
        }

        val hasAnyVisual = videoGranted || partialVisual
        val hasAnyMedia = hasAnyVisual || audioGranted
        val isPartial = !videoGranted && partialVisual
        val isFull = videoGranted && audioGranted
        val permanentlyDenied = !hasAnyMedia && hasAskedBefore && !rationale

        val status = when {
            isFull -> "granted"
            isPartial || (hasAnyMedia && !isFull) -> "partial"
            permanentlyDenied -> "permanentlyDenied"
            else -> "denied"
        }

        return mapOf(
            "sdkInt" to sdk,
            "videoGranted" to videoGranted,
            "audioGranted" to audioGranted,
            "partialVisualGranted" to partialVisual,
            "hasAnyVisualAccess" to hasAnyVisual,
            "hasAnyMediaAccess" to hasAnyMedia,
            "isFullAccess" to isFull,
            "isPartialAccess" to isPartial,
            "shouldShowRationale" to rationale,
            "hasAskedBefore" to hasAskedBefore,
            "permanentlyDenied" to permanentlyDenied,
            "status" to status
        )
    }

    fun getRequiredPermissionsForRequest(includeNotifications: Boolean = false): Array<String> {
        val perms = mutableListOf<String>()
        val sdk = Build.VERSION.SDK_INT
        when {
            sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> {
                perms.add(Manifest.permission.READ_MEDIA_VIDEO)
                perms.add(Manifest.permission.READ_MEDIA_AUDIO)
                perms.add(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
            }
            sdk >= Build.VERSION_CODES.TIRAMISU -> {
                perms.add(Manifest.permission.READ_MEDIA_VIDEO)
                perms.add(Manifest.permission.READ_MEDIA_AUDIO)
            }
            else -> {
                perms.add(Manifest.permission.READ_EXTERNAL_STORAGE)
            }
        }
        if (includeNotifications && sdk >= Build.VERSION_CODES.TIRAMISU) {
            perms.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        return perms.toTypedArray()
    }

    fun markPermissionsAsked(context: Context) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ASKED_BEFORE, true)
            .apply()
    }

    fun openAppPermissionSettings(activity: Activity) {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", activity.packageName, null)
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        activity.startActivity(intent)
    }

    fun queryMediaStore(
        context: Context,
        category: String,
        offset: Int,
        limit: Int,
        bucketFilter: String?,
        searchQuery: String?
    ): List<Map<String, Any?>> {
        val results = mutableListOf<Map<String, Any?>>()
        if (category == "video" || category == "all") {
            results.addAll(
                querySingleMediaCollection(
                    context = context,
                    isVideo = true,
                    offset = if (category == "all") 0 else offset,
                    limit = if (category == "all") offset + limit else limit,
                    bucketFilter = bucketFilter,
                    searchQuery = searchQuery
                )
            )
        }
        if (category == "audio" || category == "all") {
            results.addAll(
                querySingleMediaCollection(
                    context = context,
                    isVideo = false,
                    offset = if (category == "all") 0 else offset,
                    limit = if (category == "all") offset + limit else limit,
                    bucketFilter = bucketFilter,
                    searchQuery = searchQuery
                )
            )
        }

        if (category == "all") {
            results.sortByDescending { (it["dateModifiedSec"] as? Number)?.toLong() ?: 0L }
            val start = offset.coerceAtMost(results.size)
            val end = (offset + limit).coerceAtMost(results.size)
            return results.subList(start, end)
        }
        return results
    }

    private fun querySingleMediaCollection(
        context: Context,
        isVideo: Boolean,
        offset: Int,
        limit: Int,
        bucketFilter: String?,
        searchQuery: String?
    ): List<Map<String, Any?>> {
        val uri = if (isVideo) {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        }

        val cols = mutableListOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.DATE_ADDED,
            MediaStore.MediaColumns.DATA
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            cols.add(MediaStore.MediaColumns.DURATION)
            cols.add(MediaStore.MediaColumns.RELATIVE_PATH)
            cols.add(MediaStore.MediaColumns.VOLUME_NAME)
            cols.add(MediaStore.MediaColumns.BUCKET_ID)
            cols.add(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
        } else if (isVideo) {
            @Suppress("DEPRECATION")
            cols.add(MediaStore.Video.VideoColumns.DURATION)
            @Suppress("DEPRECATION")
            cols.add(MediaStore.Video.VideoColumns.BUCKET_ID)
            @Suppress("DEPRECATION")
            cols.add(MediaStore.Video.VideoColumns.BUCKET_DISPLAY_NAME)
        } else {
            @Suppress("DEPRECATION")
            cols.add(MediaStore.Audio.AudioColumns.DURATION)
        }

        if (isVideo) {
            cols.add(MediaStore.MediaColumns.WIDTH)
            cols.add(MediaStore.MediaColumns.HEIGHT)
        } else {
            cols.add(MediaStore.Audio.AudioColumns.ALBUM)
            cols.add(MediaStore.Audio.AudioColumns.ARTIST)
            cols.add(MediaStore.Audio.AudioColumns.ALBUM_ID)
        }

        val items = mutableListOf<Map<String, Any?>>()
        val sortOrder = "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
        val cleanQuery = searchQuery?.trim()?.lowercase()
        val cleanBucket = bucketFilter?.trim()

        try {
            context.contentResolver.query(
                uri,
                cols.toTypedArray(),
                null,
                null,
                sortOrder
            )?.use { cursor ->
                val idIdx = cursor.getColumnIndex(MediaStore.MediaColumns._ID)
                val nameIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                val mimeIdx = cursor.getColumnIndex(MediaStore.MediaColumns.MIME_TYPE)
                val sizeIdx = cursor.getColumnIndex(MediaStore.MediaColumns.SIZE)
                val modIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED)
                val addIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DATE_ADDED)
                val dataIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                val durIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DURATION)
                val relIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    cursor.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH)
                } else -1
                val volIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    cursor.getColumnIndex(MediaStore.MediaColumns.VOLUME_NAME)
                } else -1
                val bucketIdIdx = cursor.getColumnIndex("bucket_id")
                val bucketNameIdx = cursor.getColumnIndex("bucket_display_name")
                val wIdx = if (isVideo) cursor.getColumnIndex(MediaStore.MediaColumns.WIDTH) else -1
                val hIdx = if (isVideo) cursor.getColumnIndex(MediaStore.MediaColumns.HEIGHT) else -1
                val albumIdx = if (!isVideo) cursor.getColumnIndex(MediaStore.Audio.AudioColumns.ALBUM) else -1
                val artistIdx = if (!isVideo) cursor.getColumnIndex(MediaStore.Audio.AudioColumns.ARTIST) else -1
                val albumIdIdx = if (!isVideo) cursor.getColumnIndex(MediaStore.Audio.AudioColumns.ALBUM_ID) else -1

                var matchedCount = 0
                while (cursor.moveToNext()) {
                    val id = if (idIdx >= 0) cursor.getLong(idIdx) else continue
                    val displayName = (if (nameIdx >= 0) cursor.getString(nameIdx) else null) ?: "media_$id"
                    val rawPath = if (dataIdx >= 0) cursor.getString(dataIdx) else null
                    val relPath = if (relIdx >= 0) cursor.getString(relIdx) else null
                    val volumeName = if (volIdx >= 0) cursor.getString(volIdx) else null
                    val rawBucketName = if (bucketNameIdx >= 0) cursor.getString(bucketNameIdx) else null
                    val rawBucketId = if (bucketIdIdx >= 0) cursor.getString(bucketIdIdx) else null

                    val parentName = rawBucketName ?: relPath?.trimEnd('/')?.substringAfterLast('/')
                        ?: rawPath?.let { File(it).parentFile?.name } ?: "Storage"
                    val folderCategory = classifyFolderLabel(parentName, relPath, rawPath)

                    if (!cleanQuery.isNullOrEmpty()) {
                        val artistStr = if (artistIdx >= 0) cursor.getString(artistIdx) ?: "" else ""
                        val albumStr = if (albumIdx >= 0) cursor.getString(albumIdx) ?: "" else ""
                        val matchesQ = displayName.lowercase().contains(cleanQuery) ||
                            parentName.lowercase().contains(cleanQuery) ||
                            artistStr.lowercase().contains(cleanQuery) ||
                            albumStr.lowercase().contains(cleanQuery)
                        if (!matchesQ) continue
                    }

                    if (!cleanBucket.isNullOrEmpty() && cleanBucket != "ALL") {
                        val matchesBucket = cleanBucket == folderCategory ||
                            cleanBucket == rawBucketId ||
                            cleanBucket.equals(parentName, ignoreCase = true)
                        if (!matchesBucket) continue
                    }

                    if (matchedCount < offset) {
                        matchedCount++
                        continue
                    }
                    if (items.size >= limit) break
                    matchedCount++

                    val contentUri = ContentUris.withAppendedId(uri, id).toString()
                    val sizeBytes = if (sizeIdx >= 0) cursor.getLong(sizeIdx) else 0L
                    val modSec = if (modIdx >= 0) cursor.getLong(modIdx) else 0L
                    val addSec = if (addIdx >= 0) cursor.getLong(addIdx) else 0L
                    val durationMs = if (durIdx >= 0) cursor.getLong(durIdx) else 0L
                    val mime = (if (mimeIdx >= 0) cursor.getString(mimeIdx) else null)
                        ?: if (isVideo) "video/*" else "audio/*"
                    val width = if (wIdx >= 0) cursor.getInt(wIdx) else 0
                    val height = if (hIdx >= 0) cursor.getInt(hIdx) else 0
                    val artist = if (artistIdx >= 0) cursor.getString(artistIdx) else null
                    val album = if (albumIdx >= 0) cursor.getString(albumIdx) else null
                    val albumId = if (albumIdIdx >= 0) cursor.getLong(albumIdIdx) else 0L

                    val readablePath = rawPath?.takeIf { File(it).canRead() }
                    items.add(
                        mapOf(
                            "mediaStoreId" to id,
                            "contentUri" to contentUri,
                            "filePath" to readablePath,
                            "displayName" to displayName,
                            "mimeType" to mime,
                            "category" to if (isVideo) "video" else "audio",
                            "sizeBytes" to sizeBytes,
                            "durationMs" to durationMs,
                            "dateModifiedSec" to modSec,
                            "dateAddedSec" to addSec,
                            "width" to width,
                            "height" to height,
                            "relativePath" to (relPath ?: rawPath?.let { File(it).parent }),
                            "volumeName" to (volumeName ?: "external"),
                            "bucketId" to (rawBucketId ?: parentName),
                            "folderName" to folderCategory,
                            "rawFolderName" to parentName,
                            "artist" to artist,
                            "album" to album,
                            "albumId" to albumId
                        )
                    )
                }
            }
        } catch (_: SecurityException) {
            return emptyList()
        } catch (_: Exception) {
            return emptyList()
        }
        return items
    }

    fun queryMediaFolders(context: Context): List<Map<String, Any>> {
        val folderCounts = linkedMapOf<String, MutableMap<String, Any>>()

        fun accumulate(isVideo: Boolean) {
            val uri = if (isVideo) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            }
            val cols = mutableListOf(
                MediaStore.MediaColumns._ID,
                MediaStore.MediaColumns.DATE_MODIFIED,
                MediaStore.MediaColumns.DATA
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                cols.add(MediaStore.MediaColumns.RELATIVE_PATH)
                cols.add(MediaStore.MediaColumns.BUCKET_ID)
                cols.add(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
                cols.add(MediaStore.MediaColumns.VOLUME_NAME)
            } else if (isVideo) {
                @Suppress("DEPRECATION")
                cols.add(MediaStore.Video.VideoColumns.BUCKET_ID)
                @Suppress("DEPRECATION")
                cols.add(MediaStore.Video.VideoColumns.BUCKET_DISPLAY_NAME)
            }

            try {
                context.contentResolver.query(uri, cols.toTypedArray(), null, null, null)?.use { c ->
                    val dataIdx = c.getColumnIndex(MediaStore.MediaColumns.DATA)
                    val relIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        c.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH)
                    } else -1
                    val bucketNameIdx = c.getColumnIndex("bucket_display_name")
                    val bucketIdIdx = c.getColumnIndex("bucket_id")
                    val modIdx = c.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED)
                    val volIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        c.getColumnIndex(MediaStore.MediaColumns.VOLUME_NAME)
                    } else -1

                    while (c.moveToNext()) {
                        val relPath = if (relIdx >= 0) c.getString(relIdx) else null
                        val rawPath = if (dataIdx >= 0) c.getString(dataIdx) else null
                        val rawName = if (bucketNameIdx >= 0) c.getString(bucketNameIdx) else null
                        val rawId = if (bucketIdIdx >= 0) c.getString(bucketIdIdx) else null
                        val vol = if (volIdx >= 0) c.getString(volIdx) else null
                        val mod = if (modIdx >= 0) c.getLong(modIdx) else 0L

                        val parentName = rawName ?: relPath?.trimEnd('/')?.substringAfterLast('/')
                            ?: rawPath?.let { File(it).parentFile?.name } ?: "Storage"
                        val normalizedFolder = classifyFolderLabel(parentName, relPath, rawPath)
                        val key = normalizedFolder

                        val entry = folderCounts.getOrPut(key) {
                            mutableMapOf(
                                "name" to normalizedFolder,
                                "bucketId" to (rawId ?: normalizedFolder),
                                "relativePath" to (relPath ?: ""),
                                "volumeName" to (vol ?: "external"),
                                "videoCount" to 0,
                                "audioCount" to 0,
                                "totalCount" to 0,
                                "latestModifiedSec" to 0L
                            )
                        }
                        if (isVideo) {
                            entry["videoCount"] = (entry["videoCount"] as Int) + 1
                        } else {
                            entry["audioCount"] = (entry["audioCount"] as Int) + 1
                        }
                        entry["totalCount"] = (entry["totalCount"] as Int) + 1
                        val prevMod = entry["latestModifiedSec"] as Long
                        if (mod > prevMod) entry["latestModifiedSec"] = mod
                    }
                }
            } catch (_: Exception) {}
        }

        accumulate(true)
        accumulate(false)

        val priorityOrder = listOf("Downloads", "Camera", "Screen Recordings", "V2A")
        val list = folderCounts.values.toMutableList()
        list.sortWith { a, b ->
            val aName = a["name"] as String
            val bName = b["name"] as String
            val aPri = priorityOrder.indexOf(aName)
            val bPri = priorityOrder.indexOf(bName)
            when {
                aPri >= 0 && bPri >= 0 -> aPri.compareTo(bPri)
                aPri >= 0 -> -1
                bPri >= 0 -> 1
                else -> (b["totalCount"] as Int).compareTo(a["totalCount"] as Int)
            }
        }
        return list
    }

    private fun classifyFolderLabel(parentName: String, relPath: String?, rawPath: String?): String {
        val combined = "${relPath ?: ""} ${rawPath ?: ""} $parentName".lowercase()
        if (relPath?.lowercase()?.startsWith("download") == true ||
            parentName.equals("Download", ignoreCase = true) ||
            parentName.equals("Downloads", ignoreCase = true)
        ) {
            return "Downloads"
        }
        if (combined.contains("dcim/camera") ||
            combined.contains("dcim\\camera") ||
            parentName.equals("Camera", ignoreCase = true)
        ) {
            return "Camera"
        }
        if (combined.contains("screenrecording") ||
            combined.contains("screen recording") ||
            combined.contains("screen_recording") ||
            combined.contains("screenrecord") ||
            combined.contains("azrecorder")
        ) {
            return "Screen Recordings"
        }
        return parentName.ifBlank { "Storage" }
    }

    fun getOrCreateThumbnail(
        context: Context,
        uriStr: String,
        isVideo: Boolean,
        modifiedSec: Long
    ): String? {
        val thumbDir = File(context.cacheDir, "v2a_thumbnails")
        if (!thumbDir.exists()) thumbDir.mkdirs()
        val keyBytes = MessageDigest.getInstance("SHA-256")
            .digest("$uriStr|$modifiedSec".toByteArray())
        val hash = keyBytes.joinToString("") { "%02x".format(it) }.take(24)
        val outFile = File(thumbDir, "th_$hash.jpg")
        if (outFile.exists() && outFile.length() > 0) {
            return outFile.absolutePath
        }

        val uri = Uri.parse(uriStr)
        var bitmap: Bitmap? = null
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && uriStr.startsWith("content://")) {
                bitmap = context.contentResolver.loadThumbnail(uri, Size(360, 240), null)
            }
        } catch (_: Exception) {}

        if (bitmap == null) {
            val retriever = MediaMetadataRetriever()
            try {
                if (uriStr.startsWith("content://")) {
                    retriever.setDataSource(context, uri)
                } else {
                    retriever.setDataSource(uriStr)
                }
                if (isVideo) {
                    bitmap = retriever.getFrameAtTime(1_000_000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                        ?: retriever.getFrameAtTime(0L)
                } else {
                    val art = retriever.embeddedPicture
                    if (art != null && art.isNotEmpty()) {
                        outFile.writeBytes(art)
                        return outFile.absolutePath
                    }
                }
            } catch (_: Exception) {
            } finally {
                try {
                    retriever.release()
                } catch (_: Exception) {}
            }
        }

        if (bitmap != null) {
            try {
                FileOutputStream(outFile).use { fos ->
                    bitmap.compress(Bitmap.CompressFormat.JPEG, 82, fos)
                }
                bitmap.recycle()
                if (outFile.exists() && outFile.length() > 0) {
                    return outFile.absolutePath
                }
            } catch (_: Exception) {}
        }
        return null
    }

    fun checkUriAvailability(context: Context, uriOrPath: String): String {
        if (uriOrPath.startsWith("content://")) {
            val uri = Uri.parse(uriOrPath)
            return try {
                val cursor = context.contentResolver.query(
                    uri,
                    arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                    null,
                    null,
                    null
                )
                val hasRow = cursor?.use { it.moveToFirst() } ?: false
                if (!hasRow) {
                    "missing"
                } else {
                    context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { }
                    "available"
                }
            } catch (_: SecurityException) {
                "permissionRevoked"
            } catch (_: java.io.FileNotFoundException) {
                "missing"
            } catch (_: Exception) {
                "missing"
            }
        }
        val f = File(uriOrPath)
        return if (f.exists() && f.length() >= 0) "available" else "missing"
    }

    fun inspectContentUriMetadata(context: Context, uri: Uri): Map<String, Any?> {
        var displayName = uri.lastPathSegment ?: "media_${System.currentTimeMillis()}"
        var sizeBytes = 0L
        var durationMs = 0L
        var mime = context.contentResolver.getType(uri) ?: ""
        var readablePath: String? = null

        try {
            context.contentResolver.query(uri, null, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val nameIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeIdx = c.getColumnIndex(OpenableColumns.SIZE)
                    val durIdx = c.getColumnIndex(MediaStore.MediaColumns.DURATION)
                    val dataIdx = c.getColumnIndex(MediaStore.MediaColumns.DATA)
                    if (nameIdx >= 0) {
                        val v = c.getString(nameIdx)
                        if (!v.isNullOrBlank()) displayName = v
                    }
                    if (sizeIdx >= 0) sizeBytes = c.getLong(sizeIdx)
                    if (durIdx >= 0) durationMs = c.getLong(durIdx)
                    if (dataIdx >= 0) {
                        val p = c.getString(dataIdx)
                        if (!p.isNullOrBlank() && File(p).canRead()) {
                            readablePath = p
                        }
                    }
                }
            }
        } catch (_: Exception) {}

        val isVideo = mime.startsWith("video/") ||
            displayName.lowercase().let { n ->
                n.endsWith(".mp4") || n.endsWith(".mkv") || n.endsWith(".mov") ||
                    n.endsWith(".avi") || n.endsWith(".webm") || n.endsWith(".flv") ||
                    n.endsWith(".3gp") || n.endsWith(".m4v") || n.endsWith(".ts") ||
                    n.endsWith(".mpeg") || n.endsWith(".mpg") || n.endsWith(".wmv")
            }

        return mapOf(
            "contentUri" to uri.toString(),
            "filePath" to readablePath,
            "displayName" to displayName,
            "mimeType" to mime.ifEmpty { if (isVideo) "video/*" else "audio/*" },
            "category" to if (isVideo) "video" else "audio",
            "sizeBytes" to sizeBytes,
            "durationMs" to durationMs
        )
    }

    fun readTextFromUri(context: Context, uriStr: String): String? {
        return try {
            if (uriStr.startsWith("content://")) {
                context.contentResolver.openInputStream(Uri.parse(uriStr))?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(16 * 1024)
                    var n: Int
                    while (input.read(buf).also { n = it } != -1) {
                        out.write(buf, 0, n)
                    }
                    out.toString("UTF-8")
                }
            } else {
                val f = File(uriStr)
                if (f.exists()) f.readText(Charsets.UTF_8) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    fun persistSafTreeUri(context: Context, uri: Uri) {
        try {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            context.contentResolver.takePersistableUriPermission(uri, flags)
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_SAF_TREE_URI, uri.toString())
                .apply()
        } catch (_: Exception) {}
    }

    fun getPersistedSafTreeUri(context: Context): String? {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_SAF_TREE_URI, null)
    }

    fun writeFileToSafTree(
        context: Context,
        treeUriStr: String,
        sourceFile: File,
        targetName: String,
        mimeType: String
    ): String? {
        if (!sourceFile.exists()) return null
        return try {
            val dirDoc = DocumentFile.fromTreeUri(context, Uri.parse(treeUriStr)) ?: return null
            if (!dirDoc.canWrite()) return null
            val created = dirDoc.createFile(mimeType, targetName) ?: return null
            context.contentResolver.openOutputStream(created.uri)?.use { out ->
                FileInputStream(sourceFile).use { input ->
                    input.copyTo(out, 64 * 1024)
                }
            }
            created.uri.toString()
        } catch (_: Exception) {
            null
        }
    }
}
