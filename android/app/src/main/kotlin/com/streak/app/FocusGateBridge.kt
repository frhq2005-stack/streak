package com.streak.app

import android.app.AppOpsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Channel between the Flutter UI and the native focus gate.
 *
 * Only user-visible, user-authorized operations exist here. The PIN is stored
 * as a salted hash in private preferences and is never returned or logged.
 */
object FocusGateBridge {

    const val CHANNEL = "streak/focus_gate"

    fun attach(context: Context, channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            try {
                handle(context, call, result)
            } catch (e: Exception) {
                result.error("focus_gate", e.javaClass.simpleName, null)
            }
        }
    }

    private fun handle(
        context: Context,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "status" -> result.success(status(context))
            "openUsageAccess" -> {
                open(context, Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS), null)
                result.success(true)
            }
            "openOverlay" -> {
                open(
                    context,
                    Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION),
                    Uri.parse("package:${context.packageName}"),
                )
                result.success(true)
            }
            "installedApps" -> result.success(installedApps(context))
            "blocked" -> result.success(FocusGateState.blocked(context).sorted())
            "allowed" -> result.success(FocusGateState.allowed(context).sorted())
            "setBlocked" -> {
                FocusGateState.setBlocked(
                    context,
                    call.argument<List<String>>("packages") ?: emptyList(),
                )
                result.success(true)
            }
            "setAllowed" -> {
                FocusGateState.setAllowed(
                    context,
                    call.argument<List<String>>("packages") ?: emptyList(),
                )
                result.success(true)
            }
            "setPin" -> result.success(
                FocusGateState.setPin(context, call.argument<String>("pin") ?: ""),
            )
            "clearPin" -> {
                FocusGateState.clearPin(context)
                result.success(true)
            }
            "start" -> result.success(start(context, call))
            "stop" -> {
                end(context)
                result.success(true)
            }
            "emergencyUnlock" -> {
                val ok = FocusGateState.checkPin(
                    context,
                    call.argument<String>("pin") ?: "",
                )
                if (ok) end(context)
                result.success(ok)
            }
            else -> result.notImplemented()
        }
    }

    private fun start(context: Context, call: MethodCall): Boolean {
        if (!hasUsageAccess(context)) return false
        if (!FocusGatePolicy.canDrawOverlays(context)) return false
        val blocked = call.argument<List<String>>("blocked") ?: emptyList()
        val allowed = call.argument<List<String>>("allowed") ?: emptyList()
        if (blocked.isEmpty()) return false
        FocusGateState.setBlocked(context, blocked)
        FocusGateState.setAllowed(context, allowed)
        FocusGateState.start(
            context,
            call.argument<String>("habitId") ?: "",
            call.argument<String>("habitName") ?: "",
            call.argument<Number>("endAt")?.toLong() ?: 0L,
        )
        FocusGateService.start(context)
        return true
    }

    private fun end(context: Context) {
        FocusGateState.stop(context)
        context.stopService(Intent(context, FocusGateService::class.java))
    }

    private fun status(context: Context): Map<String, Any> = mapOf(
        "supported" to true,
        "usageAccess" to hasUsageAccess(context),
        "overlay" to FocusGatePolicy.canDrawOverlays(context),
        "running" to FocusGateState.running(context),
        "blocked" to FocusGateState.blocked(context).size,
        "allowed" to FocusGateState.allowed(context).size,
        "habitName" to FocusGateState.habitName(context),
        "habitId" to FocusGateState.habitId(context),
        "endAt" to FocusGateState.endAt(context),
        "hasPin" to FocusGateState.hasPin(context),
        "distractions" to FocusGateState.distractions(context),
    )

    private fun hasUsageAccess(context: Context): Boolean {
        val ops = context.getSystemService(AppOpsManager::class.java) ?: return false
        val mode = ops.checkOpNoThrow(
            AppOpsManager.OPSTR_GET_USAGE_STATS,
            Process.myUid(),
            context.packageName,
        )
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun installedApps(context: Context): List<Map<String, String>> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val essentials = FocusGatePolicy.runtimeEssentials(context)
        val seen = mutableSetOf<String>()
        val apps = mutableListOf<Map<String, String>>()
        for (info in pm.queryIntentActivities(intent, 0)) {
            val packageName = info.activityInfo?.packageName ?: continue
            if (packageName == context.packageName) continue
            if (packageName in essentials) continue
            if (!seen.add(packageName)) continue
            val label = try {
                pm.getApplicationLabel(pm.getApplicationInfo(packageName, 0)).toString()
            } catch (_: PackageManager.NameNotFoundException) {
                packageName
            }
            apps.add(mapOf("package" to packageName, "label" to label))
        }
        apps.sortBy { (it["label"] ?: "").lowercase() }
        return apps
    }

    private fun open(context: Context, intent: Intent, data: Uri?) {
        if (data != null) intent.data = data
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }
}
