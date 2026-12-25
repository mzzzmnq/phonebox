package net.oxog.phonebox.deskpanel

import android.app.Activity
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import java.io.File
import java.io.FileInputStream
import kotlin.math.abs

/** The decoder renders to its own compositor layer. No video bytes or file URLs enter the WebView. */
internal class PanelVideo(
    activity: Activity,
    private val file: File,
    private val changed: (Boolean) -> Unit,
) : SurfaceView(activity), SurfaceHolder.Callback {
    private val main = Handler(Looper.getMainLooper())
    private var player: MediaPlayer? = null
    private var surfaceLive = false
    private var active = false
    private var positionMs = 0
    private var rendering = false

    private val firstFrameTimeout = Runnable { if (active && !rendering) fail(-1, 0) }

    init {
        holder.addCallback(this)
        isFocusable = false
        isClickable = false
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        surfaceLive = true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            runCatching { holder.surface.setFrameRate(60f, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE) }
        }
        startIfPossible()
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
    override fun surfaceDestroyed(holder: SurfaceHolder) {
        surfaceLive = false
        releasePlayer()
    }

    fun resumeVideo() {
        active = true
        startIfPossible()
    }

    fun pauseVideo() {
        active = false
        releasePlayer()
    }

    fun dispose() {
        pauseVideo()
        holder.removeCallback(this)
    }

    private fun startIfPossible() {
        if (!active || !surfaceLive || player != null || !holder.surface.isValid) return
        val started = SystemClock.uptimeMillis()
        try {
            val video = MediaPlayer()
            player = video
            video.setOnErrorListener { current, what, extra ->
                if (current === player) fail(what, extra)
                true
            }
            video.setOnInfoListener { current, what, _ ->
                if (current === player && what == MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START && !rendering) {
                    main.removeCallbacks(firstFrameTimeout)
                    rendering = true
                    if (PanelTiming.enabled()) Log.i("PhoneBoxVideo", "firstFrameMs=${SystemClock.uptimeMillis() - started} width=${current.videoWidth} height=${current.videoHeight}")
                    changed(true)
                }
                false
            }
            video.setOnPreparedListener { current ->
                if (current !== player) return@setOnPreparedListener
                try {
                    current.setVolume(0f, 0f)
                    current.isLooping = true
                    current.setVideoScalingMode(MediaPlayer.VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING)
                    if (positionMs in 1 until current.duration) current.seekTo(positionMs)
                    current.start()
                } catch (_: Exception) { fail(-2, 0) }
            }
            video.setDisplay(holder)
            FileInputStream(file).use { video.setDataSource(it.fd) }
            main.postDelayed(firstFrameTimeout, 10_000L)
            video.prepareAsync()
        } catch (_: Exception) { fail(-3, 0) }
    }

    private fun fail(code: Int, extra: Int) {
        Log.w("PhoneBoxVideo", "fallback code=$code extra=$extra")
        releasePlayer(remember = false)
        positionMs = 0
        changed(false)
    }

    private fun releasePlayer(remember: Boolean = true) {
        main.removeCallbacks(firstFrameTimeout)
        val current = player ?: return
        player = null // Ignore late callbacks from a decoder being discarded.
        if (remember && rendering) positionMs = runCatching { current.currentPosition }.getOrDefault(0)
        rendering = false
        runCatching { current.release() }
    }
}

/** Restrict the request to this window and the current resolution. The OS still chooses the active mode. */
@Suppress("DEPRECATION")
internal fun Activity.preferPanel60Hz() {
    runCatching {
        val params = window.attributes
        params.preferredRefreshRate = 60f
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val screen = windowManager.defaultDisplay
            val current = screen.mode
            screen.supportedModes.firstOrNull {
                it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight &&
                    abs(it.refreshRate - 60f) < 0.5f
            }?.let { params.preferredDisplayModeId = it.modeId }
        }
        window.attributes = params
    }
}
