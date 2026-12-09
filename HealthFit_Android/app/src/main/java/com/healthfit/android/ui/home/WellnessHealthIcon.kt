package com.healthfit.android.ui.home

import androidx.compose.ui.graphics.Color
import com.healthfit.designsystem.HealthFitColors

/** Paridade iOS WellnessHealthIconStatus — verde / amarelo / vermelho. */
enum class WellnessHealthIconStatus {
    Green,
    Yellow,
    Red,
    ;

    val title: String
        get() = when (this) {
            Green -> "Ícone saudável"
            Yellow -> "Ícone amarelo — atualize hoje"
            Red -> "Ícone vermelho — 24h sem atualizar"
        }

    val message: String
        get() = when (this) {
            Green -> "Parabéns, mantenha o foco em sua saúde"
            Yellow -> "Atualize água e sono durante o dia para manter o ícone verde."
            Red -> "Passou mais de 24 horas sem atualizar água e sono. Registre agora em Sono e Hidratação."
        }

    val glowColor: Color
        get() = when (this) {
            Green -> HealthFitColors.Accent
            Yellow -> Color(0xFFFFD60A)
            Red -> Color(0xFFFF3B30)
        }
}

object WellnessHealthIcon {
    const val StaleThresholdMs: Long = 24L * 60L * 60L * 1000L

    fun status(
        hasLoggedSleepToday: Boolean,
        hasLoggedWaterToday: Boolean,
        lastUpdateAtMs: Long?,
        trackingStartedAtMs: Long?,
        nowMs: Long = System.currentTimeMillis(),
    ): WellnessHealthIconStatus {
        val anchor = lastUpdateAtMs ?: trackingStartedAtMs
        if (anchor != null && nowMs - anchor >= StaleThresholdMs) {
            return WellnessHealthIconStatus.Red
        }
        if (hasLoggedSleepToday && hasLoggedWaterToday) {
            return WellnessHealthIconStatus.Green
        }
        return WellnessHealthIconStatus.Yellow
    }

    fun detailMessage(
        status: WellnessHealthIconStatus,
        hasLoggedSleepToday: Boolean,
        hasLoggedWaterToday: Boolean,
    ): String = when (status) {
        WellnessHealthIconStatus.Green -> status.message
        WellnessHealthIconStatus.Red -> buildString {
            append(status.message)
            if (!hasLoggedSleepToday) append(" Sono de hoje ainda não registrado.")
            if (!hasLoggedWaterToday) append(" Água de hoje ainda não registrada.")
        }
        WellnessHealthIconStatus.Yellow -> {
            val reasons = buildList {
                if (!hasLoggedSleepToday) add("sono")
                if (!hasLoggedWaterToday) add("água")
            }
            if (reasons.isEmpty()) status.message
            else "Ícone amarelo porque você ainda não atualizou ${reasons.joinToString(" e ")} hoje. Registre em Sono e Hidratação."
        }
    }
}
