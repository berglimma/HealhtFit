import XCTest
@testable import HealthFit

final class RunTrackingTests: XCTestCase {
    func testSpeedClassificationThresholds() {
        XCTAssertEqual(RunTrackingMath.activityState(fromSpeedMetersPerSecond: 0.2), .stationary)
        XCTAssertEqual(RunTrackingMath.activityState(fromSpeedMetersPerSecond: 0.5), .walking)
        XCTAssertEqual(RunTrackingMath.activityState(fromSpeedMetersPerSecond: 1.5), .walking)
        XCTAssertEqual(RunTrackingMath.activityState(fromSpeedMetersPerSecond: 2.0), .running)
        XCTAssertEqual(RunTrackingMath.activityState(fromSpeedMetersPerSecond: 3.5), .running)
    }

    func testCyclingSpeedClassification() {
        XCTAssertEqual(
            RunTrackingMath.activityState(fromSpeedMetersPerSecond: 0.3, modality: .cycling),
            .stationary
        )
        XCTAssertEqual(
            RunTrackingMath.activityState(fromSpeedMetersPerSecond: 3.0, modality: .cycling),
            .lightCycling
        )
        XCTAssertEqual(
            RunTrackingMath.activityState(fromSpeedMetersPerSecond: 5.5, modality: .cycling),
            .hardCycling
        )
    }

    func testWalkingSpeedClassification() {
        XCTAssertEqual(
            RunTrackingMath.activityState(fromSpeedMetersPerSecond: 0.2, modality: .walking),
            .stationary
        )
        XCTAssertEqual(
            RunTrackingMath.activityState(fromSpeedMetersPerSecond: 1.2, modality: .walking),
            .walking
        )
        XCTAssertEqual(
            RunTrackingMath.activityState(fromSpeedMetersPerSecond: 2.5, modality: .walking),
            .running
        )
        XCTAssertTrue(OutdoorCardioModality.walking.usesFootTracking)
        XCTAssertTrue(OutdoorCardioModality.running.usesFootTracking)
        XCTAssertFalse(OutdoorCardioModality.cycling.usesFootTracking)
    }

    func testEstimatedStepsFromDistance() {
        XCTAssertEqual(RunTrackingMath.estimatedSteps(distanceKm: 0), 0)
        XCTAssertEqual(RunTrackingMath.estimatedSteps(distanceKm: 1), 1_312)
        XCTAssertEqual(RunTrackingMath.estimatedSteps(distanceKm: 0.5), 656)
    }

    func testEstimatedCaloriesUsesMETAndWeight() {
        let calories = RunTrackingMath.estimatedCalories(
            weightKg: 70,
            elapsedSeconds: 3600,
            activityState: .running,
            speedMetersPerSecond: nil
        )
        // 9.8 MET × 70 kg × 1 h
        XCTAssertEqual(calories, 9.8 * 70, accuracy: 0.01)
    }

    func testElapsedClockAlwaysIncludesHours() {
        XCTAssertEqual(DurationFormatting.formatElapsedClock(seconds: 0), "0:00:00")
        XCTAssertEqual(DurationFormatting.formatElapsedClock(seconds: 65), "0:01:05")
        XCTAssertEqual(DurationFormatting.formatElapsedClock(seconds: 3661), "1:01:01")
    }

