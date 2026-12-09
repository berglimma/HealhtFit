package com.healthfit.android.ui.home

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlin.math.roundToInt

/** Sono e água do dia, compartilhados entre o início e o perfil. */
class DailyWellness {
    /** Valor exibido no slider; só conta como “registrado” após o usuário ajustar. */
    var sleepHours by mutableFloatStateOf(7f)
        private set

    var waterMl by mutableIntStateOf(0)
        private set

    var weightKg by mutableStateOf("94.7")

    /** Início do acompanhamento neste aparelho (âncora para ícone vermelho). */
    val trackingStartedAtMs: Long = System.currentTimeMillis()

    private var sleepLoggedToday by mutableStateOf(false)
    private var lastUpdateAtMs by mutableLongStateOf(0L)

    val weight: Float
        get() = weightKg.toFloatOrNull()?.takeIf { it in 30f..250f } ?: 94.7f

    val goalMl: Int
        get() = (weight * 35f).roundToInt().coerceAtLeast(500)

    val hasLoggedSleepToday: Boolean
        get() = sleepLoggedToday

    val hasLoggedWaterToday: Boolean
        get() = waterMl > 0

    fun updateSleepHours(hours: Float) {
        sleepHours = hours.coerceIn(0f, 14f)
        sleepLoggedToday = true
        touch()
    }

    fun addWater(amount: Int) {
        waterMl = (waterMl + amount).coerceAtLeast(0)
        touch()
    }

    fun healthIconStatus(nowMs: Long = System.currentTimeMillis()): WellnessHealthIconStatus =
        WellnessHealthIcon.status(
            hasLoggedSleepToday = hasLoggedSleepToday,
            hasLoggedWaterToday = hasLoggedWaterToday,
            lastUpdateAtMs = lastUpdateAtMs.takeIf { it > 0L },
            trackingStartedAtMs = trackingStartedAtMs,
            nowMs = nowMs,
        )

    fun healthIconDetailMessage(nowMs: Long = System.currentTimeMillis()): String {
        val status = healthIconStatus(nowMs)
        return WellnessHealthIcon.detailMessage(status, hasLoggedSleepToday, hasLoggedWaterToday)
    }

    private fun touch() {
        lastUpdateAtMs = System.currentTimeMillis()
    }
}
