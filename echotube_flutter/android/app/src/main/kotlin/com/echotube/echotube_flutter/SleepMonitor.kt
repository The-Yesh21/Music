package com.echotube.echotube_flutter

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.concurrent.TimeUnit

object SleepMonitor : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private const val METHOD_CHANNEL = "com.echotube.app/sleep_monitor"
    private const val EVENT_CHANNEL = "com.echotube.app/sleep_monitor/events"

    private val mainHandler = Handler(Looper.getMainLooper())
    private var appContext: Context? = null
    private var eventSink: EventChannel.EventSink? = null
    private var receiverRegistered = false

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            val eventName = when (action) {
                Intent.ACTION_SCREEN_OFF -> "screen_off"
                Intent.ACTION_SCREEN_ON -> "screen_on"
                Intent.ACTION_USER_PRESENT -> "user_present"
                else -> return
            }
            val interactive = isScreenInteractive()
            val payload = mapOf<String, Any>(
                "event" to eventName,
                "timestampMs" to System.currentTimeMillis(),
                "isInteractive" to interactive,
            )
            mainHandler.post {
                eventSink?.success(payload)
            }
        }
    }

    fun attach(context: Context, flutterEngine: FlutterEngine) {
        appContext = context.applicationContext
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler(this)
        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasUsageAccess" -> result.success(hasUsageAccess())
            "openUsageAccessSettings" -> result.success(openUsageAccessSettings())
            "isScreenInteractive" -> result.success(isScreenInteractive())
            "getSleepWindow" -> {
                val days = (call.argument<Number>("days")?.toInt() ?: 14).coerceIn(3, 30)
                Thread {
                    val window = computeSleepWindow(days)
                    mainHandler.post { result.success(window) }
                }.start()
            }
            "startMonitoring" -> {
                registerReceiverIfNeeded()
                result.success(true)
            }
            "stopMonitoring" -> {
                unregisterReceiverIfNeeded()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        registerReceiverIfNeeded()
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun registerReceiverIfNeeded() {
        val ctx = appContext ?: return
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ctx.registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                ctx.registerReceiver(screenReceiver, filter)
            }
            receiverRegistered = true
        } catch (_: Throwable) {
            receiverRegistered = false
        }
    }

    private fun unregisterReceiverIfNeeded() {
        val ctx = appContext ?: return
        if (!receiverRegistered) return
        try {
            ctx.unregisterReceiver(screenReceiver)
        } catch (_: IllegalArgumentException) {
            // Already unregistered.
        } finally {
            receiverRegistered = false
        }
    }

    private fun isScreenInteractive(): Boolean {
        val ctx = appContext ?: return true
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return true
        return pm.isInteractive
    }

    private fun hasUsageAccess(): Boolean {
        val ctx = appContext ?: return false
        val appOps = ctx.getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager ?: return false
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                ctx.packageName,
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                ctx.packageName,
            )
        }
        if (mode == AppOpsManager.MODE_ALLOWED) return true
        if (mode == AppOpsManager.MODE_DEFAULT) {
            return ctx.checkCallingOrSelfPermission(
                android.Manifest.permission.PACKAGE_USAGE_STATS,
            ) == PackageManager.PERMISSION_GRANTED
        }
        return false
    }

    private fun openUsageAccessSettings(): Boolean {
        val ctx = appContext ?: return false
        val pkgIntent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
            data = Uri.fromParts("package", ctx.packageName, null)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (pkgIntent.resolveActivity(ctx.packageManager) != null) {
            return try {
                ctx.startActivity(pkgIntent)
                true
            } catch (_: Throwable) {
                startGenericUsageSettings(ctx)
            }
        }
        return startGenericUsageSettings(ctx)
    }

    private fun startGenericUsageSettings(ctx: Context): Boolean {
        val fallback = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            ctx.startActivity(fallback)
            true
        } catch (_: Throwable) {
            false
        }
    }

    /**
     * Infers the user's typical bedtime and wake window by finding the longest
     * overnight screen-off gap (between 18:00 and 14:00 next day, >= 3 hours)
     * for each day in UsageEvents history.
     */
    private fun computeSleepWindow(days: Int): Map<String, Any?> {
        val ctx = appContext ?: return mapOf(
            "hasAccess" to false,
            "startMinutes" to null,
            "endMinutes" to null,
            "sampleNights" to 0,
        )
        if (!hasUsageAccess()) {
            return mapOf(
                "hasAccess" to false,
                "startMinutes" to null,
                "endMinutes" to null,
                "sampleNights" to 0,
            )
        }

        val usm = ctx.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            ?: return mapOf(
                "hasAccess" to true,
                "startMinutes" to null,
                "endMinutes" to null,
                "sampleNights" to 0,
            )

        val now = System.currentTimeMillis()
        val start = now - TimeUnit.DAYS.toMillis(days.toLong())
        val usageEvents = try {
            usm.queryEvents(start, now)
        } catch (_: SecurityException) {
            return mapOf(
                "hasAccess" to false,
                "startMinutes" to null,
                "endMinutes" to null,
                "sampleNights" to 0,
            )
        }

        val event = UsageEvents.Event()
        var lastOffTs: Long? = null
        // Map nightKey (yyyy*1000 + dayOfYear of sleep start day) -> longest gap (duration, startTs, endTs)
        val longestNightGap = mutableMapOf<Int, Triple<Long, Long, Long>>()
        val minGapMs = TimeUnit.HOURS.toMillis(3)
        val maxGapMs = TimeUnit.HOURS.toMillis(14)

        while (usageEvents.hasNextEvent()) {
            usageEvents.getNextEvent(event)
            when (event.eventType) {
                UsageEvents.Event.SCREEN_NON_INTERACTIVE -> {
                    if (lastOffTs == null) {
                        lastOffTs = event.timeStamp
                    }
                }
                UsageEvents.Event.SCREEN_INTERACTIVE,
                UsageEvents.Event.KEYGUARD_HIDDEN -> {
                    val offTs = lastOffTs ?: continue
                    val onTs = event.timeStamp
                    val gapMs = onTs - offTs
                    if (gapMs in minGapMs..maxGapMs) {
                        val offCal = Calendar.getInstance().apply { timeInMillis = offTs }
                        val onCal = Calendar.getInstance().apply { timeInMillis = onTs }
                        val offHour = offCal.get(Calendar.HOUR_OF_DAY)
                        val onHour = onCal.get(Calendar.HOUR_OF_DAY)
                        val looksOvernight = (offHour >= 18 || offHour <= 5) && (onHour in 3..14)
                        if (looksOvernight) {
                            // Attribute early-morning sleep starts (00:00..05:59) to previous night.
                            if (offHour <= 5) {
                                offCal.add(Calendar.DAY_OF_YEAR, -1)
                            }
                            val nightKey = offCal.get(Calendar.YEAR) * 1000 +
                                offCal.get(Calendar.DAY_OF_YEAR)
                            val prev = longestNightGap[nightKey]
                            if (prev == null || gapMs > prev.first) {
                                longestNightGap[nightKey] = Triple(gapMs, offTs, onTs)
                            }
                        }
                    }
                    lastOffTs = null
                }
            }
        }

        if (longestNightGap.isEmpty()) {
            return mapOf(
                "hasAccess" to true,
                "startMinutes" to null,
                "endMinutes" to null,
                "sampleNights" to 0,
            )
        }

        // Convert bedtime to minutes anchored relative to 18:00 (so 22:30 -> 270, 01:00 -> 420)
        // for accurate median calculation across midnight.
        val bedtimeOffsets = mutableListOf<Int>()
        val wakeMinutes = mutableListOf<Int>()
        val cal = Calendar.getInstance()

        for ((_, startTs, endTs) in longestNightGap.values) {
            cal.timeInMillis = startTs
            val bedMin = cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
            val shifted = if (bedMin >= 18 * 60) bedMin - 18 * 60 else bedMin + 6 * 60
            bedtimeOffsets.add(shifted)

            cal.timeInMillis = endTs
            wakeMinutes.add(cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE))
        }

        bedtimeOffsets.sort()
        wakeMinutes.sort()

        val medianShiftedBed = bedtimeOffsets[bedtimeOffsets.size / 2]
        val startMinutes = (medianShiftedBed + 18 * 60) % (24 * 60)
        val endMinutes = wakeMinutes[wakeMinutes.size / 2] % (24 * 60)

        return mapOf(
            "hasAccess" to true,
            "startMinutes" to startMinutes,
            "endMinutes" to endMinutes,
            "sampleNights" to longestNightGap.size,
        )
    }
}
