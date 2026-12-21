package com.streak.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Visible, reversible focus gate.
 *
 * Android has no API that says "the foreground app changed". While a session
 * runs this service polls usage events, and when a blocked app comes forward
 * it puts a full-screen overlay above it. The overlay can be dismissed by
 * leaving the app, or by the person's own PIN. The ongoing notification can
 * also end the session. Best effort by design.
 */
class FocusGateService : Service() {

    companion object {
        const val ACTION_START = "com.streak.app.FOCUS_GATE_START"
        const val ACTION_STOP = "com.streak.app.FOCUS_GATE_STOP"
        private const val CHANNEL_ID = "focus_gate"
        private const val NOTIFICATION_ID = 0x1F0C
        private const val END_REQUEST = 41

        fun start(context: Context) {
            ContextCompat.startForegroundService(
                context,
                Intent(context, FocusGateService::class.java).setAction(ACTION_START),
            )
        }

        fun stop(context: Context) {
            context.startService(
                Intent(context, FocusGateService::class.java).setAction(ACTION_STOP),
            )
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var overlay: View? = null
    private var remainingView: TextView? = null
    private var overlayPackage = ""
    private var pinAttempts = 0
    private var pinLockedUntil = 0L

    private val tick = object : Runnable {
        override fun run() {
            try {
                checkForeground()
            } catch (_: Exception) {
            }
            handler.postDelayed(this, 1000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            endSession()
            return START_NOT_STICKY
        }
        if (!FocusGateState.running(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        enterForeground()
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(tick)
        hideOverlay()
        super.onDestroy()
    }

    private fun checkForeground() {
        val endAt = FocusGateState.endAt(this)
        if (!FocusGateState.running(this) ||
            (endAt > 0 && System.currentTimeMillis() >= endAt)
        ) {
            endSession()
            return
        }
        val foreground = foregroundPackage()
        val blocked = FocusGatePolicy.isBlocked(
            foreground,
            FocusGateState.blocked(this),
            FocusGateState.allowed(this),
            FocusGatePolicy.runtimeEssentials(this),
        )
        if (blocked) {
            if (overlayPackage != foreground) {
                FocusGateState.noteDistraction(this)
                showOverlay(foreground)
            } else {
                updateRemaining()
            }
        } else {
            hideOverlay()
        }
    }

    private fun foregroundPackage(): String {
        val usage = getSystemService(UsageStatsManager::class.java) ?: return ""
        val now = System.currentTimeMillis()
        val events = usage.queryEvents(now - 6000, now) ?: return ""
        val event = UsageEvents.Event()
        var last = ""
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            if (event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND) {
                last = event.packageName ?: ""
            }
        }
        return last
    }

    private fun enterForeground() {
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Focus gate",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setShowBadge(false)
                    setSound(null, null)
                },
            )
        }
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this,
            END_REQUEST,
            Intent(this, FocusGateService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val endAt = FocusGateState.endAt(this)
        val left = FocusGatePolicy.remainingText(endAt)
        val habit = FocusGateState.habitName(this)
        val blocked = FocusGateState.blocked(this).size
        val body = buildString {
            if (habit.isNotEmpty()) append(habit)
            if (left.isNotEmpty()) {
                if (isNotEmpty()) append(" · ")
                append(left)
            }
            if (isNotEmpty()) append(" · ")
            append("$blocked apps blocked")
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setContentTitle("Focus gate is on")
            .setContentText(body)
            .setContentIntent(open)
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, "End", stop)
            .build()
    }

    private fun showOverlay(packageName: String) {
        hideOverlay()
        if (!FocusGatePolicy.canDrawOverlays(this)) return
        val manager = getSystemService(WindowManager::class.java) ?: return
        overlayPackage = packageName
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(56, 56, 56, 56)
            setBackgroundColor(Color.parseColor("#F20B0B0D"))
        }
        val title = TextView(this).apply {
            text = "${labelOf(packageName)} is blocked"
            textSize = 26f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        remainingView = TextView(this).apply {
            textSize = 16f
            setTextColor(Color.parseColor("#B8FFFFFF"))
            gravity = Gravity.CENTER
            setPadding(0, 20, 0, 36)
        }
        val habit = FocusGateState.habitName(this)
        val habitView = TextView(this).apply {
            text = if (habit.isEmpty()) "Finish your habit first." else "Finish “$habit” first."
            textSize = 18f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
        }
        val back = Button(this).apply {
            text = "Back to focus"
            setOnClickListener {
                hideOverlay()
                goHome()
            }
        }
        val unlock = Button(this).apply {
            text = "Emergency unlock"
            setOnClickListener { showPinEntry(root) }
        }
        root.addView(title)
        root.addView(remainingView)
        root.addView(habitView)
        root.addView(back)
        if (FocusGateState.hasPin(this)) root.addView(unlock)
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
        }
        try {
            manager.addView(root, params)
            overlay = root
            updateRemaining()
        } catch (_: Exception) {
            overlay = null
        }
    }

    private fun updateRemaining() {
        val view = remainingView ?: return
        val left = FocusGatePolicy.remainingText(FocusGateState.endAt(this))
        view.text = left
        view.visibility = if (left.isEmpty()) View.GONE else View.VISIBLE
    }

    private fun showPinEntry(root: LinearLayout) {
        if (pinAttempts < 0) return
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        val field = EditText(this).apply {
            hint = "PIN"
            inputType = InputType.TYPE_CLASS_NUMBER or
                InputType.TYPE_NUMBER_VARIATION_PASSWORD
            isEnabled = System.currentTimeMillis() >= pinLockedUntil
        }
        val confirm = Button(this).apply {
            text = "Unlock"
            setOnClickListener {
                if (System.currentTimeMillis() < pinLockedUntil) {
                    field.error = "Wait a moment"
                    return@setOnClickListener
                }
                if (FocusGateState.checkPin(this@FocusGateService, field.text.toString())) {
                    endSession()
                } else {
                    pinAttempts++
                    field.error = "Wrong PIN"
                    if (pinAttempts >= 5) {
                        pinAttempts = 0
                        pinLockedUntil = System.currentTimeMillis() + 30_000
                        field.isEnabled = false
                        setText("Wait 30s")
                    }
                }
            }
        }
        row.addView(field)
        row.addView(confirm)
        root.addView(row)
        field.requestFocus()
    }

    private fun hideOverlay() {
        val view = overlay ?: return
        overlay = null
        overlayPackage = ""
        remainingView = null
        try {
            getSystemService(WindowManager::class.java)?.removeViewImmediate(view)
        } catch (_: Exception) {
        }
    }

    private fun goHome() {
        try {
            startActivity(
                Intent(Intent.ACTION_MAIN)
                    .addCategory(Intent.CATEGORY_HOME)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (_: Exception) {
        }
    }

    private fun endSession() {
        handler.removeCallbacks(tick)
        hideOverlay()
        FocusGateState.stop(this)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun labelOf(packageName: String): String = try {
        val info = packageManager.getApplicationInfo(packageName, 0)
        packageManager.getApplicationLabel(info).toString()
    } catch (_: PackageManager.NameNotFoundException) {
        packageName
    }
}
