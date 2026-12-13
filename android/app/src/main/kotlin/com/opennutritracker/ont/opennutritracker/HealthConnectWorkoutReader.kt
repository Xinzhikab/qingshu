package com.opennutritracker.ont.opennutritracker

import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.ActiveCaloriesBurnedRecord
import androidx.health.connect.client.records.BodyFatRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.HydrationRecord
import androidx.health.connect.client.records.MealType
import androidx.health.connect.client.records.NutritionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.records.TotalCaloriesBurnedRecord
import androidx.health.connect.client.records.WeightRecord
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.request.AggregateRequest
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import androidx.health.connect.client.units.Energy
import androidx.health.connect.client.units.Mass
import androidx.health.connect.client.units.Volume
import android.content.Context
import java.time.Instant
import java.time.ZoneId

/**
 * Reads finished exercise sessions straight from Health Connect.
 *
 * This exists because the `health` plugin cannot read a workout without also
 * reading distance and steps: its `handleWorkoutData` issues a
 * `DistanceRecord` and a `StepsRecord` read for every session it returns, and
 * Health Connect answers an ungranted read with a SecurityException that takes
 * the whole workout query with it. Play's Health Connect permissions policy
 * rejected exactly those two permissions (plus body fat) as excessive for what
 * this app offers — enforced 8 Sept 2026 — so the app cannot hold them and
 * cannot use the plugin's workout path.
 *
 * Nothing is lost by reading the session directly: the app already ignored the
 * plugin's totals on Android and attributes energy itself from raw
 * TOTAL_CALORIES_BURNED records (see `androidWorkoutEnergyKcal`), so distance
 * and steps were read and thrown away. Everything the import actually consumes
 * — id, start, end, activity type, writing app — is on the session record.
 *
 * Only `READ_EXERCISE` is needed here. The calorie read stays on the plugin,
 * which needs only `READ_TOTAL_CALORIES_BURNED`.
 */
object HealthConnectWorkoutReader {

    /**
     * All Health Connect permissions used by the full bi-directional sync:
     * 7 reads (workouts, total/active calories, steps, weight, body fat, hydration)
     * + 5 writes (nutrition, exercise, active calories, weight, hydration).
     */
    val allPermissions: Set<String> = setOf(
        HealthPermission.getReadPermission(ExerciseSessionRecord::class),
        HealthPermission.getReadPermission(TotalCaloriesBurnedRecord::class),
        HealthPermission.getReadPermission(ActiveCaloriesBurnedRecord::class),
        HealthPermission.getReadPermission(StepsRecord::class),
        HealthPermission.getReadPermission(WeightRecord::class),
        HealthPermission.getReadPermission(BodyFatRecord::class),
        HealthPermission.getReadPermission(HydrationRecord::class),
        HealthPermission.getWritePermission(NutritionRecord::class),
        HealthPermission.getWritePermission(ExerciseSessionRecord::class),
        HealthPermission.getWritePermission(ActiveCaloriesBurnedRecord::class),
        HealthPermission.getWritePermission(WeightRecord::class),
        HealthPermission.getWritePermission(HydrationRecord::class),
    )

    suspend fun getPermissionStatus(context: Context): Map<String, Any> {
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        val matched = allPermissions.filter { granted.contains(it) }.sorted()
        return mapOf(
            "grantedCount" to matched.size,
            "totalCount" to allPermissions.size,
            "granted" to matched,
        )
    }

    private suspend fun externalActive(
        client: HealthConnectClient,
        range: TimeRangeFilter,
        self: String,
    ): Double {
        val metric = ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL
        val result = client.aggregate(AggregateRequest(metrics = setOf(metric), timeRangeFilter = range))
        val others = result.dataOrigins.filterNot { it.packageName == self }.toSet()
        // An empty filter would include our own manual exports again.
        if (others.isEmpty()) return 0.0
        val external = if (others.size == result.dataOrigins.size) result else
            client.aggregate(AggregateRequest(metrics = setOf(metric), timeRangeFilter = range, dataOriginFilter = others))
        return external[metric]?.inKilocalories ?: 0.0
    }

    private data class TotalEnergy(val kcal: Double, val coveredMs: Long, val source: String?)

