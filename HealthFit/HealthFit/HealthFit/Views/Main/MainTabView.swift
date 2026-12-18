import SwiftUI
import UIKit

struct MainTabView: View {
    @EnvironmentObject var authService: AuthService
    @EnvironmentObject var wellnessService: DailyWellnessService
    @EnvironmentObject var workoutStore: WorkoutStore
    @EnvironmentObject var watchConnectivity: WatchConnectivityManager
    @EnvironmentObject var shareCardStore: WorkoutShareCardStore
    @EnvironmentObject var mealPlanService: MealPlanService
    @EnvironmentObject var subscriptionService: SubscriptionService
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var checkInService = PostWorkoutCheckInService.shared
    @ObservedObject private var dailyMorningService = DailyMorningCheckInService.shared
    @ObservedObject private var dailyEveningService = DailyEveningCheckInService.shared
    @ObservedObject private var profileReminder = ProfileDataReminderService.shared
    @ObservedObject private var duoNavigation = DuoNavigationRouter.shared
    @ObservedObject private var coachNavigation = CoachNavigationRouter.shared
    @ObservedObject private var pulseNavigation = PulseNavigationRouter.shared
    @ObservedObject private var workoutHubNavigation = WorkoutHubNavigationRouter.shared
    @ObservedObject private var assistantNavigation = AssistantNavigationRouter.shared
    @ObservedObject private var coachService = CoachService.shared
    @ObservedObject private var languageStore = AppLanguageStore.shared
    @ObservedObject private var appTour = AppTourStore.shared
    @State private var selectedTab = 0
    /// Only mount heavy tab roots after first visit — TabView otherwise builds all 5 eagerly.
    @State private var loadedTabs: Set<Int> = [0]
    @State private var isShowingProfileDataPrompt = false
    /// Keeps ActiveWorkoutView mounted for the whole strength session (and summary).
    /// Minimize only hides it — never dismiss/re-present a fullScreenCover.
    @State private var hostedActiveSheet: WorkoutSheet?
    /// Same Option A hosting for cardio/bike (keeps GPS map + tracker alive when minimized).
    @State private var hostedCardioConfig: CardioWorkoutConfig?
    /// Meditação ativa (inclui sessão iniciada no Apple Watch).
    @State private var hostedMeditationConfig: MeditationWorkoutConfig?
    /// Bumped to open the early-end sheet after resuming from the banner / conflict alert.
    @State private var openEarlyEndTick = 0
    /// Bumped to finish the hosted cardio session (summary + share card).
    @State private var requestCardioFinishTick = 0
    /// Só true depois que remount falhou de verdade — evita flash preto no start da corrida.
    @State private var isStuckWithoutHost = false
    /// Só remonta o resumo após `.background` real (não Control Center).
    @State private var didEnterBackgroundForSummary = false

    private let homeTabTag = 0
    private let assistantTabTag = 3
    private let nutritionTabTag = 2
    private let profileTabTag = 4
    private let workoutsTabTag = 1

