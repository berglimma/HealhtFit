import Combine
import CoreLocation
import CoreMotion
import Foundation

/// Rastreia GPS, passos e estado de movimento durante cardio outdoor (corrida, caminhada ou bike).
@MainActor
final class RunTrackingService: NSObject, ObservableObject {
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var locationDeniedMessage: String?
    @Published private(set) var currentLocation: CLLocation?
    @Published private(set) var routePoints: [RouteCoordinate] = []
    @Published private(set) var distanceMeters: Double = 0
    @Published private(set) var currentSpeedMetersPerSecond: Double = 0
    @Published private(set) var activityState: RunningActivityState = .unknown
    @Published private(set) var stepCount: Int = 0
    @Published private(set) var isPedometerAvailable: Bool = false
    @Published private(set) var isTracking = false
    /// Pausa do treino: GPS continua (segmentos azuis); distância de desempenho não avança.
    @Published private(set) var isPaused = false

    /// Corrida, caminhada ou ciclismo — afeta classificação de movimento e pedômetro.
    private(set) var modality: OutdoorCardioModality = .running

    /// Weak handle for CoreLocation callbacks (Swift 6 — no capturing var `self` into Tasks).
    private nonisolated(unsafe) weak var nonisolatedWeakSelf: RunTrackingService?

    private let locationManager = CLLocationManager()
    private let pedometer = CMPedometer()
    private let motionActivityManager = CMMotionActivityManager()
    private var sessionStartDate: Date?
    private var lastAcceptedLocation: CLLocation?
    private var usesPedometerSteps = false
    private var motionActivityAvailable = false
    /// Passos brutos do pedômetro (sessão); offset exclui o que foi contado em pausa.
    private var latestPedometerRaw = 0
    private var pedometerOffset = 0
    private var pedometerRawWhenPaused: Int?
    /// Evita restart agressivo do GPS em cada transição inactive/active (lock/unlock).
    private var lastForegroundResumeAt: Date?
    /// Evita pedir Always em loop no delegate (EXC_BAD_ACCESS / stack overflow).
    private var didRequestAlwaysAuthorization = false
    /// Distância mínima entre updates GPS em treino ativo (reduz flood na UI após wake).
    private static let activeDistanceFilterMeters: CLLocationDistance = 6
    /// Tênis: cobertura de quadra — filtro menor para capturar laterais e gerar Flyover.
    private static let tennisActiveDistanceFilterMeters: CLLocationDistance = 2
    /// Surf/Kite: prioriza GPS do Apple Watch (iPhone em terra).
    private var prefersWatchGPS = false
    private var lastWatchGPSAt: Date?

    var distanceKm: Double { distanceMeters / 1_000.0 }

    var hasUsableRoute: Bool { routePoints.count >= 2 }

    var startCoordinate: CLLocationCoordinate2D? {
        routePoints.first?.coordinate
    }

    override init() {
        super.init()
        nonisolatedWeakSelf = self
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = Self.activeDistanceFilterMeters
        locationManager.activityType = .fitness
        // Em treino ativo o GPS não pode auto-pausar: senão a rota e a distância
        // ficam zeradas até o usuário pausar/retomar (que “acorda” o Core Location).
        locationManager.pausesLocationUpdatesAutomatically = false
        authorizationStatus = locationManager.authorizationStatus
        isPedometerAvailable = CMPedometer.isStepCountingAvailable()
        motionActivityAvailable = CMMotionActivityManager.isActivityAvailable()
    }

    func prepareForSession(modality: OutdoorCardioModality = .running) {
        self.modality = modality
        prefersWatchGPS = modality.isWaterSport
        lastWatchGPSAt = nil
        locationDeniedMessage = nil
        requestLocationPermissionIfNeeded()
    }

    /// Compatível com chamadas antigas de Corrida.
    func prepareForRun() {
        prepareForSession(modality: .running)
    }

    func start(modality: OutdoorCardioModality? = nil) {
        if let modality {
            self.modality = modality
        }
        guard !isTracking else { return }
        locationDeniedMessage = nil
        sessionStartDate = .now
        routePoints = []
        distanceMeters = 0
        stepCount = 0
        currentSpeedMetersPerSecond = 0
        activityState = .unknown
        lastAcceptedLocation = nil
        usesPedometerSteps = false
        latestPedometerRaw = 0
        pedometerOffset = 0
        pedometerRawWhenPaused = nil
        isPaused = false
        isTracking = true
        lastWatchGPSAt = nil
        prefersWatchGPS = self.modality.isWaterSport
        // `didRequestAlwaysAuthorization` NÃO é zerado aqui: `prepareForSession()`
        // roda logo antes de `start()` e resetar abriria o alerta de Always duas
        // vezes seguidas, deixando a tela travada no momento do "Iniciar".

        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
        requestLocationPermissionIfNeeded()
        startLocationUpdatesIfAuthorized(forceImmediateFix: true)
        if self.modality.usesFootTracking {
            startPedometer()
        } else {
            isPedometerAvailable = false
        }
        startMotionActivityUpdates()
    }

