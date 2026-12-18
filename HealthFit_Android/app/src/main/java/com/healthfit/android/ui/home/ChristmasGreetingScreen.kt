package com.healthfit.android.ui.home

import android.net.Uri
import android.widget.VideoView
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import com.healthfit.android.R
import com.healthfit.designsystem.HealthFitColors
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.cos
import kotlin.math.sin

/**
 * Abertura de Boas Festas: vídeo → Papai Noel some com fade suave → logo HealthFit + gorro.
 */
@Composable
fun ChristmasGreetingScreen(onFinished: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var didFinish by remember { mutableStateOf(false) }
    var videoReady by remember { mutableStateOf(false) }
    var videoEnded by remember { mutableStateOf(false) }
    var videoView by remember { mutableStateOf<VideoView?>(null) }
    var transitionStarted by remember { mutableStateOf(false) }

    // 0→1 some o vídeo/Papai Noel; logo entra em seguida.
    val videoOut = remember { Animatable(0f) }
    val logoIn = remember { Animatable(0f) }
    val screenFade = remember { Animatable(1f) }
    val headerReveal = remember { Animatable(0f) }

    fun finishNow() {
        if (didFinish) return
        didFinish = true
        runCatching { videoView?.stopPlayback() }
        onFinished()
    }

    suspend fun revealLogoAfterSantaFades(holdMs: Long = 2800L) {
        if (didFinish || transitionStarted) return
        transitionStarted = true

        // 1) Papai Noel some por completo (fade + blackout).
        videoOut.animateTo(
            targetValue = 1f,
            animationSpec = tween(durationMillis = 1200, easing = FastOutSlowInEasing),
        )
        runCatching { videoView?.pause() }

        // 2) Só então o logo HealthFit entra suave.
        logoIn.animateTo(
            targetValue = 1f,
            animationSpec = tween(durationMillis = 950, easing = FastOutSlowInEasing),
        )
        delay(holdMs)
        screenFade.animateTo(
            targetValue = 0f,
            animationSpec = tween(durationMillis = 780, easing = FastOutSlowInEasing),
        )
        finishNow()
    }

    LaunchedEffect(Unit) {
        delay(100)
        headerReveal.animateTo(1f, tween(700, easing = FastOutSlowInEasing))
    }

    // Antes do frame final congelar no Noel: inicia o fade (~5.4s).
    LaunchedEffect(videoReady) {
        if (!videoReady) return@LaunchedEffect
        delay(5400)
        if (!didFinish) revealLogoAfterSantaFades(holdMs = 2800L)
    }

    LaunchedEffect(videoEnded) {
        if (videoEnded && !didFinish) revealLogoAfterSantaFades(holdMs = 2400L)
    }

    val videoUri = remember {
        Uri.parse("android.resource://${context.packageName}/${R.raw.healthfitchristmasgreeting}")
    }

    DisposableEffect(Unit) {
        onDispose {
            runCatching { videoView?.stopPlayback() }
            videoView = null
        }
    }

    // Sai do app no meio do vídeo → VideoView fica preto ao voltar. Encerra no STOP.
    val lifecycleOwner = LocalContext.current as? LifecycleOwner
    DisposableEffect(lifecycleOwner) {
        val owner = lifecycleOwner ?: return@DisposableEffect onDispose { }
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                finishNow()
            }
        }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer) }
    }

    val out = videoOut.value.coerceIn(0f, 1f)
    val logoAmount = logoIn.value.coerceIn(0f, 1f)
    // Vídeo some até 0 — sem residual do Noel.
    val videoAlpha = (1f - out).coerceIn(0f, 1f)
    val blackout = out
    val headerAlpha = headerReveal.value * (1f - 0.85f * out)

    Box(
        Modifier
            .fillMaxSize()
            .graphicsLayer { alpha = screenFade.value }
            .background(HealthFitColors.Background),
    ) {
        AndroidView(
            factory = { ctx ->
                VideoView(ctx).apply {
                    setVideoURI(videoUri)
                    setOnPreparedListener {
                        start()
                        videoReady = true
                    }
                    setOnCompletionListener { videoEnded = true }
                    setOnErrorListener { _, _, _ ->
                        videoReady = true
                        videoEnded = true
                        true
                    }
                    videoView = this
                }
            },
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer { alpha = videoAlpha },
            update = { view ->
                if (videoView !== view) videoView = view
            },
        )

        // Blackout sólido por cima do vídeo (Papai Noel some de verdade).
        Box(
            Modifier
                .fillMaxSize()
                .graphicsLayer { alpha = blackout }
                .background(Color.Black),
        )

        // Gradiente leve só enquanto o vídeo ainda aparece.
        if (videoAlpha > 0.02f) {
            Box(
                Modifier
                    .fillMaxSize()
                    .graphicsLayer { alpha = videoAlpha }
                    .background(
                        Brush.verticalGradient(
                            listOf(
                                Color.Black.copy(alpha = 0.55f),
                                Color.Black.copy(alpha = 0.08f),
                                Color.Black.copy(alpha = 0.35f),
                            ),
                        ),
                    ),
            )
        }

        Column(
            Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .padding(horizontal = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(40.dp))

            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.graphicsLayer {
                    alpha = headerAlpha
                    translationY = (1f - headerReveal.value) * 12f
                },
            ) {
                Text(
                    "BOAS FESTAS",
                    color = HealthFitColors.Accent,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = 3.8.sp,
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(HealthFitColors.Accent.copy(alpha = 0.14f))
                        .padding(horizontal = 14.dp, vertical = 6.dp),
                )
                Text(
                    "Feliz Natal",
                    color = Color.White,
                    fontSize = 36.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(top = 14.dp),
                )
                Text(
                    "e Próspero Ano Novo",
                    color = Color.White.copy(alpha = 0.88f),
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.padding(top = 4.dp),
                )
                Box(
                    Modifier
                        .padding(top = 14.dp)
                        .size(width = 72.dp, height = 3.dp)
                        .clip(RoundedCornerShape(2.dp))
                        .background(
                            Brush.horizontalGradient(
                                listOf(
                                    HealthFitColors.Accent.copy(alpha = 0.12f),
                                    HealthFitColors.Accent,
                                    HealthFitColors.Accent.copy(alpha = 0.12f),
                                ),
                            ),
                        ),
                )
            }

            Spacer(Modifier.weight(1f))

            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.graphicsLayer {
                    alpha = logoAmount
                    val s = 0.88f + 0.12f * logoAmount
                    scaleX = s
                    scaleY = s
                },
            ) {
                Box(contentAlignment = Alignment.Center, modifier = Modifier.size(236.dp)) {
                    ChristmasFireworks(Modifier.fillMaxSize())
                    Box(
                        Modifier
                            .size(140.dp)
                            .clip(CircleShape)
                            .background(
                                Brush.radialGradient(
                                    listOf(
                                        HealthFitColors.Accent.copy(alpha = 0.48f * logoAmount),
                                        HealthFitColors.Accent.copy(alpha = 0.12f * logoAmount),
                                        Color.Transparent,
                                    ),
                                ),
                            ),
                    )
                    Box(
                        Modifier.size(110.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            Modifier
                                .size(96.dp)
                                .clip(CircleShape)
                                .background(Color.White.copy(alpha = 0.07f * logoAmount)),
                            contentAlignment = Alignment.Center,
                        ) {
                            Image(
                                painter = painterResource(R.drawable.brandheart),
                                contentDescription = "HealthFit",
                                contentScale = ContentScale.Fit,
                                modifier = Modifier.size(56.dp),
                            )
                        }
                        SantaHatBadge(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .padding(end = 6.dp, top = 2.dp),
                            size = 28.dp,
                        )
                    }
                }
                Text(
                    "Bons Treinos!!!",
                    color = Color.White,
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                )
                Text(
                    "Em 2027 vamos evoluir juntos !!!",
                    color = HealthFitColors.Accent,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 8.dp),
                )
            }

            Spacer(Modifier.weight(1f))
            Spacer(Modifier.height(48.dp))
        }

        Text(
            "Pular",
            color = Color.White,
            fontWeight = FontWeight.SemiBold,
            fontSize = 14.sp,
            modifier = Modifier
                .align(Alignment.TopEnd)
                .statusBarsPadding()
                .padding(top = 16.dp, end = 20.dp)
                .graphicsLayer { alpha = (1f - logoAmount * 0.75f).coerceIn(0.25f, 1f) }
                .clip(RoundedCornerShape(50))
                .background(Color.White.copy(alpha = 0.16f))
                .clickable {
                    if (didFinish) return@clickable
                    scope.launch {
                        screenFade.animateTo(0f, tween(480, easing = FastOutSlowInEasing))
                        finishNow()
                    }
                }
                .padding(horizontal = 14.dp, vertical = 8.dp),
        )
    }
}