    /// Ensures the tab's root view is created in the same update as selection (no empty flash).
    private var tabSelection: Binding<Int> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                loadedTabs.insert(newValue)
                selectedTab = newValue
            }
        )
    }

    private var showsMinimizedWorkoutBanner: Bool {
        workoutStore.activeSession != nil
            && workoutStore.isActiveWorkoutMinimized
            && !workoutStore.isFullscreenCameraPresented
    }

    private var canEndFromMinimizedBanner: Bool {
        workoutStore.activeSession != nil
    }

    /// Sessão viva sem overlay — só após remount falhar (não no race do start).
    private var showsStuckWorkoutRecovery: Bool {
        isStuckWithoutHost
            && workoutStore.activeSession != nil
            && !workoutStore.isActiveWorkoutMinimized
            && hostedActiveSheet == nil
            && hostedCardioConfig == nil
            && hostedMeditationConfig == nil
    }

    private var isHostedWorkoutMinimized: Bool {
        workoutStore.isActiveWorkoutMinimized
    }

    // MARK: - Body (split to help the type-checker)

    var body: some View {
        rootWithAlerts
    }

    private var rootWithAlerts: some View {
        rootWithSessionHandlers
            .alert(
                profileReminder.activePrompt?.title ?? "Seus dados",
                isPresented: $isShowingProfileDataPrompt
            ) {
                profileDataAlertButtons
            } message: {
                Text(profileReminder.activePrompt?.message ?? "")
            }
            .alert(
                WorkoutStore.activeWorkoutConflictAlertTitle,
                isPresented: $workoutStore.showActiveWorkoutConflictAlert
            ) {
                activeWorkoutConflictAlertButtons
            } message: {
                Text(workoutStore.activeWorkoutConflictAlertMessage)
            }
            .task(id: selectedTab) {
                await pollAssistantBadgeWhileVisible()
            }
    }

    private var rootWithSessionHandlers: some View {
        rootWithLifecycle
            .onChange(of: workoutStore.activeSession?.id) { _, _ in
                syncActiveWorkoutHosting()
                // Pós-finish: sessão limpa com resumo aberto → derruba host (Map/GPS).
                // Não fazer isso ao abrir card antigo com treino ainda ativo/minimizado.
                if workoutStore.activeSession == nil, workoutStore.pendingSummarySession != nil {
                    clearHostedWorkoutOverlays()
                }
            }
            .onChange(of: workoutStore.pendingSummarySession?.id) { _, id in
                // Só limpa host se não há sessão ativa (card histórico). Com treino vivo,
                // matar o host aqui zera GPS/StateObject.
                if id != nil, workoutStore.activeSession == nil {
                    clearHostedWorkoutOverlays()
                }
            }
            .onChange(of: workoutStore.isActiveWorkoutMinimized) { _, _ in
                syncActiveWorkoutHosting()
            }
            .onChange(of: workoutStore.activeCardioConfig?.title) { _, _ in
                syncActiveWorkoutHosting()
            }
            .onChange(of: workoutStore.activeMeditationConfig?.title) { _, _ in
                syncActiveWorkoutHosting()
            }
            .onChange(of: watchConnectivity.watchForcedSessionCloseTick) { _, _ in
                // Não derruba o host aqui — ActiveCardio/ActiveWorkout precisam
                // rodar finishCardio/finish. Limpar cedo = tela preta até o fallback do Watch.
            }
            .onChange(of: authService.currentUser?.id) { _, _ in
                profileReminder.evaluate(for: authService.currentUser)
                presentProfilePromptIfNeeded()
            }
    }

    private var rootWithLifecycle: some View {
        mainStack
            .onAppear(perform: handleAppear)
            .onChange(of: scenePhase) { _, phase in
                handleScenePhase(phase)
            }
            .onReceive(NotificationCenter.default.publisher(for: .healthFitIPadResumePaint)) { _ in
                // Evita lazyTab vazio (só fundo escuro) após background / memory reclaim.
                loadedTabs.insert(homeTabTag)
                loadedTabs.insert(selectedTab)
                syncActiveWorkoutHosting()
                StageManagerSupport.repairForegroundWindow()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                reclaimMemoryUnderPressure(reason: .warning)
                // Só remonta overlay se o treino estiver em tela cheia (não minimizado).
                if scenePhase == .active, !workoutStore.isActiveWorkoutMinimized {
                    syncActiveWorkoutHosting()
                }
            }
            .onChange(of: selectedTab) { _, tab in
                handleSelectedTabChange(tab)
            }
            .onChange(of: duoNavigation.focusWorkoutsTabTick) { _, _ in
                loadedTabs.insert(workoutsTabTag)
                selectedTab = workoutsTabTag
            }
            .onChange(of: workoutHubNavigation.focusWorkoutsTabTick) { _, _ in
                loadedTabs.insert(workoutsTabTag)
                selectedTab = workoutsTabTag
            }
            .onChange(of: assistantNavigation.focusAssistantTabTick) { _, _ in
                loadedTabs.insert(assistantTabTag)
                selectedTab = assistantTabTag
            }
            .onChange(of: coachNavigation.focusProfileTabTick) { _, _ in
                loadedTabs.insert(profileTabTag)
                selectedTab = profileTabTag
            }
            .onChange(of: pulseNavigation.focusHomeTabTick) { _, _ in
                loadedTabs.insert(homeTabTag)
                selectedTab = homeTabTag
            }
            .fullScreenCover(item: $pulseNavigation.presentedPulse) { destination in
                PulseFeedView(initialPeopleTab: destination.openPeople)
                    .environmentObject(authService)
                    .environmentObject(workoutStore)
                    .environmentObject(shareCardStore)
                    .environmentObject(mealPlanService)
                    .environmentObject(wellnessService)
                    .environmentObject(subscriptionService)
            }
            .sheet(item: $duoNavigation.presentedChat) { destination in
                NavigationStack {
                    DuoTeamChatView(teamId: destination.teamId, teamName: destination.teamName)
                        .environmentObject(authService)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Fechar") {
                                    duoNavigation.dismissChat()
                                }
                            }
                        }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $coachNavigation.presentedChat) { destination in
                NavigationStack {
                    Group {
                        if let link = coachService.myLinks.first(where: { $0.id == destination.linkId }) {
                            CoachChatView(link: link)
                        } else {
                            VStack(spacing: 12) {
                                ProgressView()
                                Text("Abrindo chat Coach…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .onAppear {
                                CoachService.shared.start()
                                CoachService.shared.ensureChatListening(linkId: destination.linkId)
                            }
                        }
                    }
                    .environmentObject(authService)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Fechar") {
                                coachNavigation.dismissChat()
                            }
                        }
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .onChange(of: wellnessService.showSleepCheckIn) { _, isShowingSleep in
                handleSleepCheckInChange(isShowingSleep)
            }
            .onChange(of: profileReminder.activePrompt) { _, _ in
                presentProfilePromptIfNeeded()
            }
            .onChange(of: dailyMorningService.state?.phase) { _, _ in
                checkInService.refreshAssistantBadge()
            }
            .onChange(of: dailyEveningService.state?.phase) { _, _ in
                checkInService.refreshAssistantBadge()
            }
    }

    /// ZStack: tabs + banner minimizado + overlays de treino ativo.
    private var mainStack: some View {
        ZStack(alignment: .bottom) {
            mainTabView
            minimizedWorkoutBanner
            hostedActiveStrengthOverlay
            hostedActiveCardioOverlay
            hostedActiveMeditationOverlay
            stuckWorkoutRecoveryOverlay
            pendingWorkoutSummaryOverlay
            if appTour.isPresented {
                AppTourOverlayView(
                    store: appTour,
                    onSelectTab: { tab in
                        loadedTabs.insert(tab)
                        selectedTab = tab
                    },
                    onFinished: {
                        presentProfilePromptIfNeeded()
                    }
                )
                // Sem .transition(.opacity): no iPad o fade deixava o dimming preto preso.
                .zIndex(40)
            }
        }
    }

    /// Resumo fora do HostedActiveWorkoutChrome.
    /// Mantém a view montada no background — desmontar + remount com picker/alert de foto
    /// deixava UIKit órfão e tela preta ao voltar (mesmo sem foto escolhida).
    @ViewBuilder
    private var pendingWorkoutSummaryOverlay: some View {
        if let session = workoutStore.pendingSummarySession {
            WorkoutSummaryView(
                session: session,
                onFinish: {
                    dismissPendingWorkoutSummary(returnToWorkouts: false)
                },
                onReturnToWorkoutList: workoutStore.pendingSummaryReturnsToWorkouts
                    ? { dismissPendingWorkoutSummary(returnToWorkouts: true) }
                    : nil
            )
            .id("pending-summary-\(session.id)")
            .background(AppTheme.background.ignoresSafeArea())
            .zIndex(20)
        }
    }

    private func dismissPendingWorkoutSummary(returnToWorkouts: Bool) {
        workoutStore.clearPendingSummary()
        clearHostedWorkoutOverlays()
        workoutStore.notifyActiveWorkoutUIClosed()
        if returnToWorkouts {
            loadedTabs.insert(workoutsTabTag)
            selectedTab = workoutsTabTag
        }
    }

    // MARK: - Tab bar

    @ViewBuilder
    private var mainTabView: some View {
        // iPadOS 18+ `TabView` automático usa `_UITabContainerView` em tela cheia e
        // cobria o conteúdo (hierarquia viva + framebuffer preto). Shell próprio no iPad.
        if UIDevice.current.userInterfaceIdiom == .pad {
            ipadTabShell
        } else {
            phoneTabView
        }
    }

    private var phoneTabView: some View {
        TabView(selection: tabSelection) {
            lazyTab(homeTabTag) {
                DashboardView()
            }
            .tabItem {
                Label(L10n.Tab.home, systemImage: "house.fill")
            }
            .tag(homeTabTag)

            lazyTab(workoutsTabTag) {
                WorkoutListView()
            }
            .tabItem {
                Label(L10n.Tab.workouts, systemImage: "dumbbell.fill")
            }
            .tag(workoutsTabTag)

            lazyTab(nutritionTabTag) {
                MealPlanView()
            }
            .tabItem {
                Label(L10n.Tab.nutrition, systemImage: "fork.knife")
            }
            .tag(nutritionTabTag)

            lazyTab(assistantTabTag) {
                HealthChatView()
            }
            .tabItem {
                Label(L10n.Tab.assistant, systemImage: "bubble.left.and.bubble.right.fill")
            }
            .tag(assistantTabTag)
            .badge(checkInService.assistantTabBadgeCount)

            lazyTab(profileTabTag) {
                ProfileView()
            }
            .tabItem {
                Label(L10n.Tab.profile, systemImage: "person.fill")
            }
            .tag(profileTabTag)
        }
        .tint(AppTheme.accent)
        .tabViewStyle(.automatic)
    }

    private var ipadTabShell: some View {
        VStack(spacing: 0) {
            ipadTabBar
            ZStack {
                AppTheme.background.ignoresSafeArea()
                ipadSelectedTabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(AppTheme.background.ignoresSafeArea())
    }

    private var ipadTabBar: some View {
        HStack(spacing: 0) {
            ipadTabButton(tag: homeTabTag, title: L10n.Tab.home, systemImage: "house.fill", badge: 0)
            ipadTabButton(tag: workoutsTabTag, title: L10n.Tab.workouts, systemImage: "dumbbell.fill", badge: 0)
            ipadTabButton(tag: nutritionTabTag, title: L10n.Tab.nutrition, systemImage: "fork.knife", badge: 0)
            ipadTabButton(
                tag: assistantTabTag,
                title: L10n.Tab.assistant,
                systemImage: "bubble.left.and.bubble.right.fill",
                badge: checkInService.assistantTabBadgeCount
            )
            ipadTabButton(tag: profileTabTag, title: L10n.Tab.profile, systemImage: "person.fill", badge: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(AppTheme.cardBackground.opacity(0.92))
    }

    private func ipadTabButton(tag: Int, title: String, systemImage: String, badge: Int) -> some View {
        let selected = selectedTab == tag
        return Button {
            tabSelection.wrappedValue = tag
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: systemImage)
                        .font(.system(size: 18, weight: .semibold))
                    if badge > 0 {
                        Text(badge > 9 ? "9+" : "\(badge)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.red))
                            .offset(x: 10, y: -8)
                    }
                }
                Text(title)
                    .font(.caption2.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? AppTheme.accent : AppTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var ipadSelectedTabContent: some View {
        switch selectedTab {
        case workoutsTabTag:
            lazyTab(workoutsTabTag) { WorkoutListView() }
        case nutritionTabTag:
            lazyTab(nutritionTabTag) { MealPlanView() }
        case assistantTabTag:
            lazyTab(assistantTabTag) { HealthChatView() }
        case profileTabTag:
            lazyTab(profileTabTag) { ProfileView() }
        default:
            lazyTab(homeTabTag) { DashboardView() }
        }
    }

    // MARK: - Overlays

    @ViewBuilder
    private var minimizedWorkoutBanner: some View {
        if showsMinimizedWorkoutBanner, let session = workoutStore.activeSession {
            minimizedBannerContent(session: session)
        }
    }

    private func minimizedBannerContent(session: WorkoutSession) -> some View {
        VStack(spacing: 0) {
            ActiveWorkoutBanner(
                session: session,
                currentExerciseName: workoutStore.currentExercise?.name,
                onResume: { resumeMinimizedWorkout() },
                onEnd: canEndFromMinimizedBanner ? { endMinimizedWorkoutFromBanner() } : nil
            )
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 8)

            Color.clear
                .frame(height: DeviceLayout.mainTabBarContentHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .bottom)
        .ignoresSafeArea(.keyboard)
        .zIndex(2)
    }

    @ViewBuilder
    private var hostedActiveStrengthOverlay: some View {
        if let sheet = hostedActiveSheet {
            ActiveWorkoutView(
                sheet: sheet,
                onReturnToWorkoutList: { selectedTab = workoutsTabTag },
                onHostClose: { hostedActiveSheet = nil },
                openEarlyEndTick: openEarlyEndTick
            )
            .modifier(HostedActiveWorkoutChrome(isMinimized: isHostedWorkoutMinimized))
        }
    }

    @ViewBuilder
    private var hostedActiveCardioOverlay: some View {
        if let config = hostedCardioConfig {
            ActiveCardioView(
                config: config,
                onReturnToWorkoutList: { selectedTab = workoutsTabTag },
                onHostClose: { hostedCardioConfig = nil },
                openFinishTick: requestCardioFinishTick
            )
            .modifier(HostedActiveWorkoutChrome(isMinimized: isHostedWorkoutMinimized))
        }
    }

    @ViewBuilder
    private var hostedActiveMeditationOverlay: some View {
        if let meditation = hostedMeditationConfig {
            ActiveMeditationView(
                config: meditation,
                onReturnToWorkoutList: { selectedTab = workoutsTabTag },
                onHostClose: {
                    hostedMeditationConfig = nil
                    workoutStore.notifyActiveWorkoutUIClosed()
                }
            )
            .modifier(HostedActiveWorkoutChrome(isMinimized: isHostedWorkoutMinimized))
        }
    }

    // MARK: - Alerts

    @ViewBuilder
    private var profileDataAlertButtons: some View {
        Button("Ir para Perfil") {
            handlePromptChoice(navigateTo: profileTabTag)
        }
        Button("Ir para Nutrição") {
            handlePromptChoice(navigateTo: nutritionTabTag)
        }
        Button("Agora não", role: .cancel) {
            handlePromptChoice(navigateTo: nil)
        }
    }

    @ViewBuilder
    private var activeWorkoutConflictAlertButtons: some View {
        Button("Encerrar", role: .destructive) {
            forceEndStuckWorkout()
        }
        Button("Continuar") {
            resumeMinimizedWorkout()
        }
        Button("Sair", role: .cancel) {
            workoutStore.minimizeActiveWorkout()
            syncActiveWorkoutHosting()
        }
    }

    // MARK: - Lifecycle handlers

    private func handleAppear() {
        KeyboardDismiss.hide()
        updateAssistantTabVisibility(for: selectedTab)
        checkInService.refreshAssistantBadge()
        profileReminder.evaluate(for: authService.currentUser)
        // Sessões cardio órfãs (minimizadas sem UI após bugs do Pulse) voltam à tela.
        if workoutStore.activeSession != nil,
           workoutStore.resolvedActiveCardioConfig() != nil,
           workoutStore.isActiveWorkoutMinimized {
            workoutStore.resumeActiveWorkout()
        }
        syncActiveWorkoutHosting()
        appTour.presentIfNeeded()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            presentProfilePromptIfNeeded()
            // Remonta overlay se a sessão ficou viva sem UI — NÃO encerra sozinho
            // (corrida/caminhada: forceEnd no resume = tela preta que “fecha” o treino).
            await remountStuckWorkoutHostIfNeeded()
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        // Só fecha teclado ao ir para background. Em `.inactive`/`.active` (ficha, Control Center,
        // animação de teclado) o endEditing global impede digitar em TextField (ex.: medidas).
        if phase == .background {
            didEnterBackgroundForSummary = true
            KeyboardDismiss.hide()
            // Câmera/galeria do resumo + background = UIKit órfão (tela preta).
            // NÃO desmonta o WorkoutSummaryView — remount com dialog/picker/alert abertos congela.
            MediaPickerPresentationCleanup.dismissOrphanedPickers()
            if workoutStore.pendingSummarySession != nil {
                shareCardStore.releasePreviewImagesFromMemory()
            }
            reclaimMemoryUnderPressure(reason: .background)
        }
        if phase == .active {
            ClimbingGearService.shared.notifyInspectionIfNeeded()
            // Remonta UI do treino se a sessão ainda existe (overlays foram liberados no background).
            syncActiveWorkoutHosting()
            // iPad: Stage Manager / app switch pode deixar a tab sem content
            // (lazyTab → só AppTheme.background = tela escura).
            loadedTabs.insert(homeTabTag)
            loadedTabs.insert(selectedTab)
            if didEnterBackgroundForSummary {
                // Só limpa pickers órfãos após background real (não no resume do Control Center).
                MediaPickerPresentationCleanup.dismissOrphanedPickers()
                if workoutStore.pendingSummarySession != nil {
                    // Garante flag antiga zerada se build anterior suspendeu e ficou presa.
                    workoutStore.resumePendingSummaryUI()
                    shareCardStore.reloadPreviewImagesFromDiskIfNeeded()
                }
            }
            didEnterBackgroundForSummary = false
            StageManagerSupport.repairForegroundWindow()
            Task { @MainActor in
                await remountStuckWorkoutHostIfNeeded()
            }
        }
    }

    private enum MemoryReclaimReason {
        case background
        case warning
    }

    /// Reduz footprint antes do Jetsam — sem esvaziar a UI em background leve
    /// (isso deixava só o fundo escuro sem tab bar até o próximo paint).
    private func reclaimMemoryUnderPressure(reason: MemoryReclaimReason) {
        // Overlay full-screen invisível (opacity 0) ainda segura Map/SwiftUI pesado.
        // Outdoor GPS (corrida/caminhada/bike): NÃO derruba o host — o @StateObject
        // RunTrackingService vive na view; limpar zera km e deixa sessão órfã.
        if workoutStore.isActiveWorkoutMinimized {
            let keepOutdoorGPS = workoutStore.resolvedActiveCardioConfig()?.isOutdoorGPSCardio == true
            if !keepOutdoorGPS {
                clearHostedWorkoutOverlays()
            }
        }

        // Memory warning: corta caches. Com resumo aberto NÃO destrói abas —
        // esvaziar loadedTabs sob o overlay deixava só fundo escuro se a UI do resumo falhasse.
        if reason == .warning {
            loadedTabs = [0, selectedTab]
            CoverAssetDecoder.shared.clear()
            Task { await PulseImageCache.shared.clear() }
            URLCache.shared.removeAllCachedResponses()
        } else {
            CoverAssetDecoder.shared.clear()
        }
    }

    private func handleSelectedTabChange(_ tab: Int) {
        KeyboardDismiss.hide()
        loadedTabs.insert(tab)
        updateAssistantTabVisibility(for: tab)
    }

    private func handleSleepCheckInChange(_ isShowingSleep: Bool) {
        if isShowingSleep {
            isShowingProfileDataPrompt = false
        } else {
            presentProfilePromptIfNeeded()
        }
    }

    private func clearHostedWorkoutOverlays() {
        hostedActiveSheet = nil
        hostedCardioConfig = nil
        hostedMeditationConfig = nil
    }

    private func pollAssistantBadgeWhileVisible() async {
        guard selectedTab == assistantTabTag else { return }
        while !Task.isCancelled {
            if scenePhase == .active {
                checkInService.refreshAssistantBadge()
            }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    // MARK: - Lazy tabs

    /// Placeholder until the tab is first selected — keeps Profile/Chat/Nutrição off first paint.
    @ViewBuilder
    private func lazyTab<Content: View>(_ tag: Int, @ViewBuilder content: () -> Content) -> some View {
        Group {
            if loadedTabs.contains(tag) {
                content()
                    .environment(\.locale, languageStore.locale)
                    .id(languageStore.language)
            } else {
                AppTheme.background
                    .ignoresSafeArea()
            }
        }
    }

    // MARK: - Profile prompt

    private func presentProfilePromptIfNeeded() {
        guard !appTour.isPresented else {
            isShowingProfileDataPrompt = false
            return
        }
        guard profileReminder.activePrompt != nil else {
            isShowingProfileDataPrompt = false
            return
        }
        guard !wellnessService.showSleepCheckIn else {
            isShowingProfileDataPrompt = false
            return
        }
        isShowingProfileDataPrompt = true
    }

    private func handlePromptChoice(navigateTo tab: Int?) {
        isShowingProfileDataPrompt = false
        profileReminder.dismissPrompt(for: authService.currentUser?.id)

        guard let tab else { return }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            loadedTabs.insert(tab)
            selectedTab = tab
        }
    }

    private func updateAssistantTabVisibility(for tab: Int) {
        checkInService.setAssistantTabActive(tab == assistantTabTag)
    }

    // MARK: - Active workout host

    private func resumeMinimizedWorkout() {
        workoutStore.resumeActiveWorkout()
        syncActiveWorkoutHosting()
        Task { @MainActor in
            await remountStuckWorkoutHostIfNeeded()
        }
    }

    /// Tenta remountar o host ativo. Só mostra recovery; nunca encerra sozinho.
    @MainActor
    private func remountStuckWorkoutHostIfNeeded() async {
        guard workoutStore.activeSession != nil else {
            isStuckWithoutHost = false
            return
        }
        for attempt in 0..<5 {
            syncActiveWorkoutHosting()
            if hostedActiveSheet != nil || hostedCardioConfig != nil || hostedMeditationConfig != nil {
                isStuckWithoutHost = false
                return
            }
            if attempt < 4 {
                try? await Task.sleep(for: .milliseconds(250 * (attempt + 1)))
            }
        }
        // Ainda sem host após ~3s — recovery manual (não forceEnd).
        if !workoutStore.isActiveWorkoutMinimized {
            isStuckWithoutHost = true
        }
    }

    private func endMinimizedWorkoutFromBanner() {
        workoutStore.resumeActiveWorkout()
        syncActiveWorkoutHosting()
        requestFinishOnHostedWorkout()
    }

    private func forceEndStuckWorkout() {
        watchConnectivity.sendRestTimerStop()
        watchConnectivity.stopWorkoutOnWatch()
        workoutStore.forceEndActiveSession()
        clearHostedWorkoutOverlays()
    }

    private func requestFinishOnHostedWorkout() {
        if hostedCardioConfig != nil {
            requestCardioFinishTick += 1
        } else if hostedActiveSheet != nil {
            openEarlyEndTick += 1
        } else if let config = workoutStore.resolvedActiveCardioConfig() {
            hostedCardioConfig = config
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                requestCardioFinishTick += 1
            }
        } else {
            forceEndStuckWorkout()
        }
    }

    private func syncActiveWorkoutHosting() {
        guard workoutStore.activeSession != nil else {
            // Session cleared after finish: keep hosting until the active view closes
            // itself (summary → onHostClose). Do not tear down here.
            isStuckWithoutHost = false
            return
        }

        // CrossFit / Luta / cardio: prioriza cronômetro (activeCardioConfig) antes da ficha de musculação.
        if let config = workoutStore.resolvedActiveCardioConfig() {
            if hostedActiveSheet != nil { hostedActiveSheet = nil }
            if hostedMeditationConfig != nil { hostedMeditationConfig = nil }
            if hostedCardioConfig != config {
                hostedCardioConfig = config
            }
            isStuckWithoutHost = false
            return
        }

        if let sheet = workoutStore.activeStrengthSheet() {
            if hostedCardioConfig != nil { hostedCardioConfig = nil }
            if hostedMeditationConfig != nil { hostedMeditationConfig = nil }
            if hostedActiveSheet != sheet {
                hostedActiveSheet = sheet
            }
            isStuckWithoutHost = false
            return
        }

        if let meditation = workoutStore.activeMeditationConfig,
           let session = workoutStore.activeSession,
           WeeklyProgressAnalyzer.isMeditationSession(session) {
            if hostedActiveSheet != nil { hostedActiveSheet = nil }
            if hostedCardioConfig != nil { hostedCardioConfig = nil }
            if hostedMeditationConfig != meditation {
                hostedMeditationConfig = meditation
            }
            isStuckWithoutHost = false
        }
    }

    @ViewBuilder
    private var stuckWorkoutRecoveryOverlay: some View {
        if showsStuckWorkoutRecovery {
            ZStack {
                AppTheme.background.ignoresSafeArea()
                VStack(spacing: 16) {
                    Text("Treino em andamento")
                        .font(.title2.bold())
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(workoutStore.activeSession?.workoutTitle ?? "Treino")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textSecondary)
                    Text("A tela do treino não reabriu. Toque em Continuar para tentar de novo, ou encerre.")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 24)
                    Button("Continuar treino") {
                        resumeMinimizedWorkout()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.horizontal, 24)
                    Button("Encerrar treino") {
                        forceEndStuckWorkout()
                    }
                    .foregroundStyle(.red)
                    Button("Minimizar") {
                        workoutStore.minimizeActiveWorkout()
                    }
                    .foregroundStyle(AppTheme.accent)
                }
            }
            .zIndex(4)
        }
    }
}

// MARK: - Hosted workout chrome

/// Keeps the active-workout view mounted while minimized without covering the tab UI.
/// Evita `frame(0)` — zera o layout do Map/GPS e, ao restaurar, fica tela preta.
/// Estaciona fora da tela + opacity; o tracker (@StateObject) permanece vivo.
private struct HostedActiveWorkoutChrome: ViewModifier {
    let isMinimized: Bool

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(isMinimized ? 0 : 1)
            .offset(x: isMinimized ? 4000 : 0)
            .allowsHitTesting(!isMinimized)
            .accessibilityHidden(isMinimized)
            .zIndex(isMinimized ? 0 : 3)
    }
}