    /// Pausa/retoma o treino: localização continua para pintar a rota em azul.
    func setPaused(_ paused: Bool) {
        guard isTracking, isPaused != paused else { return }
        isPaused = paused
        if paused {
            activityState = .stationary
            currentSpeedMetersPerSecond = 0
            pedometerRawWhenPaused = latestPedometerRaw
            // Marca o ponto de entrada na pausa (segmento azul no mapa).
            if let location = currentLocation ?? lastAcceptedLocation {
                appendBoundaryRoutePoint(location, isPaused: true)
            }
            // Na pausa do treino: precisão menor + filtro maior (menos ciclos GPS/rádio).
            locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            locationManager.distanceFilter = 25
            locationManager.pausesLocationUpdatesAutomatically = true
        } else {
            applyActiveTrackingAccuracy()
            // Reativa entrega de localizações (auto-pause do sistema pode ter parado o stream).
            startLocationUpdatesIfAuthorized(forceImmediateFix: true)
            // Exclui passos acumulados só durante a pausa.
            if let rawAtPause = pedometerRawWhenPaused {
                pedometerOffset += max(0, latestPedometerRaw - rawAtPause)
            }
            pedometerRawWhenPaused = nil
            if usesPedometerSteps {
                stepCount = max(0, latestPedometerRaw - pedometerOffset)
            }
            // Evita somar o deslocamento durante a pausa na distância de treino.
            if let location = currentLocation {
                lastAcceptedLocation = location
                appendBoundaryRoutePoint(location, isPaused: false)
            }
        }
    }

    /// Insere ponto de fronteira pausa/ativo (pode coincidir com o anterior se o flag mudou).
    private func appendBoundaryRoutePoint(_ location: CLLocation, isPaused: Bool) {
        let point = RouteCoordinate(location: location, isPaused: isPaused)
        if let last = routePoints.last,
           last.isPaused == isPaused {
            let moved = CLLocation(latitude: last.latitude, longitude: last.longitude)
                .distance(from: location)
            if moved < 1 { return }
        }
        routePoints.append(point)
        lastAcceptedLocation = location
        currentLocation = location
    }

    func stop() {
        guard isTracking else { return }
        isTracking = false
        isPaused = false
        locationManager.pausesLocationUpdatesAutomatically = true
        locationManager.stopUpdatingLocation()
        locationManager.allowsBackgroundLocationUpdates = false
        pedometer.stopUpdates()
        if motionActivityAvailable {
            motionActivityManager.stopActivityUpdates()
        }
        if modality.usesFootTracking, !usesPedometerSteps {
            stepCount = max(stepCount, RunTrackingMath.estimatedSteps(distanceKm: distanceKm))
        }
    }

    /// Distância GPS assim que há progresso real (libera a UI com qualquer avanço ≥ 0,5 m).
    var gpsDistanceKmIfAvailable: Double? {
        guard distanceMeters >= 0.5 else { return nil }
        return distanceKm
    }

    /// Reativa GPS após desbloqueio / retorno ao foreground (debounced).
    func handleAppBecameActive() {
        guard isTracking else { return }
        let now = Date()
        if let last = lastForegroundResumeAt, now.timeIntervalSince(last) < 1.2 {
            return
        }
        lastForegroundResumeAt = now
        // Não pedir Always de novo no resume — só liga o stream (evita jank/freeze no simulador).
        if !isPaused {
            applyActiveTrackingAccuracy()
            requestPreciseLocationIfNeeded()
        }
        #if targetEnvironment(simulator)
        // Simulador: one-shot `requestLocation` no resume costuma travar a UI.
        startLocationUpdatesIfAuthorized(forceImmediateFix: false)
        #else
        let needsImmediateFix = currentLocation.map { now.timeIntervalSince($0.timestamp) > 8 } ?? true
        startLocationUpdatesIfAuthorized(forceImmediateFix: needsImmediateFix)
        #endif
    }

