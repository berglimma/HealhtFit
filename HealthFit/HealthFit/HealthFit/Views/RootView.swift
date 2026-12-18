import SwiftUI

/// Sobrevive a remount do `RootView` (comum no iPad após background / Stage Manager).
/// Sem isso, `@State didCompleteWelcomeForSession` volta a `false` e a UI trava em "Carregando…".
enum WelcomeSessionGate {
    static var didCompleteWelcomeThisLaunch = false
    /// Firebase às vezes emite nil→user no resume; evita reiniciar welcome (tela preta/verde).
    static var lastAuthenticatedUserId: String?
    static var lastAuthInterruptAt: Date?
    /// @State zera no remount iPad; o processo ainda veio de background.
    static var didEnterBackground = false

    /// Blip transitório do Firebase (nil→user). NÃO derruba o MainTab.
    static func noteAuthInterrupted() {
        lastAuthInterruptAt = Date()
    }

    /// Logout explícito do usuário — aí sim reinicia o welcome na próxima entrada.
    static func noteExplicitLogout() {
        lastAuthInterruptAt = Date()
        didCompleteWelcomeThisLaunch = false
        lastAuthenticatedUserId = nil
    }

    /// Compat: chamadas antigas tratam como interrupção (não logout explícito).
    static func noteLogout() {
        noteAuthInterrupted()
    }

    static func shouldResumeSameSession(userId: String?) -> Bool {
        // Já tinha liberado o MainTab neste processo — blip Firebase / remount iPad
        // não pode esconder a UI nem reiniciar o welcome.
        if didCompleteWelcomeThisLaunch { return true }
        guard let userId, userId == lastAuthenticatedUserId else { return false }
        guard let lastAuthInterruptAt,
              Date().timeIntervalSince(lastAuthInterruptAt) < 30
        else { return false }
        return true
    }

    static func rememberAuthenticatedUser(_ userId: String?) {
        if let userId {
            lastAuthenticatedUserId = userId
        }
    }
}

struct RootView: View {
    @EnvironmentObject var authService: AuthService
    @EnvironmentObject var healthKitManager: HealthKitManager
    @EnvironmentObject var mealPlanService: MealPlanService
    @EnvironmentObject var workoutStore: WorkoutStore
    @EnvironmentObject var wellnessService: DailyWellnessService
    @EnvironmentObject var exerciseVideoRepository: ExerciseVideoRepository
    @EnvironmentObject var timerService: RestTimerService
    @ObservedObject private var languageStore = AppLanguageStore.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var showWelcomeMotivation = false
    @State private var welcomeContext: WelcomeMotivationContext?
    /// Vídeo de Boas Festas após o welcome (temporada natalina).
    @State private var showChristmasGreeting = false
    /// Só true no cold start / login — nunca ao voltar do segundo plano.
    @State private var shouldPlayChristmasAfterWelcome = false
    /// Evita flash do painel: só libera o MainTab depois que a transição for concluída (ou dispensada).
    @State private var didCompleteWelcomeForSession = false
    /// Só roda o pipeline pesado após `.background` real (evita lentidão no iPad/Stage Manager em `.inactive`→`.active`).
    @State private var didEnterBackground = false
    @State private var lastForegroundPipelineAt: Date?
    @State private var foregroundPipelineTask: Task<Void, Never>?
    private let foregroundPipelineMinInterval: TimeInterval = 120
    /// Trabalho muito pesado (HealthKit / catálogo / sync externo) no máximo a cada 5 min.
    private let heavyForegroundMinInterval: TimeInterval = 300
    @State private var lastHeavyForegroundAt: Date?

    /// Gate estático + @State: após remount do RootView (iPad/Stage Manager) o @State zera,
    /// mas o processo continua — sem isso a UI fica na tela verde de loading para sempre.
    private var shouldShowMainTab: Bool {
        WelcomeSessionGate.didCompleteWelcomeThisLaunch || didCompleteWelcomeForSession
    }

    @ViewBuilder
    private var mainTabRoot: some View {
        ZStack {
            MainTabView()
                .task {
                    await runPostLoginStartupPipeline()
                }
                .sheet(isPresented: $wellnessService.showSleepCheckIn) {
                    DailyWellnessCheckInView()
                        .environmentObject(authService)
                        .environmentObject(wellnessService)
                        .environmentObject(healthKitManager)
                }

            // Overlay no ZStack — `fullScreenCover` no iPad fica preto após background/Stage Manager.
            // Nunca no iPad (caminho `ipadRootContent`).
            if showWelcomeMotivation, let context = welcomeContext,
               UIDevice.current.userInterfaceIdiom != .pad {
                WelcomeMotivationView(context: context) {
                    finishWelcomeFlow()
                }
                .zIndex(20)
            }
        }
    }

