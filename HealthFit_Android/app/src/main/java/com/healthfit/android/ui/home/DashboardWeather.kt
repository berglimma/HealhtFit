package com.healthfit.android.ui.home

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.time.LocalTime
import kotlin.math.roundToInt
import kotlin.random.Random

enum class WeatherCondition { Clear, Cloudy, Rain, Storm, Snow }

enum class DayPeriod { Dawn, Day, Dusk, Night }

class DashboardWeatherState {
    var temperatureCelsius by mutableStateOf<Double?>(null)
    var cityName by mutableStateOf<String?>(null)
    var condition by mutableStateOf(WeatherCondition.Cloudy)
    var dayPeriod by mutableStateOf(currentPeriod())
    private var lastFetchAt = 0L

    suspend fun refresh(context: Context, force: Boolean = false) {
        dayPeriod = currentPeriod()
        val now = System.currentTimeMillis()
        if (!force && temperatureCelsius != null && now - lastFetchAt < 12 * 60 * 1000) return
        val (lat, lon) = coordinate(context)
        val snap = withContext(Dispatchers.IO) { fetch(lat, lon) } ?: return
        temperatureCelsius = snap.temp
        condition = snap.condition
        cityName = snap.city
        lastFetchAt = now
    }

    private fun coordinate(context: Context): Pair<Double, Double> {
        val fallback = -27.5954 to -48.5480
        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        if (!granted) return fallback
        val manager = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return fallback
        val providers = listOf(LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER)
        val location = providers.mapNotNull { provider ->
            runCatching { manager.getLastKnownLocation(provider) }.getOrNull()
        }.maxByOrNull { it.time }
        return if (location != null) location.latitude to location.longitude else fallback
    }

    private fun fetch(lat: Double, lon: Double): WeatherSnap? = runCatching {
        val url = "https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon" +
            "&current=temperature_2m,weather_code,precipitation&timezone=auto"
        val json = getJson(url)
        val current = json.getJSONObject("current")
        val code = current.optInt("weather_code", 2)
        val rain = current.optDouble("precipitation", 0.0)
        val city = runCatching {
            val geo = getJson(
                "https://geocoding-api.open-meteo.com/v1/reverse?latitude=$lat&longitude=$lon&language=pt&count=1",
            )
            geo.optJSONArray("results")?.optJSONObject(0)?.optString("name")?.takeIf { it.isNotBlank() }
        }.getOrNull()
        WeatherSnap(current.optDouble("temperature_2m"), mapCondition(code, rain), city)
    }.getOrNull()

    private fun getJson(url: String): JSONObject {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 12_000
            readTimeout = 12_000
            requestMethod = "GET"
        }
        try {
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            return JSONObject(body)
        } finally {
            conn.disconnect()
        }
    }

    private fun mapCondition(code: Int, precipitation: Double): WeatherCondition {
        if (precipitation >= 0.2) {
            return when (code) {
                in 95..99 -> WeatherCondition.Storm
                in 71..77, in 85..86 -> WeatherCondition.Snow
                else -> WeatherCondition.Rain
            }
        }
        return when (code) {
            0, 1 -> WeatherCondition.Clear
            2, 3, 45, 48 -> WeatherCondition.Cloudy
            in 51..67, in 80..82 -> WeatherCondition.Rain
            in 71..77, in 85..86 -> WeatherCondition.Snow
            in 95..99 -> WeatherCondition.Storm
            else -> WeatherCondition.Cloudy
        }
    }

    private data class WeatherSnap(val temp: Double, val condition: WeatherCondition, val city: String?)

    companion object {
        fun currentPeriod(time: LocalTime = LocalTime.now()): DayPeriod = when (time.hour) {
            in 0..6 -> DayPeriod.Dawn
            in 7..16 -> DayPeriod.Day
            in 17..18 -> DayPeriod.Dusk
            else -> DayPeriod.Night
        }
    }
}

@Composable
fun DashboardWeatherAtmosphere(
    condition: WeatherCondition,
    period: DayPeriod,
    modifier: Modifier = Modifier,
) {
    val sky = when (period) {
        DayPeriod.Dawn -> listOf(Color(0xFF3A4A62), Color(0xFF16321C), Color(0xFF0E1113))
        DayPeriod.Day -> listOf(Color(0xFF1E4A6A), Color(0xFF16321C), Color(0xFF0E1113))
        DayPeriod.Dusk -> listOf(Color(0xFF5A3A28), Color(0xFF1A2418), Color(0xFF0E1113))
        DayPeriod.Night -> listOf(Color(0xFF101820), Color(0xFF0C1410), Color(0xFF0E1113))
    }
    val drops = rememberDrops(condition)
    Box(modifier.background(Brush.verticalGradient(sky))) {
        Canvas(Modifier.fillMaxSize()) {
            if (condition == WeatherCondition.Cloudy || condition == WeatherCondition.Rain || condition == WeatherCondition.Storm) {
                drawCircle(Color.White.copy(alpha = 0.08f), size.width * 0.22f, Offset(size.width * 0.2f, size.height * 0.28f))
                drawCircle(Color.White.copy(alpha = 0.07f), size.width * 0.28f, Offset(size.width * 0.55f, size.height * 0.22f))
            }
            if (condition == WeatherCondition.Clear && period == DayPeriod.Day) {
                drawCircle(Color(0xFFFFE08A).copy(alpha = 0.35f), 28f, Offset(size.width * 0.82f, size.height * 0.18f))
            }
            drops.forEach { drop ->
                val y = ((drop.y + (System.nanoTime() / 8_000_000L % 400) / 400f) % 1f) * size.height
                drawLine(
                    color = Color.White.copy(alpha = if (condition == WeatherCondition.Snow) 0.7f else 0.35f),
                    start = Offset(drop.x * size.width, y),
                    end = Offset(drop.x * size.width + if (condition == WeatherCondition.Snow) 0f else 4f, y + if (condition == WeatherCondition.Snow) 0f else 16f),
                    strokeWidth = if (condition == WeatherCondition.Snow) 3f else 1.5f,
                )
            }
        }
    }
}

private class Drop(val x: Float, val y: Float)

@Composable
private fun rememberDrops(condition: WeatherCondition): List<Drop> {
    return androidx.compose.runtime.remember(condition) {
        if (condition != WeatherCondition.Rain && condition != WeatherCondition.Storm && condition != WeatherCondition.Snow) {
            emptyList()
        } else {
            List(if (condition == WeatherCondition.Storm) 48 else 28) {
                Drop(Random.nextFloat(), Random.nextFloat())
            }
        }
    }
}

@Composable
fun DashboardWeatherTempChip(state: DashboardWeatherState, modifier: Modifier = Modifier) {
    val temp = state.temperatureCelsius ?: return
    val label = buildString {
        append("${temp.roundToInt()}°")
        state.cityName?.let { append(" · ").append(it) }
    }
    Box(
        modifier
            .clip(RoundedCornerShape(20.dp))
            .background(Color.Black.copy(alpha = 0.28f))
            .padding(horizontal = 10.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(label, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}
