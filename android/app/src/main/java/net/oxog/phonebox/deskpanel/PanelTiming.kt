package net.oxog.phonebox.deskpanel

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import org.json.JSONObject

/** Test panel measurements. Never log a response, identity, URL, exception or script result. */
internal class PanelTiming {
    private val handler = Handler(Looper.getMainLooper())
    private var due = 0L
    private val beat = object : Runnable {
        override fun run() {
            if (!enabled()) return
            val now = SystemClock.uptimeMillis()
            if (now - due >= 35) Log.w(TAG, "stall atMs=$now lateMs=${now - due}")
            due = now + PERIOD_MS
            handler.postAtTime(this, due)
        }
    }

    fun start() {
        stop()
        if (!enabled()) return
        due = SystemClock.uptimeMillis() + PERIOD_MS
        handler.postAtTime(beat, due)
    }

    fun stop() = handler.removeCallbacks(beat)

    class Sample(val seq: Long, val arrived: Long) {
        fun dispatched(posted: Long): (String?) -> Unit {
            val sent = micros()
            return {
                val done = micros()
                Log.i(TAG, "done seq=$seq queueUs=${sent - posted} jsUs=${done - sent} totalUs=${done - arrived}")
            }
        }
    }

    companion object {
        private const val TAG = "PhoneBoxPerf"
        private const val PERIOD_MS = 50L
        // One short capture after process launch. Resuming or rotating cannot restart it.
        private val expiresMs = SystemClock.elapsedRealtime() + 180_000L
        fun enabled() = SystemClock.elapsedRealtime() < expiresMs
        fun micros() = SystemClock.elapsedRealtimeNanos() / 1000L

        // Called by AgentStream before posting to the UI. pc.seq is the host's sample number.
        fun receive(data: String): Sample? {
            if (!enabled()) return null
            val at = micros()
            val wall = System.currentTimeMillis()
            return try {
                val state = JSONObject(data)
                val seq = state.optJSONObject("pc")?.optLong("seq", -1L) ?: -1L
                val ts = state.optLong("ts", -1L)
                Log.i(TAG, "rx seq=$seq hostMs=$ts wallMs=$wall atUs=$at")
                Sample(seq, at)
            } catch (_: Exception) { null }
        }
    }
}
