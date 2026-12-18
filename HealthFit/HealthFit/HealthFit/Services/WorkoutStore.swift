import Foundation
import Combine
import UIKit

@MainActor
final class WorkoutStore: ObservableObject {
    @Published var workoutSheets: [WorkoutSheet] = []
    @Published var activeSession: WorkoutSession?
    @Published var sessionHistory: [WorkoutSession] = []
    @Published var currentExerciseIndex = 0
    /// Quando true, a UI fullscreen do treino fica fechada e o usuário pode navegar no app.
    @Published var isActiveWorkoutMinimized = false
    /// Alert ao tentar iniciar outro treino enquanto já há sessão ativa.
    @Published var showActiveWorkoutConflictAlert = false
    /// Ficha da sessão de força ativa (catálogo / Watch) — não depende de `workoutSheets`.
    @Published private(set) var sessionStrengthSheet: WorkoutSheet?
    /// Config da sessão de cardio ativa (persistida para retomar mapa / Encerrar).
    @Published private(set) var activeCardioConfig: CardioWorkoutConfig?
    /// Config da meditação ativa (para hospedar UI quando iniciada no Watch ou no iPhone).
    @Published private(set) var activeMeditationConfig: MeditationWorkoutConfig?
    /// Sessão iniciada no Apple Watch (espelhada no iPhone).
    @Published private(set) var sessionOriginatedFromWatch = false
    /// Próximos treinos iniciados contam para esta dupla/equipe (relatório do grupo).
    @Published private(set) var activeDuoTeamId: String?
    @Published private(set) var activeDuoTeamName: String?
    /// Modalidades do grupo ativo — só treinos dessas modalidades recebem `duoTeamId`.
    @Published private(set) var activeDuoTeamModalities: [DuoTeamModality] = []
    /// Scanner de ficha / câmera em tela cheia — o banner minimizado some para não cobrir os controles.
    @Published private(set) var isFullscreenCameraPresented = false
    /// Evita repetir a tela de motivação ao retomar o mesmo treino.
    @Published private(set) var hasShownStartMotivation = false
    /// Evita resetar o RestTimer ao reabrir a tela do treino minimizado.
    @Published private(set) var hasBoundActiveWorkoutUI = false
    /// Mutações do cronômetro (1s) não publicam para não travar abas que observam o store.
    private(set) var exerciseRecords: [ExerciseSessionRecord] = []
    /// Lista de exercícios da sessão ativa (cópia da ficha + extras adicionados ao finalizar recomendados).
    @Published private(set) var activeSessionExercises: [Exercise] = []
    /// Tick leve para a tela de treino ativo atualizar o cronômetro.
    let exerciseElapsedTick = PassthroughSubject<Int, Never>()
    /// Emitido quando o treino é encerrado automaticamente por inatividade (2h30).
    let sessionAutoEnded = PassthroughSubject<WorkoutSession, Never>()
    /// Incrementado quando o overlay de treino/meditação do MainTab fecha (Fechar no resumo).
    @Published private(set) var activeWorkoutUICloseTick: Int = 0
    /// Resumo pós-treino apresentado no MainTab (ZStack) — evita `fullScreenCover` preto após background.
    @Published private(set) var pendingSummarySession: WorkoutSession?
    /// Só no fim de sessão ativa: "Fechar" volta à aba Treinos.
    @Published private(set) var pendingSummaryReturnsToWorkouts = false
    /// Em background: desmonta o WorkoutSummaryView ( Mantém a sessão) — corta ~Map/foto e evita UI freeze.
    @Published private(set) var isPendingSummarySuspended = false

    func notifyActiveWorkoutUIClosed() {
        activeWorkoutUICloseTick += 1
    }

    func presentPendingSummary(_ session: WorkoutSession, returnToWorkoutsOnClose: Bool = true) {
        pendingSummaryReturnsToWorkouts = returnToWorkoutsOnClose
        isPendingSummarySuspended = false
        pendingSummarySession = session
    }

    func clearPendingSummary() {
        pendingSummarySession = nil
        pendingSummaryReturnsToWorkouts = false
        isPendingSummarySuspended = false
    }

    func suspendPendingSummaryUI() {
        guard pendingSummarySession != nil else { return }
        isPendingSummarySuspended = true
    }

    func resumePendingSummaryUI() {
        guard pendingSummarySession != nil else { return }
        isPendingSummarySuspended = false
    }

    @Published private(set) var isExerciseTimerPaused = false

    private let storageKey = "healthfit_workout_sheets"
    private let historyKey = "healthfit_session_history"
    private let activeSessionKey = "healthfit_active_session"
    private let activeRecordsKey = "healthfit_active_exercise_records"
    private let activeSessionExercisesKey = "healthfit_active_session_exercises"
    private let activeExerciseIndexKey = "healthfit_active_exercise_index"
    private let activeMinimizedKey = "healthfit_active_minimized"
    private let activePausedKey = "healthfit_exercise_timer_paused"
    private let exerciseLastProgressKey = "healthfit_exercise_last_progress_at"
    private let activeCardioConfigKey = "healthfit_active_cardio_config"
    private let activeStrengthSheetKey = "healthfit_active_strength_sheet"
    private let activeDuoTeamIdKey = "healthfit_active_duo_team_id"
    private let activeDuoTeamNameKey = "healthfit_active_duo_team_name"
    private let activeDuoTeamModalitiesKey = "healthfit_active_duo_team_modalities"
    /// Após 2h30 sem finalizar, o treino é encerrado automaticamente.
    static let autoEndInactivityLimit: TimeInterval = 2.5 * 60 * 60
    static let autoEndJustification =
        "Encerrado automaticamente após 2h30 sem finalização (inatividade)."
    /// Histórico local no device (maior que o sync cloud).
    static let maxLocalHistorySessions = 200
    private var exerciseTimer: Timer?
    private var exerciseLastProgressAt: Date?
    private var lastActivePersistAt: Date?
    private var cloudUserId: String?
    /// Incrementado a cada troca de usuário: leituras async de disco iniciadas para
    /// outro uid são descartadas (antes, fora de ordem, gravavam fichas de exemplo
    /// por cima das reais e zeravam o histórico).
    private var persistedStateGeneration = 0
    /// Leitura em andamento do namespace do usuário (ver `performDeferredCatalogBootstrap`).
    private var scopedReloadTask: Task<Void, Never>?
    /// Persistência no tick do cronômetro (evita JSON+UserDefaults a cada 1s travando a UI).
    private static let activePersistMinInterval: TimeInterval = 15

    private enum ScopedKey {
        static let sheets = "workout_sheets"
        static let history = "session_history"
    }

    func configureCloudSync(userId: String?) {
        let previous = cloudUserId
        cloudUserId = userId
        if previous != userId {
            persistedStateGeneration &+= 1
            scopedReloadTask = Task { await reloadScopedPersistedState() }
        }
    }

    func clearAllLocalData() {
        let uid = cloudUserId
        activeSession = nil
        currentExerciseIndex = 0
        exerciseRecords = []
        activeSessionExercises = []
        sessionHistory = []
        workoutSheets = []
        isActiveWorkoutMinimized = false
        showActiveWorkoutConflictAlert = false
        sessionStrengthSheet = nil
        activeCardioConfig = nil
        activeMeditationConfig = nil
        sessionOriginatedFromWatch = false
        clearDuoTeamWorkoutContext()
        isFullscreenCameraPresented = false
        hasShownStartMotivation = false
        hasBoundActiveWorkoutUI = false
        pendingSummarySession = nil
        pendingSummaryReturnsToWorkouts = false
        isPendingSummarySuspended = false
        UserScopedDefaults.remove(logicalKey: ScopedKey.sheets, uid: uid, legacyKey: storageKey)
        UserScopedDefaults.remove(logicalKey: ScopedKey.history, uid: uid, legacyKey: historyKey)
        cloudUserId = nil
        clearPersistedActiveSession()
        NotificationService.shared.cancelActiveWorkoutAutoEnd()
        NotificationService.shared.cancelActiveWorkoutBackgroundReminder()
        EveningTrainingNudgeService.cancelAll()
        WorkoutLiveActivitySync.end()
    }

    static let activeWorkoutConflictAlertTitle = "Já existe um treino em andamento"

    var activeWorkoutConflictAlertMessage: String {
        guard let title = activeSession?.workoutTitle, !title.isEmpty else {
            return "Finalize ou continue o treino atual antes de iniciar outro."
        }
        return "“\(title)” ainda está em progresso. Finalize ou continue esse treino antes de iniciar outro."
    }

    /// Bloqueia início de nova sessão se já houver treino ativo (alert + notificação local).
    @discardableResult
    func ensureCanStartNewSession() -> Bool {
        guard activeSession == nil else {
            presentActiveWorkoutConflictFeedback()
            return false
        }
        return true
    }

    private func presentActiveWorkoutConflictFeedback() {
        showActiveWorkoutConflictAlert = true
        NotificationService.shared.deliverActiveWorkoutAlreadyInProgressNotification(
            activeWorkoutTitle: activeSession?.workoutTitle ?? "Treino"
        )
    }

    func loadCloudHistory(userId: String) async {
        guard WorkoutFirestoreService.isAvailable else { return }

        do {
            let remoteSessions = try await WorkoutFirestoreService.fetchRecentSessions(userId: userId)
            if !remoteSessions.isEmpty {
                sessionHistory = mergeSessions(local: sessionHistory, remote: remoteSessions)
                saveHistory()
            }
        } catch {
            print("[HealthFit] Falha ao carregar treinos do Firebase: \(error.localizedDescription)")
        }

        // Storage pode falhar sem regras publicadas — nunca deve quebrar o histórico local.
        await hydrateCheckInPhotosFromCloud(userId: userId)
        await backfillCheckInPhotosToCloud(userId: userId)
    }

