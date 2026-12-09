package com.healthfit.android.ui.profile

import android.content.Context
import com.healthfit.core.auth.PersonNamePolicy

/** Apelido digitado no Perfil — usado nas saudações do dashboard / welcome / IAssistente. */
object DisplayNameStore {
    private const val Prefs = "profile_display_name.v1"
    private const val KeyPrefix = "name."

    fun get(context: Context, uid: String, fallback: String = ""): String {
        if (uid.isBlank()) return fallback.trim()
        val saved = prefs(context).getString(KeyPrefix + uid, null)?.trim().orEmpty()
        return saved.ifBlank { fallback.trim() }
    }

    fun set(context: Context, uid: String, name: String) {
        if (uid.isBlank()) return
        val trimmed = name.trim()
        // Vazio limpa o apelido; preenchido só grava se for nome válido.
        if (trimmed.isNotEmpty() && !PersonNamePolicy.isValid(trimmed)) return
        prefs(context).edit().putString(KeyPrefix + uid, trimmed).apply()
    }

    /** Nome para saudação: preferência local → Firebase → e-mail → fallback. */
    fun greetingName(
        context: Context,
        uid: String,
        firebaseDisplayName: String?,
        email: String?,
        fallback: String = "Berg",
    ): String {
        val local = get(context, uid)
        if (local.isNotBlank()) return local
        val firebase = firebaseDisplayName?.trim().orEmpty()
        if (firebase.isNotBlank()) return firebase
        val fromEmail = email?.substringBefore('@')?.trim().orEmpty()
        if (fromEmail.isNotBlank()) return fromEmail
        return fallback
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(Prefs, Context.MODE_PRIVATE)
}