    /// Garante entrega em background sem reiniciar o stream (lock / inactive).
    func ensureBackgroundLocationDelivery() {
        guard isTracking else { return }
        let status = locationManager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true
        if !isPaused {
            applyActiveTrackingAccuracy()
        }
        locationManager.startUpdatingLocation()
    }

    private func applyActiveTrackingAccuracy() {
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = modality == .tennis
            ? Self.tennisActiveDistanceFilterMeters
            : Self.activeDistanceFilterMeters
        locationManager.pausesLocationUpdatesAutomatically = false
    }

    private func requestLocationPermissionIfNeeded() {
        let status = locationManager.authorizationStatus
        authorizationStatus = status
        switch status {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            // Escalona para Always para continuar a rota com a tela bloqueada.
            if !didRequestAlwaysAuthorization {
                didRequestAlwaysAuthorization = true
                locationManager.requestAlwaysAuthorization()
            }
        case .denied, .restricted:
            locationDeniedMessage = Self.deniedMessage
        case .authorizedAlways:
            break
        @unknown default:
            break
        }
    }

    private static let deniedMessage =
        "Localização negada. Ative em Ajustes → HealthFit → Localização para ver o mapa do treino outdoor."

    private func startLocationUpdatesIfAuthorized(forceImmediateFix: Bool = false) {
        let status = locationManager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        if isPaused {
            locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            locationManager.distanceFilter = 25
        } else {
            applyActiveTrackingAccuracy()
        }
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true
        requestPreciseLocationIfNeeded()
        locationManager.startUpdatingLocation()
        // Só força one-shot quando o stream pode estar frio (evita rajada duplicada no unlock).
        if forceImmediateFix {
            locationManager.requestLocation()
        }
    }

    /// iPhone Air / iOS 14+: Localização aproximada faz o GPS reportar 500–3000 m e o filtro
    /// antigo descartava a corrida inteira (ex.: 30 min → 0,02 km no card).
    private func requestPreciseLocationIfNeeded() {
        guard locationManager.accuracyAuthorization == .reducedAccuracy else { return }
        locationManager.requestTemporaryFullAccuracyAuthorization(
            withPurposeKey: "FitnessTrackingPrecise"
        ) { _ in
            // Sem ação extra: o próximo `didUpdateLocations` já vem com precisão total se o usuário aceitar.
        }
    }

    private func startPedometer() {
        guard CMPedometer.isStepCountingAvailable(), let start = sessionStartDate else {
            isPedometerAvailable = false
            return
        }
        isPedometerAvailable = true
        let box = WeakMainActorBox(self)
        pedometer.startUpdates(from: start) { data, error in
            guard error == nil, let data else { return }
            let steps = data.numberOfSteps.intValue
            box.run { this in
                this.latestPedometerRaw = max(0, steps)
                guard !this.isPaused else { return }
                this.usesPedometerSteps = true
                this.stepCount = max(0, this.latestPedometerRaw - this.pedometerOffset)
            }
        }
    }

    private func startMotionActivityUpdates() {
        guard motionActivityAvailable else { return }
        let box = WeakMainActorBox(self)
        motionActivityManager.startActivityUpdates(to: .main) { activity in
            guard let activity else { return }
            box.run { this in
                this.applyMotionActivity(activity)
            }
        }
    }

    private func applyMotionActivity(_ activity: CMMotionActivity) {
        guard !isPaused else {
            activityState = .stationary
            return
        }
        let next: RunningActivityState
        switch modality {
        case .cycling:
            if activity.cycling {
                next = currentSpeedMetersPerSecond >= 4.5 ? .hardCycling : .lightCycling
            } else if activity.stationary {
                next = .stationary
            } else if activity.automotive {
                // Em bike, automotive às vezes é falso positivo — usa GPS.
                return
            } else if activity.walking || activity.running {
                next = .moving
            } else {
                return
            }
        case .surfing, .kitesurfing, .rowing:
            if activity.stationary {
                next = .stationary
            } else if activity.automotive {
                return
            } else {
                next = currentSpeedMetersPerSecond >= 3.0 ? .hardCycling : .moving
            }
        case .running, .walking, .tennis:
            // Parado / Caminhando / Correndo — igual para corrida, caminhada e tênis (picos laterais).
            if activity.running {
                next = .running
            } else if activity.walking {
                next = .walking
            } else if activity.stationary {
                next = .stationary
            } else if activity.automotive {
                next = .stationary
            } else if activity.cycling {
                next = .moving
            } else {
                return
            }
        }
        // Confiança baixa: não sobrescreve classificação por GPS recente.
        if activity.confidence == .low, currentSpeedMetersPerSecond > 0.3 {
            return
        }
        activityState = next
    }

