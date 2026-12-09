package com.healthfit.android.ui.home

import java.time.LocalDate

/** Temporada natalina: 30/11 → 06/01. */
object HolidayTheme {
    fun isActive(date: LocalDate = LocalDate.now()): Boolean {
        val month = date.monthValue
        val day = date.dayOfMonth
        if (month == 11 && day >= 30) return true
        if (month == 12) return true
        if (month == 1 && day <= 6) return true
        return false
    }

    fun isChristmasDay(date: LocalDate = LocalDate.now()): Boolean =
        date.monthValue == 12 && date.dayOfMonth == 25
}