    /// Boot mínimo do iPad: Login ou MainTab, sem gates de welcome.
    @ViewBuilder
    private var ipadRootContent: some View {
        if authService.isAuthenticated {
            MainTabView()
                .task {
                    unlockIPadMainTabImmediately()
                    await runPostLoginStartupPipeline()
                }
                .sheet(isPresented: $wellnessService.showSleepCheckIn) {
                    DailyWellnessCheckInView()
                        .environmentObject(authService)
                        .environmentObject(wellnessService)
                        .environmentObject(healthKitManager)
                }
        } else if authService.isRestoringSession {
            ProgressView("Carregando…")
                .tint(AppTheme.accent)
                .foregroundStyle(AppTheme.textPrimary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if authService.isAuthenticated {
                        unlockIPadMainTabImmediately()
                    } else if authService.isRestoringSession {
                        authService.isRestoringSession = false
                    }
                }
        } else {
            LoginView()
        }
    }

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()

            Group {
                if UIDevice.current.userInterfaceIdiom == .pad {
                    // iPad: caminho mínimo — sem welcome/Natal/loading gate (eram tela preta).
                    ipadRootContent
                } else if shouldShowMainTab, authService.isAuthenticated {
                    // MainTab antes de isRestoringSession quando o welcome já liberou.
                    // Blip Firebase nil→user é absorvido no AuthService (debounce) — isAuthenticated
                    // permanece true e a UI não cai no loading preto.
                    mainTabRoot
                } else if authService.isRestoringSession {
                    loadingScreen(message: "Carregando...")
                        .task {
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            guard authService.isRestoringSession else { return }
                            // AuthService também zera; aqui cobrimos remounts.
                            if authService.isAuthenticated {
                                completeWelcomeAndShowMainTab()
                            }
                        }
                } else if !authService.isAuthenticated {
                    LoginView()
                } else if showWelcomeMotivation, let context = welcomeContext {
                    WelcomeMotivationView(context: context) {
                        finishWelcomeFlow()
                    }
                } else {
                    // Não completa o welcome cedo — o failsafe de 800ms/1.5s pulava
                    // “Bora treinar…” e a passagem dos ícones.
                    loadingScreen(message: "Carregando...")
                    .onAppear {
                            presentWelcome(preserveMainTab: false)
                            scheduleWelcomeFailsafe(delayNanoseconds: 8_000_000_000)
                        }
                }
            }

