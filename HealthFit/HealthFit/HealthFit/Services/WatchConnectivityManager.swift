import Foundation
import WatchConnectivity
import Combine
import HealthKit
import CoreLocation

enum WatchSyncResult: Equatable {
    case synced
    case notSupported
    case notPaired
    case appNotInstalled
    case unreachable
    case activationFailed

    var isSuccess: Bool {
        self == .synced
    }

    var title: String {
        isSuccess ? "Apple Watch sincronizado" : "Não foi possível sincronizar"
    }

    var message: String {
        switch self {
        case .synced:
            return "Conexão com o Apple Watch confirmada. BPM e calorias serão recebidos do relógio."
        case .notSupported:
            return "Este dispositivo não oferece sincronização com Apple Watch."
        case .notPaired:
            #if targetEnvironment(simulator)
            return "No simulador: use um iPhone e um Apple Watch pareados (ambos Booted). No Xcode, rode também o scheme HealthFitWatch."
            #else
            return "Nenhum Apple Watch pareado. Pareie o relógio em Ajustes → Bluetooth / app Watch."
            #endif
        case .appNotInstalled:
            #if targetEnvironment(simulator)
            return "Instale o HealthFit no Watch Simulator: rode o scheme HealthFitWatch (ou rode o iPhone com o Watch pareado para embutir o app)."
            #else
            return "O app HealthFit não está instalado no Apple Watch. Instale pelo app Watch no iPhone."
            #endif
        case .unreachable:
            #if targetEnvironment(simulator)
            return "Watch pareado, mas inacessível. Abra o app HealthFit no Apple Watch Simulator e toque em sincronizar de novo."
            #else
            return "O Apple Watch está pareado, mas não respondeu agora. Desbloqueie o relógio, abra o HealthFit no Watch e tente de novo."
            #endif
        case .activationFailed:
            return "A sessão com o Apple Watch não pôde ser ativada. Verifique o pareamento e tente novamente."
        }
    }
}

@MainActor
final class WatchConnectivityManager: NSObject, ObservableObject {
    static let shared = WatchConnectivityManager()

    @Published var isWatchConnected = false
    @Published var watchHeartRate: Double = 0
    /// Última vez que o Watch enviou BPM > 0 (para detectar HR congelado).
    @Published private(set) var lastWatchHeartRateAt: Date?
    @Published var watchCalories: Double = 0
    @Published var watchSteps: Int = 0
    @Published var isWorkoutActiveOnWatch = false
    @Published private(set) var lastWatchJumpEvent: (height: Double, peakG: Double, airtime: Double?)?
    @Published private(set) var watchJumpTick: Int = 0
    @Published private(set) var lastWatchAccelG: Double = 0
    /// Pico/explosão de tênis reportado pelo Watch (ou aceleração genérica).
    @Published private(set) var tennisBurstTick: Int = 0
    @Published private(set) var lastTennisBurstG: Double = 0
    /// Voltas de natação reportadas pelo Apple Watch (fonte automática).
    @Published private(set) var watchSwimLapCount: Int = 0
    @Published private(set) var watchSwimDistanceMeters: Double = 0
    @Published private(set) var watchSwimLapTick: Int = 0
    /// Pause enviado pelo Watch para a sessão espelhada.
    @Published private(set) var isWatchSessionPaused = false
    /// Incrementado quando o Watch encerra uma sessão que estava espelhada — o iPhone fecha o overlay.
    @Published private(set) var watchForcedSessionCloseTick: Int = 0
    /// Batch de GPS do Watch (Surf / Kitesurf) — rota na água quando o iPhone fica em terra.
    @Published private(set) var lastWatchGPSBatch: [WatchGPSRoutePoint] = []
    @Published private(set) var watchGPSBatchTick: Int = 0
    /// Fila de pontos/saltos do Watch ainda não consumidos pela sessão ativa.
    /// Antes só o último lote ficava guardado: quando a fila do transferUserInfo chegava
    /// de uma vez (Watch voltando ao alcance), o `onChange` via só o último e a rota
    /// do mar se perdia (ex.: 30 km velejados → 3 km gravados).
    private var pendingWatchGPSPoints: [WatchGPSRoutePoint] = []
    private var pendingWatchJumps: [(height: Double, peakG: Double, airtime: Double?)] = []
    /// O Watch manda cada evento por sendMessage E transferUserInfo — ignora o repetido.
    private var seenWatchEventIds: Set<String> = []
    private var seenWatchEventOrder: [String] = []
    /// Distância somada pelo próprio Watch (Surf / Kite), atualizada nas métricas.
    @Published private(set) var watchWaterDistanceMeters: Double = 0
    /// Totais finais enviados pelo Watch ao encerrar Surf / Kite.
    private(set) var watchFinalWaterTotals: (distanceMeters: Double, jumps: Int, maxJumpMeters: Double)?
    /// Quando a distância/totais do Watch foram atualizados (descarta sobra de sessão anterior).
    private var watchWaterUpdatedAt: Date = .distantPast
    /// Rounds AMRAP reportados pelo Apple Watch (CrossFit).
    @Published private(set) var watchCrossFitRounds: Int = 0
    @Published private(set) var watchCrossFitRoundsTick: Int = 0

    private var session: WCSession?
    /// Store de treinos do iPhone — necessário para espelhar início no Watch.
    private weak var workoutStore: WorkoutStore?
    private var lastMirroredWatchStartAt: TimeInterval = 0
    /// Mensagem pendente se o iPhone ainda não ligou o WorkoutStore.
    private var pendingWatchStartedSession: [String: Any]?
    private var watchHeartRateStaleTimer: Timer?

    /// BPM do Watch só é considerado fresco por este intervalo.
    /// Um pouco maior que o poll do Watch para cobrir gaps do óptico (tênis / braço).
    static let watchHeartRateStaleInterval: TimeInterval = 18

    private override init() {
        super.init()
        // Defer WCSession.activate until after first paint (see ensureSessionActivated).
        if WCSession.isSupported() {
            session = WCSession.default
            session?.delegate = self
        }
    }