    private suspend fun externalTotal(
        client: HealthConnectClient, range: TimeRangeFilter,
        from: Long, to: Long, self: String,
    ): TotalEnergy {
        val intervals = mutableListOf<Pair<Long, Long>>()
        val origins = mutableSetOf<androidx.health.connect.client.records.metadata.DataOrigin>()
        var token: String? = null
        do {
            val page = client.readRecords(ReadRecordsRequest(
                recordType = TotalCaloriesBurnedRecord::class,
                timeRangeFilter = range, pageToken = token,
            ))
            for (r in page.records) {
                if (r.metadata.dataOrigin.packageName == self) continue
                val start = maxOf(from, r.startTime.toEpochMilli())
                val end = minOf(to, r.endTime.toEpochMilli())
                if (end <= start) continue
                origins.add(r.metadata.dataOrigin)
                intervals.add(start to end)
            }
            token = page.pageToken
        } while (token != null)
        if (origins.isEmpty()) return TotalEnergy(0.0, 0L, null)
        var cursor = from
        var covered = 0L
        for ((start, end) in intervals.sortedBy { it.first }) {
            covered += (end - maxOf(start, cursor)).coerceAtLeast(0L)
            cursor = maxOf(cursor, end)
        }
        val metric = TotalCaloriesBurnedRecord.ENERGY_TOTAL
        val result = client.aggregate(AggregateRequest(metrics = setOf(metric), timeRangeFilter = range, dataOriginFilter = origins))
        return TotalEnergy(result[metric]?.inKilocalories ?: 0.0, covered, origins.singleOrNull()?.packageName)
    }

    suspend fun readTodaySnapshot(
        context: Context,
        fromMillis: Long,
        toMillis: Long,
        metrics: Set<String>,
    ): Map<String, Any?> {
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        val todayRange = TimeRangeFilter.between(
            Instant.ofEpochMilli(fromMillis),
            Instant.ofEpochMilli(toMillis),
        )

        var activeKcal: Double? = null
        var totalKcal: Double? = null
        var totalCaloriesSource: String? = null
        var totalCaloriesCoveredSec = 0L
        var steps: Long? = null
        var hydrationMl: Double? = null
        var latestWeightSource: String? = null
        var latestWeightKg: Double? = null
        var latestWeightMillis: Long? = null
        var latestBodyFatPct: Double? = null

        val aggregateMetrics = mutableSetOf<androidx.health.connect.client.aggregate.AggregateMetric<*>>()
        val canReadActive = "energy" in metrics && granted.contains(HealthPermission.getReadPermission(ActiveCaloriesBurnedRecord::class))
        val canReadTotal = "energy" in metrics && granted.contains(HealthPermission.getReadPermission(TotalCaloriesBurnedRecord::class))
        val canReadSteps = "steps" in metrics && granted.contains(HealthPermission.getReadPermission(StepsRecord::class))
        val canReadHydration = "hydration" in metrics && granted.contains(HealthPermission.getReadPermission(HydrationRecord::class))

        if (canReadSteps) aggregateMetrics.add(StepsRecord.COUNT_TOTAL)
        if (canReadHydration) aggregateMetrics.add(HydrationRecord.VOLUME_TOTAL)

        if (aggregateMetrics.isNotEmpty() && toMillis > fromMillis) {
            val agg = client.aggregate(
                AggregateRequest(
                    metrics = aggregateMetrics,
                    timeRangeFilter = todayRange,
                ),
            )
            if (canReadSteps) {
                steps = agg[StepsRecord.COUNT_TOTAL] ?: 0L
            }
            if (canReadHydration) {
                hydrationMl = agg[HydrationRecord.VOLUME_TOTAL]?.inMilliliters ?: 0.0
            }
        }

        if (canReadActive && toMillis > fromMillis) {
            activeKcal = externalActive(client, todayRange, context.packageName)
        }
        if (canReadTotal && (activeKcal ?: 0.0) <= 0 && toMillis > fromMillis) {
            val total = externalTotal(client, todayRange, fromMillis, toMillis, context.packageName)
            totalKcal = total.kcal
            totalCaloriesSource = total.source
            totalCaloriesCoveredSec = total.coveredMs / 1000
            if (total.coveredMs > 0 && total.coveredMs < (toMillis - fromMillis) * 0.45) {
                activeKcal = total.kcal
            }
        }

        val yearRange = TimeRangeFilter.between(
            Instant.ofEpochMilli(toMillis).minusSeconds(30L * 86400L),
            Instant.ofEpochMilli(toMillis),
        )

        if ("weight" in metrics && granted.contains(HealthPermission.getReadPermission(WeightRecord::class))) {
            var latest: WeightRecord? = null
            var pageToken: String? = null
            do {
                val res = client.readRecords(
                    ReadRecordsRequest(
                        recordType = WeightRecord::class,
                        timeRangeFilter = yearRange,
                        pageToken = pageToken,
                    ),
                )
                for (r in res.records) {
                    if (latest == null || r.time.isAfter(latest.time)) latest = r
                }
                pageToken = res.pageToken
            } while (pageToken != null)
            if (latest != null) {
                latestWeightSource = if (latest.metadata.dataOrigin.packageName == context.packageName) "轻数" else latest.metadata.dataOrigin.packageName
                latestWeightKg = latest.weight.inKilograms
                latestWeightMillis = latest.time.toEpochMilli()
            }
        }

        if ("weight" in metrics && granted.contains(HealthPermission.getReadPermission(BodyFatRecord::class))) {
            var latest: BodyFatRecord? = null
            var pageToken: String? = null
            do {
                val res = client.readRecords(
                    ReadRecordsRequest(
                        recordType = BodyFatRecord::class,
                        timeRangeFilter = yearRange,
                        pageToken = pageToken,
                    ),
                )
                for (r in res.records) {
                    if (latest == null || r.time.isAfter(latest.time)) latest = r
                }
                pageToken = res.pageToken
            } while (pageToken != null)
            if (latest != null) {
                latestBodyFatPct = latest.percentage.value
            }
        }

        return mapOf(
            "activeCaloriesKcal" to activeKcal,
            "totalCaloriesKcal" to totalKcal,
            "totalCaloriesSource" to totalCaloriesSource,
            "totalCaloriesCoveredSec" to totalCaloriesCoveredSec,
            "steps" to steps,
            "hydrationMl" to hydrationMl,
            "latestWeightSource" to latestWeightSource,
            "latestWeightKg" to latestWeightKg,
            "latestWeightMillis" to latestWeightMillis,
            "latestBodyFatPct" to latestBodyFatPct,
        )
    }