            // iPad: Natal desligado (overlay preto). No iPhone o vídeo de Boas Festas segue.
            if showChristmasGreeting, UIDevice.current.userInterfaceIdiom != .pad {
                ChristmasGreetingVideoView {
                    showChristmasGreeting = false
                }
                .zIndex(100)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.locale, languageStore.locale)
        // Sem animation no valor `showChristmasGreeting` na entrada — evitava fade
        // que deixava o dashboard vazando sob o loading→vídeo.
        // No implicit .animation on auth/welcome flags — they animate layout of heavy MainTab
        // and make the first tab switch feel frozen on device.
        .onAppear {
            // Remount após background (iPad): restaura o gate — NÃO reinicia cold start.
            restoreMainTabIfWelcomeAlreadyCompleted()
            if UIDevice.current.userInterfaceIdiom == .pad, authService.isAuthenticated {
                unlockIPadMainTabImmediately()
            } else if !shouldShowMainTab {
                prepareWelcomeIfAuthenticated(trigger: .coldStart)
            }
            // Icon sync is cheap but not needed before first paint.
            Task { @MainActor in
                await Task.yield()
                AppIconInactivityService.shared.handleAppBecameActive()
                // Cold start (inclusive após o iOS matar o app em background): liga os dados
                // do usuário já durante o welcome — antes o painel abria sem treinos/plano.
                bindUserScopedServicesIfNeeded()
            }
        }
        .onChange(of: authService.currentUser?.id) { _, _ in
            // Firebase pode resolver o usuário depois do onAppear (ou trocar de conta).
            bindUserScopedServicesIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: .healthFitDidExplicitLogout)) { _ in
            WelcomeSessionGate.noteExplicitLogout()
            didCompleteWelcomeForSession = false
            showWelcomeMotivation = false
            welcomeContext = nil
            showChristmasGreeting = false
            shouldPlayChristmasAfterWelcome = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .healthFitIPadResumePaint)) { _ in
            // Ao voltar de outro app: fecha overlay de Natal (AVPlayerLayer preto) e garante MainTab.
            restoreMainTabIfWelcomeAlreadyCompleted()
            if WelcomeSessionGate.didCompleteWelcomeThisLaunch || UIDevice.current.userInterfaceIdiom == .pad {
                didCompleteWelcomeForSession = true
                showWelcomeMotivation = false
                welcomeContext = nil
                showChristmasGreeting = false
                shouldPlayChristmasAfterWelcome = false
            }
            StageManagerSupport.repairForegroundWindow()
        }
        .task {
            // Watchdog iPad curto: se algo ainda cobrir o MainTab, libera na hora.
            guard UIDevice.current.userInterfaceIdiom == .pad else { return }
            for delay in [1.0, 2.5, 5.0] {
                try? await Task.sleep(for: .seconds(delay))
                guard authService.isAuthenticated else { continue }
                if showChristmasGreeting || showWelcomeMotivation || !shouldShowMainTab {
                    unlockIPadMainTabImmediately()
                } else {
                    StageManagerSupport.repairForegroundWindow()
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // Não chamar KeyboardDismiss aqui — ao voltar de inactive (ficha/sheet/teclado)
                // o endEditing global cancela a digitação em TextFields.
                if authService.isAuthenticated {
                    // iPad remount: @State zera, mas o processo ainda está vivo — restaura o MainTab.
                    restoreMainTabIfWelcomeAlreadyCompleted()
                    // soft = app switcher/inactive no iPad; hard = .background real.
                    let hardResume = didEnterBackground
                    let softResume = WelcomeSessionGate.didEnterBackground
                    let returningFromBackground = hardResume || softResume
                    if WelcomeSessionGate.didCompleteWelcomeThisLaunch {
                        didCompleteWelcomeForSession = true
                    }
                    if returningFromBackground {
                        // Volta do 2º plano / app switcher: limpa loading/Natal (tela preta no iPad).
                        prepareWelcomeIfAuthenticated(trigger: .returnFromBackground)
                        if WelcomeSessionGate.didCompleteWelcomeThisLaunch {
                            showWelcomeMotivation = false
                            welcomeContext = nil
                            showChristmasGreeting = false
                        }
                    } else if !shouldShowMainTab {
                        // Cold start: failsafe sem cortar “Bora treinar…” (~5s).
                        scheduleWelcomeFailsafe(delayNanoseconds: 8_000_000_000)
                    } else if showWelcomeMotivation {
                        scheduleStuckWelcomeOverlayDismiss(delayNanoseconds: 7_000_000_000)
                    }
                    didEnterBackground = false
                    WelcomeSessionGate.didEnterBackground = false
                    StageManagerSupport.repairForegroundWindow()
                    if hardResume {
                        // Só após background real: catch-up + pipeline (evita lag no Control Center).
                        runLightweightForegroundCatchUp()
                        scheduleForegroundRefreshPipeline()
                    } else if workoutStore.activeSession != nil || timerService.isRunning {
                        // Multitarefa breve: só relógio, sem JSON/cloud/HealthKit.
                        runActiveSessionClockCatchUpOnly()
                    }
                } else {
                    WorkoutLiveActivitySync.end()
                }
            case .background:
                didEnterBackground = true
                WelcomeSessionGate.didEnterBackground = true
                // Não deixe o vídeo de Natal (Color.black) vivo sob o snapshot/resume do iPad.
                showChristmasGreeting = false
                KeyboardDismiss.hide()
                workoutStore.handleAppEnteredBackground()
                timerService.handleAppEnteredBackground()
                DuoTeamService.shared.handleAppEnteredBackground()
                BluetoothHeartRateService.shared.stopScanning()
                authService.flushProfileToCloudIfNeeded()
                AppIconInactivityService.shared.handleAppEnteredBackground()
            case .inactive:
                // App switcher frequentemente NÃO emite .background.
                // Só após o MainTab já ter liberado — senão o welcome/Natal do cold start
                // morre no primeiro inactive (Control Center / gesto).
                if WelcomeSessionGate.didCompleteWelcomeThisLaunch {
                    WelcomeSessionGate.didEnterBackground = true
                    // Natal vivo no app switcher → frame preto ao voltar (iPhone).
                    showChristmasGreeting = false
                    shouldPlayChristmasAfterWelcome = false
                }
            default:
                break
            }
        }
        .onChange(of: authService.isAuthenticated) { _, isAuthenticated in
            if isAuthenticated {
                // iPad: nunca reinicia welcome gate (isso apagava o MainTab após o unlock).
                if UIDevice.current.userInterfaceIdiom == .pad {
                    unlockIPadMainTabImmediately()
                    wellnessService.configure(for: authService.currentUser)
                    resumeUserDataAfterAuthInterruption()
                    return
                }
                // Blip Firebase (nil→user) ou remount iPad: restaura MainTab, não o welcome.
                if WelcomeSessionGate.shouldResumeSameSession(userId: authService.currentUser?.id) {
                    WelcomeSessionGate.didCompleteWelcomeThisLaunch = true
                    WelcomeSessionGate.lastAuthInterruptAt = nil
                    didCompleteWelcomeForSession = true
                    showWelcomeMotivation = false
                    welcomeContext = nil
                    wellnessService.configure(for: authService.currentUser)
                    // O ramo `else` abaixo desligou os serviços (bind nil) na interrupção;
                    // sem religar aqui, treinos/plano/dupla ficavam vazios ao voltar.
                    resumeUserDataAfterAuthInterruption()
                    return
                }
                WelcomeSessionGate.didCompleteWelcomeThisLaunch = false
                didCompleteWelcomeForSession = false
                showWelcomeMotivation = false
                welcomeContext = nil
                prepareWelcomeIfAuthenticated(trigger: .login)
                wellnessService.configure(for: authService.currentUser)
                // Cloud + GIF catalog after UI settles (MainTab `.task` also covers post-welcome).
                Task {
                    await Task.yield()
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    syncWellnessCloudHistory()
                    syncWorkoutCloudHistory()
                }
            } else {
                // Interrupção de auth (Firebase) — não zera o gate do MainTab.
                WelcomeSessionGate.noteAuthInterrupted()
                showWelcomeMotivation = false
                welcomeContext = nil
                workoutStore.configureCloudSync(userId: nil)
                wellnessService.configureCloudSync(userId: nil)
                mealPlanService.bind(userId: nil)
                MealPhotoAnalysisService.shared.bind(userId: nil)
                ClimbingGearService.shared.bind(userId: nil)
                DuoTeamService.shared.bind(userId: nil, userName: nil)
                CoachService.shared.stop()
                WorkoutLiveActivitySync.end()
                EveningTrainingNudgeService.cancelAll()
            }
        }
    }

    private func restoreMainTabIfWelcomeAlreadyCompleted() {
        guard WelcomeSessionGate.didCompleteWelcomeThisLaunch else { return }
        WelcomeSessionGate.rememberAuthenticatedUser(authService.currentUser?.id)
        if !didCompleteWelcomeForSession {
            didCompleteWelcomeForSession = true
        }
        // Cover vazio (sem contexto) trava em fundo verde — fecha sempre.
        if showWelcomeMotivation, welcomeContext == nil {
            dismissWelcomeOverlay()
        }
    }

    private func dismissWelcomeOverlay() {
        showWelcomeMotivation = false
        welcomeContext = nil
    }

    /// Sleep fora do MainActor — se o resume travar a main thread, o failsafe ainda dispara.
    private func scheduleWelcomeFailsafe(delayNanoseconds: UInt64 = 2_000_000_000) {
        Task(priority: .userInitiated) {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            await MainActor.run {
                guard authService.isAuthenticated else { return }
                if WelcomeSessionGate.didCompleteWelcomeThisLaunch || didCompleteWelcomeForSession {
                    // MainTab já liberado: só fecha cover vazio. Overlay 24h legítimo
                    // usa `scheduleStuckWelcomeOverlayDismiss` (não este failsafe de 2s).
                    restoreMainTabIfWelcomeAlreadyCompleted()
                    return
                }
                completeWelcomeAndShowMainTab()
            }
        }
    }

    /// Overlay de welcome (24h) sobre o MainTab — não pode ficar eterno se o timer/UI falhar no resume.
    private func scheduleStuckWelcomeOverlayDismiss(delayNanoseconds: UInt64 = 7_000_000_000) {
        Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            await MainActor.run {
                guard authService.isAuthenticated else { return }
                guard showWelcomeMotivation else { return }
                // Fecha o welcome e segue o mesmo fluxo do carregamento (vídeo de Natal).
                finishWelcomeFlow()
            }
        }
    }

    /// Contagem leve dos últimos 7 dias — evita `buildReport` completo no MainActor no resume.
    private func recentWeeklyWorkoutCount(referenceDate: Date = .now) -> Int {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: referenceDate)
        guard let weekStart = calendar.date(byAdding: .day, value: -6, to: todayStart) else { return 0 }
        return workoutStore.sessionHistory.reduce(into: 0) { count, session in
            guard let ended = session.endedAt else { return }
            if ended >= weekStart { count += 1 }
        }
    }

    @ViewBuilder
    private func loadingScreen(message: String?) -> some View {
        let statusGlow = wellnessService.healthIconStatus().glowColor
        ZStack {
            AppTheme.background.ignoresSafeArea()
            RadialGradient(
                colors: [statusGlow.opacity(0.2), AppTheme.background],
                center: .center,
                startRadius: 20,
                endRadius: 320
            )
            .ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                    .tint(statusGlow)
                Text(message ?? "Carregando...")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .padding(24)
        }
        // Failsafe: só se o welcome não abriu (não corta “Bora treinar…”).
        .task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !shouldShowMainTab else { return }
            guard !showWelcomeMotivation else { return }
            if authService.isAuthenticated {
                finishWelcomeFlow()
            } else if authService.isRestoringSession {
                authService.isRestoringSession = false
            }
        }
    }

    /// Phased startup: keep first tab interactive, then local data, then cloud / GIF / notifications.
    private func runPostLoginStartupPipeline() async {
        // Phase 1 — local UI state only (MainTab can paint)
        wellnessService.configure(for: authService.currentUser)
        if let user = authService.currentUser {
            AssistantBirthdayCongratsEngine.queueIfNeeded(
                athleteName: user.greetingName,
                dateOfBirth: user.dateOfBirth
            )
            AssistantHolidayGreetingEngine.queueIfNeeded(athleteName: user.greetingName)
        }
        _ = workoutStore.autoEndStaleActiveSessionIfNeeded(
            athleteName: authService.currentUser?.greetingName ?? "Atleta"
        )
        WorkoutLiveActivitySync.reconcile(
            workoutStore: workoutStore,
            timerService: timerService
        )

        await Task.yield()
        try? await Task.sleep(nanoseconds: 450_000_000)

        // Phase 2 — meal plan + light reminders (decode can hitch main; after first interaction window)
        bindUserScopedServicesIfNeeded()
        mealPlanService.loadSavedData()
        if let userId = authService.currentUser?.id {
            Task {
                await authService.syncProfileFromCloudIfNeeded()
                await authService.syncProfilePhotoFromCloud(userId: userId)
            }
            Task { await CoachService.shared.refreshLinkStatusesForPlan() }
        }
        refreshInactivityReminder()
        EveningTrainingNudgeService.refresh(workoutStore: workoutStore)

        await Task.yield()
        try? await Task.sleep(nanoseconds: 500_000_000)

        // Phase 3 — cloud history (does not block UI)
        syncWellnessCloudHistory()
        syncWorkoutCloudHistory()

        try? await Task.sleep(nanoseconds: 400_000_000)

        // Phase 4 — HealthKit + notifications (after tabs are interactive)
        await healthKitManager.requestAuthorization()
        NotificationService.shared.refreshRecurringNotifications(force: true)
        // Espelha treinos de hoje no Calendário só se a permissão já existir (não pede no launch).
        WorkoutCalendarService.syncTodaysCompletedSessions(workoutStore.sessionHistory)
        ExternalWorkoutSyncService.shared.bind(
            workoutStore: workoutStore,
            athleteName: authService.currentUser?.greetingName
        )
        Task { await ExternalWorkoutSyncService.shared.syncRecentExternalWorkouts(reason: .startup) }
        bindAppleSleepSync()
        Task { await wellnessService.syncSleepFromAppleHealth() }

        try? await Task.sleep(nanoseconds: 700_000_000)

        // Phase 5 — exercise video/GIF Firebase catalog last
        Task { await exerciseVideoRepository.bootstrapRemoteCatalog() }
    }

    /// Só o essencial para o relógio do treino/timer não “pular” ao voltar do background.
    private func runLightweightForegroundCatchUp() {
        workoutStore.handleAppBecameActive()
        _ = workoutStore.autoEndStaleActiveSessionIfNeeded(
            athleteName: authService.currentUser?.greetingName ?? "Atleta",
            restoreIfNeeded: false
        )
        timerService.handleAppBecameActive()
        WorkoutLiveActivitySync.reconcile(
            workoutStore: workoutStore,
            timerService: timerService
        )
        if let session = workoutStore.activeSession {
            NotificationService.shared.cancelActiveWorkoutBackgroundReminder(sessionId: session.id)
        }
        // Mesmo quando o pipeline completo é pulado (throttle de 2 min): uma leitura
        // que falhou com a tela bloqueada zera `lastWeeklyFetchAt` e é refeita aqui.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            await healthKitManager.refreshFromHealthKit()
        }
    }

    /// Multitarefa (Control Center / ficheiro): atualiza só o wall-clock, sem persistência.
    private func runActiveSessionClockCatchUpOnly() {
        workoutStore.catchUpActiveSessionClockFromForeground()
        timerService.handleAppBecameActive()
        WorkoutLiveActivitySync.reconcile(
            workoutStore: workoutStore,
            timerService: timerService
        )
    }

    private func scheduleForegroundRefreshPipeline() {
        if let last = lastForegroundPipelineAt,
           Date().timeIntervalSince(last) < foregroundPipelineMinInterval {
            return
        }
        foregroundPipelineTask?.cancel()
        // Não forçar MainActor no Task inteiro — trabalho de rede/HK fica em Tasks filhas.
        foregroundPipelineTask = Task {
            await runForegroundRefreshPipeline()
        }
    }

    /// Retorno de background real: sync em fases longas — UI volta a responder antes do trabalho pesado.
    @MainActor
    private func runForegroundRefreshPipeline() async {
        lastForegroundPipelineAt = Date()

        wellnessService.configure(for: authService.currentUser)
        wellnessService.checkInOnAppOpen()
        if let user = authService.currentUser {
            AssistantBirthdayCongratsEngine.queueIfNeeded(
                athleteName: user.greetingName,
                dateOfBirth: user.dateOfBirth
            )
            AssistantHolidayGreetingEngine.queueIfNeeded(athleteName: user.greetingName)
        }
        // Ícone: barato, mas depois do 1º frame.
        Task { @MainActor in
            await Task.yield()
            AppIconInactivityService.shared.handleAppBecameActive()
        }

        #if targetEnvironment(simulator)
        // Simulador: resume só com catch-up leve (já feito) — sem Duo/HK/notificações/cloud.
        await Task.yield()
        #else
        let outdoorCardioRunning =
            workoutStore.activeSession != nil
            && (workoutStore.resolvedActiveCardioConfig()?.isOutdoorGPSCardio == true)

        // Deixa a UI pintar antes de qualquer rebind/cloud.
        if outdoorCardioRunning {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        } else {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 900_000_000)
        }
        guard !Task.isCancelled else { return }

        mealPlanService.bind(userId: authService.currentUser?.id)
        ClimbingGearService.shared.bind(userId: authService.currentUser?.id)
        // Duo/reminders — ainda depois; não competem com o 1º segundo de interação.
        try? await Task.sleep(nanoseconds: outdoorCardioRunning ? 1_200_000_000 : 800_000_000)
        guard !Task.isCancelled else { return }

        DuoTeamService.shared.handleAppBecameActive()
        EveningTrainingNudgeService.refresh(workoutStore: workoutStore)

        try? await Task.sleep(nanoseconds: outdoorCardioRunning ? 1_000_000_000 : 700_000_000)
        guard !Task.isCancelled else { return }
        NotificationService.shared.refreshRecurringNotifications()
        refreshInactivityReminder()

        // Saúde sempre no resume (fora do throttle de 5 min): se o app foi acordado em
        // background com a tela bloqueada, as métricas não foram lidas e o painel ficava vazio.
        Task { await healthKitManager.refreshFromHealthKit(force: true) }

        let shouldRunHeavy: Bool = {
            guard let last = lastHeavyForegroundAt else { return true }
            return Date().timeIntervalSince(last) >= heavyForegroundMinInterval
        }()
        guard shouldRunHeavy else { return }

        try? await Task.sleep(nanoseconds: outdoorCardioRunning ? 2_000_000_000 : 1_500_000_000)
        guard !Task.isCancelled else { return }
        lastHeavyForegroundAt = Date()

        if authService.currentUser?.id != nil {
            Task {
                await authService.syncProfileFromCloudIfNeeded()
            }
            // loadIfNeeded Duo só se ainda não carregou — evita prefetch duplo com handleAppBecameActive.
            Task { await CoachService.shared.refreshLinkStatusesForPlan() }
        }

        ExternalWorkoutSyncService.shared.bind(
            workoutStore: workoutStore,
            athleteName: authService.currentUser?.greetingName
        )
        Task { await ExternalWorkoutSyncService.shared.syncRecentExternalWorkouts(reason: .foreground) }
        bindAppleSleepSync()
        Task { await wellnessService.syncSleepFromAppleHealth() }
        #endif
    }

    /// Liga (de forma idempotente) os serviços cujos dados são por usuário.
    /// Seguro chamar várias vezes: só religa o que está desligado ou em outro uid.
    private func bindUserScopedServicesIfNeeded() {
        guard authService.isAuthenticated, let user = authService.currentUser else { return }
        let userId = user.id
        workoutStore.configureCloudSync(userId: userId)
        mealPlanService.bind(userId: userId)
        ClimbingGearService.shared.bind(userId: userId)
        if MealPhotoAnalysisService.shared.boundUserId != userId {
            MealPhotoAnalysisService.shared.bind(userId: userId)
            Task { await MealPhotoAnalysisService.shared.loadIfNeeded(userId: userId) }
        }
        if DuoTeamService.shared.boundUserId != userId {
            DuoTeamService.shared.bind(
                userId: userId,
                userName: user.greetingName,
                countryCode: user.countryCode
            )
            Task { await DuoTeamService.shared.loadIfNeeded() }
        }
        CoachService.shared.bind(
            authService: authService,
            workoutStore: workoutStore,
            mealPlanService: mealPlanService
        )
        CoachService.shared.start()
    }

    /// Volta de uma interrupção de auth (Firebase nil→user) na mesma sessão:
    /// religa os serviços e refaz o sync da nuvem que o `bind(nil)` desligou.
    private func resumeUserDataAfterAuthInterruption() {
        bindUserScopedServicesIfNeeded()
        Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard authService.isAuthenticated else { return }
            syncWellnessCloudHistory()
            syncWorkoutCloudHistory()
        }
    }

    private func bindAppleSleepSync() {
        healthKitManager.onSleepAnalysisChanged = {
            Task { @MainActor in
                _ = await DailyWellnessService.shared.syncSleepFromAppleHealth()
            }
        }
    }

    private func syncWorkoutCloudHistory() {
        guard let userId = authService.currentUser?.id else {
            workoutStore.configureCloudSync(userId: nil)
            return
        }

        workoutStore.configureCloudSync(userId: userId)
        Task {
            await workoutStore.loadCloudHistory(userId: userId)
            await workoutStore.loadCloudSheets(userId: userId)
            await CrossDeviceSyncCoordinator.syncAll(
                userId: userId,
                workoutStore: workoutStore,
                timerService: timerService
            )
            await authService.syncProfileBackgroundFromCloud(userId: userId)
            await authService.syncProfilePhotoFromCloud(userId: userId)
            await authService.syncProfileFromCloudIfNeeded()
            EveningTrainingNudgeService.refresh(workoutStore: workoutStore)
        }
    }

    private func syncWellnessCloudHistory() {
        guard let userId = authService.currentUser?.id else {
            wellnessService.configureCloudSync(userId: nil)
            return
        }

        wellnessService.configureCloudSync(userId: userId)
        Task {
            await wellnessService.syncFromCloudIfNeeded()
        }
    }

    private enum WelcomeTrigger {
        case coldStart
        case login
        case returnFromBackground
    }

    private func prepareWelcomeIfAuthenticated(trigger: WelcomeTrigger) {
        guard authService.isAuthenticated else { return }

        switch trigger {
        case .login:
            wellnessService.configure(for: authService.currentUser)
            // iPad: overlays de welcome/Natal (Color.black) travam a UI — vai direto ao MainTab.
            if UIDevice.current.userInterfaceIdiom == .pad {
                unlockIPadMainTabImmediately()
                return
            }
            WelcomeSessionGate.didCompleteWelcomeThisLaunch = false
            didCompleteWelcomeForSession = false
            shouldPlayChristmasAfterWelcome = true
            presentWelcome(preserveMainTab: false)
        case .coldStart:
            // Remount do RootView no iPad NÃO deve reiniciar o welcome.
            if WelcomeSessionGate.didCompleteWelcomeThisLaunch {
                didCompleteWelcomeForSession = true
                showWelcomeMotivation = false
                showChristmasGreeting = false
                shouldPlayChristmasAfterWelcome = false
                return
            }
            wellnessService.configure(for: authService.currentUser)
            if UIDevice.current.userInterfaceIdiom == .pad {
                unlockIPadMainTabImmediately()
                return
            }
            didCompleteWelcomeForSession = false
            shouldPlayChristmasAfterWelcome = true
            presentWelcome(preserveMainTab: false)
        case .returnFromBackground:
            // App já estava aberto em segundo plano: sem loading e sem vídeo de Natal.
            shouldPlayChristmasAfterWelcome = false
            showWelcomeMotivation = false
            welcomeContext = nil
            showChristmasGreeting = false
            if WelcomeSessionGate.didCompleteWelcomeThisLaunch {
                didCompleteWelcomeForSession = true
            }
        }
    }

    private func completeWelcomeAndShowMainTab() {
        finishWelcomeFlow()
    }

    /// iPad: libera o dashboard sem welcome/Natal (evita tela preta permanente).
    private func unlockIPadMainTabImmediately() {
        shouldPlayChristmasAfterWelcome = false
        showWelcomeMotivation = false
        welcomeContext = nil
        showChristmasGreeting = false
        didCompleteWelcomeForSession = true
        WelcomeSessionGate.didCompleteWelcomeThisLaunch = true
        WelcomeSessionGate.rememberAuthenticatedUser(authService.currentUser?.id)
        WelcomeSessionGate.lastAuthInterruptAt = nil
        // Não chamar AppTourStore.skip() aqui — o botão Tour do iPad usava replay()
        // e o unlock do resume fechava o overlay na hora.
        // Resumo/treino fullscreen órfão também cobre o iPad de preto.
        if workoutStore.pendingSummarySession != nil {
            workoutStore.clearPendingSummary()
        }
        if workoutStore.activeSession != nil {
            workoutStore.isActiveWorkoutMinimized = true
        }
    }

    /// Fecha “Bora treinar…” / loading e, na temporada, abre o vídeo de Boas Festas
    /// (só no fluxo de abertura / login — nunca ao voltar do background).
    private func finishWelcomeFlow() {
        WelcomeSessionGate.rememberAuthenticatedUser(authService.currentUser?.id)
        WelcomeSessionGate.lastAuthInterruptAt = nil
        // iPad: o vídeo de Natal (Color.black + AVPlayerLayer) fica preso ao trocar de app
        // e cobre o MainTab — Charts/UI rodam por baixo, mas a tela fica preta.
        if UIDevice.current.userInterfaceIdiom == .pad {
            unlockIPadMainTabImmediately()
            return
        }
        let playChristmas = shouldPlayChristmasAfterWelcome
            && HolidayTheme.shouldPresentGreetingVideo()
        shouldPlayChristmasAfterWelcome = false
        showWelcomeMotivation = false
        welcomeContext = nil
        didCompleteWelcomeForSession = true
        showChristmasGreeting = false
        if playChristmas {
            showChristmasGreeting = true
        }
        WelcomeSessionGate.didCompleteWelcomeThisLaunch = true
    }

    private func presentWelcome(preserveMainTab: Bool) {
        guard !showWelcomeMotivation else { return }
        // Já no MainTab nesta sessão: nunca derruba para loading verde.
        if preserveMainTab == false, WelcomeSessionGate.didCompleteWelcomeThisLaunch {
            didCompleteWelcomeForSession = true
            return
        }

        let user = authService.currentUser
        let hoursSinceLastWorkout = workoutStore.lastCompletedWorkoutAt.map {
            Date().timeIntervalSince($0) / 3600
        }

        // Síncrono — failsafes antigos (0,8s/1,5s) completavam antes do Task async
        // e a tela “Bora treinar…” com slides nunca aparecia.
        // Carrega sono/água de hoje do cache local antes do glow verde/amarelo/vermelho.
        wellnessService.configure(for: user)
        wellnessService.refreshHealthIconNotifications()
        welcomeContext = WelcomeMotivationEngine.makeContext(
            athleteName: user?.greetingName ?? "Atleta",
            hoursSinceLastOpen: AppIconInactivityService.shared.hoursSinceLastSessionEnd(),
            hoursSinceLastWorkout: hoursSinceLastWorkout,
            weeklyWorkoutCount: recentWeeklyWorkoutCount(),
            healthIconStatus: wellnessService.healthIconStatus()
        )
        showWelcomeMotivation = true
        if preserveMainTab {
            // Overlay sobre MainTab não é cold start — sem Natal.
            shouldPlayChristmasAfterWelcome = false
            scheduleStuckWelcomeOverlayDismiss()
        }
        if !preserveMainTab, !WelcomeSessionGate.didCompleteWelcomeThisLaunch {
            didCompleteWelcomeForSession = false
        }
    }

    private func refreshInactivityReminder() {
        let accountCreatedAt = authService.currentUser?.createdAt
        NotificationService.shared.refreshWorkoutInactivityReminder(
            lastWorkoutAt: workoutStore.lastCompletedWorkoutAt,
            accountCreatedAt: accountCreatedAt
        )
        NotificationService.shared.refreshCardioInactivityReminder(
            lastCardioAt: workoutStore.lastCompletedCardioAt,
            accountCreatedAt: accountCreatedAt
        )
        NotificationService.shared.refreshMeditationInactivityReminder(
            lastMeditationAt: workoutStore.lastCompletedMeditationAt,
            accountCreatedAt: accountCreatedAt
        )
        wellnessService.refreshHealthIconNotifications()
    }
}