@Composable
private fun ChristmasFireworks(modifier: Modifier = Modifier) {
    val bursts = remember {
        listOf(
            Triple(0.18f, 0.22f, Color(0xFFFF6B4A)),
            Triple(0.82f, 0.18f, Color(0xFF6BCBFF)),
            Triple(0.50f, 0.08f, Color(0xFF7CFF9A)),
            Triple(0.28f, 0.70f, Color(0xFFFFD56B)),
            Triple(0.74f, 0.68f, Color(0xFFFF7AD9)),
            Triple(0.50f, 0.52f, HealthFitColors.Accent),
        )
    }
    var tick by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(33)
            tick += 0.033f
        }
    }
    Canvas(modifier) {
        bursts.forEachIndexed { index, (bx, by, color) ->
            val phase = ((tick * 1.35f + index * 0.17f) % 1.6f) / 1.6f
            val origin = Offset(bx * size.width, by * size.height)
            val sparkCount = 14
            for (i in 0 until sparkCount) {
                val angle = (i.toFloat() / sparkCount) * (Math.PI.toFloat() * 2f) + index
                val dist = phase * 48f * (0.6f + (i % 3) * 0.2f)
                val alpha = (1f - phase).coerceIn(0f, 1f) * 0.9f
                drawCircle(
                    color = color.copy(alpha = alpha),
                    radius = 2.8f + (1f - phase) * 2f,
                    center = Offset(
                        origin.x + cos(angle) * dist,
                        origin.y + sin(angle) * dist,
                    ),
                )
            }
        }
    }
}