    /**
     * Reads external WeightRecords within `[fromMillis, toMillis)`, excluding
     * records written by this app itself to prevent write-read feedback loops.
     */
    suspend fun readWeightRecords(
        context: Context,
        fromMillis: Long,
        toMillis: Long,
    ): List<Map<String, Any?>> {
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        if (!granted.contains(HealthPermission.getReadPermission(WeightRecord::class))) {
            return emptyList()
        }
        val selfPkg = context.packageName
        val timeRange = TimeRangeFilter.between(
            Instant.ofEpochMilli(fromMillis),
            Instant.ofEpochMilli(toMillis),
        )
        val out = mutableListOf<Map<String, Any?>>()
        var pageToken: String? = null
        do {
            val res = client.readRecords(
                ReadRecordsRequest(
                    recordType = WeightRecord::class,
                    timeRangeFilter = timeRange,
                    pageToken = pageToken,
                ),
            )
            for (r in res.records) {
                if (r.metadata.dataOrigin.packageName == selfPkg) continue
                out.add(
                    mapOf(
                        "uuid" to r.metadata.id,
                        "kg" to r.weight.inKilograms,
                        "timeMillis" to r.time.toEpochMilli(),
                        "offsetSeconds" to r.zoneOffset?.totalSeconds,
                        "sourceName" to r.metadata.dataOrigin.packageName,
                    ),
                )
            }
            pageToken = res.pageToken
        } while (pageToken != null)
        return out
    }

