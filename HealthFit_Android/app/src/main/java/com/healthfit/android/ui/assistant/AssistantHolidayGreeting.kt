package com.healthfit.android.ui.assistant

import android.content.Context
import java.time.LocalDate

/** Mensagem do IAssistente em 25/12 e 01/01, uma vez por data. */
object AssistantHolidayGreeting {
    private const val PREFS = "assistant.holiday"
    private const val DELIVERED = "lastDeliveredDay"
    private const val PENDING = "pendingMessage"
    private const val PENDING_DAY = "pendingDay"

    fun queueIfNeeded(context: Context, athleteName: String, today: LocalDate = LocalDate.now()) {
        val kind = occasion(today) ?: run {
            clearStale(context, today)
            return
        }
        val day = today.toString()
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getString(DELIVERED, null) == day) return
        if (prefs.getString(PENDING_DAY, null) == day && !prefs.getString(PENDING, "").isNullOrBlank()) {
            return
        }
        val who = athleteName.trim().ifBlank { "você" }
        val text = message(kind, who)
        prefs.edit().putString(PENDING, text).putString(PENDING_DAY, day).apply()
        val body = when (kind) {
            Occasion.Christmas -> "Feliz Natal, $who! Abra o IAssistente — tem uma mensagem especial para você."
            Occasion.NewYear -> "Feliz 2027, $who! O IAssistente deixou um desejo de ano novo para você."
        }
        AssistantNotifications.show(context, 8801, "IAssistente", body)
    }

    fun consumePending(context: Context, today: LocalDate = LocalDate.now()): String? {
        clearStale(context, today)
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getString(PENDING_DAY, null) != today.toString()) return null
        val text = prefs.getString(PENDING, null)?.takeIf { it.isNotBlank() } ?: return null
        prefs.edit()
            .remove(PENDING)
            .remove(PENDING_DAY)
            .putString(DELIVERED, today.toString())
            .apply()
        return text
    }

    private fun clearStale(context: Context, today: LocalDate) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val pendingDay = prefs.getString(PENDING_DAY, null) ?: return
        if (pendingDay != today.toString()) {
            prefs.edit().remove(PENDING).remove(PENDING_DAY).apply()
        }
    }

    private fun occasion(date: LocalDate): Occasion? = when {
        date.monthValue == 12 && date.dayOfMonth == 25 -> Occasion.Christmas
        date.monthValue == 1 && date.dayOfMonth == 1 -> Occasion.NewYear
        else -> null
    }

    private fun message(kind: Occasion, who: String): String = when (kind) {
        Occasion.Christmas -> """
            Feliz Natal, $who!

            Que esta data aqueça o corpo e a mente: o treino de hoje não precisa ser o mais pesado do ano — precisa ser o mais sincero. Cada repetição consciente é um presente que você dá a si mesmo.

            A árvore não cresce puxando os galhos — cresce nutrindo a raiz. Cuide do sono, da água e da recuperação.

            Com carinho,
            IAssistente
        """.trimIndent()
        Occasion.NewYear -> """
            Que você tenha um excelente ano de 2027, $who!

            Vamos evoluir ainda mais juntos: um treino de cada vez, um hábito de cada vez. O novo ano não apaga o que você já construiu; ele convida a continuar com mais consciência.

            Que 2027 seja de foco, recuperação inteligente e alegria no movimento.

            Com carinho,
            IAssistente
        """.trimIndent()
    }

    private enum class Occasion { Christmas, NewYear }
}