    /// Liga o store da UI para treinos iniciados no Watch abrirem no iPhone.
    func bind(workoutStore: WorkoutStore) {
        self.workoutStore = workoutStore
        if let pending = pendingWatchStartedSession {
            pendingWatchStartedSession = nil
            mirrorWatchStartedSession(pending)
        }
    }

    /// BPM do Watch ainda válido para a UI (não congelado).
    var freshWatchHeartRate: Double {
        guard watchHeartRate > 0,
              let at = lastWatchHeartRateAt,
              Date().timeIntervalSince(at) <= Self.watchHeartRateStaleInterval else {
            return 0
        }
        return watchHeartRate
    }

    /// Activates WatchConnectivity after the UI is interactive (cold launch).
    func ensureSessionActivated() {
        guard WCSession.isSupported() else { return }
        if session == nil {
            session = WCSession.default
            session?.delegate = self
        }
        guard let session, session.activationState != .activated else { return }
        session.activate()
    }

    /// Tenta reativar a sessão e confirmar sincronismo ao vivo com o Apple Watch.
    func attemptSyncWithWatch() async -> WatchSyncResult {
        guard WCSession.isSupported() else {
            isWatchConnected = false
            return .notSupported
        }

        ensureSessionActivated()

        guard let session else {
            isWatchConnected = false
            return .notSupported
        }

        if session.activationState != .activated {
            session.activate()
            for _ in 0..<25 {
                if session.activationState == .activated { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }

        refreshConnectionStatus()

        guard session.activationState == .activated else {
            isWatchConnected = false
            return .activationFailed
        }

        guard session.isPaired else {
            isWatchConnected = false
            return .notPaired
        }

        guard session.isWatchAppInstalled else {
            isWatchConnected = false
            return .appNotInstalled
        }

        // Aguarda reachability — no simulador o Watch precisa estar com o app aberto.
        if !session.isReachable {
            for _ in 0..<8 {
                if session.isReachable { break }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }

        if session.isReachable {
            let replied = await pingWatch(using: session)
            refreshConnectionStatus()
            return replied ? .synced : .unreachable
        }

        // Pareado + app instalado, mas sem reachability: o Watch precisa estar aberto.
        refreshConnectionStatus()
        session.transferUserInfo([
            "action": "ping",
            "timestamp": Date().timeIntervalSince1970
        ])
        return .unreachable
    }

    private func pingWatch(using session: WCSession) async -> Bool {
        await withCheckedContinuation { continuation in
            var hasResumed = false
            let finish: (Bool) -> Void = { success in
                guard !hasResumed else { return }
                hasResumed = true
                continuation.resume(returning: success)
            }

            session.sendMessage(
                ["action": "ping", "timestamp": Date().timeIntervalSince1970],
                replyHandler: { reply in
                    let ok = (reply["action"] as? String) == "pong"
                        || (reply["ok"] as? Bool) == true
                    Task { @MainActor in
                        finish(ok)
                    }
                },
                errorHandler: { _ in
                    Task { @MainActor in
                        finish(false)
                    }
                }
            )

            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                finish(false)
            }
        }
    }

    func startWorkoutOnWatch(workoutName: String, exerciseName: String = "") {
        stopRetryTask?.cancel()
        stopRetryTask = nil
        clearWatchMetrics()
        suppressWatchSessionCommandsUntil = nil
        lastWorkoutName = workoutName
        let message: [String: Any] = [
            "action": "startWorkout",
            "workoutName": workoutName,
            "exerciseName": exerciseName,
            "workoutMode": "strength",
            "workoutElapsedSeconds": 0,
            "exerciseElapsedSeconds": 0,
            "timestamp": Date().timeIntervalSince1970
        ]
        // Não marca ativo até o Watch confirmar — senão o iPhone para de reenviar o start.
        isWorkoutActiveOnWatch = false
        sendToWatch(message, realtime: true)
        publishWorkoutContext(message)
        // Fallback: transferUserInfo garante entrega se o Watch estiver bloqueado.
        session?.transferUserInfo(message)
        scheduleStartRetries(message)
        launchCompanionWatchApp(
            activityType: .traditionalStrengthTraining,
            locationType: .indoor
        )
        refreshConnectionStatus()
    }

    func startCardioOnWatch(
        workoutName: String,
        targetSeconds: Int,
        exerciseName: String,
        targetCalories: Int? = nil,
        waterSportMode: Bool = false,
        isKitesurf: Bool = false,
        swimmingMode: Bool = false,
        poolLengthMeters: Double = 25,
        spotBuddyEnabled: Bool = false,
        activityType: HKWorkoutActivityType = .other,
        locationOutdoor: Bool = false,
        crossFitFormatTitle: String? = nil,
        crossFitRounds: Int? = nil
    ) {
        let resolvedActivity = activityType == .other
            ? Self.inferredCardioActivityType(
                exerciseName: exerciseName,
                swimmingMode: swimmingMode,
                waterSportMode: waterSportMode,
                isKitesurf: isKitesurf
            )
            : activityType
        let resolvedOutdoor = locationOutdoor
            || swimmingMode
            || waterSportMode
            || [.walking, .running, .rowing, .hiking, .cycling, .tennis].contains(resolvedActivity)
        let signature = "\(workoutName)|\(exerciseName)|\(resolvedActivity.rawValue)|\(resolvedOutdoor)"

        // Já tentando iniciar a mesma sessão: não relauncha o Watch app (causa freeze no simulador).
        if isWorkoutActiveOnWatch == false,
           lastCardioStartSignature == signature,
           let last = lastCardioStartAttemptAt,
           Date().timeIntervalSince(last) < Self.cardioStartDebounceInterval {
            refreshConnectionStatus()
            return
        }

        stopRetryTask?.cancel()
        stopRetryTask = nil
        // Só limpa métricas no 1º start da assinatura — retries não zeram BPM na UI.
        let isFreshStart = lastCardioStartSignature != signature
        if isFreshStart {
            clearWatchMetrics()
        }
        suppressWatchSessionCommandsUntil = nil
        lastWorkoutName = workoutName
        lastCardioStartSignature = signature
        lastCardioStartAttemptAt = .now

        var message: [String: Any] = [
            "action": "startCardio",
            "workoutName": workoutName,
            "targetSeconds": targetSeconds,
            "exerciseName": exerciseName,
            "targetCalories": targetCalories ?? 0,
            "waterSportMode": waterSportMode,
            "isKitesurf": isKitesurf,
            "swimmingMode": swimmingMode,
            "poolLengthMeters": poolLengthMeters,
            "spotBuddyEnabled": spotBuddyEnabled,
            "activityTypeRaw": resolvedActivity.rawValue,
            "locationOutdoor": resolvedOutdoor,
            "timestamp": Date().timeIntervalSince1970
        ]
        if let format = crossFitFormatTitle, !format.isEmpty {
            message["crossFitFormatTitle"] = format
        }
        if let rounds = crossFitRounds {
            message["crossFitRounds"] = rounds
        }
        // Não força `isWorkoutActiveOnWatch = false` de novo se já está false — evita churn.
        sendToWatch(message, realtime: true)
        publishWorkoutContext(message)
        session?.transferUserInfo(message)
        scheduleStartRetries(message)
        if isFreshStart {
            launchCompanionWatchApp(
                activityType: resolvedActivity,
                locationType: resolvedOutdoor ? .outdoor : .indoor,
                swimmingMode: swimmingMode,
                poolLengthMeters: poolLengthMeters
            )
        }
        refreshConnectionStatus()
    }

    /// Solicita sincronização imediata e pede amostras de motion ao Watch (surf/kite).
    func requestWatchWaterSportSync() {
        sendToWatch([
            "action": "requestWaterSportSync",
            "timestamp": Date().timeIntervalSince1970
        ], realtime: true)
        Task {
            _ = await attemptSyncWithWatch()
        }
    }

    /// Pede BPM/kcal frescos do Watch (útil quando o óptico falha em gaps — ex.: tênis).
    func requestWatchMetrics() {
        // Sem Watch pareado/alcançável (simulador): não spammar WCSession.
        guard isWatchConnected, session?.isReachable == true else { return }
        if let last = lastMetricsRequestAt,
           Date().timeIntervalSince(last) < Self.metricsRequestMinInterval {
            return
        }
        lastMetricsRequestAt = .now
        sendToWatch([
            "action": "requestMetrics",
            "timestamp": Date().timeIntervalSince1970
        ], realtime: true)
    }

    func sendKiteSpotBuddyToWatch(_ payload: KiteSpotBuddyWatchPayload) {
        guard let data = try? JSONEncoder().encode(payload),
              let json = String(data: data, encoding: .utf8) else { return }
        sendToWatch([
            "action": "kiteSpotBuddy",
            "payload": json,
            "timestamp": Date().timeIntervalSince1970
        ], realtime: true)
    }

    /// Publica para o Watch: última altura estimada / contagem de saltos (espelho).
    func syncWaterSportJumpSummary(jumpCount: Int, maxHeightMeters: Double, liveAccelG: Double) {
        sendToWatch([
            "action": "syncWaterSportMetrics",
            "jumpCount": jumpCount,
            "maxJumpHeightMeters": maxHeightMeters,
            "liveAccelG": liveAccelG
        ], realtime: true)
    }

    /// Pede ao Watch o envio imediato de voltas/distância de natação.
    func requestWatchSwimSync() {
        sendToWatch([
            "action": "requestSwimSync",
            "timestamp": Date().timeIntervalSince1970
        ], realtime: true)
        Task {
            _ = await attemptSyncWithWatch()
        }
    }


    func startMeditationOnWatch(
        workoutName: String,
        targetSeconds: Int,
        topicName: String,
        topicIcon: String,
        colorName: String,
        currentPrompt: String,
        promptIndex: Int,
        totalPrompts: Int
    ) {
        stopRetryTask?.cancel()
        stopRetryTask = nil
        clearWatchMetrics()
        suppressWatchSessionCommandsUntil = nil
        lastWorkoutName = workoutName
        let message: [String: Any] = [
            "action": "startMeditation",
            "workoutName": workoutName,
            "targetSeconds": targetSeconds,
            "topicName": topicName,
            "topicIcon": topicIcon,
            "colorName": colorName,
            "currentPrompt": currentPrompt,
            "promptIndex": promptIndex,
            "totalPrompts": totalPrompts,
            "timestamp": Date().timeIntervalSince1970
        ]
        isWorkoutActiveOnWatch = false
        sendToWatch(message, realtime: true)
        publishWorkoutContext(message)
        session?.transferUserInfo(message)
        scheduleStartRetries(message)
        launchCompanionWatchApp(
            activityType: .mindAndBody,
            locationType: .indoor
        )
        refreshConnectionStatus()
    }

    /// Abre o app no Apple Watch (tela de treino). WC sozinho não traz o app para frente.
    private func launchCompanionWatchApp(
        activityType: HKWorkoutActivityType,
        locationType: HKWorkoutSessionLocationType,
        swimmingMode: Bool = false,
        poolLengthMeters: Double = 25
    ) {
        #if targetEnvironment(simulator)
        // Simulador não tem Watch real — `startWatchApp` em loop congela a UI ao voltar do background.
        return
        #else
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        configuration.locationType = locationType
        if swimmingMode || activityType == .swimming {
            configuration.swimmingLocationType = .pool
            configuration.lapLength = HKQuantity(
                unit: .meter(),
                doubleValue: max(poolLengthMeters, 1)
            )
        }
        HKHealthStore().startWatchApp(with: configuration) { success, error in
            #if DEBUG
            if let error {
                print("[HealthFit] startWatchApp falhou: \(error.localizedDescription)")
            } else {
                print("[HealthFit] startWatchApp success=\(success)")
            }
            #endif
        }
        #endif
    }

    private static func inferredCardioActivityType(
        exerciseName: String,
        swimmingMode: Bool,
        waterSportMode: Bool,
        isKitesurf: Bool
    ) -> HKWorkoutActivityType {
        if swimmingMode { return .swimming }
        if isKitesurf { return .paddleSports }
        if waterSportMode { return .surfingSports }
        let name = exerciseName.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        if name.contains("corrida") || name.contains("run") || name.contains("esteira") { return .running }
        if name.contains("caminh") || name.contains("walk") { return .walking }
        if name.contains("bike") || name.contains("cicl") || name.contains("cycling") { return .cycling }
        if name.contains("elip") || name.contains("elliptical") { return .elliptical }
        if name.contains("escal") || name.contains("climb") { return .climbing }
        if name.contains("remo") || name.contains("row") { return .rowing }
        if name.contains("corda") || name.contains("jump rope") || name.contains("pular") { return .jumpRope }
        if name.contains("escada") || name.contains("stair") { return .stairClimbing }
        if name.contains("hiit") || name.contains("burpee") || name.contains("polichinel")
            || name.contains("crossfit") || name.contains("hyrox") {
            return .highIntensityIntervalTraining
        }
        if name.contains("luta") || name.contains("fight") || name.contains("box") || name.contains("mma") {
            return .martialArts
        }
        if name.contains("tenis") || name.contains("tennis") { return .tennis }
        if name.contains("surf") { return .surfingSports }
        if name.contains("kite") { return .paddleSports }
        if name.contains("yoga") || name.contains("pilates") || name.contains("mobil") { return .yoga }
        return .other
    }

    func syncWorkoutProgress(
        workoutElapsedSeconds: Int,
        exerciseName: String,
        exerciseElapsedSeconds: Int
    ) {
        guard !shouldSuppressWatchSessionCommands else { return }
        let message: [String: Any] = [
            "action": "syncWorkoutProgress",
            "workoutName": workoutNameIfActive(),
            "workoutElapsedSeconds": workoutElapsedSeconds,
            "exerciseName": exerciseName,
            "exerciseElapsedSeconds": exerciseElapsedSeconds,
            "isPaused": isWatchSessionPaused,
            "timestamp": Date().timeIntervalSince1970
        ]
        sendToWatch(message, realtime: true)
        publishWorkoutContext(message)
    }

    func syncCardioProgress(
        elapsedSeconds: Int,
        targetSeconds: Int,
        currentCalories: Double,
        targetCalories: Int? = nil,
        isKitesurf: Bool = false,
        spotBuddyEnabled: Bool = false,
        isPaused: Bool = false,
        crossFitFormatTitle: String? = nil,
        crossFitRounds: Int? = nil
    ) {
        guard !shouldSuppressWatchSessionCommands else { return }
        // Não envia estimativa do iPhone como calorias — o Watch é a fonte.
        var message: [String: Any] = [
            "action": "syncCardioProgress",
            "workoutName": workoutNameIfActive(),
            "elapsedSeconds": elapsedSeconds,
            "targetSeconds": targetSeconds,
            "currentCalories": watchCalories,
            "targetCalories": targetCalories ?? 0,
            "isKitesurf": isKitesurf,
            "spotBuddyEnabled": spotBuddyEnabled,
            "isPaused": isPaused,
            "timestamp": Date().timeIntervalSince1970
        ]
        if let format = crossFitFormatTitle, !format.isEmpty {
            message["crossFitFormatTitle"] = format
        }
        if let rounds = crossFitRounds {
            message["crossFitRounds"] = rounds
        }
        sendToWatch(message, realtime: true)
    }

    func syncMeditationProgress(
        elapsedSeconds: Int,
        targetSeconds: Int,
        currentPrompt: String,
        promptIndex: Int
    ) {
        guard !shouldSuppressWatchSessionCommands else { return }
        sendToWatch([
            "action": "syncMeditationProgress",
            "workoutName": workoutNameIfActive(),
            "elapsedSeconds": elapsedSeconds,
            "targetSeconds": targetSeconds,
            "currentPrompt": currentPrompt,
            "promptIndex": promptIndex,
            "timestamp": Date().timeIntervalSince1970
        ], realtime: true)
    }

    /// Evita que um tick de sync reabra o treino no Watch logo após finalizar no iPhone.
    private var suppressWatchSessionCommandsUntil: Date?
    private var stopRetryTask: Task<Void, Never>?
    private var startRetryTask: Task<Void, Never>?
    /// Evita flood de `startWatchApp` / retries a cada tick do cardio (trava o simulador ao voltar do background).
    private var lastCardioStartAttemptAt: Date?
    private var lastCardioStartSignature: String?
    private var lastMetricsRequestAt: Date?
    private static let cardioStartDebounceInterval: TimeInterval = 18
    private static let metricsRequestMinInterval: TimeInterval = 6

    private var shouldSuppressWatchSessionCommands: Bool {
        guard let until = suppressWatchSessionCommandsUntil else { return false }
        return Date() < until
    }

    func stopWorkoutOnWatch() {
        // Cancela retries de start e suprime sync ANTES de enviar stop —
        // evita republish de startCardio sobrescrevendo o applicationContext.
        startRetryTask?.cancel()
        startRetryTask = nil
        stopRetryTask?.cancel()
        isWorkoutActiveOnWatch = false
        isWatchSessionPaused = false
        lastWorkoutName = ""
        lastCardioStartSignature = nil
        lastCardioStartAttemptAt = nil
        suppressWatchSessionCommandsUntil = Date().addingTimeInterval(12)
        clearWatchMetrics()

        let timestamp = Date().timeIntervalSince1970
        let message: [String: Any] = [
            "action": "stopWorkout",
            "timestamp": timestamp
        ]

        // Entrega redundante: sendMessage + transferUserInfo + applicationContext.
        sendToWatch(message, realtime: true)
        publishWorkoutContext(message)
        session?.transferUserInfo(message)

        // Reenvia o stop — cancelado automaticamente no próximo start.
        stopRetryTask = Task { @MainActor in
            for delayMs in [350, 900, 1800, 3200] as [UInt64] {
                do {
                    try await Task.sleep(for: .milliseconds(delayMs))
                    try Task.checkCancellation()
                } catch {
                    return
                }
                let retry: [String: Any] = [
                    "action": "stopWorkout",
                    "timestamp": Date().timeIntervalSince1970
                ]
                sendToWatch(retry, realtime: true)
                // Republica contexto nos retries para manter stop como último contexto
                // (fila transferUserInfo / simulador pode entregar start atrasado).
                publishWorkoutContext(retry)
                session?.transferUserInfo(retry)
            }
        }
        refreshConnectionStatus()
    }

    func pauseWorkoutOnWatch() {
        let message: [String: Any] = [
            "action": "pauseWorkout",
            "timestamp": Date().timeIntervalSince1970
        ]
        isWatchSessionPaused = true
        sendToWatch(message, realtime: true)
        publishWorkoutContext(message)
        session?.transferUserInfo(message)
    }

    func resumeWorkoutOnWatch() {
        let message: [String: Any] = [
            "action": "resumeWorkout",
            "timestamp": Date().timeIntervalSince1970
        ]
        isWatchSessionPaused = false
        sendToWatch(message, realtime: true)
        publishWorkoutContext(message)
        session?.transferUserInfo(message)
    }

    /// Reenvia o start até o Watch confirmar (`watchAckStarted`), sem matar com stop atrasado.
    private func scheduleStartRetries(_ message: [String: Any]) {
        startRetryTask?.cancel()
        startRetryTask = Task { @MainActor in
            for delayMs in [400, 1000, 2200, 4000] as [UInt64] {
                do {
                    try await Task.sleep(for: .milliseconds(delayMs))
                    try Task.checkCancellation()
                } catch {
                    return
                }
                // Após finalizar no iPhone, não republicar start (sobrescreveria o stop).
                guard !shouldSuppressWatchSessionCommands else { return }
                guard !isWorkoutActiveOnWatch else { return }
                sendToWatch(message, realtime: true)
                publishWorkoutContext(message)
                session?.transferUserInfo(message)
            }
        }
    }

    /// BPM/kcal ao vivo do Watch — mantém última leitura mesmo se a reachability oscilar.
    var hasLiveWatchMetrics: Bool {
        if watchHeartRate > 0 || watchCalories > 0 { return true }
        return isWatchConnected && (session?.isReachable == true)
    }

    /// Entrega (e esvazia) os pontos GPS do Watch recebidos desde a última leitura.
    func drainWatchGPSPoints() -> [WatchGPSRoutePoint] {
        let points = pendingWatchGPSPoints
        pendingWatchGPSPoints = []
        return points
    }

    /// Entrega (e esvazia) os saltos do Watch recebidos desde a última leitura.
    func drainWatchJumps() -> [(height: Double, peakG: Double, airtime: Double?)] {
        let jumps = pendingWatchJumps
        pendingWatchJumps = []
        return jumps
    }

    /// Lê e limpa os totais finais do Watch (usado ao gravar a sessão).
    func consumeWatchFinalWaterTotals(since sessionStart: Date) -> (distanceMeters: Double, jumps: Int, maxJumpMeters: Double)? {
        // Totais que chegaram antes do início desta sessão são da anterior (ex.: aviso de
        // encerramento atrasado do Watch).
        let isCurrent = watchWaterUpdatedAt >= sessionStart
        var totals = isCurrent ? watchFinalWaterTotals : nil
        if let current = totals {
            totals = (max(current.distanceMeters, watchWaterDistanceMeters), current.jumps, current.maxJumpMeters)
        } else if isCurrent, watchWaterDistanceMeters > 0 {
            totals = (watchWaterDistanceMeters, 0, 0)
        }
        // Sessão gravada: a distância não pode vazar para a próxima (Watch fora do alcance
        // no início da próxima não manda o ack que zera).
        watchFinalWaterTotals = nil
        watchWaterDistanceMeters = 0
        return totals
    }

    /// `true` se o evento já foi processado (mesmo id chegou pelo outro canal).
    private func isDuplicateWatchEvent(_ message: [String: Any], key: String) -> Bool {
        guard let id = message[key] as? String, !id.isEmpty else { return false }
        if seenWatchEventIds.contains(id) { return true }
        seenWatchEventIds.insert(id)
        seenWatchEventOrder.append(id)
        if seenWatchEventOrder.count > 4_000 {
            let drop = seenWatchEventOrder.prefix(1_000)
            seenWatchEventOrder.removeFirst(1_000)
            seenWatchEventIds.subtract(drop)
        }
        return false
    }

    private func clearWatchMetrics() {
        watchHeartRate = 0
        lastWatchHeartRateAt = nil
        watchHeartRateStaleTimer?.invalidate()
        watchHeartRateStaleTimer = nil
        watchCalories = 0
        watchSwimLapCount = 0
        watchSwimDistanceMeters = 0
        watchCrossFitRounds = 0
        // Passos do dia permanecem; vêm do HealthKit/Watch ao longo do dia.
    }

    private func noteWatchHeartRateUpdate(_ value: Double, sampleAt: Date? = nil) {
        let previous = watchHeartRate
        let changed = abs(previous - value) >= 0.5
        watchHeartRate = value
        // Só renova a “frescura” quando o BPM muda ou a amostra do Watch é mais nova.
        // Rebroadcast idêntico a cada 2s não deve manter o relógio vivo (BPM congelado).
        if changed || sampleAt != nil {
            if let sampleAt {
                if let existing = lastWatchHeartRateAt, sampleAt <= existing, !changed {
                    // Amostra antiga repetida — não estende o prazo.
                } else {
                    lastWatchHeartRateAt = sampleAt
                }
            } else if changed {
                lastWatchHeartRateAt = .now
            }
        }
        watchHeartRateStaleTimer?.invalidate()
        let box = WeakMainActorBox(self)
        watchHeartRateStaleTimer = Timer.scheduledTimer(withTimeInterval: Self.watchHeartRateStaleInterval + 0.5, repeats: false) { _ in
            box.run { this in
                if let at = this.lastWatchHeartRateAt,
                   Date().timeIntervalSince(at) >= Self.watchHeartRateStaleInterval {
                    this.watchHeartRate = 0
                    this.lastWatchHeartRateAt = nil
                }
            }
        }
    }

    /// WCSession muitas vezes entrega `NSNumber` em vez de `Double` (transferUserInfo).
    private static func double(from message: [String: Any], key: String) -> Double? {
        if let value = message[key] as? Double { return value }
        if let value = message[key] as? NSNumber { return value.doubleValue }
        if let value = message[key] as? Int { return Double(value) }
        return nil
    }

    private static func int(from message: [String: Any], key: String) -> Int? {
        if let value = message[key] as? Int { return value }
        if let value = message[key] as? NSNumber { return value.intValue }
        if let value = message[key] as? Double { return Int(value) }
        return nil
    }

    private func refreshConnectionStatus() {
        guard let session else {
            isWatchConnected = false
            return
        }
        isWatchConnected = session.activationState == .activated
            && session.isPaired
            && session.isWatchAppInstalled
    }

    func sendRestTimerStart(seconds: Int, exerciseName: String) {
        sendToWatch([
            "action": "restTimerStart",
            "seconds": seconds,
            "exerciseName": exerciseName
        ])
    }

    func sendRestTimerStop() {
        sendToWatch(["action": "restTimerStop"])
    }

    func sendRestOvertimeAlert(exerciseName: String) {
        sendToWatch([
            "action": "restOvertime",
            "exerciseName": exerciseName
        ])
    }

    func sendRestTimer(seconds: Int) {
        sendRestTimerStart(seconds: seconds, exerciseName: "")
    }

    func deliverNotificationToWatch(
        title: String,
        body: String,
        category: String,
        identifier: String,
        exerciseName: String? = nil
    ) {
        var message: [String: Any] = [
            "action": "deliverNotification",
            "title": title,
            "body": body,
            "category": category,
            "identifier": identifier
        ]
        if let exerciseName {
            message["exerciseName"] = exerciseName
        }
        sendToWatch(message)
    }

    func syncDailyMotivationToWatch(entries: [[String: Any]]) {
        guard let payload = try? JSONSerialization.data(withJSONObject: entries) else { return }
        sendToWatch([
            "action": "syncDailyMotivation",
            "payload": payload
        ])
    }

    func cancelDailyMotivationOnWatch() {
        sendToWatch(["action": "cancelDailyMotivation"])
    }

    func scheduleInactivityReminderOnWatch(
        title: String,
        body: String,
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        identifier: String
    ) {
        sendToWatch([
            "action": "scheduleInactivityReminder",
            "title": title,
            "body": body,
            "year": year,
            "month": month,
            "day": day,
            "hour": hour,
            "minute": minute,
            "identifier": identifier
        ])
    }

    func cancelInactivityReminderOnWatch() {
        sendToWatch(["action": "cancelInactivityReminder"])
    }

    private var lastWorkoutName = ""

    private func workoutNameIfActive() -> String {
        lastWorkoutName
    }

    private func sendToWatch(_ message: [String: Any], realtime: Bool = false) {
        guard let session else { return }

        if session.activationState != .activated {
            session.activate()
        }

        if let action = message["action"] as? String,
           ["startWorkout", "startCardio", "startMeditation"].contains(action),
           let workoutName = message["workoutName"] as? String {
            lastWorkoutName = workoutName
        }

        if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in
                session.transferUserInfo(message)
            }
            // Stop/pause/resume: também enfileira transferUserInfo mesmo com reachability
            // (sendMessage pode “aceitar” e o Watch ainda não processar).
            if let action = message["action"] as? String,
               ["stopWorkout", "pauseWorkout", "resumeWorkout"].contains(action) {
                session.transferUserInfo(message)
            }
        } else if session.activationState == .activated {
            session.transferUserInfo(message)
        }
    }

