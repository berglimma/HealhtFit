package com.healthfit.android.ui.home

import android.content.Context
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Chat
import androidx.compose.material.icons.filled.FitnessCenter
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Restaurant
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.healthfit.designsystem.HealthFitColors
import kotlinx.coroutines.delay
import kotlin.math.min

data class AppTourStep(
    val route: String,
    val title: String,
    val summary: String,
    val tips: List<String>,
    val icon: ImageVector,
)

object AppTourSteps {
    val all = listOf(
        AppTourStep(
            route = "home",
            title = "Início",
            summary = "Painel do dia e calendário de constância — tudo começa nesta aba.",
            tips = listOf(
                "Caminho: aba Início (ícone da casa na barra inferior)",
                "Calendário de constância: role o Início e acompanhe treinos, descanso e sequência",
                "Cards de sono, água e bem-estar ficam no topo do painel",
                "Desafios e atalhos do dia também abrem a partir destes cards",
            ),
            icon = Icons.Filled.Home,
        ),
        AppTourStep(
            route = "home",
            title = "HealthFit Pulse",
            summary = "Rede social fitness do app: feed, stories, cards e pessoas.",
            tips = listOf(
                "Caminho: Início → toque no card HealthFit Pulse (topo do dashboard)",
                "No Feed: veja posts e stories de atletas (cards ficam ativos por 24h)",
                "Crie um post com foto pelo botão + no Pulse",
                "Aba Pessoas: busque e siga atletas e profissionais",
                "Depois de um treino, no resumo você também pode publicar no Pulse",
                "Comunidades e desafios do dia aparecem dentro do Pulse",
            ),
            icon = Icons.Filled.Bolt,
        ),
        AppTourStep(
            route = "workouts",
            title = "Treinos",
            summary = "Musculação, cardio outdoor, meditação, fotos e Flyover 3D.",
            tips = listOf(
                "Caminho: aba Treinos na barra inferior",
                "Meditação e Foco em Estudo: na lista de modalidades, abra Meditação",
                "Cardio outdoor (corrida, bike, etc.): GPS ao vivo + heatmap",
                "No resumo do cardio: Fotos do treino e Flyover 3D do percurso",
                "Flyover: Resumo → Ver Flyover — ideal para Stories e WhatsApp",
                "Fichas de musculação: toque no exercício para o guia passo a passo",
            ),
            icon = Icons.Filled.FitnessCenter,
        ),
        AppTourStep(
            route = "nutrition",
            title = "Nutrição",
            summary = "Dieta, anamnese e lista de compras gerada a partir do cardápio.",
            tips = listOf(
                "Caminho: aba Nutrição na barra inferior",
                "Segmentos no topo: Plano · Cardápio · Suplementos · Análise · Acompanhar",
                "Anamnese: Nutrição → Acompanhar → Anamnese completa (questionários e metas)",
                "Com nutricionista no HealthFit Coach, a anamnese pode sincronizar com ele",
                "Lista de compras: no topo de Nutrição, toque no ícone do carrinho",
                "A lista é atrelada à dieta: gera itens (proteínas, frutas, grãos, suplementos) a partir do cardápio",
                "Ajuste quantidades com +/− e use o relatório semanal de compras",
                "Em Análise (planos com IA): registre refeição por foto",
            ),
            icon = Icons.Filled.Restaurant,
        ),
        AppTourStep(
            route = "assistant",
            title = "IAssistente",
            summary = "Check-ins do dia e ajuda para montar treinos e hábitos.",
            tips = listOf(
                "Caminho: aba IAssistente (ícone de chat) na barra inferior",
                "Responda check-ins de manhã/noite para personalizar o dia",
                "Peça fichas, tire dúvidas de treino ou peça ideias de refeição",
                "Badge na aba = algo pendente — abra o IAssistente",
            ),
            icon = Icons.Filled.Chat,
        ),
        AppTourStep(
            route = "profile",
            title = "Perfil",
            summary = "Evolução, fotos de comparação e HealthFit Coach.",
            tips = listOf(
                "Caminho: aba Perfil na barra inferior",
                "Fotos de comparação / evolução corporal: role o Perfil até Evolução",
                "Calendário de fotos dos treinos também fica no Perfil",
                "HealthFit Coach: Perfil → seção Coach — vincule personal ou nutri e abra o chat",
                "Dados (peso, altura, biotipo), Health Connect e assinatura ficam nesta aba",
                "Repetir este tour: Perfil → Sobre → Tour do app",
            ),
            icon = Icons.Filled.Person,
        ),
    )
}

object AppTourStore {
    private const val Prefs = "healthfit_app_tour"
    private const val KeyCompleted = "completed.v3"

    fun hasCompleted(context: Context): Boolean =
        prefs(context).getBoolean(KeyCompleted, false)