    private func accept(_ location: CLLocation) {
        // Surf/Kite: depois que o Watch mandou GPS, o iPhone (parado na praia) não entra
        // mais na rota. Antes voltava após 45 s sem ponto do Watch (fora do alcance) e o
        // ponto da praia, mais novo, fazia descartar toda a fila do mar que chegava depois.
        if prefersWatchGPS, lastWatchGPSAt != nil {
            return
        }
        _ = ingest(location)
    }

    /// Injeta pontos GPS vindos do Apple Watch (rota no mar).
    func ingestWatchGPSPoints(_ points: [WatchGPSRoutePoint]) {
        guard isTracking, !points.isEmpty else { return }
        // Sobras de uma sessão anterior na fila do Watch ficam de fora.
        let sessionStart = sessionStartDate?.addingTimeInterval(-10) ?? .distantPast
        let points = points
            .filter { $0.location.timestamp >= sessionStart }
            .sorted { $0.location.timestamp < $1.location.timestamp }
        guard !points.isEmpty else { return }
        prefersWatchGPS = true
        let previousPaused = isPaused
        for point in points {
            // Alinha o flag de pausa com o segmento vindo do Watch.
            if point.isPaused != isPaused {
                isPaused = point.isPaused
            }
            if ingest(point.location) {
                lastWatchGPSAt = point.location.timestamp
            }
        }
        isPaused = previousPaused
        if let last = points.last {
            lastWatchGPSAt = max(lastWatchGPSAt ?? .distantPast, last.location.timestamp)
            currentLocation = last.location
        }
    }

    /// Aplica um ponto no estado interno. Retorna `true` se algo relevante mudou.
    @discardableResult
    private func ingest(_ location: CLLocation) -> Bool {
        // Filtra leituras ruins / saltos GPS.
        // Warm-up + precisão urbana: celular no bolso/braçadeira costuma reportar 40–80 m.
        // Limite antigo de 45 m após 90s descartava a maior parte da corrida (ex.: 32 min → 0,12 km).
        let elapsedSinceStart = sessionStartDate.map { location.timestamp.timeIntervalSince($0) } ?? 0
        let maxAccuracy = Self.maxHorizontalAccuracy(
            modality: modality,
            prefersWatchGPS: prefersWatchGPS,
            hasAcceptedLocation: lastAcceptedLocation != nil,
            elapsedSinceStart: elapsedSinceStart
        )
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= maxAccuracy else { return false }
        if let last = lastAcceptedLocation {
            let delta = location.distance(from: last)
            let dt = location.timestamp.timeIntervalSince(last.timestamp)
            if dt <= 0 { return false }
            // Rejeita saltos absurdos (bike pode ser mais rápida que corrida).
            // Após lock/unlock o iOS entrega pontos esparsos — dt alto deve aceitar o deslocamento.
            let maxJumpSpeed = Self.maxJumpSpeedMetersPerSecond(for: modality)
            let allowedGap = maxJumpSpeed * max(dt, 1)
            if delta > allowedGap, dt < 5 { return false }
            if delta > 400, dt < 3 { return false }
            // Distância de treino só em movimento ativo (não durante pausa).
            // Aceita micro-avanços ≥ 0.5 m para percursos retos sem “só contar na volta”.
            // Tênis: laterais curtas (≥ 0.35 m) entram na cobertura / Flyover.
            let minDistanceDelta = modality == .tennis ? 0.35 : 0.5
            if !isPaused, delta >= minDistanceDelta {
                distanceMeters += delta
            }
        }

        lastAcceptedLocation = location
        currentLocation = location
        if isPaused {
            currentSpeedMetersPerSecond = 0
            activityState = .stationary
        } else if location.speed >= 0 {
            currentSpeedMetersPerSecond = location.speed
            // GPS como fallback / reforço quando CoreMotion não classifica.
            if !motionActivityAvailable || activityState == .unknown {
                activityState = RunTrackingMath.activityState(
                    fromSpeedMetersPerSecond: location.speed,
                    modality: modality
                )
            } else {
                let gpsState = RunTrackingMath.activityState(
                    fromSpeedMetersPerSecond: location.speed,
                    modality: modality
                )
                if gpsState != activityState, abs(location.speed - impliedSpeed(for: activityState)) > 1.5 {
                    activityState = gpsState
                }
            }
        } else if activityState == .unknown {
            activityState = .stationary
        }

        let point = RouteCoordinate(location: location, isPaused: isPaused)
        if let last = routePoints.last {
            let moved = CLLocation(latitude: last.latitude, longitude: last.longitude)
                .distance(from: location)
            // Menor limiar no mapa para desenhar trechos retos sem “buracos”.
            // Tênis: aceita micro-movimentos de quadra para o Flyover da movimentação.
            let minMove: Double
            switch modality {
            case .cycling: minMove = 2.0
            case .tennis: minMove = 0.4
            default: minMove = 1.0
            }
            if moved < minMove, last.isPaused == isPaused { return true }
        }
        routePoints.append(point)

        if modality.usesFootTracking, !usesPedometerSteps {
            stepCount = RunTrackingMath.estimatedSteps(distanceKm: distanceKm)
        }
        return true
    }

