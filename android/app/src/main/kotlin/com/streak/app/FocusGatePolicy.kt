package com.streak.app

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import java.security.MessageDigest
import java.security.SecureRandom

/**
 * Pure rules for the focus gate. It is kept free of Android state so the
 * allowlist behaviour can be read and reasoned about in one place.
 */
object FocusGatePolicy {

    const val SELF_PACKAGE = "com.streak.app"

    /** Apps that must always stay reachable: the person can never be trapped. */
    val essentialPackages = setOf(
        "android",
        "com.android.settings",
        "com.android.systemui",
        "com.android.emergency",
        "com.android.permissioncontroller",
        "com.google.android.permissioncontroller",
        "com.android.phone",
        "com.android.dialer",
        "com.google.android.dialer",
        "com.android.server.telecom",
    )

    fun isBlocked(
        foreground: String?,
        blocked: Set<String>,
        allowed: Set<String>,
        essentials: Set<String> = essentialPackages,
    ): Boolean {
        if (foreground.isNullOrEmpty()) return false
        if (foreground == SELF_PACKAGE) return false
        if (foreground in essentials || foreground in allowed) return false
        return foreground in blocked
    }

    fun hashPin(pin: String, salt: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val bytes = digest.digest("$salt:$pin".toByteArray(Charsets.UTF_8))
        return bytes.joinToString("") { "%02x".format(it) }
    }

    fun newSalt(): String {
        val bytes = ByteArray(16)
        SecureRandom().nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it) }
    }

    fun remainingText(endAt: Long, now: Long = System.currentTimeMillis()): String {
        if (endAt <= 0) return ""
        val left = (endAt - now).coerceAtLeast(0)
        val minutes = left / 60000
        val seconds = (left % 60000) / 1000
        return "$minutes:${seconds.toString().padStart(2, '0')} left"
    }

    /** Launcher, dialer and the active keyboard are resolved at runtime. */
    fun runtimeEssentials(context: Context): Set<String> {
        val result = essentialPackages.toMutableSet()
        val pm = context.packageManager
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        pm.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)
            ?.activityInfo?.packageName?.let(result::add)
        val dial = Intent(Intent.ACTION_DIAL)
        pm.resolveActivity(dial, PackageManager.MATCH_DEFAULT_ONLY)
            ?.activityInfo?.packageName?.let(result::add)
        val ime = context.getSystemService(InputMethodManager::class.java)
        ime?.enabledInputMethodList?.forEach { result.add(it.packageName) }
        return result
    }

    fun canDrawOverlays(context: Context): Boolean = Settings.canDrawOverlays(context)
}
