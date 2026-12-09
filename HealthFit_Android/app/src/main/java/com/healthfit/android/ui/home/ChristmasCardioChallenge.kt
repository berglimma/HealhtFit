package com.healthfit.android.ui.home

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CardGiftcard
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.healthfit.android.R
import com.healthfit.designsystem.HealthFitColors
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** Desafio cardio 06–25/12/2026 · 1 cardio/dia (20 dias) · prêmio 30 dias. */
object ChristmasCardioChallenge {
    const val Year = 2026
    const val GoalSessions = 20
    const val RewardDays = 30
    const val BatchId = "desafio-natal-30d-2026"
    private const val Prefs = "xmas.cardio.v1"
    private const val KeyClaimed = "claimed"
    private const val KeyPrizeCode = "prize_code"
    private const val KeyDeviceId = "device_id"

    private val prizePool = listOf(
        "HF-COMPLETE-YSC38P", "HF-COMPLETE-NCW957", "HF-COMPLETE-WUDYN4", "HF-COMPLETE-PM3F8J",
        "HF-COMPLETE-MAQFDC", "HF-COMPLETE-JKVJ23", "HF-COMPLETE-MFY55F", "HF-COMPLETE-29PM2F",
        "HF-COMPLETE-XJSH54", "HF-COMPLETE-KT6PSG", "HF-COMPLETE-R5KEJM", "HF-COMPLETE-JHDT8H",
        "HF-COMPLETE-J7TXPH", "HF-COMPLETE-TASCBD", "HF-COMPLETE-3EJQXM", "HF-COMPLETE-2TXTBQ",
        "HF-COMPLETE-ANS8FE", "HF-COMPLETE-GY23Z5", "HF-COMPLETE-WEW2C7", "HF-COMPLETE-W28PUA",
        "HF-COMPLETE-G8FNEU", "HF-COMPLETE-ADX6XV", "HF-COMPLETE-PUFZAC", "HF-COMPLETE-PTVW3M",
        "HF-COMPLETE-D4EPSG", "HF-COMPLETE-BBG42Q", "HF-COMPLETE-PB9Y5E", "HF-COMPLETE-WHTMSX",
        "HF-COMPLETE-95D2BY", "HF-COMPLETE-BEBCWF", "HF-COMPLETE-DA75VX", "HF-COMPLETE-X5EZT4",
        "HF-COMPLETE-2R7YUP", "HF-COMPLETE-HHP6MM", "HF-COMPLETE-XKFCSW", "HF-COMPLETE-ANR6Y7",
        "HF-COMPLETE-XYWBUA", "HF-COMPLETE-TKH7GG", "HF-COMPLETE-4D5XG4", "HF-COMPLETE-X574J2",
    )

    fun shouldShowCard(today: LocalDate = LocalDate.now()): Boolean {
        if (today.year != Year) return false
        return !today.isBefore(LocalDate.of(Year, 12, 6)) && today.isBefore(LocalDate.of(Year, 12, 26))
    }

    fun progress(context: Context): Int {
        val zone = ZoneId.systemDefault()
        val start = LocalDate.of(Year, 12, 6).atStartOfDay(zone).toInstant().toEpochMilli()
        val end = LocalDate.of(Year, 12, 26).atStartOfDay(zone).toInstant().toEpochMilli()
        return ConstancyStore.loadSessions(context)
            .asSequence()
            .filter { it.endedAtMillis in start until end && isChallengeCardio(it) }
            .map { Instant.ofEpochMilli(it.endedAtMillis).atZone(zone).toLocalDate() }
            .toSet()
            .size
    }

    fun isComplete(context: Context): Boolean = progress(context) >= GoalSessions

    fun hasClaimed(context: Context): Boolean =
        prefs(context).getBoolean(KeyClaimed, false)

    fun prizeCode(context: Context): String? =
        prefs(context).getString(KeyPrizeCode, null)?.takeIf { it.isNotBlank() }

    fun assignPrizeCode(context: Context): String? {
        prizeCode(context)?.let {
            markClaimed(context)
            return it
        }
        if (prizePool.isEmpty()) return null
        val id = deviceKey(context)
        val idx = (id.hashCode().toLong() and 0x7fff_ffffL).toInt() % prizePool.size
        val code = prizePool[idx]
        prefs(context).edit()
            .putString(KeyPrizeCode, code)
            .putBoolean(KeyClaimed, true)
            .apply()
        return code
    }