    fun markCompleted(context: Context) {
        prefs(context).edit().putBoolean(KeyCompleted, true).apply()
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(Prefs, Context.MODE_PRIVATE)
}

class AppTourController(
    initiallyCompleted: Boolean,
) {
    var isPresented by mutableStateOf(false)
        private set
    var stepIndex by mutableIntStateOf(0)
        private set

    private var completed = initiallyCompleted

    val currentStep: AppTourStep
        get() = AppTourSteps.all[stepIndex.coerceIn(0, AppTourSteps.all.lastIndex)]

    val isLastStep: Boolean
        get() = stepIndex >= AppTourSteps.all.lastIndex

    val progressLabel: String
        get() = "${stepIndex + 1} de ${AppTourSteps.all.size}"

    fun presentIfNeeded() {
        if (completed || isPresented) return
        isPresented = true
        stepIndex = 0
    }

    fun replay() {
        stepIndex = 0
        isPresented = true
    }

    fun goNext(onFinished: () -> Unit) {
        if (isLastStep) {
            finish(completed = true, onFinished = onFinished)
        } else {
            stepIndex += 1
        }
    }

    fun goBack() {
        if (stepIndex > 0) stepIndex -= 1
    }

    fun skip(onFinished: () -> Unit) {
        finish(completed = true, onFinished = onFinished)
    }

    private fun finish(completed: Boolean, onFinished: () -> Unit) {
        if (completed) this.completed = true
        isPresented = false
        stepIndex = 0
        onFinished()
    }
}

@Composable
fun rememberAppTourController(context: Context): AppTourController {
    return remember(context) {
        AppTourController(initiallyCompleted = AppTourStore.hasCompleted(context))
    }
}

@Composable
fun AppTourOverlay(
    controller: AppTourController,
    onSelectRoute: (String) -> Unit,
    onMarkCompleted: () -> Unit,
) {
    if (!controller.isPresented) return
    val step = controller.currentStep

    LaunchedEffect(step.route) {
        onSelectRoute(step.route)
    }

    val configuration = LocalConfiguration.current
    val screenWidthDp = configuration.screenWidthDp
    val screenHeightDp = configuration.screenHeightDp
    val horizontalPad = if (screenWidthDp >= 600) 28.dp else 16.dp
    val cardMaxWidth = min(720, screenWidthDp - (if (screenWidthDp >= 600) 56 else 32)).dp
    val tipsMaxHeight = when {
        screenHeightDp < 640 -> 120.dp
        screenWidthDp >= 600 -> 280.dp
        else -> 220.dp
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.52f))
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) { /* absorb */ },
    ) {
        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(horizontal = horizontalPad)
                .padding(bottom = 72.dp)
                .widthIn(max = cardMaxWidth)
                .fillMaxWidth()
                .clip(RoundedCornerShape(20.dp))
                .background(Color(0xFF1A2127))
                .border(1.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(20.dp))
                .padding(if (screenWidthDp >= 600) 22.dp else 18.dp),
        ) {
            AnimatedContent(
                targetState = step,
                transitionSpec = {
                    (fadeIn() + slideInVertically { it / 8 }) togetherWith
                        (fadeOut() + slideOutVertically { -it / 8 })
                },
                label = "tour-step",
            ) { animatedStep ->
                Column {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            modifier = Modifier
                                .size(44.dp)
                                .clip(CircleShape)
                                .background(HealthFitColors.Accent.copy(alpha = 0.16f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                animatedStep.icon,
                                contentDescription = null,
                                tint = HealthFitColors.Accent,
                                modifier = Modifier.size(22.dp),
                            )
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                animatedStep.title,
                                color = Color.White,
                                fontWeight = FontWeight.Bold,
                                fontSize = 18.sp,
                            )
                            Text(
                                controller.progressLabel,
                                color = Color(0xFF8E989F),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                            )
                        }
                        Text(
                            "Pular",
                            color = Color(0xFF8E989F),
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 14.sp,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .clickable {
                                    controller.skip(onFinished = onMarkCompleted)
                                }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                        )
                    }

                    Spacer(Modifier.height(12.dp))
                    ProgressDots(activeIndex = controller.stepIndex, total = AppTourSteps.all.size)
                    Spacer(Modifier.height(12.dp))

                    Text(
                        animatedStep.summary,
                        color = Color.White,
                        fontSize = 14.sp,
                    )
                    Spacer(Modifier.height(10.dp))
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = tipsMaxHeight)
                            .verticalScroll(rememberScrollState()),
                    ) {
                        animatedStep.tips.forEach { tip ->
                            Row(
                                verticalAlignment = Alignment.Top,
                                modifier = Modifier.padding(bottom = 8.dp),
                            ) {
                                Icon(
                                    Icons.Filled.CheckCircle,
                                    contentDescription = null,
                                    tint = HealthFitColors.Accent,
                                    modifier = Modifier
                                        .padding(top = 1.dp)
                                        .size(16.dp),
                                )
                                Spacer(Modifier.width(10.dp))
                                Text(
                                    tip,
                                    color = Color(0xFFB7C0C8),
                                    fontSize = 13.sp,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }

                    Spacer(Modifier.height(6.dp))
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        if (controller.stepIndex > 0) {
                            Text(
                                "Voltar",
                                color = Color.White,
                                fontWeight = FontWeight.SemiBold,
                                fontSize = 14.sp,
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(Color.White.copy(alpha = 0.08f))
                                    .border(1.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(12.dp))
                                    .clickable { controller.goBack() }
                                    .padding(vertical = 12.dp),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                            )
                        }
                        Text(
                            if (controller.isLastStep) "Começar" else "Próximo",
                            color = Color.White,
                            fontWeight = FontWeight.Bold,
                            fontSize = 14.sp,
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(12.dp))
                                .background(HealthFitColors.Accent)
                                .clickable {
                                    controller.goNext(onFinished = onMarkCompleted)
                                }
                                .padding(vertical = 12.dp),
                            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ProgressDots(activeIndex: Int, total: Int) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        repeat(total) { index ->
            Box(
                modifier = Modifier
                    .height(7.dp)
                    .width(if (index == activeIndex) 18.dp else 7.dp)
                    .clip(RoundedCornerShape(50))
                    .background(
                        if (index == activeIndex) HealthFitColors.Accent
                        else Color.White.copy(alpha = 0.28f),
                    ),
            )
        }
    }
}

/** Agenda o 1º tour após welcome/natal — UI já estável. */
@Composable
fun AppTourFirstLaunchEffect(
    controller: AppTourController,
    enabled: Boolean,
) {
    LaunchedEffect(enabled) {
        if (!enabled) return@LaunchedEffect
        delay(1_100)
        controller.presentIfNeeded()
    }
}