    /// Mescla fichas personalizadas / IA do Firestore (iPhone ↔ iPad).
    func loadCloudSheets(userId: String) async {
        guard WorkoutFirestoreService.isAvailable else { return }

        do {
            let remoteSheets = try await WorkoutFirestoreService.fetchSheets(userId: userId)
            let merged = mergeSheets(local: workoutSheets, remote: remoteSheets)
            if merged != workoutSheets {
                workoutSheets = merged
                saveDataLocalOnly()
            }

            // Empurra fichas locais que ainda não existem (ou estão mais novas) na nuvem.
            let remoteById = Dictionary(remoteSheets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for sheet in workoutSheets where sheet.isCloudSyncable {
                if let remote = remoteById[sheet.id], remote.updatedAt >= sheet.updatedAt {
                    continue
                }
                try? await WorkoutFirestoreService.saveSheet(sheet, userId: userId)
            }
        } catch {
            print("[HealthFit] Falha ao carregar fichas do Firebase: \(error.localizedDescription)")
        }
    }

    private func mergeSheets(local: [WorkoutSheet], remote: [WorkoutSheet]) -> [WorkoutSheet] {
        var byId = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for remoteSheet in remote where remoteSheet.isCloudSyncable {
            if let existing = byId[remoteSheet.id] {
                if remoteSheet.updatedAt > existing.updatedAt {
                    byId[remoteSheet.id] = remoteSheet
                }
            } else {
                byId[remoteSheet.id] = remoteSheet
            }
        }
        return Array(byId.values).sorted { $0.createdAt < $1.createdAt }
    }

    init() {
        // Keep init cheap so the first frame (login / splash) can paint.
        // History/sheets decode runs after a yield so cold install/login isn't blocked.
        Task { await bootstrapPersistedState() }
    }

    /// Loads UserDefaults history + sheets, then seeds sample catalog if needed.
    private func bootstrapPersistedState() async {
        await Task.yield()

        let storageKey = self.storageKey
        let historyKey = self.historyKey
        let sampleTitles = Self.sampleWorkoutTitles
        let uid = cloudUserId
        let generation = persistedStateGeneration
        let maxHistory = Self.maxLocalHistorySessions

        let decoded = await Task.detached(priority: .userInitiated) { () -> (sheets: [WorkoutSheet]?, history: [WorkoutSession]?, compactedHistory: Bool) in
            var sheets: [WorkoutSheet]?
            var history: [WorkoutSession]?
            var compactedHistory = false
            let sheetsData = UserScopedDefaults.data(forLogicalKey: "workout_sheets", uid: uid, legacyKey: storageKey)
            if let data = sheetsData,
               let parsed = try? JSONDecoder().decode([WorkoutSheet].self, from: data) {
                sheets = parsed.map { sheet in
                    var updated = sheet
                    if !updated.isUserCreated, !sampleTitles.contains(updated.title) {
                        updated.isUserCreated = true
                    }
                    return updated
                }
            }
            let historyData = UserScopedDefaults.data(forLogicalKey: "session_history", uid: uid, legacyKey: historyKey)
            if let data = historyData,
               let parsed = try? JSONDecoder().decode([WorkoutSession].self, from: data) {
                let limited = Array(parsed.prefix(maxHistory))
                compactedHistory = limited.contains(where: \.needsPersistenceCompaction)
                history = limited.map { $0.compactedForPersistence() }
            }
            return (sheets, history, compactedHistory)
        }.value

        // Usuário ligado durante a leitura: `reloadScopedPersistedState` é a fonte certa.
        let isCurrent = generation == persistedStateGeneration
        if isCurrent, let sheets = decoded.sheets {
            workoutSheets = sheets
        }
        if isCurrent, let history = decoded.history {
            sessionHistory = history
            if let latest = history.compactMap({ $0.endedAt ?? $0.startedAt }).max() {
                NotificationService.shared.migrateLastWorkoutDateIfNeeded(latest)
            }
            if decoded.compactedHistory {
                saveHistory()
            }
        }

        restorePersistedActiveSessionIfNeeded()
        restoreDuoTeamWorkoutContextIfNeeded()
        await performDeferredCatalogBootstrap()
    }

    /// Seeds sample workouts / refreshes catalog off the first paint. Guided sheets stay lazy
    /// via `ensureGuidedWorkoutSheet` when the user opens a program.
    private func performDeferredCatalogBootstrap() async {
        await Task.yield()
        try? await Task.sleep(nanoseconds: 250_000_000)

        // Espera a leitura das fichas do usuário: senão `isEmpty` aqui (ainda vazio)
        // semeava exemplos e `saveData()` gravava por cima das fichas reais.
        while let pending = scopedReloadTask {
            await pending.value
            if scopedReloadTask == pending { break }
        }

        if workoutSheets.isEmpty {
            // First install: only standard sample programs (not the full guided catalog).
            // Building sampleWorkouts is expensive — keep after first frames.
            workoutSheets = Self.sampleWorkouts
            _ = RecommendedWorkoutCatalog.ensureAnchor()
            RecommendedWorkoutCatalog.setAppliedCohort(0)
            saveData()
            _ = autoEndStaleActiveSessionIfNeeded()
        } else {
            // Seed Shape / Militar / Atleta right away so method hubs aren't empty while other samples refresh.
            ensureShapeWorkoutsSeeded()
            ensureMilitarWorkoutsSeeded()
            ensureAtletaWorkoutsSeeded()
            ensureHomeWorkoutsSeeded()
            // Returning users: full sample merge can wait — don't hitch first tab switches.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            refreshSampleWorkoutsIfNeeded()
            refreshRecommendedRotationIfNeeded()
            _ = autoEndStaleActiveSessionIfNeeded()
        }
    }

    /// Troca as fichas Recomendados (M/F) a cada 30 dias pela próxima coorte.
    @discardableResult
    func refreshRecommendedRotationIfNeeded(now: Date = .now) -> Bool {
        let anchor = RecommendedWorkoutCatalog.ensureAnchor()
        let desired = RecommendedWorkoutCatalog.cohortIndex(at: now, anchor: anchor)
        let applied = RecommendedWorkoutCatalog.appliedCohort()
        guard desired != applied || !hasCurrentRecommendedCohort(desired) else {
            return false
        }

        replaceRecommendedCohort(desired)
        RecommendedWorkoutCatalog.setAppliedCohort(desired)
        saveData()
        return true
    }

    private func hasCurrentRecommendedCohort(_ cohort: Int) -> Bool {
        let maleTitles = RecommendedWorkoutCatalog.titles(for: .male, cohort: cohort)
        let femaleTitles = RecommendedWorkoutCatalog.titles(for: .female, cohort: cohort)
        let existing = Set(workoutSheets.map(\.title))
        return maleTitles.isSubset(of: existing) && femaleTitles.isSubset(of: existing)
    }

    private func replaceRecommendedCohort(_ cohort: Int) {
        let obsolete = RecommendedWorkoutCatalog.allRecommendedTitles
        workoutSheets.removeAll { sheet in
            !sheet.isUserCreated && obsolete.contains(sheet.title)
        }

        let incoming =
            RecommendedWorkoutCatalog.sheets(for: .male, cohort: cohort)
            + RecommendedWorkoutCatalog.sheets(for: .female, cohort: cohort)
        workoutSheets.append(contentsOf: incoming)
    }

    /// Verifica se o treino ativo ultrapassou 2h30 e encerra automaticamente.
    @discardableResult
    func autoEndStaleActiveSessionIfNeeded(
        now: Date = .now,
        athleteName: String = "Atleta",
        restoreIfNeeded: Bool = true
    ) -> WorkoutSession? {
        if restoreIfNeeded, activeSession == nil {
            restorePersistedActiveSessionIfNeeded()
        }
        guard var session = activeSession else { return nil }

        // Sessão com meta de calorias só encerra pelo botão Finalizar do usuário.
        if let targetCalories = session.targetCalories, targetCalories > 0 {
            return nil
        }

        let elapsed = now.timeIntervalSince(session.startedAt)
        guard elapsed >= Self.autoEndInactivityLimit else { return nil }

        session.endedAt = now
        var records = exerciseRecords
        let elapsedSeconds = max(0, Int(elapsed))
        if !records.isEmpty {
            for index in records.indices where records[index].elapsedSeconds == 0 {
                records[index].elapsedSeconds = elapsedSeconds
            }
            session.exerciseRecords = records
            session.completedExercises = records.filter(\.isCompleted).count
        }
        session.endedEarly = true
        session.autoEndedByInactivity = true
        session.earlyEndJustification = Self.autoEndJustification

        NotificationService.shared.cancelActiveWorkoutAutoEnd(sessionId: session.id)
        NotificationService.shared.deliverForgottenWorkoutEndNotification(
            session: session,
            athleteName: athleteName
        )

        endSession(persisting: session)
        sessionAutoEnded.send(session)
        return session
    }

    func addWorkoutSheet(_ sheet: WorkoutSheet) {
        var stamped = sheet
        stamped.updatedAt = .now
        workoutSheets.append(stamped)
        saveData()
        pushSheetToCloud(stamped)
    }

    func updateWorkoutSheet(_ sheet: WorkoutSheet) {
        guard canModify(sheet) else { return }
        if let index = workoutSheets.firstIndex(where: { $0.id == sheet.id }) {
            var stamped = sheet
            stamped.updatedAt = .now
            workoutSheets[index] = stamped
            saveData()
            pushSheetToCloud(stamped)
        }
    }

    /// Atualiza ficha prescrita pelo Coach sem barreira de `canModify` (sync remoto).
    func applyCoachPrescribedSheet(_ sheet: WorkoutSheet) {
        var stamped = sheet
        stamped.isCoachPrescribed = true
        if let index = workoutSheets.firstIndex(where: { $0.id == stamped.id }) {
            workoutSheets[index] = stamped
        } else {
            workoutSheets.append(stamped)
        }
        saveData()
        pushSheetToCloud(stamped)
    }

    func deleteWorkoutSheet(_ sheet: WorkoutSheet) {
        guard canModify(sheet) else { return }
        workoutSheets.removeAll { $0.id == sheet.id }
        saveData()
        deleteSheetFromCloud(sheet.id)
    }

    /// Remove ficha prescrita pelo Coach (exclusão feita pelo personal no Firebase).
    func removeCoachPrescribedSheet(_ sheet: WorkoutSheet) {
        guard sheet.isCoachPrescribed else { return }
        workoutSheets.removeAll { $0.id == sheet.id }
        saveData()
        deleteSheetFromCloud(sheet.id)
    }

    func canModify(_ sheet: WorkoutSheet) -> Bool {
        if GuidedWorkoutCatalog.allTitles.contains(sheet.title) { return false }
        return sheet.isUserCreated || !Self.sampleWorkoutTitles.contains(sheet.title)
    }

    /// Garante que a ficha guiada existe no store (com cargas do programa) e a devolve.
    @discardableResult
    func ensureGuidedWorkoutSheet(_ template: GuidedWorkoutTemplate, gender: Gender) -> WorkoutSheet {
        let sheet = template.makeSheet(targetGender: gender)
        if let index = workoutSheets.firstIndex(where: { $0.title == sheet.title }) {
            let existing = workoutSheets[index]
            let refreshed = WorkoutSheet(
                id: existing.id,
                title: sheet.title,
                description: sheet.description,
                exercises: sheet.exercises,
                assignedTo: existing.assignedTo,
                createdAt: existing.createdAt,
                updatedAt: existing.updatedAt,
                isActive: existing.isActive,
                isUserCreated: false,
                targetGender: gender,
                createdByAssistant: false
            )
            workoutSheets[index] = refreshed
            saveDataLocalOnly()
            return refreshed
        }
        workoutSheets.append(sheet)
        saveDataLocalOnly()
        return sheet
    }

    var guidedWorkoutSheets: [WorkoutSheet] {
        workoutSheets.filter { GuidedWorkoutCatalog.allTitles.contains($0.title) }
    }

    func isStandardWorkout(_ sheet: WorkoutSheet) -> Bool {
        !canModify(sheet)
    }

    var standardWorkoutSheets: [WorkoutSheet] {
        workoutSheets.filter(isStandardWorkout)
    }

    var maleStandardWorkoutSheets: [WorkoutSheet] {
        standardWorkoutSheets.filter { Self.maleSampleTitles.contains($0.title) }
    }

    var femaleStandardWorkoutSheets: [WorkoutSheet] {
        standardWorkoutSheets.filter { Self.femaleSampleTitles.contains($0.title) }
    }

    /// Fichas Foco no Shape. Usa o catálogo como fonte e prefere a cópia já persistida (ID estável).
    func shapeStandardWorkouts(for gender: Gender) -> [WorkoutSheet] {
        let catalog = ShapeWorkoutCatalog.sheets(for: gender)
        let storedByTitle = Dictionary(
            workoutSheets.map { ($0.title, $0) },
            uniquingKeysWith: { current, _ in current }
        )
        return catalog.map { sample in
            storedByTitle[sample.title] ?? sample
        }
    }

    /// Fichas Método Militar. Catálogo como fonte; prefere cópia persistida (ID estável).
    func militarStandardWorkouts(for gender: Gender) -> [WorkoutSheet] {
        let catalog = MilitarWorkoutCatalog.sheets(for: gender)
        let storedByTitle = Dictionary(
            workoutSheets.map { ($0.title, $0) },
            uniquingKeysWith: { current, _ in current }
        )
        return catalog.map { sample in
            storedByTitle[sample.title] ?? sample
        }
    }

    /// Fichas Método Atleta (PPL 2×). Catálogo como fonte; prefere cópia persistida (ID estável).
    func atletaStandardWorkouts(for gender: Gender) -> [WorkoutSheet] {
        let catalog = AtletaWorkoutCatalog.sheets(for: gender)
        let storedByTitle = Dictionary(
            workoutSheets.map { ($0.title, $0) },
            uniquingKeysWith: { current, _ in current }
        )
        return catalog.map { sample in
            storedByTitle[sample.title] ?? sample
        }
    }

    /// Garante que as fichas Foco no Shape existam no store (usuários que já tinham o app instalado).
    @discardableResult
    func ensureShapeWorkoutsSeeded() -> Bool {
        var existingTitles = Set(workoutSheets.map(\.title))
        var didAdd = false
        for sample in Self.shapeSampleWorkouts where !existingTitles.contains(sample.title) {
            workoutSheets.append(sample)
            existingTitles.insert(sample.title)
            didAdd = true
        }
        if didAdd {
            saveDataLocalOnly()
        }
        return didAdd
    }

    /// Garante que as fichas Método Militar existam no store (upgrade de app já instalado).
    @discardableResult
    func ensureMilitarWorkoutsSeeded() -> Bool {
        var existingTitles = Set(workoutSheets.map(\.title))
        var didAdd = false
        for sample in Self.militarSampleWorkouts where !existingTitles.contains(sample.title) {
            workoutSheets.append(sample)
            existingTitles.insert(sample.title)
            didAdd = true
        }
        if didAdd {
            saveDataLocalOnly()
        }
        return didAdd
    }

    /// Garante que as fichas Método Atleta existam no store (upgrade de app já instalado).
    @discardableResult
    func ensureAtletaWorkoutsSeeded() -> Bool {
        var existingTitles = Set(workoutSheets.map(\.title))
        var didAdd = false
        for sample in Self.atletaSampleWorkouts where !existingTitles.contains(sample.title) {
            workoutSheets.append(sample)
            existingTitles.insert(sample.title)
            didAdd = true
        }
        if didAdd {
            saveDataLocalOnly()
        }
        return didAdd
    }

    /// Garante fichas Casa novas (G–N) para quem já tinha o app instalado.
    @discardableResult
    func ensureHomeWorkoutsSeeded() -> Bool {
        var existingTitles = Set(workoutSheets.map(\.title))
        var didAdd = false
        for sample in Self.homeSampleWorkouts where !existingTitles.contains(sample.title) {
            workoutSheets.append(sample)
            existingTitles.insert(sample.title)
            didAdd = true
        }
        if didAdd {
            saveDataLocalOnly()
        }
        return didAdd
    }

    var homeStandardWorkoutSheets: [WorkoutSheet] {
        standardWorkoutSheets.filter { Self.homeSampleTitles.contains($0.title) }
    }

    var mobilityStandardWorkoutSheets: [WorkoutSheet] {
        standardWorkoutSheets.filter { Self.mobilitySampleTitles.contains($0.title) }
    }

    func recommendedStandardWorkouts(for gender: Gender?) -> [WorkoutSheet] {
        let resolved = gender ?? .male
        let anchor = RecommendedWorkoutCatalog.ensureAnchor()
        let cohort = RecommendedWorkoutCatalog.cohortIndex(at: .now, anchor: anchor)
        let titles = RecommendedWorkoutCatalog.titles(for: resolved, cohort: cohort)
        return workoutSheets.filter { titles.contains($0.title) }
    }

    func customWorkoutSheets(for gender: Gender) -> [WorkoutSheet] {
        customWorkoutSheets.filter { sheet in
            sheet.resolvedProgramGender == gender
        }
    }

    var customWorkoutSheets: [WorkoutSheet] {
        workoutSheets.filter { !isStandardWorkout($0) }
    }

    private static let homeSampleTitles: Set<String> = [
        "Casa A — Full Body",
        "Casa B — Core e Abdômen",
        "Casa C — HIIT Em Casa",
        "Casa D — Pernas e Glúteos",
        "Casa E — Superiores",
        "Casa F — Mobilidade e Postura",
        "Casa G — Atleta Full Body",
        "Casa H — Push Em Casa",
        "Casa I — Pull Em Casa",
        "Casa J — Pernas Em Casa",
        "Casa K — Core Power",
        "Casa L — HIIT Queima",
        "Casa M — Posterior Em Casa",
        "Casa N — Express Full Body",
    ]
    private static let mobilitySampleTitles: Set<String> = [
        "Mobilidade A — Alongamento Dinâmico",
        "Mobilidade E — Alongamento Estático",
    ]
    private static let maleSampleTitles: Set<String> = RecommendedWorkoutCatalog.allMaleTitles
    private static let femaleSampleTitles: Set<String> = RecommendedWorkoutCatalog.allFemaleTitles
    private static let sampleWorkoutTitles: Set<String> = {
        RecommendedWorkoutCatalog.allRecommendedTitles
            .union(ShapeWorkoutCatalog.allTitles)
            .union(MilitarWorkoutCatalog.allTitles)
            .union(AtletaWorkoutCatalog.allTitles)
            .union(homeSampleTitles)
            .union(mobilitySampleTitles)
    }()

    func musculacaoProgram(for session: WorkoutSession) -> MusculacaoProgram? {
        let sheet = workoutSheets.first { $0.id == session.workoutSheetId }
        return session.musculacaoProgram(resolvingSheet: sheet)
    }

    /// Últimas sessões concluídas do programa (Masculino / Feminino / Mobilidade), até `limit`.
    func recentCompletedSessions(for program: MusculacaoProgram, limit: Int = 4) -> [WorkoutSession] {
        Array(
            sessionHistory
                .lazy
                .filter { $0.endedAt != nil && self.musculacaoProgram(for: $0) == program }
                .prefix(limit)
        )
    }

    /// Retorna a última sessão concluída desta ficha se foi há menos de `hours` horas.
    func recentSameWorkoutSession(
        as sheet: WorkoutSheet,
        withinHours hours: Double = 24
    ) -> WorkoutSession? {
        guard let last = sessionHistory.first(where: { $0.endedAt != nil }) else { return nil }
        guard last.workoutSheetId == sheet.id else { return nil }

        let endedAt = last.endedAt ?? last.startedAt
        let elapsed = Date.now.timeIntervalSince(endedAt)
        guard elapsed >= 0, elapsed <= hours * 3600 else { return nil }
        return last
    }

    /// Ativa/desativa o modo “treino em dupla/equipe” para os próximos inícios de sessão.
    func setDuoTeamWorkoutContext(
        teamId: String?,
        teamName: String?,
        modalities: [DuoTeamModality] = []
    ) {
        let id = teamId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = teamName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id, !id.isEmpty {
            activeDuoTeamId = id
            activeDuoTeamName = (name?.isEmpty == false) ? name : nil
            let cleaned = modalities.filter { $0 != .mixed }
            activeDuoTeamModalities = cleaned.isEmpty
                ? DuoTeamModality.selectableCases
                : Array(Set(cleaned)).sorted { $0.rawValue < $1.rawValue }
            UserDefaults.standard.set(id, forKey: activeDuoTeamIdKey)
            if let activeDuoTeamName {
                UserDefaults.standard.set(activeDuoTeamName, forKey: activeDuoTeamNameKey)
            } else {
                UserDefaults.standard.removeObject(forKey: activeDuoTeamNameKey)
            }
            let rawMods = activeDuoTeamModalities.map(\.rawValue)
            UserDefaults.standard.set(rawMods, forKey: activeDuoTeamModalitiesKey)
        } else {
            clearDuoTeamWorkoutContext()
        }
    }

    func clearDuoTeamWorkoutContext() {
        activeDuoTeamId = nil
        activeDuoTeamName = nil
        activeDuoTeamModalities = []
        UserDefaults.standard.removeObject(forKey: activeDuoTeamIdKey)
        UserDefaults.standard.removeObject(forKey: activeDuoTeamNameKey)
        UserDefaults.standard.removeObject(forKey: activeDuoTeamModalitiesKey)
    }

    func restoreDuoTeamWorkoutContextIfNeeded() {
        guard let id = UserDefaults.standard.string(forKey: activeDuoTeamIdKey), !id.isEmpty else {
            activeDuoTeamId = nil
            activeDuoTeamName = nil
            activeDuoTeamModalities = []
            return
        }
        activeDuoTeamId = id
        activeDuoTeamName = UserDefaults.standard.string(forKey: activeDuoTeamNameKey)
        if let raw = UserDefaults.standard.array(forKey: activeDuoTeamModalitiesKey) as? [String] {
            let parsed = raw.compactMap { DuoTeamModality(rawValue: $0) }.filter { $0 != .mixed }
            activeDuoTeamModalities = parsed.isEmpty ? DuoTeamModality.selectableCases : parsed
        } else {
            // Contexto antigo sem modalidades → conta todas (compat).
            activeDuoTeamModalities = DuoTeamModality.selectableCases
        }
    }

    private var activeDuoModalitySet: Set<DuoTeamModality> {
        Set(activeDuoTeamModalities.filter { $0 != .mixed })
    }

    /// Só marca a sessão como grupo se a modalidade do treino estiver nas do grupo ativo.
    private func duoContextForNewSession(
        matching modality: DuoTeamModality?
    ) -> (id: String?, name: String?) {
        guard let teamId = activeDuoTeamId, !teamId.isEmpty else { return (nil, nil) }
        guard let modality else { return (nil, nil) }
        let allowed = activeDuoModalitySet
        let effective = allowed.isEmpty ? Set(DuoTeamModality.selectableCases) : allowed
        guard effective.contains(modality) else { return (nil, nil) }
        return (teamId, activeDuoTeamName)
    }

    @discardableResult
    func startSession(
        for sheet: WorkoutSheet,
        tookPreWorkout: Bool? = nil,
        startingExerciseIndex: Int = 0
    ) -> Bool {
        guard ensureCanStartNewSession() else { return false }

        let duo = duoContextForNewSession(matching: .strength)
        let session = WorkoutSession(
            workoutSheetId: sheet.id,
            workoutTitle: sheet.title,
            totalExercises: sheet.exercises.count,
            tookPreWorkout: tookPreWorkout,
            duoTeamId: duo.id,
            duoTeamName: duo.name
        )
        activeSession = session
        rememberActiveStrengthSheet(sheet)
        activeCardioConfig = nil
        activeMeditationConfig = nil
        sessionOriginatedFromWatch = false
        let clampedStart: Int
        if sheet.exercises.isEmpty {
            clampedStart = 0
        } else {
            clampedStart = min(max(0, startingExerciseIndex), sheet.exercises.count - 1)
        }
        currentExerciseIndex = clampedStart
        activeSessionExercises = sheet.exercises
        replaceExerciseRecords(sheet.exercises.map {
            ExerciseSessionRecord(
                exerciseId: $0.id,
                exerciseName: $0.name,
                recommendedWeight: $0.recommendedWeight,
                performedWeight: $0.recommendedWeight
            )
        })
        isExerciseTimerPaused = false
        isActiveWorkoutMinimized = false
        hasShownStartMotivation = false
        hasBoundActiveWorkoutUI = false
        exerciseLastProgressAt = Date()
        startExerciseTimer()
        persistActiveSession()
        scheduleAutoEnd(for: session)
        EveningTrainingNudgeService.handleActiveWorkoutStarted()
        return true
    }

    func minimizeActiveWorkout() {
        guard activeSession != nil else { return }
        isActiveWorkoutMinimized = true
        persistActiveSession()
    }

    func resumeActiveWorkout() {
        guard activeSession != nil else { return }
        isActiveWorkoutMinimized = false
        persistActiveSession()
    }

    func setFullscreenCameraPresented(_ presented: Bool) {
        isFullscreenCameraPresented = presented
    }

    func markStartMotivationShown() {
        hasShownStartMotivation = true
    }

    func markActiveWorkoutUIBound() {
        hasBoundActiveWorkoutUI = true
    }

    func activeStrengthSheet() -> WorkoutSheet? {
        guard let session = activeSession else { return nil }
        // CrossFit/Hyrox/Luta/cardio nunca usam ficha de musculação.
        if activeCardioConfig != nil { return nil }
        guard !WeeklyProgressAnalyzer.isCardioSession(session),
              !WeeklyProgressAnalyzer.isMeditationSession(session) else { return nil }
        if let hosted = sessionStrengthSheet, hosted.id == session.workoutSheetId {
            return hosted.withExercises(activeSessionExercises.isEmpty ? hosted.exercises : activeSessionExercises)
        }
        if let saved = workoutSheets.first(where: { $0.id == session.workoutSheetId }) {
            return saved.withExercises(activeSessionExercises.isEmpty ? saved.exercises : activeSessionExercises)
        }
        if let saved = workoutSheets.first(where: { $0.title == session.workoutTitle }) {
            return saved.withExercises(activeSessionExercises.isEmpty ? saved.exercises : activeSessionExercises)
        }
        return reconstructedActiveStrengthSheet()
    }

    /// Encerra a sessão ativa sem depender da UI (tela preta / alert travado).
    func forceEndActiveSession(justification: String = "Encerrado após falha da tela de treino.") {
        showActiveWorkoutConflictAlert = false
        guard var session = activeSession else {
            sessionStrengthSheet = nil
            clearPersistedActiveSession()
            WorkoutLiveActivitySync.end()
            return
        }
        session.endedAt = .now
        session.exerciseRecords = exerciseRecords
        session.completedExercises = exerciseRecords.filter(\.isCompleted).count
        session.endedEarly = true
        session.earlyEndJustification = justification
        WorkoutLiveActivitySync.end()
        endSession(persisting: session)
    }

    private func rememberActiveStrengthSheet(_ sheet: WorkoutSheet) {
        sessionStrengthSheet = sheet
        persistActiveStrengthSheet(sheet)
    }

    private func reconstructedActiveStrengthSheet() -> WorkoutSheet? {
        guard let session = activeSession else { return nil }
        let exercises: [Exercise]
        if !activeSessionExercises.isEmpty {
            exercises = activeSessionExercises
        } else if !exerciseRecords.isEmpty {
            exercises = exerciseRecords.map {
                Exercise(
                    id: $0.exerciseId,
                    name: $0.exerciseName,
                    weight: $0.recommendedWeight ?? $0.performedWeight
                )
            }
        } else {
            exercises = [
                Exercise(name: session.workoutTitle.isEmpty ? "Treino" : session.workoutTitle)
            ]
        }
        let sheet = WorkoutSheet(
            id: session.workoutSheetId,
            title: session.workoutTitle,
            description: "Sessão em andamento",
            exercises: exercises
        )
        sessionStrengthSheet = sheet
        persistActiveStrengthSheet(sheet)
        return sheet
    }

    /// Config de cardio ativa (persistida) ou reconstruída da sessão.
    func resolvedActiveCardioConfig() -> CardioWorkoutConfig? {
        guard let session = activeSession,
              (WeeklyProgressAnalyzer.isCardioSession(session) || activeCardioConfig != nil) else { return nil }
        if let activeCardioConfig { return activeCardioConfig }
        let rebuilt = CardioWorkoutConfig.reconstruct(from: session)
        activeCardioConfig = rebuilt
        return rebuilt
    }

    func completedSets(for exerciseId: UUID) -> Int {
        exerciseRecords.first(where: { $0.exerciseId == exerciseId })?.completedSets ?? 0
    }

    @discardableResult
    func recordSetCompleted(exerciseId: UUID, totalSets: Int) -> Int {
        guard let index = exerciseRecords.firstIndex(where: { $0.exerciseId == exerciseId }) else {
            return 0
        }
        let next = min(exerciseRecords[index].completedSets + 1, max(totalSets, 0))
        mutateExerciseRecords { records in
            records[index].completedSets = next
        }
        persistActiveSession()
        return next
    }

    /// Troca o exercício atual sem exigir ordem sequencial.
    @discardableResult
    func selectExercise(at index: Int) -> Bool {
        guard activeSession != nil,
              exerciseRecords.indices.contains(index),
              index != currentExerciseIndex else { return false }
        catchUpExerciseElapsedFromWallClock()
        currentExerciseIndex = index
        if !isExerciseTimerPaused {
            exerciseLastProgressAt = Date()
        }
        persistActiveSession()
        return true
    }

    @discardableResult
    func selectExercise(id: UUID) -> Bool {
        guard let index = exerciseRecords.firstIndex(where: { $0.exerciseId == id }) else {
            return false
        }
        return selectExercise(at: index)
    }

    @discardableResult
    func startCardioSession(config: CardioWorkoutConfig) -> Bool {
        guard ensureCanStartNewSession() else { return false }

        stopExerciseTimer()
        let cardioModality = DuoTeamModality.resolved(fromCardioExerciseName: config.exercise.name)
            ?? DuoTeamModality.resolved(fromCardioExerciseName: config.title)
        let duo = duoContextForNewSession(matching: cardioModality)
        let session = WorkoutSession(
            workoutSheetId: config.exercise.id,
            workoutTitle: config.title,
            totalExercises: 1,
            targetDistanceKm: {
                if config.hasDistanceTarget { return config.targetDistanceKm }
                if config.isSwimmingSession, config.targetSwimLaps != nil {
                    return config.targetDistanceKm
                }
                return nil
            }(),
            cardioIntensityLabel: config.intensity.rawValue,
            targetCalories: config.targetCalories,
            poolLengthMeters: config.poolLengthMeters,
            targetSwimLaps: config.targetSwimLaps,
            waterSport: config.waterSportSetup.map {
                $0.snapshot(isKitesurf: config.isKitesurfSession)
            },
            rowing: config.rowingSetup?.snapshot(),
            climbing: config.climbingSetup?.snapshot(),
            treadmill: config.treadmillSetup?.snapshot(),
            tennis: config.tennisSetup?.snapshot(),
            duoTeamId: duo.id,
            duoTeamName: duo.name
        )
        activeSession = session
        activeCardioConfig = config
        activeMeditationConfig = nil
        sessionOriginatedFromWatch = false
        currentExerciseIndex = 0
        activeSessionExercises = []
        replaceExerciseRecords([
            ExerciseSessionRecord(
                exerciseId: config.exercise.id,
                exerciseName: "\(config.exercise.name) (\(config.intensity.rawValue))"
            )
        ])
        isExerciseTimerPaused = false
        isActiveWorkoutMinimized = false
        hasShownStartMotivation = false
        hasBoundActiveWorkoutUI = false
        persistActiveSession()
        scheduleAutoEnd(for: session)
        EveningTrainingNudgeService.handleActiveWorkoutStarted()
        return true
    }

    @discardableResult
    func startMeditationSession(config: MeditationWorkoutConfig) -> Bool {
        guard ensureCanStartNewSession() else { return false }

        stopExerciseTimer()
        // Meditação não entra nas modalidades de equipe atuais → sempre individual.
        let duo = duoContextForNewSession(matching: nil)
        let session = WorkoutSession(
            workoutSheetId: config.topic.id,
            workoutTitle: config.title,
            totalExercises: 1,
            duoTeamId: duo.id,
            duoTeamName: duo.name
        )
        activeSession = session
        activeCardioConfig = nil
        activeMeditationConfig = config
        sessionOriginatedFromWatch = false
        currentExerciseIndex = 0
        activeSessionExercises = []
        replaceExerciseRecords([
            ExerciseSessionRecord(
                exerciseId: config.topic.id,
                exerciseName: config.topic.name
            )
        ])
        isExerciseTimerPaused = false
        isActiveWorkoutMinimized = false
        persistActiveSession()
        scheduleAutoEnd(for: session)
        EveningTrainingNudgeService.handleActiveWorkoutStarted()
        return true
    }

    /// Espelha no iPhone um treino iniciado no Apple Watch pareado.
    @discardableResult
    func startSessionFromAppleWatch(
        kind: String,
        workoutName: String,
        exerciseName: String,
        targetSeconds: Int = 0,
        waterSportMode: Bool = false,
        isKitesurf: Bool = false,
        swimmingMode: Bool = false,
        topicIcon: String = "brain.head.profile",
        colorName: String = "purple",
        waterSetupModeName: String = "",
        waterSetupBoardName: String = "",
        autoDetected: Bool = false,
        crossFitFormatTitle: String = "",
        crossFitTargetSeconds: Int = 0
    ) -> Bool {
        // Já espelhando a mesma sessão (títulos do Watch e do iPhone podem diferir levemente)
        if let active = activeSession {
            let title = active.workoutTitle
            let sameTitle = title == workoutName
                || title.localizedCaseInsensitiveContains(workoutName)
                || workoutName.localizedCaseInsensitiveContains(title)
            let sameExercise = !exerciseName.isEmpty
                && title.localizedCaseInsensitiveContains(exerciseName)
            if sameTitle || sameExercise {
                sessionOriginatedFromWatch = true
                // Se o Watch reenviou formato CrossFit, completa o config ativo.
                if activeCardioConfig?.isCrossFitSession == true,
                   let format = Optional(crossFitFormatTitle), !format.isEmpty,
                   activeCardioConfig?.crossFitFormatTitle != format {
                    let target = crossFitTargetSeconds > 0 ? crossFitTargetSeconds : targetSeconds
                    if let exercise = activeCardioConfig?.exercise {
                        activeCardioConfig = CardioWorkoutConfig(
                            exercise: exercise,
                            intensity: activeCardioConfig?.intensity ?? .high,
                            crossFitFormatTitle: format,
                            crossFitTargetSeconds: target
                        )
                    }
                }
                return true
            }
        }

        guard ensureCanStartNewSession() else { return false }

        let started: Bool
        switch kind {
        case "cardio":
            started = startWatchMirroredCardio(
                exerciseName: exerciseName,
                workoutName: workoutName,
                waterSportMode: waterSportMode,
                isKitesurf: isKitesurf,
                swimmingMode: swimmingMode,
                modeName: waterSetupModeName,
                boardName: waterSetupBoardName,
                autoDetected: autoDetected,
                crossFitFormatTitle: crossFitFormatTitle,
                crossFitTargetSeconds: crossFitTargetSeconds > 0 ? crossFitTargetSeconds : targetSeconds
            )
        case "meditation":
            started = startWatchMirroredMeditation(
                topicName: exerciseName,
                targetSeconds: targetSeconds,
                topicIcon: topicIcon,
                colorName: colorName
            )
        default:
            started = startWatchMirroredStrength(
                workoutName: workoutName,
                exerciseName: exerciseName
            )
        }

        if started {
            sessionOriginatedFromWatch = true
            // Abre a UI no iPhone (não deixar minimizado ao iniciar no Watch)
            isActiveWorkoutMinimized = false
        }
        return started
    }

    /// Encerra a sessão espelhada quando o Watch finaliza (sem forçar resumo na UI local).
    func endSessionMirroredFromWatch() {
        guard activeSession != nil else {
            sessionOriginatedFromWatch = false
            return
        }
        endSession()
        sessionOriginatedFromWatch = false
    }

    private func startWatchMirroredStrength(workoutName: String, exerciseName: String) -> Bool {
        if let sheet = workoutSheets.first(where: { $0.title == workoutName }) {
            return startSession(for: sheet, tookPreWorkout: false)
        }

        let exercise = Exercise(
            name: exerciseName.isEmpty ? "Treino" : exerciseName,
            sets: 3,
            reps: 12,
            notes: "Iniciado no Apple Watch"
        )
        let sheet = WorkoutSheet(
            title: workoutName.isEmpty ? "Treino (Watch)" : workoutName,
            description: "Sessão iniciada no Apple Watch",
            exercises: [exercise],
            isUserCreated: false
        )
        // Garante look-up em `activeStrengthSheet` / host da UI
        if !workoutSheets.contains(where: { $0.id == sheet.id }) {
            workoutSheets.append(sheet)
            saveData()
        }
        return startSession(for: sheet, tookPreWorkout: false)
    }

    private func startWatchMirroredCardio(
        exerciseName: String,
        workoutName: String = "",
        waterSportMode: Bool,
        isKitesurf: Bool,
        swimmingMode: Bool,
        modeName: String = "",
        boardName: String = "",
        autoDetected: Bool = false,
        crossFitFormatTitle: String = "",
        crossFitTargetSeconds: Int = 0
    ) -> Bool {
        // Inclui luta / CrossFit / Hyrox (`allKnown`), não só o catálogo genérico.
        let combinedName = "\(exerciseName) \(workoutName)"
        let exercise = CardioExercise.allKnown.first {
            $0.name.caseInsensitiveCompare(exerciseName) == .orderedSame
        } ?? CardioExercise.allKnown.first {
            combinedName.localizedCaseInsensitiveContains($0.name)
        } ?? CardioExercise.catalog.first {
            $0.name.caseInsensitiveCompare(exerciseName) == .orderedSame
        } ?? CardioExercise.catalog.first {
            exerciseName.localizedCaseInsensitiveContains($0.name)
        } ?? CardioExercise(
            name: exerciseName.isEmpty ? "Corrida" : exerciseName,
            description: "Iniciado no Apple Watch",
            icon: swimmingMode ? "figure.pool.swim" : (waterSportMode ? "figure.surfing" : "figure.run"),
            caloriesPerMinute: 10
        )

        let resolvedFormat: String = {
            if !crossFitFormatTitle.isEmpty { return crossFitFormatTitle }
            if exercise.isCrossFit,
               let afterDot = workoutName.components(separatedBy: " · ").last,
               afterDot != workoutName {
                return afterDot
            }
            return ""
        }()
        let isCrossFit = exercise.isCrossFit || !resolvedFormat.isEmpty
            || combinedName.localizedCaseInsensitiveContains("crossfit")
            || combinedName.localizedCaseInsensitiveContains("hyrox")

        let setup: WaterSportSetup? = {
            guard waterSportMode || exercise.isWaterSport else { return nil }
            let isKite = isKitesurf || exercise.isKitesurf
            if isKite {
                var s = WaterSportSetup.defaultKite()
                if let mode = KiteRidingMode(rawValue: modeName) {
                    s.ridingMode = mode
                } else if !modeName.isEmpty {
                    s.ridingMode = KiteRidingMode.allCases.first {
                        $0.rawValue.caseInsensitiveCompare(modeName) == .orderedSame
                    } ?? s.ridingMode
                }
                if let board = WaterBoardCatalog.kiteBoards.first(where: {
                    $0.rawValue.localizedCaseInsensitiveContains(boardName)
                        || boardName.localizedCaseInsensitiveContains($0.rawValue)
                }) {
                    s.boardType = board
                }
                return s
            } else {
                var s = WaterSportSetup.defaultSurf()
                if let board = WaterBoardCatalog.surfBoards.first(where: {
                    $0.rawValue.caseInsensitiveCompare(modeName) == .orderedSame
                        || modeName.localizedCaseInsensitiveContains($0.rawValue)
                }) {
                    s.boardType = board
                }
                return s
            }
        }()

        let crossFitExercise: CardioExercise = {
            guard isCrossFit else { return exercise }
            if exercise.isCrossFit { return exercise }
            if combinedName.localizedCaseInsensitiveContains("hyrox") {
                return CrossFitTrack.metodoHyrox.cardioExercise
            }
            return CrossFitTrack.treinoCrossfit.cardioExercise
        }()

        let config = CardioWorkoutConfig(
            exercise: crossFitExercise,
            intensity: isCrossFit || exercise.isFight ? .high : .medium,
            runningDistance: nil,
            targetCalories: nil,
            isFreeRun: !isCrossFit && !exercise.isFight,
            poolLengthMeters: (swimmingMode || exercise.supportsSwimmingPool) ? 25 : nil,
            targetSwimLaps: nil,
            customTargetDistanceKm: nil,
            waterSportSetup: setup,
            climbingSetup: exercise.isClimbing ? .default : nil,
            treadmillSetup: exercise.isTreadmill ? .default : nil,
            tennisSetup: exercise.isTennis ? .default : nil,
            crossFitFormatTitle: isCrossFit ? (resolvedFormat.isEmpty ? "Livre" : resolvedFormat) : nil,
            crossFitTargetSeconds: isCrossFit ? max(0, crossFitTargetSeconds) : nil
        )
        guard startCardioSession(config: config) else { return false }

        if exercise.isClimbing, autoDetected {
            activeSession?.climbing?.startedAutomatically = true
        }
        return true
    }

    private func startWatchMirroredMeditation(
        topicName: String,
        targetSeconds: Int,
        topicIcon: String,
        colorName: String
    ) -> Bool {
        let topic = MeditationTopic.catalog.first {
            $0.name.caseInsensitiveCompare(topicName) == .orderedSame
        } ?? MeditationTopic(
            name: topicName.isEmpty ? "Meditação" : topicName,
            description: "Iniciada no Apple Watch",
            icon: topicIcon.isEmpty ? "brain.head.profile" : topicIcon,
            colorName: colorName.isEmpty ? "purple" : colorName,
            prompts: [
                "Respire calmamente e esteja presente.",
                "Mantenha o foco na respiração.",
                "Quando a mente divagar, retorne sem julgamento.",
                "Finalize a sessão com gratidão."
            ]
        )

        let duration = MeditationDuration.allCases.min {
            abs($0.seconds - max(targetSeconds, 300)) < abs($1.seconds - max(targetSeconds, 300))
        } ?? .ten

        return startMeditationSession(config: MeditationWorkoutConfig(topic: topic, duration: duration))
    }

    func completeExercise() {
        markExerciseCompleted()
    }

    func markExerciseCompleted(at index: Int? = nil) {
        let idx = index ?? currentExerciseIndex
        guard idx < exerciseRecords.count, !exerciseRecords[idx].isCompleted else { return }

        mutateExerciseRecords { records in
            records[idx].isCompleted = true
            // Garante contagem cheia ao concluir o exercício manualmente.
            if let exercise = activeSessionExercises.first(where: { $0.id == records[idx].exerciseId }) {
                records[idx].completedSets = max(records[idx].completedSets, exercise.sets)
            }
        }
        syncCompletedExerciseCount()

        if idx == currentExerciseIndex {
            advanceToNextIncomplete()
        }
        persistActiveSession()
    }

    func setExerciseTimerPaused(_ paused: Bool) {
        // Antes de pausar/retomar, consolida o tempo com o relógio do sistema.
        catchUpExerciseElapsedFromWallClock()
        isExerciseTimerPaused = paused
        if paused {
            exerciseLastProgressAt = nil
        } else if activeSession != nil {
            exerciseLastProgressAt = Date()
        }
        persistActiveSession()
    }

    /// Recalcula cronômetros após voltar do segundo plano / reabrir o app.
    func handleAppBecameActive() {
        if activeSession == nil {
            restorePersistedActiveSessionIfNeeded()
        }
        catchUpExerciseElapsedFromWallClock(persist: false)
        if let session = activeSession,
           !WeeklyProgressAnalyzer.isCardioSession(session),
           !WeeklyProgressAnalyzer.isMeditationSession(session) {
            startExerciseTimer()
        }
        // Só persiste se há sessão — evita clear/encode UserDefaults + cloud a cada resume vazio.
        if activeSession != nil {
            persistActiveSession()
        }
    }

    /// Multitarefa breve (Control Center): só wall-clock, sem restore/persist.
    func catchUpActiveSessionClockFromForeground() {
        guard activeSession != nil else { return }
        catchUpExerciseElapsedFromWallClock(persist: false)
        if let session = activeSession,
           !WeeklyProgressAnalyzer.isCardioSession(session),
           !WeeklyProgressAnalyzer.isMeditationSession(session) {
            startExerciseTimer()
        }
    }

    func handleAppEnteredBackground() {
        catchUpExerciseElapsedFromWallClock(persist: true)
        // Timer de 1 Hz só é útil com a UI ativa; wall-clock recupera ao voltar.
        exerciseTimer?.invalidate()
        exerciseTimer = nil
        persistActiveSession()
    }

    func applyRestSeconds(from timerService: RestTimerService) {
        mutateExerciseRecords { records in
            for (exerciseId, seconds) in timerService.restByExerciseId {
                guard let idx = records.firstIndex(where: { $0.exerciseId == exerciseId }) else { continue }
                records[idx].restSeconds = seconds
            }
        }
    }

    var allExercisesCompleted: Bool {
        !exerciseRecords.isEmpty && exerciseRecords.allSatisfy(\.isCompleted)
    }

    /// Tempo vivo do exercício atual (relógio do sistema) — seguro para TimelineView.
    func liveExerciseElapsedSeconds(at date: Date = Date()) -> Int {
        guard currentExerciseIndex < exerciseRecords.count else { return 0 }
        let recorded = exerciseRecords[currentExerciseIndex].elapsedSeconds
        guard !isExerciseTimerPaused,
              !exerciseRecords[currentExerciseIndex].isCompleted,
              let last = exerciseLastProgressAt else {
            return recorded
        }
        return recorded + max(0, Int(date.timeIntervalSince(last)))
    }

    /// Duração total do treino ativo desde `startedAt`.
    func liveWorkoutElapsedSeconds(at date: Date = Date()) -> Int {
        guard let startedAt = activeSession?.startedAt else { return 0 }
        return max(0, Int(date.timeIntervalSince(startedAt)))
    }

    private func startExerciseTimer() {
        exerciseTimer?.invalidate()
        if exerciseLastProgressAt == nil, !isExerciseTimerPaused {
            exerciseLastProgressAt = Date()
        }
        let box = WeakMainActorBox(self)
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            box.run { this in
                this.tickCurrentExercise()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        exerciseTimer = timer
    }

    private func tickCurrentExercise() {
        autoEndStaleActiveSessionIfNeeded()
        catchUpExerciseElapsedFromWallClock(persist: false)
        exerciseElapsedTick.send(liveExerciseElapsedSeconds())
        persistActiveSessionIfNeeded(force: false)
    }

    private func catchUpExerciseElapsedFromWallClock(persist: Bool = true) {
        guard activeSession != nil else { return }
        guard !isExerciseTimerPaused,
              currentExerciseIndex < exerciseRecords.count,
              !exerciseRecords[currentExerciseIndex].isCompleted else {
            exerciseLastProgressAt = isExerciseTimerPaused ? nil : exerciseLastProgressAt
            return
        }

        let now = Date()
        let last = exerciseLastProgressAt ?? now
        let delta = max(0, Int(now.timeIntervalSince(last)))
        exerciseLastProgressAt = now
        guard delta > 0 else { return }

        exerciseRecords[currentExerciseIndex].elapsedSeconds += delta
        exerciseElapsedTick.send(exerciseRecords[currentExerciseIndex].elapsedSeconds)
        if persist {
            persistActiveSession()
        }
    }

    private func persistActiveSessionIfNeeded(force: Bool) {
        let now = Date()
        if !force, let last = lastActivePersistAt,
           now.timeIntervalSince(last) < Self.activePersistMinInterval {
            return
        }
        persistActiveSession()
    }

    /// Publica mudanças estruturais nos registros (não usar no tick de 1s).
    private func replaceExerciseRecords(_ records: [ExerciseSessionRecord]) {
        exerciseRecords = records
        objectWillChange.send()
    }

    private func mutateExerciseRecords(_ mutate: (inout [ExerciseSessionRecord]) -> Void) {
        mutate(&exerciseRecords)
        objectWillChange.send()
    }

    private func advanceToNextIncomplete() {
        if let next = exerciseRecords.indices.first(where: { !exerciseRecords[$0].isCompleted }) {
            currentExerciseIndex = next
        }
    }

    private func syncCompletedExerciseCount() {
        guard var session = activeSession else { return }
        session.completedExercises = exerciseRecords.filter(\.isCompleted).count
        activeSession = session
    }

    private func stopExerciseTimer() {
        exerciseTimer?.invalidate()
        exerciseTimer = nil
    }

    func addHeartRateSample(_ bpm: Double) {
        guard var session = activeSession else { return }
        if let last = session.heartRateSamples.last, abs(last.bpm - bpm) < 1 {
            return
        }
        session.heartRateSamples.append(HeartRateSample(bpm: bpm))
        activeSession = session
    }

    func updateCalories(_ calories: Double) {
        guard var session = activeSession else { return }
        guard abs(session.caloriesBurned - calories) >= 1 else { return }
        session.caloriesBurned = calories
        activeSession = session
    }

    func updatePerformedWeight(exerciseId: UUID, weight: Double?) {
        guard let index = exerciseRecords.firstIndex(where: { $0.exerciseId == exerciseId }) else { return }
        mutateExerciseRecords { records in
            records[index].performedWeight = weight
        }
    }

    /// Importa treino concluído vindo do Apple Saúde / Fitness (não mexe na sessão ativa).
    @discardableResult
    func importExternalCompletedSession(_ session: WorkoutSession) -> Bool {
        guard session.endedAt != nil else { return false }
        if let hk = session.healthKitUUID,
           sessionHistory.contains(where: { $0.healthKitUUID == hk }) {
            return false
        }
        if sessionHistory.contains(where: { $0.id == session.id }) {
            return false
        }

        var imported = session
        imported.source = .appleHealthExternal
        sessionHistory.insert(imported, at: 0)
        if sessionHistory.count > Self.maxLocalHistorySessions {
            sessionHistory = Array(sessionHistory.prefix(Self.maxLocalHistorySessions))
        }
        saveHistory()

        if let userId = cloudUserId {
            Task {
                do {
                    try await WorkoutFirestoreService.saveSession(imported, userId: userId)
                } catch {
                    print("[HealthFit] Falha ao salvar treino externo no Firebase: \(error.localizedDescription)")
                }
            }
        }

        if let endedAt = imported.endedAt {
            NotificationService.shared.recordWorkoutCompleted(at: endedAt)
            if WeeklyProgressAnalyzer.isCardioSession(imported) {
                NotificationService.shared.recordCardioCompleted(at: endedAt)
            }
            WorkoutCalendarService.registerCompletedSession(imported)
        }
        return true
    }

    func endSession(persisting persistedSession: WorkoutSession? = nil) {
        stopExerciseTimer()

        guard var session = persistedSession ?? activeSession else { return }

        if persistedSession == nil {
            session.endedAt = .now
            session.exerciseRecords = exerciseRecords
            session.completedExercises = exerciseRecords.filter(\.isCompleted).count
        } else if session.endedAt == nil {
            session.endedAt = .now
        }

        NotificationService.shared.cancelActiveWorkoutAutoEnd(sessionId: session.id)

        sessionHistory.insert(session, at: 0)
        if sessionHistory.count > Self.maxLocalHistorySessions {
            sessionHistory = Array(sessionHistory.prefix(Self.maxLocalHistorySessions))
        }
        AppAnalytics.workoutCompleted(
            kind: session.workoutTitle,
            calories: Int(session.caloriesBurned.rounded())
        )
        activeSession = nil
        sessionStrengthSheet = nil
        activeCardioConfig = nil
        activeMeditationConfig = nil
        sessionOriginatedFromWatch = false
        currentExerciseIndex = 0
        exerciseRecords = []
        activeSessionExercises = []
        isExerciseTimerPaused = false
        isActiveWorkoutMinimized = false
        isFullscreenCameraPresented = false
        hasShownStartMotivation = false
        hasBoundActiveWorkoutUI = false
        clearPersistedActiveSession()
        saveHistory()
        NotificationService.shared.cancelActiveWorkoutBackgroundReminder()
        WorkoutLiveActivitySync.end()
        HealthFitWidgetBridge.refresh(
            workoutStore: self,
            todayCalories: HealthKitManager.shared.todayCalories
        )

        if let userId = cloudUserId {
            Task {
                do {
                    try await WorkoutFirestoreService.saveSession(session, userId: userId)
                } catch {
                    print("[HealthFit] Falha ao salvar treino no Firebase: \(error.localizedDescription)")
                }
            }
        }

        if let endedAt = session.endedAt {
            NotificationService.shared.recordWorkoutCompleted(at: endedAt)
            if WeeklyProgressAnalyzer.isCardioSession(session) {
                NotificationService.shared.recordCardioCompleted(at: endedAt)
            } else if WeeklyProgressAnalyzer.isStudyFocusSession(session) {
                NotificationService.shared.recordStudyFocusCompleted(at: endedAt)
                NotificationService.shared.recordMeditationCompleted(at: endedAt)
            } else if WeeklyProgressAnalyzer.isMeditationSession(session) {
                NotificationService.shared.recordMeditationCompleted(at: endedAt)
            }
            EveningTrainingNudgeService.handleWorkoutCompleted()
            // Espelha o treino no Calendário do sistema (EventKit).
            WorkoutCalendarService.registerCompletedSession(session)
        }

        PostWorkoutCheckInService.shared.scheduleCheckIn(for: session)
    }

    /// Atualiza o esforço percebido (1…10) de uma sessão já finalizada.
    func updatePerceivedEffort(sessionId: UUID, effort: Int) {
        let clamped = min(max(effort, 1), 10)
        guard let index = sessionHistory.firstIndex(where: { $0.id == sessionId }) else { return }
        sessionHistory[index].perceivedEffort = clamped
        saveHistory()
        let updated = sessionHistory[index]
        if let userId = cloudUserId {
            Task {
                try? await WorkoutFirestoreService.saveSession(updated, userId: userId)
            }
        }
    }

    /// Substitui uma sessão já no histórico (ex.: anexar GPS após auto-end).
    func replaceHistorySession(_ session: WorkoutSession) {
        guard let index = sessionHistory.firstIndex(where: { $0.id == session.id }) else { return }
        sessionHistory[index] = session
        saveHistory()
        if let userId = cloudUserId {
            Task {
                try? await WorkoutFirestoreService.saveSession(session, userId: userId)
            }
        }
    }

    /// Anexa (ou troca) a foto de check-in usada no calendário de treinos (Constância).
    @discardableResult
    func attachCheckInPhoto(sessionId: UUID, image: UIImage) -> Bool {
        guard let index = sessionHistory.firstIndex(where: { $0.id == sessionId }) else { return false }
        if let previous = sessionHistory[index].checkInPhotoFileName {
            WorkoutCheckInPhotoStore.delete(fileName: previous)
        }
        let previousStoragePath = sessionHistory[index].checkInPhotoStoragePath
        guard let fileName = WorkoutCheckInPhotoStore.save(image, sessionId: sessionId) else { return false }
        sessionHistory[index].checkInPhotoFileName = fileName
        saveHistory()
        let updated = sessionHistory[index]
        if let userId = cloudUserId {
            Task {
                if let previousStoragePath {
                    await WorkoutCheckInPhotoStorageService.deletePaths([previousStoragePath])
                }
                if let data = WorkoutCheckInPhotoStore.jpegData(fileName: fileName),
                   let path = try? await WorkoutCheckInPhotoStorageService.uploadJPEG(
                    data: data,
                    userId: userId,
                    sessionId: sessionId
                   ) {
                    await MainActor.run {
                        guard let idx = sessionHistory.firstIndex(where: { $0.id == sessionId }) else { return }
                        sessionHistory[idx].checkInPhotoStoragePath = path
                        saveHistory()
                        let session = sessionHistory[idx]
                        Task {
                            try? await WorkoutFirestoreService.saveSession(session, userId: userId)
                        }
                    }
                } else {
                    try? await WorkoutFirestoreService.saveSession(updated, userId: userId)
                }
            }
        }
        return true
    }

    func clearCheckInPhoto(sessionId: UUID) {
        guard let index = sessionHistory.firstIndex(where: { $0.id == sessionId }) else { return }
        WorkoutCheckInPhotoStore.delete(fileName: sessionHistory[index].checkInPhotoFileName)
        let previousStoragePath = sessionHistory[index].checkInPhotoStoragePath
        sessionHistory[index].checkInPhotoFileName = nil
        sessionHistory[index].checkInPhotoStoragePath = nil
        saveHistory()
        let updated = sessionHistory[index]
        if let userId = cloudUserId {
            Task {
                if let previousStoragePath {
                    await WorkoutCheckInPhotoStorageService.deletePaths([previousStoragePath])
                }
                try? await WorkoutFirestoreService.saveSession(updated, userId: userId)
            }
        }
    }

    /// Baixa fotos de Constância que existem na nuvem mas ainda não estão neste aparelho.
    private func hydrateCheckInPhotosFromCloud(userId: String) async {
        guard WorkoutCheckInPhotoStorageService.isAvailable else { return }
        var didChange = false
        for index in sessionHistory.indices {
            let session = sessionHistory[index]
            guard let storagePath = session.checkInPhotoStoragePath, !storagePath.isEmpty else { continue }
            let fileName = session.checkInPhotoFileName ?? WorkoutCheckInPhotoStore.fileName(for: session.id)
            if WorkoutCheckInPhotoStore.exists(fileName: fileName) {
                if session.checkInPhotoFileName == nil {
                    sessionHistory[index].checkInPhotoFileName = fileName
                    didChange = true
                }
                continue
            }
            guard let data = await WorkoutCheckInPhotoStorageService.downloadData(storagePath: storagePath),
                  WorkoutCheckInPhotoStore.save(data: data, sessionId: session.id) != nil else {
                continue
            }
            sessionHistory[index].checkInPhotoFileName = fileName
            didChange = true
        }
        if didChange {
            saveHistory()
            objectWillChange.send()
        }
    }

    /// Envia à nuvem fotos locais que ainda não têm `checkInPhotoStoragePath` (aparelho antigo).
    private func backfillCheckInPhotosToCloud(userId: String) async {
        guard WorkoutCheckInPhotoStorageService.isAvailable else { return }
        var didChange = false
        for index in sessionHistory.indices {
            let session = sessionHistory[index]
            guard let fileName = session.checkInPhotoFileName,
                  WorkoutCheckInPhotoStore.exists(fileName: fileName) else { continue }
            if let path = session.checkInPhotoStoragePath, !path.isEmpty { continue }
            guard let data = WorkoutCheckInPhotoStore.jpegData(fileName: fileName),
                  let path = try? await WorkoutCheckInPhotoStorageService.uploadJPEG(
                    data: data,
                    userId: userId,
                    sessionId: session.id
                  ) else {
                continue
            }
            sessionHistory[index].checkInPhotoStoragePath = path
            didChange = true
            try? await WorkoutFirestoreService.saveSession(sessionHistory[index], userId: userId)
        }
        if didChange {
            saveHistory()
        }
    }

    private func scheduleAutoEnd(for session: WorkoutSession) {
        let fireDate = session.startedAt.addingTimeInterval(Self.autoEndInactivityLimit)
        NotificationService.shared.scheduleActiveWorkoutAutoEnd(
            sessionId: session.id,
            workoutTitle: session.workoutTitle,
            fireDate: fireDate
        )
    }

    private func persistActiveSession() {
        guard let session = activeSession else {
            clearPersistedActiveSession()
            return
        }
        persistSessionSnapshot(
            session.compactedForPersistence(),
            records: exerciseRecords,
            exercises: activeSessionExercises,
            includeProgressTimestampCleanup: true
        )
        lastActivePersistAt = Date()
        pushActiveWorkoutToCloudIfNeeded(force: false)
    }

    private func clearPersistedActiveSession() {
        UserDefaults.standard.removeObject(forKey: activeSessionKey)
        UserDefaults.standard.removeObject(forKey: activeRecordsKey)
        UserDefaults.standard.removeObject(forKey: activeSessionExercisesKey)
        UserDefaults.standard.removeObject(forKey: activeExerciseIndexKey)
        UserDefaults.standard.removeObject(forKey: activeMinimizedKey)
        UserDefaults.standard.removeObject(forKey: activePausedKey)
        UserDefaults.standard.removeObject(forKey: exerciseLastProgressKey)
        UserDefaults.standard.removeObject(forKey: activeCardioConfigKey)
        UserDefaults.standard.removeObject(forKey: activeStrengthSheetKey)
        exerciseLastProgressAt = nil
        lastActivePersistAt = nil
        clearActiveWorkoutFromCloud()
    }

    private func pushActiveWorkoutToCloudIfNeeded(force: Bool) {
        guard let userId = cloudUserId, CrossDeviceSyncFirestoreService.isAvailable else { return }
        guard CrossDeviceSyncCoordinator.shouldPushActiveWorkout(force: force) else { return }
        let snapshot = ActiveWorkoutCloudSnapshot(
            session: activeSession,
            exerciseRecords: exerciseRecords,
            activeSessionExercises: activeSessionExercises,
            currentExerciseIndex: currentExerciseIndex,
            isMinimized: isActiveWorkoutMinimized,
            isPaused: isExerciseTimerPaused,
            lastProgressAt: exerciseLastProgressAt,
            cardioConfig: activeCardioConfig,
            updatedAt: .now,
            deviceId: CrossDeviceSyncFirestoreService.deviceId
        )
        CrossDeviceSyncCoordinator.markActiveWorkoutPushed()
        Task {
            if snapshot.session == nil {
                try? await CrossDeviceSyncFirestoreService.clearActiveWorkout(userId: userId)
            } else {
                try? await CrossDeviceSyncFirestoreService.saveActiveWorkout(snapshot, userId: userId)
            }
        }
    }

    private func clearActiveWorkoutFromCloud() {
        guard let userId = cloudUserId, CrossDeviceSyncFirestoreService.isAvailable else { return }
        Task {
            try? await CrossDeviceSyncFirestoreService.clearActiveWorkout(userId: userId)
        }
    }

    /// Retoma treino em andamento salvo noutro device (iPhone ↔ iPad).
    func syncActiveWorkoutFromCloud(userId: String) async {
        guard CrossDeviceSyncFirestoreService.isAvailable else { return }
        guard let remote = try? await CrossDeviceSyncFirestoreService.fetchActiveWorkout(userId: userId),
              let session = remote.session else {
            return
        }

        // Já há sessão local mais recente neste device — mantém.
        if let local = activeSession {
            let localProgress = exerciseLastProgressAt ?? local.startedAt
            let remoteProgress = remote.lastProgressAt ?? remote.updatedAt
            if localProgress >= remoteProgress { return }
        }

        activeSession = session
        exerciseRecords = remote.exerciseRecords
        activeSessionExercises = remote.activeSessionExercises
        currentExerciseIndex = remote.currentExerciseIndex
        isActiveWorkoutMinimized = remote.isMinimized
        isExerciseTimerPaused = remote.isPaused
        exerciseLastProgressAt = remote.lastProgressAt
        activeCardioConfig = remote.cardioConfig
        persistActiveSessionLocalOnly()
    }

    private func persistActiveSessionLocalOnly() {
        guard let session = activeSession else { return }
        persistSessionSnapshot(
            session.compactedForPersistence(),
            records: exerciseRecords,
            exercises: activeSessionExercises,
            includeProgressTimestampCleanup: false
        )
    }

    private func persistSessionSnapshot(
        _ session: WorkoutSession,
        records: [ExerciseSessionRecord],
        exercises: [Exercise],
        includeProgressTimestampCleanup: Bool
    ) {
        if let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: activeSessionKey)
        }
        if let recordsData = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(recordsData, forKey: activeRecordsKey)
        }
        if let exercisesData = try? JSONEncoder().encode(exercises) {
            UserDefaults.standard.set(exercisesData, forKey: activeSessionExercisesKey)
        }
        UserDefaults.standard.set(currentExerciseIndex, forKey: activeExerciseIndexKey)
        UserDefaults.standard.set(isActiveWorkoutMinimized, forKey: activeMinimizedKey)
        UserDefaults.standard.set(isExerciseTimerPaused, forKey: activePausedKey)
        if let exerciseLastProgressAt {
            UserDefaults.standard.set(exerciseLastProgressAt.timeIntervalSince1970, forKey: exerciseLastProgressKey)
        } else if includeProgressTimestampCleanup {
            UserDefaults.standard.removeObject(forKey: exerciseLastProgressKey)
        }
        if let activeCardioConfig,
           let cardioData = try? JSONEncoder().encode(activeCardioConfig) {
            UserDefaults.standard.set(cardioData, forKey: activeCardioConfigKey)
        } else if includeProgressTimestampCleanup {
            UserDefaults.standard.removeObject(forKey: activeCardioConfigKey)
        }
        persistActiveStrengthSheet(sessionStrengthSheet)
    }

    private func persistActiveStrengthSheet(_ sheet: WorkoutSheet?) {
        if let sheet, let data = try? JSONEncoder().encode(sheet) {
            UserDefaults.standard.set(data, forKey: activeStrengthSheetKey)
        } else {
            UserDefaults.standard.removeObject(forKey: activeStrengthSheetKey)
        }
    }

    private func restorePersistedActiveSessionIfNeeded() {
        guard activeSession == nil,
              let data = UserDefaults.standard.data(forKey: activeSessionKey),
              let session = try? JSONDecoder().decode(WorkoutSession.self, from: data),
              session.endedAt == nil else { return }

        activeSession = session
        if let recordsData = UserDefaults.standard.data(forKey: activeRecordsKey),
           let records = try? JSONDecoder().decode([ExerciseSessionRecord].self, from: recordsData) {
            exerciseRecords = records
        }
        if let exercisesData = UserDefaults.standard.data(forKey: activeSessionExercisesKey),
           let exercises = try? JSONDecoder().decode([Exercise].self, from: exercisesData),
           !exercises.isEmpty {
            activeSessionExercises = exercises
        } else if let sheet = workoutSheets.first(where: { $0.id == session.workoutSheetId }) {
            // Compat: sessões antigas sem lista persistida.
            activeSessionExercises = sheet.exercises
        } else {
            activeSessionExercises = []
        }
        if let cardioData = UserDefaults.standard.data(forKey: activeCardioConfigKey),
           let config = try? JSONDecoder().decode(CardioWorkoutConfig.self, from: cardioData) {
            activeCardioConfig = config
        } else if WeeklyProgressAnalyzer.isCardioSession(session) {
            activeCardioConfig = CardioWorkoutConfig.reconstruct(from: session)
        } else {
            activeCardioConfig = nil
        }
        if let sheetData = UserDefaults.standard.data(forKey: activeStrengthSheetKey),
           let sheet = try? JSONDecoder().decode(WorkoutSheet.self, from: sheetData) {
            sessionStrengthSheet = sheet
        } else if !WeeklyProgressAnalyzer.isCardioSession(session),
                  !WeeklyProgressAnalyzer.isMeditationSession(session) {
            _ = reconstructedActiveStrengthSheet()
        } else {
            sessionStrengthSheet = nil
        }
        let restoredIndex = UserDefaults.standard.integer(forKey: activeExerciseIndexKey)
        let maxIndex = max(activeSessionExercises.count, exerciseRecords.count) - 1
        if maxIndex < 0 {
            currentExerciseIndex = 0
        } else {
            currentExerciseIndex = min(max(0, restoredIndex), maxIndex)
        }
        // Outdoor GPS: volta minimizado (banner). Reabrir Map/CL em full-screen no cold
        // start travava o app (tela preta → usuário força fechar).
        if activeCardioConfig?.isOutdoorGPSCardio == true {
            isActiveWorkoutMinimized = true
        } else {
            isActiveWorkoutMinimized = false
        }
        isExerciseTimerPaused = UserDefaults.standard.bool(forKey: activePausedKey)
        if isExerciseTimerPaused {
            exerciseLastProgressAt = nil
        } else if UserDefaults.standard.object(forKey: exerciseLastProgressKey) != nil {
            let ts = UserDefaults.standard.double(forKey: exerciseLastProgressKey)
            exerciseLastProgressAt = Date(timeIntervalSince1970: ts)
        }
        // Retoma UI do treino e evita resetar progresso/motivação.
        hasShownStartMotivation = true
        hasBoundActiveWorkoutUI = true

        catchUpExerciseElapsedFromWallClock()

        if !WeeklyProgressAnalyzer.isCardioSession(session),
           !WeeklyProgressAnalyzer.isMeditationSession(session) {
            startExerciseTimer()
        }
        scheduleAutoEnd(for: session)
        persistActiveSession()
        EveningTrainingNudgeService.handleActiveWorkoutStarted()
    }

    var lastCompletedWorkoutAt: Date? {
        if let recorded = NotificationService.shared.lastRecordedWorkoutAt {
            return recorded
        }
        return sessionHistory
            .compactMap { $0.endedAt ?? $0.startedAt }
            .max()
    }

    var lastCompletedCardioAt: Date? {
        if let recorded = NotificationService.shared.lastRecordedCardioAt {
            return recorded
        }
        return AssistantCardioMeditationNudgeEngine.lastCardioDate(from: sessionHistory)
    }

    var lastCompletedMeditationAt: Date? {
        if let recorded = NotificationService.shared.lastRecordedMeditationAt {
            return recorded
        }
        return AssistantCardioMeditationNudgeEngine.lastMeditationDate(from: sessionHistory)
    }

    var currentExercise: Exercise? {
        guard activeSession != nil,
              currentExerciseIndex < activeSessionExercises.count else { return nil }
        return activeSessionExercises[currentExerciseIndex]
    }

    /// True quando a sessão ativa é uma ficha Recomendados (masculino/feminino).
    var isActiveSessionRecommendedWorkout: Bool {
        guard let session = activeSession else { return false }
        return RecommendedWorkoutCatalog.allRecommendedTitles.contains(session.workoutTitle)
            || RecommendedWorkoutCatalog.allRecommendedTitles.contains(activeStrengthSheet()?.title ?? "")
    }

    /// Acrescenta um exercício à sessão ativa (sem alterar a ficha recomendada no catálogo).
    @discardableResult
    func appendExerciseToActiveSession(_ template: Exercise) -> Exercise? {
        guard activeSession != nil else { return nil }
        let exercise = Self.copyExerciseForWorkout(template)
        activeSessionExercises.append(exercise)
        mutateExerciseRecords { records in
            records.append(
                ExerciseSessionRecord(
                    exerciseId: exercise.id,
                    exerciseName: exercise.name,
                    recommendedWeight: exercise.recommendedWeight,
                    performedWeight: exercise.recommendedWeight
                )
            )
        }
        if var session = activeSession {
            session.totalExercises = activeSessionExercises.count
            activeSession = session
        }
        currentExerciseIndex = activeSessionExercises.count - 1
        isExerciseTimerPaused = false
        exerciseLastProgressAt = Date()
        persistActiveSession()
        objectWillChange.send()
        return exercise
    }

    static func allCatalogExercises() -> [Exercise] {
        var seen = Set<String>()
        return (sampleWorkouts + catalogOnlyWorkouts)
            .flatMap(\.exercises)
            .filter { $0.notes != GuidedWorkoutCatalog.warmupNote }
            .filter { seen.insert($0.name).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func saveData() {
        saveDataLocalOnly()
    }

    private func saveDataLocalOnly() {
        if let data = try? JSONEncoder().encode(workoutSheets) {
            UserScopedDefaults.setData(data, forLogicalKey: ScopedKey.sheets, uid: cloudUserId, legacyKey: storageKey)
        }
    }

    private func pushSheetToCloud(_ sheet: WorkoutSheet) {
        guard let userId = cloudUserId, sheet.isCloudSyncable, WorkoutFirestoreService.isAvailable else { return }
        Task {
            try? await WorkoutFirestoreService.saveSheet(sheet, userId: userId)
        }
    }

    private func deleteSheetFromCloud(_ id: UUID) {
        guard let userId = cloudUserId, WorkoutFirestoreService.isAvailable else { return }
        Task {
            try? await WorkoutFirestoreService.deleteSheet(id: id, userId: userId)
        }
    }

    private func saveHistory() {
        let sessions = sessionHistory
        let uid = cloudUserId
        let historyKey = self.historyKey
        Task.detached(priority: .utility) {
            let compacted = sessions.map { $0.compactedForPersistence() }
            guard let data = try? JSONEncoder().encode(compacted) else { return }
            UserScopedDefaults.setData(data, forLogicalKey: "session_history", uid: uid, legacyKey: historyKey)
        }
    }

    /// Recarrega fichas/histórico do namespace do usuário autenticado.
    private func reloadScopedPersistedState() async {
        let storageKey = self.storageKey
        let historyKey = self.historyKey
        let uid = cloudUserId
        let generation = persistedStateGeneration
        let maxHistory = Self.maxLocalHistorySessions

        let decoded = await Task.detached(priority: .userInitiated) { () -> (sheets: [WorkoutSheet]?, history: [WorkoutSession]?, compactedHistory: Bool) in
            var sheets: [WorkoutSheet]?
            var history: [WorkoutSession]?
            var compactedHistory = false
            let sheetsData = UserScopedDefaults.data(forLogicalKey: "workout_sheets", uid: uid, legacyKey: storageKey)
            if let data = sheetsData,
               let parsed = try? JSONDecoder().decode([WorkoutSheet].self, from: data) {
                sheets = parsed
            }
            let historyData = UserScopedDefaults.data(forLogicalKey: "session_history", uid: uid, legacyKey: historyKey)
            if let data = historyData,
               let parsed = try? JSONDecoder().decode([WorkoutSession].self, from: data) {
                let limited = Array(parsed.prefix(maxHistory))
                compactedHistory = limited.contains(where: \.needsPersistenceCompaction)
                history = limited.map { $0.compactedForPersistence() }
            }
            return (sheets, history, compactedHistory)
        }.value

        // Outra troca de usuário aconteceu durante a leitura: resultado obsoleto.
        guard generation == persistedStateGeneration, uid == cloudUserId else { return }

        if let sheets = decoded.sheets {
            workoutSheets = sheets
        } else if uid != nil {
            // Conta sem fichas salvas: exemplos. Seguro pelo guard acima — grava no
            // namespace do mesmo `uid` que foi lido (antes podia ser outro usuário).
            workoutSheets = Self.sampleWorkouts
            saveData()
        }

        if let history = decoded.history {
            sessionHistory = history
            if decoded.compactedHistory {
                saveHistory()
            }
        } else if uid != nil {
            sessionHistory = []
        }
    }

    private func refreshSampleWorkoutsIfNeeded() {
        let sampleByTitle = Dictionary(uniqueKeysWithValues: Self.sampleWorkouts.map { ($0.title, $0) })
        var didUpdate = false

        // Remove fichas padrão antigas (A/B/C/D genéricas) substituídas pelos programas por sexo.
        let beforeCount = workoutSheets.count
        workoutSheets.removeAll { sheet in
            !sheet.isUserCreated && (
                Self.legacySampleTitles.contains(sheet.title)
                || Self.retiredMobilityTitles.contains(sheet.title)
            )
        }
        if workoutSheets.count != beforeCount {
            didUpdate = true
        }

        workoutSheets = workoutSheets.map { sheet in
            guard let sample = sampleByTitle[sheet.title] else { return sheet }
            let hasOldWarmup = sheet.exercises.contains { exercise in
                let notes = exercise.notes.lowercased()
                return notes == GuidedWorkoutCatalog.warmupNote.lowercased()
                    || notes.contains("aquecimento")
            }
            let missingStretch = !sheet.exercises.contains {
                $0.notes == GuidedWorkoutCatalog.stretchNote
            }
            let outdated = sheet.exercises.count != sample.exercises.count
            guard hasOldWarmup || missingStretch || outdated else { return sheet }
            didUpdate = true
            return WorkoutSheet(
                id: sheet.id,
                title: sheet.title,
                description: sample.description,
                exercises: sample.exercises,
                assignedTo: sheet.assignedTo,
                createdAt: sheet.createdAt,
                isActive: sheet.isActive,
                targetGender: sample.targetGender,
                createdByAssistant: sheet.createdByAssistant
            )
        }

        var existingTitles = Set(workoutSheets.map(\.title))
        for sample in Self.sampleWorkouts where !existingTitles.contains(sample.title) {
            workoutSheets.append(sample)
            existingTitles.insert(sample.title)
            didUpdate = true
        }

        // Only refresh guided sheets already materialised in the store.
        // Missing guided programs are created lazily via `ensureGuidedWorkoutSheet`.
        for guided in GuidedWorkoutCatalog.all {
            guard let index = workoutSheets.firstIndex(where: { $0.title == guided.title }) else {
                continue
            }
            let existing = workoutSheets[index]
            let catalogSheet = guided.makeSheet(targetGender: existing.targetGender)
            let hasOldWarmup = existing.exercises.contains { $0.notes == GuidedWorkoutCatalog.warmupNote }
            let missingStretch = !existing.exercises.contains { $0.notes == GuidedWorkoutCatalog.stretchNote }
            let outdated = existing.exercises.count != catalogSheet.exercises.count
            guard hasOldWarmup || missingStretch || outdated else { continue }
            workoutSheets[index] = WorkoutSheet(
                id: existing.id,
                title: catalogSheet.title,
                description: catalogSheet.description,
                exercises: catalogSheet.exercises,
                assignedTo: existing.assignedTo,
                createdAt: existing.createdAt,
                isActive: existing.isActive,
                isUserCreated: false,
                targetGender: existing.targetGender ?? catalogSheet.targetGender,
                createdByAssistant: false
            )
            didUpdate = true
        }

        if didUpdate {
            saveData()
        }

        refreshRecommendedRotationIfNeeded()
    }

    private static let retiredMobilityTitles: Set<String> = [
        "Mobilidade B — Ombros e Peito",
        "Mobilidade C — Quadril e Posterior",
        "Mobilidade D — Torácica e Escápulas",
        "Mobilidade A — Aquecimento Geral",
        "Mobilidade E — Pós-treino",
    ]

    private static let legacySampleTitles: Set<String> = [
        "Treino A - Peito e Tríceps",
        "Treino B - Costas e Bíceps",
        "Treino C - Pernas",
        "Treino D - Trapézio e Ombros"
    ]

    private func mergeSessions(local: [WorkoutSession], remote: [WorkoutSession]) -> [WorkoutSession] {
        var merged: [UUID: WorkoutSession] = [:]

        for session in local {
            merged[session.id] = session
        }
        for session in remote {
            var incoming = session
            let local = merged[session.id]
            // Mantém referências locais enquanto o remoto ainda não sincronizou a foto.
            if incoming.checkInPhotoFileName == nil,
               let localName = local?.checkInPhotoFileName {
                incoming.checkInPhotoFileName = localName
            }
            if (incoming.checkInPhotoStoragePath == nil || incoming.checkInPhotoStoragePath?.isEmpty == true),
               let localPath = local?.checkInPhotoStoragePath,
               !localPath.isEmpty {
                incoming.checkInPhotoStoragePath = localPath
            }
            // Se o remoto já tem Storage e o local só tem arquivo, prioriza o path da nuvem.
            if let remotePath = session.checkInPhotoStoragePath, !remotePath.isEmpty {
                incoming.checkInPhotoStoragePath = remotePath
            }
            merged[session.id] = incoming
        }

        return merged.values
            .sorted {
                let lhs = $0.endedAt ?? $0.startedAt
                let rhs = $1.endedAt ?? $1.startedAt
                return lhs > rhs
            }
            .prefix(WorkoutFirestoreService.maxStoredSessions)
            .map { $0 }
    }

    static func presetExercises(for muscleGroup: MuscleGroup) -> [Exercise] {
        var seen = Set<String>()
        return (sampleWorkouts + catalogOnlyWorkouts)
            .flatMap(\.exercises)
            .filter { $0.muscleGroup == muscleGroup }
            .filter { seen.insert($0.name).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func presetExercises(for focusGroups: Set<CustomWorkoutFocusGroup>) -> [Exercise] {
        guard !focusGroups.isEmpty else { return [] }

        var seen = Set<String>()
        return (sampleWorkouts + catalogOnlyWorkouts)
            .flatMap(\.exercises)
            .filter { exercise in
                guard let focus = CustomWorkoutFocusGroup.focusGroup(for: exercise.name) else { return false }
                return focusGroups.contains(focus)
            }
            .filter { seen.insert($0.name).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func focusGroup(for exercise: Exercise) -> CustomWorkoutFocusGroup? {
        CustomWorkoutFocusGroup.focusGroup(for: exercise.name)
    }

    static func copyExerciseForWorkout(_ template: Exercise) -> Exercise {
        Exercise(
            name: template.name,
            sets: template.sets,
            reps: template.reps,
            weight: template.weight,
            restSeconds: template.restSeconds,
            notes: template.notes,
            muscleGroup: template.muscleGroup,
            techniqueMode: template.techniqueMode
        )
    }

    static let sampleWorkouts: [WorkoutSheet] =
        maleSampleWorkouts
        + femaleSampleWorkouts
        + shapeSampleWorkouts
        + militarSampleWorkouts
        + atletaSampleWorkouts
        + homeSampleWorkouts
        + mobilitySampleWorkouts

    /// Programa padrão masculino — coorte 0 (as demais rotacionam a cada 30 dias).
    static let maleSampleWorkouts: [WorkoutSheet] = RecommendedWorkoutCatalog.baselineMaleSheets

    /// Programa padrão feminino — coorte 0 (as demais rotacionam a cada 30 dias).
    static let femaleSampleWorkouts: [WorkoutSheet] = RecommendedWorkoutCatalog.baselineFemaleSheets

    /// Método Shape de Respeito — fichas masculino e feminino (Nível 1 e 2).
    static let shapeSampleWorkouts: [WorkoutSheet] =
        ShapeWorkoutCatalog.allMaleSheets + ShapeWorkoutCatalog.allFemaleSheets

    /// Método Militar — fichas masculino e feminino (Soldado / Cabo).
    static let militarSampleWorkouts: [WorkoutSheet] =
        MilitarWorkoutCatalog.allMaleSheets + MilitarWorkoutCatalog.allFemaleSheets

    /// Método Atleta — PPL 2× masculino e feminino.
    static let atletaSampleWorkouts: [WorkoutSheet] =
        AtletaWorkoutCatalog.allMaleSheets + AtletaWorkoutCatalog.allFemaleSheets

    /// Programa em casa — peso corporal com demos em vídeo/GIF durante o treino.
    static let homeSampleWorkouts: [WorkoutSheet] = [
        WorkoutSheet(
            title: "Casa A — Full Body",
            description: "Corpo inteiro sem equipamentos — ideal para iniciar em casa",
            exercises: [
                Exercise(name: "Agachamento Livre", sets: 3, reps: 15, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Flexão de Braços", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .chest),
                Exercise(name: "Afundo", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Mergulho no Banco", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .arms),
                Exercise(name: "Prancha", sets: 3, reps: 40, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Mountain Climber", sets: 3, reps: 20, restSeconds: 40, muscleGroup: .fullBody),
                Exercise(name: "Burpee", sets: 3, reps: 10, restSeconds: 50, muscleGroup: .fullBody),
                Exercise(name: "Polichinelo", sets: 3, reps: 30, restSeconds: 40, muscleGroup: .fullBody)
            ]
        ),
        WorkoutSheet(
            title: "Casa B — Core e Abdômen",
            description: "Abdômen, oblíquos e estabilidade — só o peso do corpo",
            exercises: [
                Exercise(name: "Prancha", sets: 3, reps: 45, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Prancha Lateral", sets: 3, reps: 30, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Abdominal Crunch", sets: 3, reps: 20, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Abdominal Infra", sets: 3, reps: 15, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Abdominal Oblíquo", sets: 3, reps: 20, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Elevação de Pernas", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .core),
                Exercise(name: "Bicicleta no Ar", sets: 3, reps: 24, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Russian Twist", sets: 3, reps: 24, restSeconds: 40, muscleGroup: .core)
            ]
        ),
        WorkoutSheet(
            title: "Casa C — HIIT Em Casa",
            description: "Alta intensidade em circuitos curtos — cardio + força",
            exercises: [
                Exercise(name: "Polichinelo", sets: 4, reps: 40, restSeconds: 30, muscleGroup: .fullBody),
                Exercise(name: "Burpee", sets: 4, reps: 10, restSeconds: 40, muscleGroup: .fullBody),
                Exercise(name: "Mountain Climber", sets: 4, reps: 30, restSeconds: 30, muscleGroup: .fullBody),
                Exercise(name: "Agachamento Livre", sets: 4, reps: 20, restSeconds: 35, muscleGroup: .legs),
                Exercise(name: "Flexão de Braços", sets: 4, reps: 12, restSeconds: 35, muscleGroup: .chest),
                Exercise(name: "Prancha", sets: 3, reps: 40, restSeconds: 30, muscleGroup: .core),
                Exercise(name: "Afundo", sets: 3, reps: 16, restSeconds: 35, muscleGroup: .legs),
                Exercise(name: "Polichinelo", sets: 3, reps: 35, restSeconds: 45, notes: "Finalizador — ritmo máximo", muscleGroup: .fullBody)
            ]
        ),
        WorkoutSheet(
            title: "Casa D — Pernas e Glúteos",
            description: "Inferiores em casa — agachamentos, afundos e ponte",
            exercises: [
                Exercise(name: "Agachamento Livre", sets: 4, reps: 15, restSeconds: 50, muscleGroup: .legs),
                Exercise(name: "Afundo", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Ponte de Glúteos", sets: 4, reps: 15, restSeconds: 40, muscleGroup: .legs),
                Exercise(name: "Elevação Pélvica (Hip Thrust)", sets: 3, reps: 15, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Isometria na Parede", sets: 3, reps: 40, restSeconds: 45, notes: "Segure a posição (reps = segundos)", muscleGroup: .legs),
                Exercise(name: "Agachamento Sumô", sets: 3, reps: 15, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Panturrilha Corporal", sets: 4, reps: 20, restSeconds: 30, muscleGroup: .legs),
                Exercise(name: "Prancha", sets: 3, reps: 35, restSeconds: 40, muscleGroup: .core)
            ]
        ),
        WorkoutSheet(
            title: "Casa E — Superiores",
            description: "Peito, tríceps e postura — flexões e isometrias",
            exercises: [
                Exercise(name: "Flexão de Braços", sets: 4, reps: 12, restSeconds: 45, muscleGroup: .chest),
                Exercise(name: "Flexão Diamante", sets: 3, reps: 10, restSeconds: 45, muscleGroup: .arms),
                Exercise(name: "Flexão Inclinada", sets: 3, reps: 12, restSeconds: 45, notes: "Mãos em sofá ou banco", muscleGroup: .chest),
                Exercise(name: "Mergulho no Banco", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .arms),
                Exercise(name: "Superman", sets: 3, reps: 15, restSeconds: 40, muscleGroup: .back),
                Exercise(name: "Prancha", sets: 3, reps: 40, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Prancha Lateral", sets: 3, reps: 30, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Flexão de Braços", sets: 2, reps: 10, restSeconds: 50, notes: "Séries finais até a falha próxima", muscleGroup: .chest)
            ]
        ),
        WorkoutSheet(
            title: "Casa F — Mobilidade e Postura",
            description: "Core, lombar e estabilidade para o dia a dia",
            exercises: [
                Exercise(name: "Superman", sets: 3, reps: 12, restSeconds: 40, muscleGroup: .back),
                Exercise(name: "Ponte de Glúteos", sets: 3, reps: 15, restSeconds: 40, muscleGroup: .legs),
                Exercise(name: "Prancha", sets: 3, reps: 40, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Prancha Lateral", sets: 3, reps: 30, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Elevação de Pernas", sets: 3, reps: 12, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Russian Twist", sets: 3, reps: 20, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Bicicleta no Ar", sets: 3, reps: 24, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Isometria na Parede", sets: 3, reps: 35, restSeconds: 45, notes: "Segure a posição (reps = segundos)", muscleGroup: .legs)
            ]
        ),
        WorkoutSheet(
            title: "Casa G — Atleta Full Body",
            description: "Método Atleta em casa — circuito Push + Pull + Legs sem equipamentos · demos em GIF",
            exercises: [
                Exercise(name: "Flexão de Braços", sets: 4, reps: 12, restSeconds: 45, muscleGroup: .chest),
                Exercise(name: "Superman", sets: 3, reps: 12, restSeconds: 40, muscleGroup: .back),
                Exercise(name: "Agachamento Livre", sets: 4, reps: 15, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Afundo", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Mergulho no Banco", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .arms),
                Exercise(name: "Ponte de Glúteos", sets: 3, reps: 15, restSeconds: 40, muscleGroup: .legs),
                Exercise(name: "Prancha", sets: 3, reps: 40, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Burpee", sets: 3, reps: 10, restSeconds: 50, notes: "Finalizador", muscleGroup: .fullBody)
            ]
        ),
        WorkoutSheet(
            title: "Casa H — Push Em Casa",
            description: "Empurrar em casa — peito, ombros e tríceps · demos em GIF",
            exercises: [
                Exercise(name: "Flexão de Braços", sets: 4, reps: 12, restSeconds: 45, muscleGroup: .chest),
                Exercise(name: "Flexão Inclinada", sets: 3, reps: 12, restSeconds: 45, notes: "Mãos em sofá ou banco", muscleGroup: .chest),
                Exercise(name: "Flexão Diamante", sets: 3, reps: 10, restSeconds: 45, muscleGroup: .arms),
                Exercise(name: "Mergulho no Banco", sets: 3, reps: 12, restSeconds: 45, muscleGroup: .arms),
                Exercise(name: "Prancha", sets: 3, reps: 40, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Prancha Lateral", sets: 3, reps: 30, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Polichinelo", sets: 3, reps: 30, restSeconds: 35, muscleGroup: .fullBody),
                Exercise(name: "Flexão de Braços", sets: 2, reps: 10, restSeconds: 50, notes: "Séries finais próximas da falha", muscleGroup: .chest)
            ]
        ),
        WorkoutSheet(
            title: "Casa I — Pull Em Casa",
            description: "Puxar em casa — costas, posterior e core · demos em GIF",
            exercises: [
                Exercise(name: "Superman", sets: 4, reps: 12, restSeconds: 40, muscleGroup: .back),
                Exercise(name: "Ponte de Glúteos", sets: 3, reps: 15, restSeconds: 40, muscleGroup: .legs),
                Exercise(name: "Prancha", sets: 3, reps: 45, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Prancha Lateral", sets: 3, reps: 30, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Elevação de Pernas", sets: 3, reps: 12, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Bicicleta no Ar", sets: 3, reps: 24, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Russian Twist", sets: 3, reps: 24, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Mountain Climber", sets: 3, reps: 24, restSeconds: 40, muscleGroup: .fullBody)
            ]
        ),
        WorkoutSheet(
            title: "Casa J — Pernas Em Casa",
            description: "Pernas e glúteos em casa no estilo Atleta · demos em GIF",
            exercises: [
                Exercise(name: "Agachamento Livre", sets: 4, reps: 15, restSeconds: 50, muscleGroup: .legs),
                Exercise(name: "Afundo", sets: 4, reps: 12, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Agachamento Sumô", sets: 3, reps: 15, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Elevação Pélvica (Hip Thrust)", sets: 4, reps: 15, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Ponte de Glúteos", sets: 3, reps: 15, restSeconds: 40, muscleGroup: .legs),
                Exercise(name: "Isometria na Parede", sets: 3, reps: 40, restSeconds: 45, notes: "Segure a posição (reps = segundos)", muscleGroup: .legs),
                Exercise(name: "Panturrilha Corporal", sets: 4, reps: 20, restSeconds: 30, muscleGroup: .legs),
                Exercise(name: "Prancha", sets: 3, reps: 35, restSeconds: 40, muscleGroup: .core)
            ]
        ),
        WorkoutSheet(
            title: "Casa K — Core Power",
            description: "Core avançado em casa — estabilidade, anti-rotação e baixo abdômen · demos em GIF",
            exercises: [
                Exercise(name: "Prancha", sets: 3, reps: 45, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Dead Bug", sets: 3, reps: 12, restSeconds: 40, notes: "Alternado · controle o lombar", muscleGroup: .core),
                Exercise(name: "Bird Dog", sets: 3, reps: 12, restSeconds: 40, notes: "Alternado · tronco estável", muscleGroup: .back),
                Exercise(name: "Prancha Lateral", sets: 3, reps: 30, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Elevação de Pernas", sets: 3, reps: 12, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Flutter Kick", sets: 3, reps: 30, restSeconds: 40, notes: "reps = segundos ou batidas", muscleGroup: .core),
                Exercise(name: "Bicicleta no Ar", sets: 3, reps: 24, restSeconds: 40, muscleGroup: .core),
                Exercise(name: "Russian Twist", sets: 3, reps: 24, restSeconds: 40, muscleGroup: .core)
            ]
        ),
        WorkoutSheet(
            title: "Casa L — HIIT Queima",
            description: "HIIT de queima — joelhos altos, saltos e burpees · demos em GIF",
            exercises: [
                Exercise(name: "Joelho Alto", sets: 4, reps: 40, restSeconds: 30, notes: "reps = segundos · ritmo alto", muscleGroup: .fullBody),
                Exercise(name: "Agachamento com Salto", sets: 4, reps: 12, restSeconds: 40, muscleGroup: .legs),
                Exercise(name: "Burpee", sets: 4, reps: 10, restSeconds: 40, muscleGroup: .fullBody),
                Exercise(name: "Mountain Climber", sets: 4, reps: 30, restSeconds: 30, muscleGroup: .fullBody),
                Exercise(name: "Polichinelo", sets: 3, reps: 40, restSeconds: 30, muscleGroup: .fullBody),
                Exercise(name: "Afundo", sets: 3, reps: 16, restSeconds: 35, muscleGroup: .legs),
                Exercise(name: "Flexão de Braços", sets: 3, reps: 12, restSeconds: 35, muscleGroup: .chest),
                Exercise(name: "Prancha", sets: 3, reps: 40, restSeconds: 30, muscleGroup: .core)
            ]
        ),
        WorkoutSheet(
            title: "Casa M — Posterior Em Casa",
            description: "Cadeia posterior em casa — glúteos, lombar e isquiotibiais · demos em GIF",
            exercises: [
                Exercise(name: "Ponte de Glúteos", sets: 4, reps: 15, restSeconds: 40, muscleGroup: .legs),
                Exercise(name: "Elevação Pélvica (Hip Thrust)", sets: 4, reps: 15, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Superman", sets: 3, reps: 12, restSeconds: 40, muscleGroup: .back),
                Exercise(name: "Bird Dog", sets: 3, reps: 12, restSeconds: 40, muscleGroup: .back),
                Exercise(name: "Afundo", sets: 3, reps: 12, restSeconds: 45, notes: "Passo longo · foco no glúteo", muscleGroup: .legs),
                Exercise(name: "Agachamento Sumô", sets: 3, reps: 15, restSeconds: 45, muscleGroup: .legs),
                Exercise(name: "Panturrilha Corporal", sets: 3, reps: 20, restSeconds: 30, muscleGroup: .legs),
                Exercise(name: "Prancha", sets: 3, reps: 40, restSeconds: 40, muscleGroup: .core)
            ]
        ),
        WorkoutSheet(
            title: "Casa N — Express Full Body",
            description: "Circuito express ~15–20 min — corpo inteiro sem equipamentos · demos em GIF",
            exercises: [
                Exercise(name: "Polichinelo", sets: 3, reps: 30, restSeconds: 25, muscleGroup: .fullBody),
                Exercise(name: "Agachamento Livre", sets: 3, reps: 15, restSeconds: 30, muscleGroup: .legs),
                Exercise(name: "Flexão de Braços", sets: 3, reps: 10, restSeconds: 30, muscleGroup: .chest),
                Exercise(name: "Afundo", sets: 3, reps: 12, restSeconds: 30, muscleGroup: .legs),
                Exercise(name: "Flexão Pike", sets: 3, reps: 8, restSeconds: 35, notes: "Ombros · quadril alto", muscleGroup: .shoulders),
                Exercise(name: "Ponte de Glúteos", sets: 3, reps: 15, restSeconds: 30, muscleGroup: .legs),
                Exercise(name: "Mountain Climber", sets: 3, reps: 20, restSeconds: 25, muscleGroup: .fullBody),
                Exercise(name: "Prancha", sets: 2, reps: 40, restSeconds: 30, muscleGroup: .core)
            ]
        )
    ]

    /// Mobilidade — 2 tipos de alongamento (dinâmico e estático).
    static let mobilitySampleWorkouts: [WorkoutSheet] = [
        WorkoutSheet(
            title: "Mobilidade A — Alongamento Dinâmico",
            description: "Alongamento dinâmico antes do treino — 8–10 min",
            exercises: [
                Exercise(name: "Alongamento Mundial", sets: 2, reps: 6, restSeconds: 25, notes: "3 por lado", muscleGroup: .fullBody),
                Exercise(name: "Alongamento de Coluna", sets: 2, reps: 10, restSeconds: 25, muscleGroup: .back),
                Exercise(name: "Alongamento de Costas Altas", sets: 2, reps: 10, restSeconds: 25, muscleGroup: .back),
                Exercise(name: "Alongamento de Flexor de Quadril", sets: 2, reps: 30, restSeconds: 20, notes: "Cada lado · reps = segundos", muscleGroup: .legs),
                Exercise(name: "Alongamento de Posterior", sets: 2, reps: 30, restSeconds: 20, notes: "Cada perna · reps = segundos", muscleGroup: .legs),
                Exercise(name: "Alongamento de Peito", sets: 2, reps: 30, restSeconds: 20, notes: "reps = segundos", muscleGroup: .chest),
                Exercise(name: "Alongamento de Panturrilha", sets: 2, reps: 30, restSeconds: 20, notes: "Cada lado · reps = segundos", muscleGroup: .legs)
            ]
        ),
        WorkoutSheet(
            title: "Mobilidade E — Alongamento Estático",
            description: "Alongamento estático para recuperação após a musculação",
            exercises: [
                Exercise(name: "Alongamento de Peito", sets: 2, reps: 40, restSeconds: 15, notes: "reps = segundos", muscleGroup: .chest),
                Exercise(name: "Alongamento de Dorsal", sets: 2, reps: 40, restSeconds: 15, notes: "Cada lado · reps = segundos", muscleGroup: .back),
                Exercise(name: "Alongamento de Posterior", sets: 2, reps: 40, restSeconds: 15, notes: "Cada perna · reps = segundos", muscleGroup: .legs),
                Exercise(name: "Alongamento de Flexor de Quadril", sets: 2, reps: 40, restSeconds: 15, notes: "Cada lado · reps = segundos", muscleGroup: .legs),
                Exercise(name: "Alongamento de Glúteo", sets: 2, reps: 40, restSeconds: 15, notes: "Cada lado · reps = segundos", muscleGroup: .legs),
                Exercise(name: "Alongamento de Tríceps", sets: 2, reps: 35, restSeconds: 15, notes: "Cada braço · reps = segundos", muscleGroup: .arms),
                Exercise(name: "Alongamento de Panturrilha", sets: 2, reps: 35, restSeconds: 15, notes: "Cada lado · reps = segundos", muscleGroup: .legs),
                Exercise(name: "Alongamento de Pescoço", sets: 2, reps: 25, restSeconds: 10, notes: "Cada lado · suave · reps = segundos", muscleGroup: .shoulders)
            ]
        )
    ]


    /// Fichas usadas apenas no catálogo de exercícios ao criar treino personalizado.
    private static let catalogOnlyWorkouts: [WorkoutSheet] = [
        WorkoutSheet(
            title: "Catálogo - Ombros",
            description: "Exercícios de deltoides",
            exercises: [
                Exercise(name: "Desenvolvimento com Halteres", sets: 4, reps: 10, weight: 18, restSeconds: 90, muscleGroup: .shoulders),
                Exercise(name: "Arnold Press", sets: 3, reps: 12, weight: 14, restSeconds: 75, muscleGroup: .shoulders),
                Exercise(name: "Elevação Posterior", sets: 4, reps: 15, weight: 8, restSeconds: 60, muscleGroup: .shoulders),
                Exercise(name: "Elevação Lateral na Polia", sets: 3, reps: 15, weight: 8, restSeconds: 60, muscleGroup: .shoulders),
                Exercise(name: "Desenvolvimento na Máquina", sets: 4, reps: 12, weight: 35, restSeconds: 75, muscleGroup: .shoulders),
                Exercise(name: "Crucifixo Inverso no Cabo", sets: 3, reps: 15, weight: 10, restSeconds: 60, muscleGroup: .shoulders)
            ]
        ),
        WorkoutSheet(
            title: "Catálogo - Abdômen",
            description: "Exercícios de core",
            exercises: [
                Exercise(name: "Prancha", sets: 3, reps: 45, restSeconds: 45, muscleGroup: .core),
                Exercise(name: "Abdominal Crunch", sets: 4, reps: 20, restSeconds: 45, muscleGroup: .core),
                Exercise(name: "Abdominal Infra", sets: 4, reps: 15, restSeconds: 45, muscleGroup: .core),
                Exercise(name: "Abdominal Oblíquo", sets: 3, reps: 20, restSeconds: 45, muscleGroup: .core),
                Exercise(name: "Elevação de Pernas", sets: 3, reps: 15, restSeconds: 60, muscleGroup: .core),
                Exercise(name: "Russian Twist", sets: 3, reps: 20, weight: 8, restSeconds: 45, muscleGroup: .core),
                Exercise(name: "Mountain Climber", sets: 3, reps: 30, restSeconds: 45, muscleGroup: .core),
                Exercise(name: "Abdominal na Polia", sets: 4, reps: 15, weight: 25, restSeconds: 60, muscleGroup: .core),
                Exercise(name: "Prancha Lateral", sets: 3, reps: 30, restSeconds: 45, muscleGroup: .core),
                Exercise(name: "Bicicleta no Ar", sets: 3, reps: 20, restSeconds: 45, muscleGroup: .core)
            ]
        ),
        WorkoutSheet(
            title: "Catálogo - Corpo Inteiro",
            description: "Exercícios compostos",
            exercises: [
                Exercise(name: "Burpee", sets: 3, reps: 12, restSeconds: 75, muscleGroup: .fullBody),
                Exercise(name: "Levantamento Terra", sets: 4, reps: 8, weight: 70, restSeconds: 120, muscleGroup: .fullBody),
                Exercise(name: "Thruster", sets: 3, reps: 10, weight: 20, restSeconds: 90, muscleGroup: .fullBody),
                Exercise(name: "Kettlebell Swing", sets: 4, reps: 15, weight: 16, restSeconds: 75, muscleGroup: .fullBody),
                Exercise(name: "Farmer's Walk", sets: 3, reps: 40, weight: 24, restSeconds: 90, muscleGroup: .fullBody)
            ]
        )
    ]
}