    fun markClaimed(context: Context) {
        prefs(context).edit().putBoolean(KeyClaimed, true).apply()
    }

    fun isChallengeCardio(session: ConstancySession): Boolean {
        if (session.kind.equals("cardio", ignoreCase = true)) return true
        val title = session.title.lowercase()
        return title.contains("corrida") ||
            title.contains("caminhada") ||
            title.contains("bike") ||
            title.contains("ciclismo") ||
            title.contains("bicicleta") ||
            title.contains("natação") ||
            title.contains("natacao") ||
            title.contains("remo") ||
            title.contains("surf") ||
            title.contains("kite") ||
            title.contains("elíptico") ||
            title.contains("eliptico") ||
            title.contains("esteira") ||
            title.contains("corda") ||
            title.contains("escada") ||
            title.contains("burpee") ||
            title.contains("cardio") ||
            title.contains("hyrox") ||
            title.contains("crossfit") ||
            title.contains("luta")
    }

    private fun deviceKey(context: Context): String {
        val p = prefs(context)
        val existing = p.getString(KeyDeviceId, null)
        if (!existing.isNullOrBlank()) return existing
        val fresh = java.util.UUID.randomUUID().toString()
        p.edit().putString(KeyDeviceId, fresh).apply()
        return fresh
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(Prefs, Context.MODE_PRIVATE)
}

@Composable
fun ChristmasCardioChallengeCard(
    onClaimHint: (code: String?) -> Unit = {},
) {
    val context = LocalContext.current
    val done = ChristmasCardioChallenge.progress(context)
    val goal = ChristmasCardioChallenge.GoalSessions
    val complete = done >= goal
    var claimed by remember { mutableStateOf(ChristmasCardioChallenge.hasClaimed(context)) }
    var showDetails by remember { mutableStateOf(false) }
    var prizeCode by remember { mutableStateOf(ChristmasCardioChallenge.prizeCode(context)) }
    val fraction = (done.toFloat() / goal.toFloat()).coerceIn(0f, 1f)
    val shape = RoundedCornerShape(18.dp)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(HealthFitColors.CardBackground)
            .border(
                width = 1.dp,
                brush = Brush.linearGradient(
                    listOf(
                        Color(0xFFC62828).copy(alpha = 0.55f),
                        Color.White.copy(alpha = 0.22f),
                        Color(0xFF2E7D32).copy(alpha = 0.45f),
                    ),
                ),
                shape = shape,
            )
            .clickable {
                if (complete) {
                    prizeCode = ChristmasCardioChallenge.assignPrizeCode(context)
                    claimed = true
                }
                showDetails = true
            },
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(148.dp),
        ) {
            Image(
                painter = painterResource(R.drawable.christmascardioclimate),
                contentDescription = null,
                modifier = Modifier.fillMaxSize(),
                contentScale = ContentScale.Crop,
            )
            Box(
                Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            listOf(
                                Color.Black.copy(alpha = 0.05f),
                                Color.Black.copy(alpha = 0.55f),
                                Color.Black.copy(alpha = 0.82f),
                            ),
                        ),
                    ),
            )
            Column(
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .padding(14.dp),
            ) {
                Text(
                    "DESAFIO DE NATAL",
                    color = Color.White.copy(alpha = 0.85f),
                    fontWeight = FontWeight.Bold,
                    fontSize = 11.sp,
                    style = TextStyle(letterSpacing = 1.1.sp),
                )
                Text(
                    "Cardio até o Natal",
                    color = Color.White,
                    fontWeight = FontWeight.Bold,
                    fontSize = 20.sp,
                )
                Text(
                    "1 cardio por dia · 06 → 25/12 · toque para regras",
                    color = Color.White.copy(alpha = 0.88f),
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 12.sp,
                )
            }
        }

        Column(Modifier.padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "${done.coerceAtMost(goal)}/$goal dias",
                    color = if (complete) HealthFitColors.Accent else Color.White,
                    fontWeight = FontWeight.Bold,
                    fontSize = 18.sp,
                )
                Spacer(Modifier.weight(1f))
                Text(
                    when {
                        complete && claimed -> "Voucher pronto"
                        complete -> "Toque p/ receber"
                        else -> "Toque p/ ver regras"
                    },
                    color = Color(0xFF8E989F),
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 12.sp,
                )
            }
            Spacer(Modifier.height(12.dp))
            LinearProgressIndicator(
                progress = { fraction },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(6.dp)
                    .clip(RoundedCornerShape(99.dp)),
                color = HealthFitColors.Accent,
                trackColor = Color.White.copy(alpha = 0.12f),
            )
            Spacer(Modifier.height(10.dp))
            Text(
                statusCopy(done, goal, complete),
                color = Color(0xFFB7C0C8),
                fontSize = 13.sp,
            )
        }
    }

    if (showDetails) {
        ChristmasRulesDialog(
            done = done,
            goal = goal,
            complete = complete,
            prizeCode = prizeCode,
            onDismiss = { showDetails = false },
            onCopy = { code ->
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("voucher", code))
                onClaimHint(code)
            },
        )
    }
}

