package com.healthfit.core.health

import android.content.Context
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.records.TotalCaloriesBurnedRecord
import androidx.health.connect.client.records.WeightRecord
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.request.AggregateRequest
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import androidx.health.connect.client.units.Energy
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.concurrent.TimeUnit

/**
 * Health Connect read/write gateway (Android analogue of HealthKitManager).
 * All I/O is best-effort: missing SDK, denied permissions, or empty data return null/false
 * and never crash the UI.
 */
class HealthConnectGateway(private val context: Context) {

    data class TodaySnapshot(
        val steps: Long = 0,
        val activeCaloriesKcal: Double = 0.0,
        val sleepHours: Double? = null,
        val latestWeightKg: Double? = null,
        val latestHeartRateBpm: Long? = null,
    )

    val clientOrNull: HealthConnectClient?
        get() = try {
            when (HealthConnectClient.getSdkStatus(context)) {
                HealthConnectClient.SDK_AVAILABLE -> HealthConnectClient.getOrCreate(context)
                else -> null
            }
        } catch (_: Exception) {
            null
        }

    val requiredPermissions: Set<String> = setOf(
        HealthPermission.getReadPermission(StepsRecord::class),
        HealthPermission.getReadPermission(HeartRateRecord::class),
        HealthPermission.getReadPermission(TotalCaloriesBurnedRecord::class),
        HealthPermission.getReadPermission(SleepSessionRecord::class),
        HealthPermission.getReadPermission(WeightRecord::class),
        HealthPermission.getReadPermission(ExerciseSessionRecord::class),
        HealthPermission.getWritePermission(ExerciseSessionRecord::class),
        HealthPermission.getWritePermission(TotalCaloriesBurnedRecord::class),
    )

    fun isAvailable(): Boolean = clientOrNull != null

    suspend fun hasAllPermissions(): Boolean {
        val client = clientOrNull ?: return false
        return try {
            client.permissionController.getGrantedPermissions().containsAll(requiredPermissions)
        } catch (_: Exception) {
            false
        }
    }

    suspend fun readTodaySnapshot(zoneId: ZoneId = ZoneId.systemDefault()): TodaySnapshot? {
        val client = clientOrNull ?: return null
        val start = LocalDate.now(zoneId).atStartOfDay(zoneId).toInstant()
        val end = Instant.now()
        val range = TimeRangeFilter.between(start, end)

        val steps = runCatching {
            val response = client.aggregate(
                AggregateRequest(
                    metrics = setOf(StepsRecord.COUNT_TOTAL),
                    timeRangeFilter = range,
                ),
            )
            response[StepsRecord.COUNT_TOTAL] ?: 0L
        }.getOrDefault(0L)

        val calories = runCatching {
            val response = client.aggregate(
                AggregateRequest(
                    metrics = setOf(TotalCaloriesBurnedRecord.ENERGY_TOTAL),
                    timeRangeFilter = range,
                ),
            )
            response[TotalCaloriesBurnedRecord.ENERGY_TOTAL]?.inKilocalories ?: 0.0
        }.getOrDefault(0.0)

        val sleepHours = runCatching {
            val sessions = client.readRecords(
                ReadRecordsRequest(
                    recordType = SleepSessionRecord::class,
                    timeRangeFilter = range,
                ),
            ).records
            if (sessions.isEmpty()) null
            else sessions.sumOf { TimeUnit.MILLISECONDS.toMinutes(it.endTime.toEpochMilli() - it.startTime.toEpochMilli()) } / 60.0
        }.getOrNull()

        val weightKg = runCatching {
            val records = client.readRecords(
                ReadRecordsRequest(
                    recordType = WeightRecord::class,
                    timeRangeFilter = TimeRangeFilter.between(
                        Instant.now().minusSeconds(60L * 60L * 24L * 90L),
                        Instant.now(),
                    ),
                ),
            ).records
            records.maxByOrNull { it.time }?.weight?.inKilograms
        }.getOrNull()

        val hr = runCatching {
            val records = client.readRecords(
                ReadRecordsRequest(
                    recordType = HeartRateRecord::class,
                    timeRangeFilter = range,
                ),
            ).records
            records.flatMap { it.samples }.maxByOrNull { it.time }?.beatsPerMinute
        }.getOrNull()

        return TodaySnapshot(
            steps = steps,
            activeCaloriesKcal = calories,
            sleepHours = sleepHours,
            latestWeightKg = weightKg,
            latestHeartRateBpm = hr,
        )
    }

    /**
     * Writes a completed workout into Health Connect (exercise + active energy).
     * No-op when SDK missing, permissions denied, or duration too short.
     */
    suspend fun writeWorkoutSession(
        title: String,
        start: Instant,
        end: Instant,
        energyKcal: Double,
        exerciseType: Int = ExerciseSessionRecord.EXERCISE_TYPE_WORKING_OUT,
    ): Boolean {
        if (!end.isAfter(start)) return false
        val client = clientOrNull ?: return false
        if (!hasAllPermissions()) return false

        return try {
            val session = ExerciseSessionRecord(
                startTime = start,
                startZoneOffset = ZonedDateTime.now().offset,
                endTime = end,
                endZoneOffset = ZonedDateTime.now().offset,
                exerciseType = exerciseType,
                title = title.take(100),
                metadata = Metadata(
                    recordingMethod = Metadata.RECORDING_METHOD_ACTIVELY_RECORDED,
                ),
            )
            val records = mutableListOf<androidx.health.connect.client.records.Record>(session)
            if (energyKcal > 0) {
                records += TotalCaloriesBurnedRecord(
                    startTime = start,
                    startZoneOffset = ZonedDateTime.now().offset,
                    endTime = end,
                    endZoneOffset = ZonedDateTime.now().offset,
                    energy = Energy.kilocalories(energyKcal),
                    metadata = Metadata(
                        recordingMethod = Metadata.RECORDING_METHOD_ACTIVELY_RECORDED,
                    ),
                )
            }
            client.insertRecords(records)
            true
        } catch (_: Exception) {
            false
        }
    }

    companion object {
        fun exerciseTypeForTitle(title: String): Int {
            val t = title.lowercase()
            return when {
                "corrida" in t || "esteira" in t -> ExerciseSessionRecord.EXERCISE_TYPE_RUNNING
                "caminhada" in t -> ExerciseSessionRecord.EXERCISE_TYPE_WALKING
                "bike" in t || "bicicleta" in t || "ciclismo" in t -> ExerciseSessionRecord.EXERCISE_TYPE_BIKING
                "nata" in t -> ExerciseSessionRecord.EXERCISE_TYPE_SWIMMING_POOL
                "remo" in t -> ExerciseSessionRecord.EXERCISE_TYPE_ROWING
                "escalada" in t -> ExerciseSessionRecord.EXERCISE_TYPE_ROCK_CLIMBING
                "medita" in t -> ExerciseSessionRecord.EXERCISE_TYPE_OTHER_WORKOUT
                "luta" in t || "boxe" in t || "jiu" in t -> ExerciseSessionRecord.EXERCISE_TYPE_BOXING
                else -> ExerciseSessionRecord.EXERCISE_TYPE_WORKING_OUT
            }
        }
    }
}