    private func publishWorkoutContext(_ message: [String: Any]) {
        guard let session else { return }
        guard let action = message["action"] as? String else { return }
        guard [
            "startWorkout",
            "syncWorkoutProgress",
            "stopWorkout",
            "startCardio",
            "startMeditation",
            "pauseWorkout",
            "resumeWorkout"
        ].contains(action) else {
            return
        }

        do {
            try session.updateApplicationContext(message)
        } catch {
            #if DEBUG
            print("[HealthFit] Falha ao publicar contexto do Watch: \(error.localizedDescription)")
            #endif
        }
    }
}

extension WatchConnectivityManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            WatchConnectivityManager.shared.refreshConnectionStatus()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            let manager = WatchConnectivityManager.shared
            manager.refreshConnectionStatus()
            // Não zera BPM/kcal aqui: a reachability oscila com frequência e
            // apagar a última leitura deixa a UI em 0 BPM durante o treino.
            // Métricas são limpas em stopWorkoutOnWatch / watchStoppedSession.
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            WatchConnectivityManager.shared.refreshConnectionStatus()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        Task { @MainActor in
            WatchConnectivityManager.shared.handleWatchMessage(userInfo)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            WatchConnectivityManager.shared.handleWatchMessage(message)
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        Task { @MainActor in
            WatchConnectivityManager.shared.handleWatchMessage(message)
        }
        replyHandler(["ok": true])
    }

    private func handleWatchMessage(_ message: [String: Any]) {
        refreshConnectionStatus()
        var heartRate: Double?
        var calories: Double?
        var steps: Int?

        if let value = Self.double(from: message, key: "heartRate") {
            let sampleAt = Self.double(from: message, key: "heartRateSampleAt")
                .map { Date(timeIntervalSince1970: $0) }
            let freshFlag = (message["heartRateFresh"] as? Bool)
                ?? (message["heartRateFresh"] as? NSNumber)?.boolValue
            if value > 0, freshFlag != false {
                noteWatchHeartRateUpdate(value, sampleAt: sampleAt)
                heartRate = watchHeartRate
            } else if freshFlag == false || value <= 0 {
                // Não zerar na hora: o Watch reenvia heartRate=0 em gaps do sensor
                // (tênis/braço em movimento). Mantém a última leitura até o stale timer.
                let stillFresh = lastWatchHeartRateAt
                    .map { Date().timeIntervalSince($0) < Self.watchHeartRateStaleInterval } == true
                if !stillFresh, watchHeartRate > 0 {
                    watchHeartRate = 0
                    lastWatchHeartRateAt = nil
                    watchHeartRateStaleTimer?.invalidate()
                    watchHeartRateStaleTimer = nil
                    HealthKitManager.shared.clearLiveWatchHeartRate()
                }
            }
        }
        if let value = Self.double(from: message, key: "calories") {
            watchCalories = max(0, value)
            calories = watchCalories
        }
        if let value = Self.int(from: message, key: "steps") {
            watchSteps = max(0, value)
            steps = watchSteps
        }

        let action = message["action"] as? String

        // Natação: voltas e distância vindas do Watch (HK ou métricas de sessão).
        let swimLaps = Self.int(from: message, key: "swimLapCount")
        let swimDistance = Self.double(from: message, key: "swimDistanceMeters")
        if action == "swimMetrics" || swimLaps != nil || swimDistance != nil {
            if let swimLaps {
                let next = max(0, swimLaps)
                if next != watchSwimLapCount {
                    watchSwimLapCount = next
                    watchSwimLapTick += 1
                } else {
                    watchSwimLapCount = next
                }
            }
            if let swimDistance {
                watchSwimDistanceMeters = max(0, swimDistance)
            }
        }

        if action == "waterSportJump", !isDuplicateWatchEvent(message, key: "jumpId") {
            let height = Self.double(from: message, key: "heightMeters") ?? 1
            let peakG = Self.double(from: message, key: "peakG") ?? 1.5
            let airtime = Self.double(from: message, key: "airtimeSeconds")
            lastWatchJumpEvent = (height, peakG, airtime)
            pendingWatchJumps.append((height, peakG, airtime))
            watchJumpTick += 1
        }
        if action == "tennisBurst" {
            let g = Self.double(from: message, key: "accelG")
                ?? Self.double(from: message, key: "peakG")
                ?? 0
            lastTennisBurstG = max(0, g)
            lastWatchAccelG = max(lastWatchAccelG, lastTennisBurstG)
            tennisBurstTick += 1
        } else if action == "waterSportAccel" || message["accelG"] != nil {
            // Não misturar com tennisBurst (também traz accelG).
            if let g = Self.double(from: message, key: "accelG") {
                lastWatchAccelG = g
            }
        }
        if action == "waterSportGPSBatch", !isDuplicateWatchEvent(message, key: "batchId") {
            ingestWatchGPSBatch(from: message)
        }
        if let waterMeters = Self.double(from: message, key: "waterDistanceMeters"), waterMeters >= 0 {
            watchWaterDistanceMeters = max(watchWaterDistanceMeters, waterMeters)
            watchWaterUpdatedAt = Date()
        }
        if action == "requestPhoneSync" {
            Task { _ = await attemptSyncWithWatch() }
        }
        if action == "watchAckStarted" || action == "watchStartedSession" {
            // Totais de Surf/Kite da sessão anterior não valem mais (a fila de pontos é
            // filtrada pelo horário de início no RunTrackingService).
            watchWaterDistanceMeters = 0
            watchFinalWaterTotals = nil
            // Saltos atrasados da sessão anterior (chegaram depois de gravar) não entram na nova.
            pendingWatchJumps = []
            startRetryTask?.cancel()
            startRetryTask = nil
            isWorkoutActiveOnWatch = true
            if let name = message["workoutName"] as? String, !name.isEmpty {
                lastWorkoutName = name
            }
            refreshConnectionStatus()
        }
        if action == "watchStartedSession" {
            mirrorWatchStartedSession(message)
        }
        if action == "crossFitRounds" {
            let rounds = (message["rounds"] as? Int)
                ?? (message["rounds"] as? NSNumber)?.intValue
                ?? 0
            watchCrossFitRounds = max(0, rounds)
            watchCrossFitRoundsTick += 1
        }
        if action == "watchStoppedSession" {
            if let meters = Self.double(from: message, key: "waterDistanceMeters") {
                watchFinalWaterTotals = (
                    max(0, meters),
                    Self.int(from: message, key: "waterJumpCount") ?? 0,
                    Self.double(from: message, key: "waterMaxJumpMeters") ?? 0
                )
                watchWaterDistanceMeters = max(watchWaterDistanceMeters, meters)
                watchWaterUpdatedAt = Date()
            }
            isWorkoutActiveOnWatch = false
            isWatchSessionPaused = false
            lastWorkoutName = ""
            clearWatchMetrics()
            refreshConnectionStatus()
            // Encerrar no Watch deve finalizar a sessão ativa no iPhone também
            // (caminhada/corrida/bike iniciadas no telefone e espelhadas no Watch).
            guard workoutStore?.activeSession != nil else { return }
            watchForcedSessionCloseTick += 1
            // Fallback se nenhuma tela Active* consumir o tick (ex.: host já foi fechado).
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                if workoutStore?.activeSession != nil {
                    workoutStore?.endSessionMirroredFromWatch()
                }
            }
        }
        if action == "watchPausedSession" {
            isWatchSessionPaused = true
            workoutStore?.setExerciseTimerPaused(true)
            refreshConnectionStatus()
        }
        if action == "watchResumedSession" {
            isWatchSessionPaused = false
            isWorkoutActiveOnWatch = true
            workoutStore?.setExerciseTimerPaused(false)
            refreshConnectionStatus()
        }
        if action == "kiteSpotHelpRequest" {
            Task { await KiteSpotBuddyService.shared.requestHelp() }
        }
        if action == "kiteSpotImOk" || action == "kiteSpotHelpCancel" {
            Task { await KiteSpotBuddyService.shared.cancelHelp() }
        }

        HealthKitManager.shared.applyLiveWatchMetrics(
            heartRate: heartRate,
            calories: calories,
            steps: steps
        )
    }

    /// Abre no iPhone o treino/cardio/meditação iniciado no Apple Watch pareado.
    private func mirrorWatchStartedSession(_ message: [String: Any]) {
        isWorkoutActiveOnWatch = true
        isWatchSessionPaused = false
        if let name = message["workoutName"] as? String {
            lastWorkoutName = name
        }
        refreshConnectionStatus()

        let timestamp = (message["timestamp"] as? TimeInterval)
            ?? (message["timestamp"] as? NSNumber)?.doubleValue
            ?? Date().timeIntervalSince1970
        // Evita processar a mesma mensagem duas vezes (sendMessage + transferUserInfo).
        if abs(timestamp - lastMirroredWatchStartAt) < 1.5 {
            return
        }
        lastMirroredWatchStartAt = timestamp

        let kind = (message["kind"] as? String) ?? "strength"
        let workoutName = (message["workoutName"] as? String) ?? lastWorkoutName
        let exerciseName = (message["exerciseName"] as? String) ?? ""
        let targetSeconds = (message["targetSeconds"] as? Int)
            ?? (message["targetSeconds"] as? NSNumber)?.intValue
            ?? 0
        let waterMode = (message["waterSportMode"] as? Bool)
            ?? ((message["waterSportMode"] as? NSNumber)?.boolValue ?? false)
        let kite = (message["isKitesurf"] as? Bool)
            ?? ((message["isKitesurf"] as? NSNumber)?.boolValue ?? false)
        let swimMode = (message["swimmingMode"] as? Bool)
            ?? ((message["swimmingMode"] as? NSNumber)?.boolValue ?? false)
        let topicIcon = (message["topicIcon"] as? String) ?? "brain.head.profile"
        let colorName = (message["colorName"] as? String) ?? "purple"
        let autoDetected = (message["autoDetected"] as? Bool)
            ?? ((message["autoDetected"] as? NSNumber)?.boolValue ?? false)

        guard let workoutStore else {
            pendingWatchStartedSession = message
            #if DEBUG
            print("[HealthFit] watchStartedSession enfileirado — aguardando WorkoutStore")
            #endif
            return
        }

        let crossFitFormat = (message["crossFitFormatTitle"] as? String) ?? ""
        let crossFitTarget = (message["crossFitTargetSeconds"] as? Int)
            ?? (message["crossFitTargetSeconds"] as? NSNumber)?.intValue
            ?? targetSeconds

        let started = workoutStore.startSessionFromAppleWatch(
            kind: kind,
            workoutName: workoutName,
            exerciseName: exerciseName,
            targetSeconds: targetSeconds,
            waterSportMode: waterMode,
            isKitesurf: kite,
            swimmingMode: swimMode,
            topicIcon: topicIcon,
            colorName: colorName,
            waterSetupModeName: (message["waterSetupModeName"] as? String) ?? "",
            waterSetupBoardName: (message["waterSetupBoardName"] as? String) ?? "",
            autoDetected: autoDetected,
            crossFitFormatTitle: crossFitFormat,
            crossFitTargetSeconds: crossFitTarget
        )

        if started {
            // Pede métricas frescas e confirma sync iPhone ↔ Watch.
            Task { _ = await attemptSyncWithWatch() }
            sendToWatch(["action": "requestMetrics"])
        }
    }

    /// Converte batch GPS do Watch em pontos tipados e publica para o `RunTrackingService`.
    private func ingestWatchGPSBatch(from message: [String: Any]) {
        let rawPoints: [[String: Any]]
        if let typed = message["points"] as? [[String: Any]] {
            rawPoints = typed
        } else if let anyArray = message["points"] as? [Any] {
            rawPoints = anyArray.compactMap { $0 as? [String: Any] }
        } else {
            return
        }

        var points: [WatchGPSRoutePoint] = []
        points.reserveCapacity(rawPoints.count)
        for point in rawPoints {
            let lat = (point["lat"] as? Double)
                ?? (point["lat"] as? NSNumber)?.doubleValue
            let lon = (point["lon"] as? Double)
                ?? (point["lon"] as? NSNumber)?.doubleValue
            guard let lat, let lon else { continue }
            let ts = (point["ts"] as? Double)
                ?? (point["ts"] as? NSNumber)?.doubleValue
                ?? Date().timeIntervalSince1970
            let acc = (point["acc"] as? Double)
                ?? (point["acc"] as? NSNumber)?.doubleValue
                ?? 25
            let spd = (point["spd"] as? Double)
                ?? (point["spd"] as? NSNumber)?.doubleValue
                ?? -1
            let alt = (point["alt"] as? Double)
                ?? (point["alt"] as? NSNumber)?.doubleValue
                ?? 0
            let pausedFlag = (point["paused"] as? Double)
                ?? (point["paused"] as? NSNumber)?.doubleValue
                ?? 0
            let location = CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                altitude: alt,
                horizontalAccuracy: acc,
                verticalAccuracy: -1,
                course: -1,
                speed: spd,
                timestamp: Date(timeIntervalSince1970: ts)
            )
            points.append(WatchGPSRoutePoint(location: location, isPaused: pausedFlag > 0.5))
        }
        guard !points.isEmpty else { return }
        lastWatchGPSBatch = points
        pendingWatchGPSPoints.append(contentsOf: points)
        if pendingWatchGPSPoints.count > 40_000 {
            pendingWatchGPSPoints.removeFirst(pendingWatchGPSPoints.count - 40_000)
        }
        watchGPSBatchTick += 1
    }
}

/// Ponto GPS enviado pelo Apple Watch durante Surf / Kitesurf.
struct WatchGPSRoutePoint: Equatable {
    let location: CLLocation
    let isPaused: Bool

    static func == (lhs: WatchGPSRoutePoint, rhs: WatchGPSRoutePoint) -> Bool {
        lhs.location.coordinate.latitude == rhs.location.coordinate.latitude
            && lhs.location.coordinate.longitude == rhs.location.coordinate.longitude
            && lhs.location.timestamp == rhs.location.timestamp
            && lhs.isPaused == rhs.isPaused
    }
}