    func testRouteCoordinateRoundTrip() throws {
        let point = RouteCoordinate(latitude: -23.55, longitude: -46.63, altitude: 760)
        let data = try JSONEncoder().encode([point])
        let decoded = try JSONDecoder().decode([RouteCoordinate].self, from: data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].latitude, -23.55, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].longitude, -46.63, accuracy: 0.0001)
    }

    func testWorkoutSessionPersistsRouteAndSteps() throws {
        var session = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Corrida livre",
            totalExercises: 1
        )
        session.routePoints = [
            RouteCoordinate(latitude: -23.55, longitude: -46.63),
            RouteCoordinate(latitude: -23.551, longitude: -46.631)
        ]
        session.stepCount = 420
        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(WorkoutSession.self, from: data)
        XCTAssertEqual(decoded.routePoints.count, 2)
        XCTAssertEqual(decoded.stepCount, 420)
    }

    func testRunningAndOutdoorGPSFlags() {
        let run = CardioWorkoutConfig(
            exercise: TestFixtures.runningExercise,
            intensity: .medium,
            isFreeRun: true
        )
        XCTAssertTrue(run.isRunningSession)
        XCTAssertTrue(run.isOutdoorGPSCardio)
        XCTAssertFalse(run.isOutdoorCyclingSession)

        let pedal = CardioExercise.catalog.first { $0.name == "Bicicleta pedal" }!
        let pedalConfig = CardioWorkoutConfig(exercise: pedal, intensity: .medium)
        XCTAssertFalse(pedalConfig.isRunningSession)
        XCTAssertTrue(pedalConfig.isOutdoorGPSCardio)
        XCTAssertTrue(pedalConfig.isOutdoorCyclingSession)

        let mtb = CardioExercise.catalog.first { $0.name == "Mountain bike" }!
        let mtbConfig = CardioWorkoutConfig(exercise: mtb, intensity: .high)
        XCTAssertTrue(mtbConfig.isOutdoorGPSCardio)
        XCTAssertTrue(mtbConfig.isOutdoorCyclingSession)

        let walk = CardioExercise.catalog.first { $0.name == "Caminhada" }!
        let walkConfig = CardioWorkoutConfig(exercise: walk, intensity: .medium)
        XCTAssertFalse(walkConfig.isRunningSession)
        XCTAssertTrue(walkConfig.isOutdoorGPSCardio)
        XCTAssertTrue(walkConfig.isOutdoorWalkingSession)
        XCTAssertFalse(walkConfig.isOutdoorCyclingSession)
        XCTAssertEqual(walkConfig.outdoorTrackingModality, .walking)
        XCTAssertTrue(walk.supportsOutdoorGPS)
        XCTAssertFalse(walk.supportsDistanceGoals)

        let ergo = CardioExercise.catalog.first { $0.name == "Bicicleta ergométrica" }!
        let ergoConfig = CardioWorkoutConfig(exercise: ergo, intensity: .medium)
        XCTAssertFalse(ergoConfig.isRunningSession)
        XCTAssertFalse(ergoConfig.isOutdoorGPSCardio)
        XCTAssertFalse(ergoConfig.isOutdoorCyclingSession)
    }

    func testWorkoutSessionIsRunningFromTitleAndRoute() {
        let byTitle = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Corrida livre",
            totalExercises: 1
        )
        XCTAssertTrue(byTitle.isRunningSession)
        XCTAssertTrue(byTitle.isOutdoorGPSCardio)

        var byRoute = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Outdoor",
            totalExercises: 1
        )
        byRoute.routePoints = [
            RouteCoordinate(latitude: -23.55, longitude: -46.63),
            RouteCoordinate(latitude: -23.551, longitude: -46.631)
        ]
        XCTAssertTrue(byRoute.isRunningSession)
        XCTAssertTrue(byRoute.isOutdoorGPSCardio)

        let bike = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Bicicleta pedal",
            totalExercises: 1
        )
        XCTAssertFalse(bike.isRunningSession)
        XCTAssertTrue(bike.isOutdoorCyclingSession)
        XCTAssertTrue(bike.isOutdoorGPSCardio)

        let walk = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Caminhada",
            totalExercises: 1
        )
        XCTAssertFalse(walk.isRunningSession)
        XCTAssertTrue(walk.isOutdoorWalkingSession)
        XCTAssertTrue(walk.isOutdoorGPSCardio)
        XCTAssertEqual(walk.routePerformanceMetric, .pace)

        // Histórico legado ainda reconhece "caminhada rápida".
        let legacyWalk = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Caminhada Rápida",
            totalExercises: 1
        )
        XCTAssertTrue(legacyWalk.isOutdoorWalkingSession)
        XCTAssertTrue(legacyWalk.isOutdoorGPSCardio)

        let ergo = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Bicicleta ergométrica",
            totalExercises: 1
        )
        XCTAssertFalse(ergo.isRunningSession)
        XCTAssertFalse(ergo.isOutdoorGPSCardio)
    }

    func testDisplayPaceFromDistanceAndDuration() {
        var session = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Corrida livre",
            startedAt: Date(timeIntervalSince1970: 0),
            endedAt: Date(timeIntervalSince1970: 600),
            totalExercises: 1,
            completedDistanceKm: 2.0
        )
        XCTAssertEqual(session.displayDistanceKm, 2.0, accuracy: 0.001)
        XCTAssertEqual(session.displayPaceSecondsPerKm, 300)

        session.averagePaceSecondsPerKm = 280
        XCTAssertEqual(session.displayPaceSecondsPerKm, 280)
    }

    func testDistanceKmFromRoutePoints() {
        let a = RouteCoordinate(latitude: -23.5500, longitude: -46.6300)
        let b = RouteCoordinate(latitude: -23.5500, longitude: -46.6400)
        let km = RunTrackingMath.distanceKm(from: [a, b])
        XCTAssertGreaterThan(km, 0.8)
        XCTAssertLessThan(km, 1.3)
    }

    func testDisplayDistanceDoesNotUseTargetAsCompleted() {
        var session = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Corrida 5 km",
            totalExercises: 1,
            targetDistanceKm: 5.0,
            completedDistanceKm: nil
        )
        XCTAssertEqual(session.displayDistanceKm, 0, accuracy: 0.001)

        session.completedDistanceKm = 0
        XCTAssertEqual(session.displayDistanceKm, 0, accuracy: 0.001)
    }

    func testWalkingEstimateUsesWalkingPaceNotRunning() {
        let walk = CardioExercise.catalog.first { $0.name == "Caminhada" }!
        let walkConfig = CardioWorkoutConfig(
            exercise: walk,
            intensity: .medium,
            customTargetDistanceKm: 3
        )
        let run = CardioWorkoutConfig(
            exercise: TestFixtures.runningExercise,
            intensity: .medium,
            customTargetDistanceKm: 3
        )
        // 30 min: caminhada ~3 km @ 10'/km; corrida bem mais (ritmo ~6'/km).
        let walkKm = walkConfig.estimatedDistanceKm(elapsedSeconds: 30 * 60)
        let runKm = run.estimatedDistanceKm(elapsedSeconds: 30 * 60)
        XCTAssertEqual(walkKm, 3.0, accuracy: 0.05)
        XCTAssertGreaterThan(runKm, walkKm + 1.0)
        XCTAssertGreaterThan(walkConfig.targetDurationSeconds, run.targetDurationSeconds)
    }

    func testBikeDisplayDistanceFallsBackToRouteWhenCompletedIsZero() {
        var session = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Bicicleta pedal",
            startedAt: Date(timeIntervalSince1970: 0),
            endedAt: Date(timeIntervalSince1970: 1800),
            totalExercises: 1,
            completedDistanceKm: 0
        )
        session.routePoints = [
            RouteCoordinate(latitude: -23.5500, longitude: -46.6300),
            RouteCoordinate(latitude: -23.5500, longitude: -46.6400)
        ]
        XCTAssertTrue(session.isOutdoorCyclingSession)
        XCTAssertGreaterThan(session.displayDistanceKm, 0.8)
        XCTAssertNotNil(session.displayAverageSpeedKmh)

        let stats = WorkoutResultMediaStats.stats(for: session, isCardio: true)
        XCTAssertTrue(stats.contains(where: { $0.id == "km" && Double($0.value) ?? 0 > 0.5 }))
        XCTAssertTrue(stats.contains(where: { $0.id == "speed" }))
    }

    func testDistanceKmExcludesPausedSegments() {
        let a = RouteCoordinate(latitude: -23.5500, longitude: -46.6300, isPaused: false)
        let pause = RouteCoordinate(latitude: -23.5500, longitude: -46.6350, isPaused: true)
        let b = RouteCoordinate(latitude: -23.5500, longitude: -46.6400, isPaused: false)
        let all = RunTrackingMath.distanceKm(from: [a, pause, b], excludingPaused: false)
        let active = RunTrackingMath.distanceKm(from: [a, pause, b], excludingPaused: true)
        // active→pause ainda conta; só segmentos que começam em pausa são ignorados.
        XCTAssertGreaterThan(all, active)
        XCTAssertGreaterThan(active, 0.3)
        XCTAssertLessThan(active, all)
    }

    func testReconciledDistanceUsesPedometerWhenGPSImplausiblyLow() {
        // Caso real: ~32 min de corrida, GPS só 0,12 km, mas passos avançaram.
        let stepsForThreeKm = Int(RunTrackingMath.estimatedStepsPerKm * 3.0)
        let reconciled = RunTrackingMath.reconciledOutdoorDistanceKm(
            gpsKm: 0.12,
            stepCount: stepsForThreeKm,
            elapsedSeconds: 32 * 60 + 23,
            usesFootTracking: true
        )
        XCTAssertGreaterThan(reconciled, 2.5)
        XCTAssertLessThan(reconciled, 3.5)

        // Bike: não inventa km por passos.
        let bike = RunTrackingMath.reconciledOutdoorDistanceKm(
            gpsKm: 0.12,
            stepCount: stepsForThreeKm,
            elapsedSeconds: 32 * 60,
            usesFootTracking: false
        )
        XCTAssertEqual(bike, 0.12, accuracy: 0.001)
    }

    func testRoutePerformanceColoringFasterIsGreener() {
        // Segment speeds come from the destination point: 2.5 then 4.0 → median 3.25
        // 2.5/3.25 ≈ 0.77 → below; 4.0/3.25 ≈ 1.23 → optimal
        let slow = RouteCoordinate(
            latitude: -23.55,
            longitude: -46.63,
            timestamp: Date(timeIntervalSince1970: 0),
            speedMetersPerSecond: 1.0
        )
        let mid = RouteCoordinate(
            latitude: -23.5505,
            longitude: -46.6305,
            timestamp: Date(timeIntervalSince1970: 10),
            speedMetersPerSecond: 2.5
        )
        let fast = RouteCoordinate(
            latitude: -23.5510,
            longitude: -46.6310,
            timestamp: Date(timeIntervalSince1970: 20),
            speedMetersPerSecond: 4.0
        )
        let segments = RoutePerformanceColoring.segments(from: [slow, mid, fast], metric: .pace)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].band, .below)
        XCTAssertEqual(segments[1].band, .optimal)
        XCTAssertLessThan(segments[0].performanceScore, segments[1].performanceScore)
    }

    func testRoutePerformanceBandsRelativeToMedian() {
        let median = 3.0
        XCTAssertEqual(
            RoutePerformanceColoring.band(forSpeed: 3.3, medianMovingSpeed: median),
            .optimal
        ) // 110%
        XCTAssertEqual(
            RoutePerformanceColoring.band(forSpeed: 3.0, medianMovingSpeed: median),
            .intermediate
        )
        XCTAssertEqual(
            RoutePerformanceColoring.band(forSpeed: 2.7, medianMovingSpeed: median),
            .intermediate
        ) // exatamente 90% ainda é intermediário (< 90% = abaixo)
        XCTAssertEqual(
            RoutePerformanceColoring.band(forSpeed: 2.69, medianMovingSpeed: median),
            .below
        )
        XCTAssertEqual(
            RoutePerformanceColoring.band(forSpeed: 0.2, medianMovingSpeed: median),
            .stopped
        )
    }

    func testRoutePerformanceStoppedIsGrayNotRed() {
        let a = RouteCoordinate(
            latitude: -23.55,
            longitude: -46.63,
            timestamp: Date(timeIntervalSince1970: 0),
            speedMetersPerSecond: 3.0
        )
        let stopped = RouteCoordinate(
            latitude: -23.5501,
            longitude: -46.6301,
            timestamp: Date(timeIntervalSince1970: 5),
            speedMetersPerSecond: 0.1
        )
        let moving = RouteCoordinate(
            latitude: -23.5505,
            longitude: -46.6305,
            timestamp: Date(timeIntervalSince1970: 15),
            speedMetersPerSecond: 3.0
        )
        let segments = RoutePerformanceColoring.segments(from: [a, stopped, moving], metric: .speed)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].band, .stopped)
        XCTAssertEqual(segments[1].band, .intermediate)
        XCTAssertNotEqual(
            RoutePerformanceColoring.color(for: .stopped),
            RoutePerformanceColoring.color(for: .below)
        )
    }

    func testRoutePerformanceMedianHelper() {
        XCTAssertEqual(RoutePerformanceColoring.median(of: [1, 3, 2]), 2)
        XCTAssertEqual(RoutePerformanceColoring.median(of: [1, 2, 3, 4]), 2.5)
        XCTAssertNil(RoutePerformanceColoring.median(of: []))
    }

    func testRoutePerformanceDiscreteScoreMapping() {
        // Scores map to discrete bands (Color equality is unreliable across instances).
        XCTAssertEqual(RoutePerformanceBand.below.performanceScore, 0)
        XCTAssertEqual(RoutePerformanceBand.intermediate.performanceScore, 0.5)
        XCTAssertEqual(RoutePerformanceBand.optimal.performanceScore, 1)
        XCTAssertEqual(RoutePerformanceBand.stopped.performanceScore, -1)
        XCTAssertEqual(RoutePerformanceBand.paused.performanceScore, -2)
        XCTAssertNotEqual(
            RoutePerformanceColoring.color(for: .optimal),
            RoutePerformanceColoring.color(for: .below)
        )
        XCTAssertNotEqual(
            RoutePerformanceColoring.color(for: .intermediate),
            RoutePerformanceColoring.color(for: .below)
        )
        XCTAssertNotEqual(
            RoutePerformanceColoring.color(for: .stopped),
            RoutePerformanceColoring.color(for: .below)
        )
        XCTAssertNotEqual(
            RoutePerformanceColoring.color(for: .paused),
            RoutePerformanceColoring.color(for: .stopped)
        )
        XCTAssertNotEqual(
            RoutePerformanceColoring.color(for: .paused),
            RoutePerformanceColoring.color(for: .below)
        )
    }

    func testRoutePerformancePausedSegmentsAreBlue() {
        let active = RouteCoordinate(
            latitude: -23.55,
            longitude: -46.63,
            timestamp: Date(timeIntervalSince1970: 0),
            speedMetersPerSecond: 3.0,
            isPaused: false
        )
        let pausing = RouteCoordinate(
            latitude: -23.5502,
            longitude: -46.6302,
            timestamp: Date(timeIntervalSince1970: 10),
            speedMetersPerSecond: 0.5,
            isPaused: true
        )
        let stillPaused = RouteCoordinate(
            latitude: -23.5504,
            longitude: -46.6304,
            timestamp: Date(timeIntervalSince1970: 20),
            speedMetersPerSecond: 0.2,
            isPaused: true
        )
        let resume = RouteCoordinate(
            latitude: -23.5508,
            longitude: -46.6308,
            timestamp: Date(timeIntervalSince1970: 30),
            speedMetersPerSecond: 3.2,
            isPaused: false
        )
        let segments = RoutePerformanceColoring.segments(
            from: [active, pausing, stillPaused, resume],
            metric: .pace
        )
        XCTAssertEqual(segments.count, 3)
        // Qualquer extremo em pausa → segmento azul.
        XCTAssertEqual(segments[0].band, .paused)
        XCTAssertEqual(segments[1].band, .paused)
        XCTAssertEqual(segments[2].band, .paused)
        XCTAssertEqual(segments[0].performanceScore, RoutePerformanceBand.paused.performanceScore)
    }

    func testCoalescedSegmentsGroupContiguousBands() {
        // Rota com mesma faixa em sequência deve virar UMA polyline, não uma por ponto:
        // um overlay por ponto GPS travava o mapa ao vivo.
        var points: [RouteCoordinate] = []
        for index in 0..<40 {
            points.append(
                RouteCoordinate(
                    latitude: -23.55 + Double(index) * 0.0002,
                    longitude: -46.63,
                    timestamp: Date(timeIntervalSince1970: Double(index) * 5),
                    speedMetersPerSecond: 3.0
                )
            )
        }
        let polylines = RoutePerformanceColoring.coalescedSegments(from: points, metric: .pace)
        XCTAssertEqual(polylines.count, 1)
        XCTAssertEqual(polylines[0].band, .intermediate)
        XCTAssertEqual(polylines[0].coordinates.count, points.count)
        XCTAssertEqual(RoutePerformanceColoring.segments(from: points, metric: .pace).count, 39)
    }

    func testCoalescedSegmentsSplitOnBandChange() {
        // Mediana em movimento = 3.0: 1.0 → abaixo, 3.0 → intermediário, 6.0 → ótimo.
        let speeds: [Double] = [3.0, 1.0, 1.0, 3.0, 3.0, 6.0]
        let points = speeds.enumerated().map { index, speed in
            RouteCoordinate(
                latitude: -23.55 + Double(index) * 0.0004,
                longitude: -46.63,
                timestamp: Date(timeIntervalSince1970: Double(index) * 10),
                speedMetersPerSecond: speed
            )
        }
        let polylines = RoutePerformanceColoring.coalescedSegments(from: points)
        XCTAssertEqual(polylines.map(\.band), [.below, .intermediate, .optimal])
        // Trechos vizinhos compartilham o ponto de fronteira (linha sem buracos).
        XCTAssertEqual(polylines[0].coordinates.count, 3)
        XCTAssertEqual(polylines[1].coordinates.count, 3)
        XCTAssertEqual(polylines[2].coordinates.count, 2)
        XCTAssertEqual(polylines.map(\.id), [0, 2, 4])
    }

    func testCoalescedSegmentsKeepPausedRunContiguous() {
        let speeds: [Double] = [3.0, 0.5, 0.2, 3.2]
        let points = speeds.enumerated().map { index, speed in
            RouteCoordinate(
                latitude: -23.55 + Double(index) * 0.0002,
                longitude: -46.63,
                timestamp: Date(timeIntervalSince1970: Double(index) * 10),
                speedMetersPerSecond: speed,
                isPaused: index == 1 || index == 2
            )
        }
        let polylines = RoutePerformanceColoring.coalescedSegments(from: points)
        // Todos os três segmentos são de pausa → uma única polyline azul.
        XCTAssertEqual(polylines.count, 1)
        XCTAssertEqual(polylines[0].band, .paused)
        XCTAssertEqual(polylines[0].coordinates.count, 4)
    }

    func testCoalescedSegmentIDsAreStableAcrossCalls() {
        let points = (0..<30).map { index in
            RouteCoordinate(
                latitude: -23.55 + Double(index) * 0.0003,
                longitude: -46.63,
                timestamp: Date(timeIntervalSince1970: Double(index) * 4),
                speedMetersPerSecond: index.isMultiple(of: 2) ? 1.0 : 5.0
            )
        }
        let first = RoutePerformanceColoring.coalescedSegments(from: points)
        let second = RoutePerformanceColoring.coalescedSegments(from: points)
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        XCTAssertEqual(first.map(\.band), second.map(\.band))
    }

    func testDownsampledRouteCapsPointsAndKeepsPauseBoundaries() {
        var points: [RouteCoordinate] = []
        for index in 0..<5_000 {
            points.append(
                RouteCoordinate(
                    latitude: -23.55 + Double(index) * 0.00002,
                    longitude: -46.63,
                    timestamp: Date(timeIntervalSince1970: Double(index)),
                    speedMetersPerSecond: 3.0,
                    isPaused: (2_000..<2_010).contains(index)
                )
            )
        }
        let reduced = RoutePerformanceColoring.downsampled(points)
        XCTAssertLessThanOrEqual(reduced.count, RoutePerformanceColoring.maxDrawnRoutePoints)
        XCTAssertEqual(reduced.first?.latitude, points.first?.latitude)
        XCTAssertEqual(reduced.last?.latitude, points.last?.latitude)
        XCTAssertTrue(reduced.contains { $0.isPaused })

        // Rotas curtas passam intactas.
        let short = Array(points.prefix(10))
        XCTAssertEqual(RoutePerformanceColoring.downsampled(short).count, 10)
    }

    func testRouteCoordinatePersistsPausedFlag() throws {
        let point = RouteCoordinate(
            latitude: -23.55,
            longitude: -46.63,
            isPaused: true
        )
        let data = try JSONEncoder().encode([point])
        let decoded = try JSONDecoder().decode([RouteCoordinate].self, from: data)
        XCTAssertTrue(decoded[0].isPaused)
    }

    func testWorkoutSessionPersistsPausedDuration() throws {
        var session = WorkoutSession(
            workoutSheetId: UUID(),
            workoutTitle: "Cardio — Bike",
            totalExercises: 1,
            pausedDurationSeconds: 125
        )
        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(WorkoutSession.self, from: data)
        XCTAssertEqual(decoded.pausedDurationSeconds, 125)
        XCTAssertEqual(decoded.activeDurationSeconds, max(0, Int(decoded.duration) - 125))
    }

    func testCatalogIncludesBikeModalities() {
        let names = Set(CardioExercise.catalog.map(\.name))
        XCTAssertTrue(names.contains("Mountain bike"))
        XCTAssertTrue(names.contains("Bicicleta pedal"))
        XCTAssertTrue(names.contains("Bicicleta ergométrica"))
        XCTAssertFalse(names.contains("Bicicleta"))
    }
}