    /**
     * Sums external HydrationRecords per logical day window, excluding records
     * written by this app itself to avoid feedback loops.
     */
    suspend fun readDailyHydration(
        context: Context,
        dayWindows: List<Map<String, Any?>>,
    ): List<Map<String, Any?>> {
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        if (!granted.contains(HealthPermission.getReadPermission(HydrationRecord::class))) {
            return emptyList()
        }
        val selfPkg = context.packageName
        val results = mutableListOf<Map<String, Any?>>()
        for (window in dayWindows) {
            val dayKey = window["dayKey"] as? String ?: continue
            val fromMillis = (window["fromMillis"] as? Number)?.toLong() ?: continue
            val toMillis = (window["toMillis"] as? Number)?.toLong() ?: continue
            if (toMillis <= fromMillis) continue

            val timeRange = TimeRangeFilter.between(
                Instant.ofEpochMilli(fromMillis),
                Instant.ofEpochMilli(toMillis),
            )
            var totalMl = 0.0
            var pageToken: String? = null
            do {
                val res = client.readRecords(
                    ReadRecordsRequest(
                        recordType = HydrationRecord::class,
                        timeRangeFilter = timeRange,
                        pageToken = pageToken,
                    ),
                )
                for (r in res.records) {
                    if (r.metadata.dataOrigin.packageName == selfPkg) continue
                    totalMl += r.volume.inMilliliters
                }
                pageToken = res.pageToken
            } while (pageToken != null)

            if (totalMl > 0.0) {
                results.add(mapOf("dayKey" to dayKey, "ml" to totalMl))
            }
        }
        return results
    }

    suspend fun upsertNutritionRecords(
        context: Context,
        items: List<Map<String, Any?>>,
    ): Int {
        if (items.isEmpty()) return 0
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        if (!granted.contains(HealthPermission.getWritePermission(NutritionRecord::class))) {
            return 0
        }
        val zone = ZoneId.systemDefault()
        val records = mutableListOf<NutritionRecord>()
        for (item in items) {
            val clientId = item["clientRecordId"] as? String ?: continue
            val timeMillis = (item["timeMillis"] as? Number)?.toLong() ?: continue
            val kcal = (item["kcal"] as? Number)?.toDouble() ?: continue
            if (kcal <= 0.0) continue
            val carbsG = (item["carbsG"] as? Number)?.toDouble()
            val proteinG = (item["proteinG"] as? Number)?.toDouble()
            val fatG = (item["fatG"] as? Number)?.toDouble()
            val name = item["name"] as? String
            val mealTypeStr = item["mealType"] as? String
            val version = (item["version"] as? Number)?.toLong() ?: 1L

            val start = Instant.ofEpochMilli(timeMillis)
            val end = start.plusSeconds(60)
            val offset = zone.rules.getOffset(start)
            val mealType = when (mealTypeStr) {
                "breakfast" -> MealType.MEAL_TYPE_BREAKFAST
                "lunch" -> MealType.MEAL_TYPE_LUNCH
                "dinner" -> MealType.MEAL_TYPE_DINNER
                "snack" -> MealType.MEAL_TYPE_SNACK
                else -> MealType.MEAL_TYPE_UNKNOWN
            }
            records.add(
                NutritionRecord(
                    startTime = start,
                    startZoneOffset = offset,
                    endTime = end,
                    endZoneOffset = offset,
                    metadata = Metadata.manualEntry(
                        clientRecordId = clientId,
                        clientRecordVersion = version,
                    ),
                    energy = Energy.kilocalories(kcal),
                    totalCarbohydrate = carbsG?.takeIf { it >= 0 }?.let { Mass.grams(it) },
                    protein = proteinG?.takeIf { it >= 0 }?.let { Mass.grams(it) },
                    totalFat = fatG?.takeIf { it >= 0 }?.let { Mass.grams(it) },
                    name = name,
                    mealType = mealType,
                ),
            )
        }
        if (records.isEmpty()) return 0
        client.insertRecords(records)
        return records.size
    }

