package com.streak.app

import android.content.Context

/**
 * Device-local focus-gate state. The PIN hash, salt and rules live only in
 * this app's private preferences and are deliberately outside every backup or
 * sync operation.
 */
object FocusGateState {

    private const val PREFS = "FocusGate"
    private const val KEY_BLOCKED = "blocked"
    private const val KEY_ALLOWED = "allowed"
    private const val KEY_HABIT = "habitName"
    private const val KEY_HABIT_ID = "habitId"
    private const val KEY_END = "endAt"
    private const val KEY_RUNNING = "running"
    private const val KEY_PIN_HASH = "pinHash"
    private const val PIN_SALT = "pinSalt"
    private const val KEY_DISTRACTIONS = "distractions"

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun blocked(context: Context): Set<String> =
        prefs(context).getStringSet(KEY_BLOCKED, emptySet())?.toSet() ?: emptySet()

    fun setBlocked(context: Context, packages: Collection<String>) {
        prefs(context).edit().putStringSet(KEY_BLOCKED, packages.toSet()).apply()
    }

    fun allowed(context: Context): Set<String> =
        prefs(context).getStringSet(KEY_ALLOWED, emptySet())?.toSet() ?: emptySet()

    fun setAllowed(context: Context, packages: Collection<String>) {
        prefs(context).edit().putStringSet(KEY_ALLOWED, packages.toSet()).apply()
    }

    fun habitName(context: Context): String =
        prefs(context).getString(KEY_HABIT, "") ?: ""

    fun habitId(context: Context): String =
        prefs(context).getString(KEY_HABIT_ID, "") ?: ""

    fun endAt(context: Context): Long = prefs(context).getLong(KEY_END, 0L)

    fun running(context: Context): Boolean =
        prefs(context).getBoolean(KEY_RUNNING, false)

    fun distractions(context: Context): Int =
        prefs(context).getInt(KEY_DISTRACTIONS, 0)

    fun noteDistraction(context: Context) {
        val next = distractions(context) + 1
        prefs(context).edit().putInt(KEY_DISTRACTIONS, next).apply()
    }

    fun start(context: Context, habitId: String, habitName: String, endAt: Long) {
        prefs(context).edit()
            .putString(KEY_HABIT_ID, habitId)
            .putString(KEY_HABIT, habitName)
            .putLong(KEY_END, endAt)
            .putBoolean(KEY_RUNNING, true)
            .putInt(KEY_DISTRACTIONS, 0)
            .apply()
    }

    fun stop(context: Context) {
        prefs(context).edit()
            .putBoolean(KEY_RUNNING, false)
            .putLong(KEY_END, 0L)
            .apply()
    }

    fun hasPin(context: Context): Boolean =
        (prefs(context).getString(KEY_PIN_HASH, "") ?: "").isNotEmpty()

    fun setPin(context: Context, pin: String): Boolean {
        if (pin.length !in 4..8 || pin.any { !it.isDigit() }) return false
        val salt = FocusGatePolicy.newSalt()
        prefs(context).edit()
            .putString(KEY_PIN_HASH, FocusGatePolicy.hashPin(pin, salt))
            .putString(PIN_SALT, salt)
            .apply()
        return true
    }

    fun checkPin(context: Context, pin: String): Boolean {
        val stored = prefs(context).getString(KEY_PIN_HASH, "") ?: ""
        val salt = prefs(context).getString(PIN_SALT, "") ?: ""
        if (stored.isEmpty() || salt.isEmpty()) return false
        return stored == FocusGatePolicy.hashPin(pin, salt)
    }

    fun clearPin(context: Context) {
        prefs(context).edit().remove(KEY_PIN_HASH).remove(PIN_SALT).apply()
    }
}
