@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.v2a.converter.v2a

import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.View
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class NativeVideoPlayerFactory(
    private val messenger: BinaryMessenger
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        val creationParams = args as? Map<String, Any?>
        return NativeVideoPlatformView(context, messenger, viewId, creationParams)
    }
}

class NativeVideoPlatformView(
    private val context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    creationParams: Map<String, Any?>?
) : PlatformView, MethodChannel.MethodCallHandler {

    private val playerView: PlayerView = PlayerView(context)
    private val player: ExoPlayer
    private val methodChannel: MethodChannel
    private val eventChannel: EventChannel
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var isDisposed = false

    private var lastWidth = 0
    private var lastHeight = 0
    private var lastError: String? = null

    private val positionTicker = object : Runnable {
        override fun run() {
            if (isDisposed) return
            emitStateEvent()
            val delay = if (player.isPlaying) 200L else 600L
            mainHandler.postDelayed(this, delay)
        }
    }

    init {
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()

        player = ExoPlayer.Builder(context)
            .setAudioAttributes(audioAttributes, true)
            .setHandleAudioBecomingNoisy(true)
            .build()

        playerView.player = player
        playerView.useController = false
        playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        playerView.setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING)
        playerView.subtitleView?.apply {
            setApplyEmbeddedStyles(false)
            setApplyEmbeddedFontSizes(false)
            setBottomPaddingFraction(0.08f)
            setStyle(
                CaptionStyleCompat(
                    Color.WHITE,
                    Color.argb(145, 0, 0, 0),
                    Color.TRANSPARENT,
                    CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW,
                    Color.BLACK,
                    null
                )
            )
            setFractionalTextSize(0.053f)
        }

        player.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                emitStateEvent()
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                playerView.keepScreenOn = isPlaying
                emitStateEvent()
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                lastWidth = videoSize.width
                lastHeight = videoSize.height
                emitStateEvent()
            }

            override fun onRenderedFirstFrame() {
                eventSink?.success(mapOf("event" to "firstFrame"))
                emitStateEvent()
            }

            override fun onTracksChanged(tracks: Tracks) {
                emitTracksEvent(tracks)
            }

            override fun onPlayerError(error: PlaybackException) {
                lastError = "${error.errorCodeName}: ${error.message ?: "Playback error"}"
                emitStateEvent()
            }
        })

        methodChannel = MethodChannel(messenger, "com.v2a.converter/native_video_player_$viewId")
        methodChannel.setMethodCallHandler(this)

        eventChannel = EventChannel(messenger, "com.v2a.converter/native_video_player_events_$viewId")
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
                emitStateEvent()
                emitTracksEvent(player.currentTracks)
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })

        if (creationParams != null) {
            val initialUri = creationParams["uri"] as? String
            if (!initialUri.isNullOrEmpty()) {
                loadMediaInternal(creationParams)
            }
        }
        mainHandler.post(positionTicker)
    }

    override fun getView(): View = playerView

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (isDisposed) {
            result.error("DISPOSED", "Player view is disposed", null)
            return
        }
        when (call.method) {
            "loadMedia" -> {
                @Suppress("UNCHECKED_CAST")
                val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                loadMediaInternal(args)
                result.success(true)
            }
            "play" -> {
                player.play()
                result.success(true)
            }
            "pause" -> {
                player.pause()
                result.success(true)
            }
            "seekTo" -> {
                val posMs = (call.argument<Number>("positionMs"))?.toLong() ?: 0L
                player.seekTo(posMs.coerceAtLeast(0L))
                emitStateEvent()
                result.success(true)
            }
            "setSpeed" -> {
                val speed = (call.argument<Number>("speed"))?.toFloat() ?: 1.0f
                player.setPlaybackSpeed(speed.coerceIn(0.25f, 3.0f))
                emitStateEvent()
                result.success(true)
            }
            "setVolume" -> {
                val vol = (call.argument<Number>("volume"))?.toFloat() ?: 1.0f
                player.volume = vol.coerceIn(0f, 1f)
                emitStateEvent()
                result.success(true)
            }
            "setResizeMode" -> {
                val mode = call.argument<String>("mode") ?: "fit"
                playerView.resizeMode = when (mode) {
                    "fill" -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                    "original" -> AspectRatioFrameLayout.RESIZE_MODE_FIXED_HEIGHT
                    "stretch" -> AspectRatioFrameLayout.RESIZE_MODE_FILL
                    else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
                }
                result.success(true)
            }
            "selectAudioTrack" -> {
                val groupIdx = call.argument<Int>("groupIndex") ?: -1
                val trackIdx = call.argument<Int>("trackIndex") ?: 0
                selectTrackByType(C.TRACK_TYPE_AUDIO, enabled = true, groupIdx = groupIdx, trackIdx = trackIdx)
                result.success(true)
            }
            "selectSubtitleTrack" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                val groupIdx = call.argument<Int>("groupIndex") ?: -1
                val trackIdx = call.argument<Int>("trackIndex") ?: 0
                selectTrackByType(C.TRACK_TYPE_TEXT, enabled = enabled, groupIdx = groupIdx, trackIdx = trackIdx)
                result.success(true)
            }
            "setSubtitleStyle" -> {
                val fontScale = (call.argument<Number>("fontScale"))?.toFloat() ?: 1.0f
                val bottomFraction = (call.argument<Number>("bottomFraction"))?.toFloat() ?: 0.08f
                val textColor = (call.argument<Number>("textColor"))?.toInt() ?: Color.WHITE
                val bgColor = (call.argument<Number>("bgColor"))?.toInt() ?: Color.argb(145, 0, 0, 0)
                playerView.subtitleView?.apply {
                    setApplyEmbeddedStyles(false)
                    setApplyEmbeddedFontSizes(false)
                    setFixedTextSize(TypedValue.COMPLEX_UNIT_SP, (18f * fontScale).coerceIn(11f, 36f))
                    setBottomPaddingFraction(bottomFraction.coerceIn(0.02f, 0.35f))
                    setStyle(
                        CaptionStyleCompat(
                            textColor,
                            bgColor,
                            Color.TRANSPARENT,
                            CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW,
                            Color.BLACK,
                            null
                        )
                    )
                }
                result.success(true)
            }
            "getState" -> {
                result.success(buildStateMap())
            }
            else -> result.notImplemented()
        }
    }

    private fun loadMediaInternal(args: Map<String, Any?>) {
        val rawUri = args["uri"] as? String ?: return
        val startPosMs = (args["startPositionMs"] as? Number)?.toLong() ?: 0L
        val autoPlay = args["autoPlay"] as? Boolean ?: true
        val speed = (args["speed"] as? Number)?.toFloat() ?: 1.0f
        val volume = (args["volume"] as? Number)?.toFloat() ?: 1.0f
        val subEnabled = args["subtitleEnabled"] as? Boolean ?: false

        @Suppress("UNCHECKED_CAST")
        val subsRaw = args["subtitles"] as? List<Map<String, Any?>> ?: emptyList()

        lastError = null
        val uri = if (rawUri.startsWith("content://") || rawUri.startsWith("file://") || rawUri.startsWith("http")) {
            Uri.parse(rawUri)
        } else {
            Uri.fromFile(java.io.File(rawUri))
        }

        val subConfigs = mutableListOf<MediaItem.SubtitleConfiguration>()
        for ((idx, sub) in subsRaw.withIndex()) {
            val subUriStr = sub["uri"] as? String ?: continue
            val subUri = if (subUriStr.startsWith("content://") || subUriStr.startsWith("file://")) {
                Uri.parse(subUriStr)
            } else {
                Uri.fromFile(java.io.File(subUriStr))
            }
            val label = sub["label"] as? String ?: "External ${idx + 1}"
            val lang = sub["language"] as? String ?: "und"
            val mime = resolveSubtitleMime(sub["mimeType"] as? String, subUriStr, label)

            subConfigs.add(
                MediaItem.SubtitleConfiguration.Builder(subUri)
                    .setMimeType(mime)
                    .setLanguage(lang)
                    .setLabel(label)
                    .setSelectionFlags(if (subEnabled && idx == 0) C.SELECTION_FLAG_DEFAULT else 0)
                    .build()
            )
        }

        val mediaItem = MediaItem.Builder()
            .setUri(uri)
            .setSubtitleConfigurations(subConfigs)
            .build()

        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, !subEnabled)
            .build()

        player.setMediaItem(mediaItem, startPosMs.coerceAtLeast(0L))
        player.setPlaybackSpeed(speed.coerceIn(0.25f, 3.0f))
        player.volume = volume.coerceIn(0f, 1f)
        player.prepare()
        player.playWhenReady = autoPlay
        emitStateEvent()
    }

    private fun resolveSubtitleMime(explicitMime: String?, uriStr: String, label: String): String {
        val m = explicitMime?.lowercase() ?: ""
        val combined = "$m $uriStr $label".lowercase()
        return when {
            combined.contains(".vtt") || m == MimeTypes.TEXT_VTT -> MimeTypes.TEXT_VTT
            combined.contains(".ass") || combined.contains(".ssa") || m == MimeTypes.TEXT_SSA -> MimeTypes.TEXT_SSA
            else -> MimeTypes.APPLICATION_SUBRIP
        }
    }

    private fun selectTrackByType(
        trackType: @C.TrackType Int,
        enabled: Boolean,
        groupIdx: Int,
        trackIdx: Int
    ) {
        val builder = player.trackSelectionParameters.buildUpon()
        if (!enabled) {
            builder.setTrackTypeDisabled(trackType, true)
            builder.clearOverridesOfType(trackType)
            player.trackSelectionParameters = builder.build()
            emitTracksEvent(player.currentTracks)
            return
        }

        builder.setTrackTypeDisabled(trackType, false)
        builder.clearOverridesOfType(trackType)
        val groups = player.currentTracks.groups
        if (groupIdx in groups.indices) {
            val g = groups[groupIdx]
            if (g.type == trackType && trackIdx in 0 until g.length) {
                builder.setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, trackIdx))
            }
        }
        player.trackSelectionParameters = builder.build()
        emitTracksEvent(player.currentTracks)
    }

    private fun buildStateMap(): Map<String, Any?> {
        val state = player.playbackState
        val dur = if (player.duration > 0L) player.duration else 0L
        return mapOf(
            "event" to "state",
            "isPlaying" to player.isPlaying,
            "isBuffering" to (state == Player.STATE_BUFFERING),
            "isReady" to (state == Player.STATE_READY),
            "isEnded" to (state == Player.STATE_ENDED),
            "positionMs" to player.currentPosition.coerceAtLeast(0L),
            "durationMs" to dur,
            "videoWidth" to lastWidth,
            "videoHeight" to lastHeight,
            "speed" to player.playbackParameters.speed.toDouble(),
            "volume" to player.volume.toDouble(),
            "error" to lastError
        )
    }

    private fun emitStateEvent() {
        if (!isDisposed) {
            eventSink?.success(buildStateMap())
        }
    }

    private fun emitTracksEvent(tracks: Tracks) {
        if (isDisposed) return
        val audioTracks = mutableListOf<Map<String, Any?>>()
        val subtitleTracks = mutableListOf<Map<String, Any?>>()

        tracks.groups.forEachIndexed { groupIdx, group ->
            if (group.type == C.TRACK_TYPE_AUDIO) {
                for (i in 0 until group.length) {
                    val fmt = group.getTrackFormat(i)
                    audioTracks.add(
                        mapOf(
                            "groupIndex" to groupIdx,
                            "trackIndex" to i,
                            "id" to (fmt.id ?: "$groupIdx:$i"),
                            "label" to (fmt.label ?: ""),
                            "language" to (fmt.language ?: "und"),
                            "codecs" to (fmt.codecs ?: fmt.sampleMimeType ?: ""),
                            "channels" to fmt.channelCount,
                            "sampleRate" to fmt.sampleRate,
                            "bitrate" to fmt.bitrate,
                            "selected" to group.isTrackSelected(i),
                            "supported" to group.isTrackSupported(i)
                        )
                    )
                }
            } else if (group.type == C.TRACK_TYPE_TEXT) {
                for (i in 0 until group.length) {
                    val fmt = group.getTrackFormat(i)
                    subtitleTracks.add(
                        mapOf(
                            "groupIndex" to groupIdx,
                            "trackIndex" to i,
                            "id" to (fmt.id ?: "$groupIdx:$i"),
                            "label" to (fmt.label ?: ""),
                            "language" to (fmt.language ?: "und"),
                            "codecs" to (fmt.sampleMimeType ?: fmt.codecs ?: ""),
                            "selected" to group.isTrackSelected(i),
                            "supported" to group.isTrackSupported(i)
                        )
                    )
                }
            }
        }

        eventSink?.success(
            mapOf(
                "event" to "tracks",
                "audioTracks" to audioTracks,
                "subtitleTracks" to subtitleTracks
            )
        )
    }

    override fun dispose() {
        isDisposed = true
        mainHandler.removeCallbacksAndMessages(null)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        playerView.player = null
        player.release()
    }
}