    suspend fun upsertExerciseRecords(
        context: Context,
        items: List<Map<String, Any?>>,
    ): Int {
        if (items.isEmpty()) return 0
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        val canWriteExercise = granted.contains(
            HealthPermission.getWritePermission(ExerciseSessionRecord::class),
        )
        val canWriteActive = granted.contains(
            HealthPermission.getWritePermission(ActiveCaloriesBurnedRecord::class),
        )
        if (!canWriteExercise && !canWriteActive) return 0

        val zone = ZoneId.systemDefault()
        val toInsert = mutableListOf<androidx.health.connect.client.records.Record>()
        var count = 0
        for (item in items) {
            val clientId = item["clientRecordId"] as? String ?: continue
            val startMillis = (item["startMillis"] as? Number)?.toLong() ?: continue
            val endMillis = (item["endMillis"] as? Number)?.toLong() ?: continue
            val kcal = (item["kcal"] as? Number)?.toDouble() ?: 0.0
            val title = item["title"] as? String
            val version = (item["version"] as? Number)?.toLong() ?: 1L

            val start = Instant.ofEpochMilli(startMillis)
            val end = Instant.ofEpochMilli(
                if (endMillis > startMillis) endMillis else startMillis + 60_000L,
            )
            val offset = zone.rules.getOffset(start)

            if (canWriteExercise) {
                toInsert.add(
                    ExerciseSessionRecord(
                        startTime = start,
                        startZoneOffset = offset,
                        endTime = end,
                        endZoneOffset = offset,
                        metadata = Metadata.manualEntry(
                            clientRecordId = "${clientId}_session",
                            clientRecordVersion = version,
                        ),
                        exerciseType = ExerciseSessionRecord.EXERCISE_TYPE_OTHER_WORKOUT,
                        title = title,
                    ),
                )
            }
            if (canWriteActive && kcal > 0.0) {
                toInsert.add(
                    ActiveCaloriesBurnedRecord(
                        startTime = start,
                        startZoneOffset = offset,
                        endTime = end,
                        endZoneOffset = offset,
                        energy = Energy.kilocalories(kcal),
                        metadata = Metadata.manualEntry(
                            clientRecordId = "${clientId}_kcal",
                            clientRecordVersion = version,
                        ),
                    ),
                )
            }
            count++
        }
        if (toInsert.isEmpty()) return 0
        client.insertRecords(toInsert)
        return count
    }

    suspend fun upsertWeightRecords(
        context: Context,
        items: List<Map<String, Any?>>,
    ): Int {
        if (items.isEmpty()) return 0
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        if (!granted.contains(HealthPermission.getWritePermission(WeightRecord::class))) {
            return 0
        }
        val zone = ZoneId.systemDefault()
        val records = mutableListOf<WeightRecord>()
        for (item in items) {
            val clientId = item["clientRecordId"] as? String ?: continue
            val timeMillis = (item["timeMillis"] as? Number)?.toLong() ?: continue
            val kg = (item["kg"] as? Number)?.toDouble() ?: continue
            if (kg <= 0.0 || kg > 500.0) continue
            val version = (item["version"] as? Number)?.toLong() ?: 1L

            val instant = Instant.ofEpochMilli(timeMillis)
            val offset = zone.rules.getOffset(instant)
            records.add(
                WeightRecord(
                    time = instant,
                    zoneOffset = offset,
                    weight = Mass.kilograms(kg),
                    metadata = Metadata.manualEntry(
                        clientRecordId = clientId,
                        clientRecordVersion = version,
                    ),
                ),
            )
        }
        if (records.isEmpty()) return 0
        client.insertRecords(records)
        return records.size
    }

    suspend fun upsertHydrationRecords(
        context: Context,
        items: List<Map<String, Any?>>,
    ): Int {
        if (items.isEmpty()) return 0
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        if (!granted.contains(HealthPermission.getWritePermission(HydrationRecord::class))) {
            return 0
        }
        val zone = ZoneId.systemDefault()
        val records = mutableListOf<HydrationRecord>()
        for (item in items) {
            val clientId = item["clientRecordId"] as? String ?: continue
            val startMillis = (item["startMillis"] as? Number)?.toLong() ?: continue
            val endMillis = (item["endMillis"] as? Number)?.toLong() ?: continue
            val ml = (item["ml"] as? Number)?.toDouble() ?: continue
            if (ml <= 0.0) continue
            val version = (item["version"] as? Number)?.toLong() ?: 1L

            val start = Instant.ofEpochMilli(startMillis)
            val end = Instant.ofEpochMilli(
                if (endMillis > startMillis) endMillis else startMillis + 60_000L,
            )
            val offset = zone.rules.getOffset(start)
            records.add(
                HydrationRecord(
                    startTime = start,
                    startZoneOffset = offset,
                    endTime = end,
                    endZoneOffset = offset,
                    volume = Volume.milliliters(ml),
                    metadata = Metadata.manualEntry(
                        clientRecordId = clientId,
                        clientRecordVersion = version,
                    ),
                ),
            )
        }
        if (records.isEmpty()) return 0
        client.insertRecords(records)
        return records.size
    }