@Composable
private fun ChristmasRulesDialog(
    done: Int,
    goal: Int,
    complete: Boolean,
    prizeCode: String?,
    onDismiss: () -> Unit,
    onCopy: (String) -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("Fechar") }
        },
        title = {
            Text(
                if (complete) "Presente liberado" else "Regras do desafio",
                fontWeight = FontWeight.Bold,
            )
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Text(
                    "Progresso: ${done.coerceAtMost(goal)}/$goal dias de cardio",
                    color = HealthFitColors.Accent,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 13.sp,
                )
                Spacer(Modifier.height(10.dp))
                RuleLine("1", "Faça 1 sessão de cardio por dia de 06/12 a 25/12 (20 dias).")
                RuleLine("2", "Contam: corrida, caminhada, bike, natação, remo, luta e outros cardios.")
                RuleLine("3", "Só 1 dia conta por data.")
                RuleLine("4", "Ao concluir, toque no card e receba voucher de ${ChristmasCardioChallenge.RewardDays} dias grátis Completo.")
                RuleLine("5", "Digite o voucher em Assinaturas / código de cortesia.")
                if (complete && !prizeCode.isNullOrBlank()) {
                    Spacer(Modifier.height(12.dp))
                    Text("Seu voucher", fontWeight = FontWeight.Bold)
                    Text(
                        prizeCode,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.Bold,
                        color = HealthFitColors.Accent,
                        fontSize = 16.sp,
                        modifier = Modifier.padding(top = 6.dp, bottom = 8.dp),
                    )
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(HealthFitColors.Accent)
                            .clickable { onCopy(prizeCode) }
                            .padding(vertical = 12.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Filled.CardGiftcard,
                            contentDescription = null,
                            tint = Color.Black,
                            modifier = Modifier.size(18.dp),
                        )
                        Text(
                            "Copiar para digitar em Assinaturas",
                            color = Color.Black,
                            fontWeight = FontWeight.Bold,
                            fontSize = 13.sp,
                            modifier = Modifier.padding(start = 8.dp),
                        )
                    }
                }
            }
        },
    )
}

@Composable
private fun RuleLine(number: String, text: String) {
    Row(Modifier.padding(bottom = 8.dp), verticalAlignment = Alignment.Top) {
        Text(
            number,
            color = Color.Black,
            fontWeight = FontWeight.Bold,
            fontSize = 11.sp,
            modifier = Modifier
                .size(22.dp)
                .clip(CircleShape)
                .background(HealthFitColors.Accent)
                .padding(4.dp),
        )
        Text(
            text,
            color = Color(0xFFB7C0C8),
            fontSize = 13.sp,
            modifier = Modifier.padding(start = 8.dp),
        )
    }
}

private fun statusCopy(done: Int, goal: Int, complete: Boolean): String {
    if (complete) {
        return "Desafio concluído! Toque no card para receber o voucher de ${ChristmasCardioChallenge.RewardDays} dias grátis e digitar em Assinaturas."
    }
    val left = (goal - done).coerceAtLeast(0)
    return if (left == 1) {
        "Falta 1 dia de cardio. Ao concluir, você recebe 30 dias grátis no app."
    } else {
        "Faltam $left dias de cardio até 25/12. Ao concluir o desafio, você recebe um voucher de 30 dias grátis."
    }
}