    /// Processa um batch de GPS com um único publish da rota (evita jank no unlock).
    private func applyLocationBatch(_ locations: [CLLocation]) {
        guard !locations.isEmpty else { return }

        // Snapshot local: muta fora dos @Published e aplica no fim.
        var localRoute = routePoints
        var localDistance = distanceMeters
        var localLast = lastAcceptedLocation
        var localCurrent = currentLocation
        var localSpeed = currentSpeedMetersPerSecond
        var localActivity = activityState
        var localSteps = stepCount
        var changed = false

        for location in locations {
            let result = ingestIntoSnapshot(
                location,
                route: &localRoute,
                distance: &localDistance,
                lastAccepted: &localLast,
                current: &localCurrent,
                speed: &localSpeed,
                activity: &localActivity,
                steps: &localSteps
            )
            if result { changed = true }
        }

        guard changed else { return }

        lastAcceptedLocation = localLast
        // Uma rodada de publishes (SwiftUI observa uma vez por ciclo de runloop após o método).
        currentLocation = localCurrent
        distanceMeters = localDistance
        currentSpeedMetersPerSecond = localSpeed
        activityState = localActivity
        if localSteps != stepCount {
            stepCount = localSteps
        }
        if localRoute.count != routePoints.count || localRoute.last?.id != routePoints.last?.id {
            routePoints = localRoute
        }
    }

    /// Mesma lógica de `ingest`, operando em snapshot (sem tocar @Published).
    private func ingestIntoSnapshot(
        _ location: CLLocation,
        route: inout [RouteCoordinate],
        distance: inout Double,
        lastAccepted: inout CLLocation?,
        current: inout CLLocation?,
        speed: inout Double,
        activity: inout RunningActivityState,
        steps: inout Int
    ) -> Bool {
        // Surf/Kite: depois que o Watch mandou GPS, o iPhone não entra mais na rota.
        if prefersWatchGPS, lastWatchGPSAt != nil {
            return false
        }
        let elapsedSinceStart = sessionStartDate.map { location.timestamp.timeIntervalSince($0) } ?? 0
        let maxAccuracy = Self.maxHorizontalAccuracy(
            modality: modality,
            prefersWatchGPS: prefersWatchGPS,
            hasAcceptedLocation: lastAccepted != nil,
            elapsedSinceStart: elapsedSinceStart
        )
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= maxAccuracy else { return false }
        if let last = lastAccepted {
            let delta = location.distance(from: last)
            let dt = location.timestamp.timeIntervalSince(last.timestamp)
            if dt <= 0 { return false }
            let maxJumpSpeed = Self.maxJumpSpeedMetersPerSecond(for: modality)
            let allowedGap = maxJumpSpeed * max(dt, 1)
            if delta > allowedGap, dt < 5 { return false }
            if delta > 400, dt < 3 { return false }
            let minDistanceDelta = modality == .tennis ? 0.35 : 0.5
            if !isPaused, delta >= minDistanceDelta {
                distance += delta
            }
        }

        lastAccepted = location
        current = location
        if isPaused {
            speed = 0
            activity = .stationary
        } else if location.speed >= 0 {
            speed = location.speed
            if !motionActivityAvailable || activity == .unknown {
                activity = RunTrackingMath.activityState(
                    fromSpeedMetersPerSecond: location.speed,
                    modality: modality
                )
            } else {
                let gpsState = RunTrackingMath.activityState(
                    fromSpeedMetersPerSecond: location.speed,
                    modality: modality
                )
                if gpsState != activity, abs(location.speed - impliedSpeed(for: activity)) > 1.5 {
                    activity = gpsState
                }
            }
        } else if activity == .unknown {
            activity = .stationary
        }

        let point = RouteCoordinate(location: location, isPaused: isPaused)
        if let last = route.last {
            let moved = CLLocation(latitude: last.latitude, longitude: last.longitude)
                .distance(from: location)
            let minMove: Double
            switch modality {
            case .cycling: minMove = 2.0
            case .tennis: minMove = 0.4
            default: minMove = 1.0
            }
            if moved < minMove, last.isPaused == isPaused { return true }
        }
        route.append(point)

        if modality.usesFootTracking, !usesPedometerSteps {
            steps = RunTrackingMath.estimatedSteps(distanceKm: distance / 1_000.0)
        }
        return true
    }

