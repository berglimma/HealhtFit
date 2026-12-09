package com.healthfit.android.ui.home

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Gorro de Papai Noel (paridade iOS CalendarSantaHatBadge / AppIconChristmas). */
@Composable
fun SantaHatBadge(
    modifier: Modifier = Modifier,
    size: Dp = 22.dp,
) {
    Canvas(modifier.size(size)) {
        val w = this.size.width
        val h = this.size.height
        val red = Color(0xFFE23B3B)
        val white = Color(0xFFF7F7F7)

        // Corpo do gorro (triângulo)
        val hat = Path().apply {
            moveTo(w * 0.08f, h * 0.78f)
            lineTo(w * 0.92f, h * 0.78f)
            lineTo(w * 0.62f, h * 0.08f)
            close()
        }
        drawPath(hat, red)

        // Pompon
        drawCircle(
            color = white,
            radius = w * 0.16f,
            center = Offset(w * 0.62f, h * 0.10f),
        )

        // Faixa branca na base
        drawRoundRect(
            color = white,
            topLeft = Offset(w * 0.04f, h * 0.72f),
            size = Size(w * 0.92f, h * 0.22f),
            cornerRadius = CornerRadius(w * 0.12f, w * 0.12f),
        )
    }
}