    // Daily energy works independently of exercise-session access.
    suspend fun hasWorkoutReadPermissions(context: Context): Boolean {
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        return HealthPermission.getReadPermission(ActiveCaloriesBurnedRecord::class) in granted ||
            HealthPermission.getReadPermission(TotalCaloriesBurnedRecord::class) in granted
    }

    /**
     * Whether `READ_ACTIVE_CALORIES_BURNED` is granted for aggregating daily
     * active energy (excluding BMR) from Health Connect.
     */
    suspend fun hasActiveCaloriesReadPermission(context: Context): Boolean {
        val client = HealthConnectClient.getOrCreate(context)
        val needed = HealthPermission.getReadPermission(ActiveCaloriesBurnedRecord::class)
        return client.permissionController.getGrantedPermissions().contains(needed)
    }

    /**
     * Reads Health Connect's deduplicated daily active calories for each
     * `[fromMillis, toMillis)` window using `ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL`.
     */
    suspend fun readDailyActiveCalories(
        context: Context,
        dayWindows: List<Map<String, Any?>>,
    ): List<Map<String, Any?>> {
        val client = HealthConnectClient.getOrCreate(context)
        val granted = client.permissionController.getGrantedPermissions()
        val canReadActive = granted.contains(
            HealthPermission.getReadPermission(ActiveCaloriesBurnedRecord::class),
        )
        val canReadTotal = granted.contains(
            HealthPermission.getReadPermission(TotalCaloriesBurnedRecord::class),
        )
        val results = mutableListOf<Map<String, Any?>>()
        for (window in dayWindows) {
            val dayKey = window["dayKey"] as? String ?: continue
            val fromMillis = (window["fromMillis"] as? Number)?.toLong() ?: continue
            val toMillis = (window["toMillis"] as? Number)?.toLong() ?: continue
            if (toMillis <= fromMillis) continue

            val range = TimeRangeFilter.between(
                Instant.ofEpochMilli(fromMillis),
                Instant.ofEpochMilli(toMillis),
            )
            var kcal = if (canReadActive) externalActive(client, range, context.packageName) else 0.0
            if (kcal <= 0 && canReadTotal) {
                val total = externalTotal(client, range, fromMillis, toMillis, context.packageName)
                if (total.coveredMs > 0 && total.coveredMs < (toMillis - fromMillis) * 0.45) {
                    kcal = total.kcal
                }
            }
            results.add(mapOf("dayKey" to dayKey, "kcal" to kcal))
        }
        return results
    }

    /**
     * Sessions that START inside `[from, to)`, as plain maps for the method
     * channel. Paged to exhaustion: Health Connect caps a response and hands
     * back a token, and stopping at the first page would silently drop the
     * older half of a long catch-up import.
     */
    suspend fun readExerciseSessions(
        context: Context,
        fromMillis: Long,
        toMillis: Long,
    ): List<Map<String, Any?>> {
        val client = HealthConnectClient.getOrCreate(context)
        val timeRange = TimeRangeFilter.between(
            Instant.ofEpochMilli(fromMillis),
            Instant.ofEpochMilli(toMillis),
        )

        val grants = client.permissionController.getGrantedPermissions()
        if (HealthPermission.getReadPermission(ExerciseSessionRecord::class) !in grants) return emptyList()
        val sessions = mutableListOf<Map<String, Any?>>()
        var pageToken: String? = null
        do {
            val response = client.readRecords(
                ReadRecordsRequest(
                    recordType = ExerciseSessionRecord::class,
                    timeRangeFilter = timeRange,
                    pageToken = pageToken,
                ),
            )
            for (record in response.records) {
                if (record.metadata.dataOrigin.packageName == context.packageName) continue
                sessions.add(
                    mapOf(
                        "uuid" to record.metadata.id,
                        "selfPackage" to context.packageName,
                        "canReadTotal" to (HealthPermission.getReadPermission(TotalCaloriesBurnedRecord::class) in grants),
                        "activityTypeName" to exerciseTypeName(record.exerciseType),
                        "startMillis" to record.startTime.toEpochMilli(),
                        "endMillis" to record.endTime.toEpochMilli(),
                        "sourceName" to record.metadata.dataOrigin.packageName,
                    ),
                )
            }
            pageToken = response.pageToken
        } while (pageToken != null)

        return sessions
    }