    private func impliedSpeed(for state: RunningActivityState) -> Double {
        switch state {
        case .stationary, .unknown: return 0
        case .walking: return 1.4
        case .running: return 3.0
        case .lightCycling: return 3.5
        case .hardCycling: return 6.5
        case .moving: return 2.5
        }
    }

    /// Limite de `horizontalAccuracy` por modalidade / fase da sessão.
    private static func maxHorizontalAccuracy(
        modality: OutdoorCardioModality,
        prefersWatchGPS: Bool,
        hasAcceptedLocation: Bool,
        elapsedSinceStart: TimeInterval
    ) -> CLLocationAccuracy {
        // Sem Precise Location o iOS entrega ~500–3000 m — sem abrir o gate a corrida zera no card.
        let starvedForFix = !hasAcceptedLocation && elapsedSinceStart >= 40
        if starvedForFix {
            return 2_500
        }
        if prefersWatchGPS {
            return hasAcceptedLocation ? 85 : 150
        }
        if !hasAcceptedLocation {
            return 220
        }
        switch modality {
        case .tennis:
            return elapsedSinceStart < 90 ? 100 : 85
        case .cycling, .kitesurfing, .surfing, .rowing:
            // Outdoor rápido: aceita precisão urbana típica o tempo todo.
            return elapsedSinceStart < 120 ? 140 : 110
        case .running, .walking:
            // Antes: 45 m após 90s → celular no bolso perdia quase toda a rota.
            return elapsedSinceStart < 120 ? 160 : 120
        }
    }

    private static func maxJumpSpeedMetersPerSecond(for modality: OutdoorCardioModality) -> Double {
        switch modality {
        case .cycling, .kitesurfing: return 22.0
        case .surfing, .rowing: return 16.0
        case .running, .walking, .tennis: return 9.0
        }
    }
}

extension RunTrackingService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        WeakMainActorBox.schedule(nonisolatedWeakSelf) { this in
            this.authorizationStatus = status
            switch status {
            case .authorizedAlways:
                this.locationDeniedMessage = nil
                if this.isTracking {
                    this.startLocationUpdatesIfAuthorized(forceImmediateFix: true)
                }
            case .authorizedWhenInUse:
                this.locationDeniedMessage = nil
                if this.isTracking {
                    // Escala para Always só uma vez — pedir em loop estoura a stack no iPhone.
                    if !this.didRequestAlwaysAuthorization {
                        this.didRequestAlwaysAuthorization = true
                        this.locationManager.requestAlwaysAuthorization()
                    }
                    this.startLocationUpdatesIfAuthorized(forceImmediateFix: true)
                }
            case .denied, .restricted:
                this.locationDeniedMessage = Self.deniedMessage
            case .notDetermined:
                break
            @unknown default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Processa TODOS os pontos do batch (não só .last) — crítico em percursos retos
        // e após wake com a tela bloqueada, quando o iOS entrega vários fixes de uma vez.
        // Publica na UI uma vez por batch para não travar o contador/mapa no unlock.
        let ordered = locations.sorted { $0.timestamp < $1.timestamp }
        guard !ordered.isEmpty else { return }
        WeakMainActorBox.schedule(nonisolatedWeakSelf) { this in
            guard this.isTracking else { return }
            this.applyLocationBatch(ordered)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        WeakMainActorBox.schedule(nonisolatedWeakSelf) { this in
            if this.authorizationStatus == .denied || this.authorizationStatus == .restricted {
                this.locationDeniedMessage = Self.deniedMessage
            }
            #if DEBUG
            print("RunTrackingService location error: \(error.localizedDescription)")
            #endif
        }
    }
}