    /**
     * Health Connect's exercise type as the name the import's compendium
     * lookup expects — the `HealthWorkoutActivityType` spelling the plugin
     * used to hand over, so nothing above the data-source layer changes.
     *
     * Written as type-to-name rather than the plugin's name-to-type map on
     * purpose. Three Health Connect types are the target of several names
     * (dancing, skiing, wheelchair), and the plugin resolves those by taking
     * the first key out of a `hashMapOf` — an arbitrary choice that can differ
     * between runs. Naming the one canonical spelling here makes the answer
     * deterministic, and picks the spelling the compendium table actually
     * carries.
     *
     * A type absent from this table is reported as "OTHER", which the import
     * does not find in its compendium and turns into a custom activity named
     * "Other" — the same thing an unmapped type did through the plugin.
     */
    private fun exerciseTypeName(exerciseType: Int): String = when (exerciseType) {
        ExerciseSessionRecord.EXERCISE_TYPE_FOOTBALL_AMERICAN -> "AMERICAN_FOOTBALL"
        ExerciseSessionRecord.EXERCISE_TYPE_FOOTBALL_AUSTRALIAN -> "AUSTRALIAN_FOOTBALL"
        ExerciseSessionRecord.EXERCISE_TYPE_BADMINTON -> "BADMINTON"
        ExerciseSessionRecord.EXERCISE_TYPE_BASEBALL -> "BASEBALL"
        ExerciseSessionRecord.EXERCISE_TYPE_BASKETBALL -> "BASKETBALL"
        ExerciseSessionRecord.EXERCISE_TYPE_BIKING -> "BIKING"
        ExerciseSessionRecord.EXERCISE_TYPE_BOXING -> "BOXING"
        ExerciseSessionRecord.EXERCISE_TYPE_CALISTHENICS -> "CALISTHENICS"
        ExerciseSessionRecord.EXERCISE_TYPE_CRICKET -> "CRICKET"
        // One Health Connect type, three plugin names, all three the same
        // compendium code (03015).
        ExerciseSessionRecord.EXERCISE_TYPE_DANCING -> "DANCING"
        ExerciseSessionRecord.EXERCISE_TYPE_ELLIPTICAL -> "ELLIPTICAL"
        ExerciseSessionRecord.EXERCISE_TYPE_FENCING -> "FENCING"
        ExerciseSessionRecord.EXERCISE_TYPE_FRISBEE_DISC -> "FRISBEE_DISC"
        ExerciseSessionRecord.EXERCISE_TYPE_GOLF -> "GOLF"
        ExerciseSessionRecord.EXERCISE_TYPE_GUIDED_BREATHING -> "GUIDED_BREATHING"
        ExerciseSessionRecord.EXERCISE_TYPE_GYMNASTICS -> "GYMNASTICS"
        ExerciseSessionRecord.EXERCISE_TYPE_HANDBALL -> "HANDBALL"
        ExerciseSessionRecord.EXERCISE_TYPE_HIGH_INTENSITY_INTERVAL_TRAINING ->
            "HIGH_INTENSITY_INTERVAL_TRAINING"
        ExerciseSessionRecord.EXERCISE_TYPE_HIKING -> "HIKING"
        ExerciseSessionRecord.EXERCISE_TYPE_ICE_SKATING -> "ICE_SKATING"
        ExerciseSessionRecord.EXERCISE_TYPE_MARTIAL_ARTS -> "MARTIAL_ARTS"
        ExerciseSessionRecord.EXERCISE_TYPE_PARAGLIDING -> "PARAGLIDING"
        ExerciseSessionRecord.EXERCISE_TYPE_PILATES -> "PILATES"
        ExerciseSessionRecord.EXERCISE_TYPE_RACQUETBALL -> "RACQUETBALL"
        ExerciseSessionRecord.EXERCISE_TYPE_ROCK_CLIMBING -> "ROCK_CLIMBING"
        ExerciseSessionRecord.EXERCISE_TYPE_ROWING -> "ROWING"
        ExerciseSessionRecord.EXERCISE_TYPE_ROWING_MACHINE -> "ROWING_MACHINE"
        ExerciseSessionRecord.EXERCISE_TYPE_RUGBY -> "RUGBY"
        ExerciseSessionRecord.EXERCISE_TYPE_RUNNING -> "RUNNING"
        ExerciseSessionRecord.EXERCISE_TYPE_RUNNING_TREADMILL -> "RUNNING_TREADMILL"
        ExerciseSessionRecord.EXERCISE_TYPE_SAILING -> "SAILING"
        ExerciseSessionRecord.EXERCISE_TYPE_SCUBA_DIVING -> "SCUBA_DIVING"
        ExerciseSessionRecord.EXERCISE_TYPE_SKATING -> "SKATING"
        // DOWNHILL_SKIING and SKIING share compendium code 19075;
        // CROSS_COUNTRY_SKIING (19080) is a different activity Health Connect
        // does not distinguish, so the generic spelling is the honest one.
        ExerciseSessionRecord.EXERCISE_TYPE_SKIING -> "SKIING"
        ExerciseSessionRecord.EXERCISE_TYPE_SNOWBOARDING -> "SNOWBOARDING"
        ExerciseSessionRecord.EXERCISE_TYPE_SNOWSHOEING -> "SNOWSHOEING"
        ExerciseSessionRecord.EXERCISE_TYPE_SOFTBALL -> "SOFTBALL"
        ExerciseSessionRecord.EXERCISE_TYPE_SQUASH -> "SQUASH"
        ExerciseSessionRecord.EXERCISE_TYPE_STAIR_CLIMBING -> "STAIR_CLIMBING"
        ExerciseSessionRecord.EXERCISE_TYPE_STAIR_CLIMBING_MACHINE -> "STAIR_CLIMBING_MACHINE"
        ExerciseSessionRecord.EXERCISE_TYPE_STRENGTH_TRAINING -> "STRENGTH_TRAINING"
        ExerciseSessionRecord.EXERCISE_TYPE_SURFING -> "SURFING"
        ExerciseSessionRecord.EXERCISE_TYPE_SWIMMING_OPEN_WATER -> "SWIMMING_OPEN_WATER"
        ExerciseSessionRecord.EXERCISE_TYPE_SWIMMING_POOL -> "SWIMMING_POOL"
        ExerciseSessionRecord.EXERCISE_TYPE_TABLE_TENNIS -> "TABLE_TENNIS"
        ExerciseSessionRecord.EXERCISE_TYPE_TENNIS -> "TENNIS"
        ExerciseSessionRecord.EXERCISE_TYPE_VOLLEYBALL -> "VOLLEYBALL"
        ExerciseSessionRecord.EXERCISE_TYPE_WALKING -> "WALKING"
        ExerciseSessionRecord.EXERCISE_TYPE_WATER_POLO -> "WATER_POLO"
        ExerciseSessionRecord.EXERCISE_TYPE_WEIGHTLIFTING -> "WEIGHTLIFTING"
        // WHEELCHAIR_RUN_PACE and WHEELCHAIR_WALK_PACE are HealthKit
        // spellings of the same Health Connect type.
        ExerciseSessionRecord.EXERCISE_TYPE_WHEELCHAIR -> "WHEELCHAIR"
        ExerciseSessionRecord.EXERCISE_TYPE_YOGA -> "YOGA"

        // Types the plugin's table never mapped, so they arrived as OTHER and
        // became a custom activity. Each of these does have a compendium
        // counterpart the import can use, so naming them is a small
        // improvement over the behaviour being replaced.
        ExerciseSessionRecord.EXERCISE_TYPE_SOCCER -> "SOCCER"
        ExerciseSessionRecord.EXERCISE_TYPE_BIKING_STATIONARY -> "BIKING_STATIONARY"
        ExerciseSessionRecord.EXERCISE_TYPE_ICE_HOCKEY -> "HOCKEY"
        ExerciseSessionRecord.EXERCISE_TYPE_STRETCHING -> "FLEXIBILITY"
        // The compendium table also carries JUMP_ROPE, but Health Connect has
        // no exercise type for it in connect-client 1.1.0-alpha11 — a skipping
        // session arrives as OTHER_WORKOUT and becomes a custom activity.

        else -> "OTHER"
    }
}
