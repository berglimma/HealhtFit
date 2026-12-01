import SwiftUI

struct HealthChatView: View {
    @EnvironmentObject var authService: AuthService
    @EnvironmentObject var mealPlanService: MealPlanService
    @EnvironmentObject var wellnessService: DailyWellnessService
    @EnvironmentObject var workoutStore: WorkoutStore
    @EnvironmentObject var subscriptions: SubscriptionService
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var assistant = HealthAssistantService()
    @ObservedObject private var checkInService = PostWorkoutCheckInService.shared
    @ObservedObject private var dailyMorningService = DailyMorningCheckInService.shared
    @ObservedObject private var dailyEveningService = DailyEveningCheckInService.shared
    @ObservedObject private var assistantNavigation = AssistantNavigationRouter.shared
    @State private var draft = ""
    /// HRV mais recente do HealthKit — leitura assíncrona, guardada para o contexto síncrono.
    @State private var latestHRVMs: Double?
    @FocusState private var isInputFocused: Bool
    @State private var showPaywall = false
    @State private var paywallFeature: AppFeature = .aiChatLimited

    private var context: HealthAssistantContext {
        let user = authService.currentUser
        let weeklyReport = WeeklyProgressAnalyzer.buildReport(
            sessions: workoutStore.sessionHistory,
            goal: user?.goal ?? .maintenance
        )
        let hoursSinceLastWorkout: Double? = workoutStore.lastCompletedWorkoutAt.map {
            Date().timeIntervalSince($0) / 3600
        }

        let todayWorkouts = DailyEveningCheckInEngine.completedSessionsToday(
            from: workoutStore.sessionHistory
        )
        let mealAdherence = AssistantImprovementAnalysisEngine.mealAdherence(
            from: mealPlanService.weeklyPlan
        )
        let todayConsumed = AssistantImprovementAnalysisEngine.todayConsumedCalories(
            from: mealPlanService.weeklyPlan
        )
        let routineSnapshot = AssistantRoutineStore.load(userId: user?.id)
        let routineProfile = AssistantRoutineProfileEngine.buildProfile(
            sessions: workoutStore.sessionHistory,
            snapshot: routineSnapshot
        )

        let coach = CoachService.shared
        let activeLinks = [coach.activePersonalLink, coach.activeNutritionLink].compactMap { $0 }
        let upcomingConsultations = activeLinks
            .flatMap { coach.consultationsByLink[$0.id] ?? [] }
            .filter(\.isUpcoming)
            .sorted { $0.startAt < $1.startAt }
        let openSlots = activeLinks.prefix(2).flatMap { link -> [ConsultationOpenSlot] in
            let availability = coach.availability(for: link.coachUid)
            let existing = coach.consultationsByLink[link.id] ?? []
            return ConsultationSlotEngine.openSlots(
                availability: availability,
                existing: existing,
                busyIntervals: [],
                daysAhead: 10,
                limit: 6
            )
        }

        return HealthAssistantContext(
            user: user,
            waterIntakeMl: wellnessService.todayEntry.waterIntakeMl,
            sleepHours: wellnessService.todayEntry.sleepHours,
            weeklyWorkoutCount: weeklyReport.currentWeek.workoutCount,
            hoursSinceLastWorkout: hoursSinceLastWorkout,
            todayWorkoutSessions: todayWorkouts,
            recentWorkoutSessions: workoutStore.sessionHistory,
            dailyCalorieTarget: mealPlanService.dailyCalorieTarget > 0
                ? mealPlanService.dailyCalorieTarget
                : (user?.dailyCalorieTarget ?? 0),
            basalMetabolicRate: mealPlanService.basalMetabolicRate > 0
                ? mealPlanService.basalMetabolicRate
                : (user?.basalMetabolicRate ?? 0),
            estimatedTDEE: mealPlanService.estimatedTDEE > 0
                ? mealPlanService.estimatedTDEE
                : (user?.estimatedTDEE ?? 0),
            caloricDeficit: mealPlanService.caloricDeficit > 0
                ? mealPlanService.caloricDeficit
                : (user?.caloricDeficit ?? 0),
            sweetConsumption: mealPlanService.customMenuSelection.sweetConsumption,
            lactoseTolerance: mealPlanService.customMenuSelection.lactoseTolerance,
            hasMealPlan: mealAdherence.hasPlan,
            todayMealsCompleted: mealAdherence.todayCompleted,
            todayMealsTotal: mealAdherence.todayTotal,
            weekMealsCompleted: mealAdherence.weekCompleted,
            weekMealsTotal: mealAdherence.weekTotal,
            todayCaloriesConsumed: todayConsumed,
            todayHealthKitActiveCalories: Int(HealthKitManager.shared.todayCalories.rounded()),
            supplementsLoggedToday: wellnessService.todaySupplementIntakes.count,
            latestHRVMs: latestHRVMs,
            climbingGear: ClimbingGearService.shared.items,
            routineProfile: routineProfile,
            isTodayRestDay: wellnessService.todayEntry.isRestDay,
            consecutiveTrainingDays: WeeklyProgressAnalyzer.consecutiveTrainingDays(
                in: workoutStore.sessionHistory
            ),
            activeCoachLinks: activeLinks,
            upcomingConsultations: upcomingConsultations,
            openConsultationSlots: Array(openSlots.prefix(10)),
            coachPersonalName: coach.activePersonalLink?.coachName,
            coachNutritionistName: coach.activeNutritionLink?.coachName
        )
    }

    var body: some View {
        NavigationStack {
            // Layout estilo Mensagens do iOS: bolhas ocupam o espaço; sugestões + campo
            // ficam fixos embaixo (não cobrem o histórico).
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(assistant.messages) { message in
                                ChatBubble(message: message)
                                    .id(message.id)
                            }

                            if assistant.isTyping {
                                TypingIndicatorBubble()
                                    .id("typing-indicator")
                            }

                            Color.clear
                                .frame(height: 1)
                                .id("chat-bottom-anchor")
                        }
                        .padding(.horizontal, DeviceLayout.adaptivePadding(for: horizontalSizeClass))
                        .padding(.top, 12)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollDismissesKeyboard(.interactively)
                    .onTapGesture {
                        dismissChatKeyboard()
                    }
                    .onChange(of: assistant.messages.count) { _, _ in
                        scrollToBottom(proxy)
                    }
                    .onChange(of: assistant.isTyping) { _, isTyping in
                        if isTyping {
                            dismissChatKeyboard()
                            scrollToBottom(proxy)
                        }
                    }
                    .onChange(of: suggestedReplies) { _, _ in
                        scrollToBottom(proxy)
                    }
                    .onAppear {
                        scrollToBottom(proxy, animated: false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                composerChrome
            }
            .background(AppTheme.background)
            .navigationTitle("Assistente")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismissChatKeyboard()
                        assistant.clear(context: context)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .accessibilityLabel("Limpar conversa")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Button("Fechar teclado") {
                        dismissChatKeyboard()
                    }
                    .fontWeight(.semibold)
                    Spacer()
                    if canSendDraft {
                        Button("Enviar") {
                            sendDraftIfPossible()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .onAppear {
                bootstrapOrResumeCheckIn()
                assistant.handleTabReturn()
                assistant.checkCardioMeditationNudgeIfNeeded(
                    context: context,
                    sessions: workoutStore.sessionHistory,
                    accountCreatedAt: authService.currentUser?.createdAt
                )
                assistant.checkPulseNudgeIfNeeded(context: context)
                assistant.checkStudyFocusInsightsIfNeeded(
                    context: context,
                    sessions: workoutStore.sessionHistory
                )
                assistant.checkSupplementNudgeIfNeeded(
                    context: context,
                    todayIntakes: wellnessService.todaySupplementIntakes
                )
                assistant.checkSevenDayTrainingStreakIfNeeded(context: context)
                assistant.checkTideAlertIfNeeded(
                    context: context,
                    sessions: workoutStore.sessionHistory
                )
                assistant.checkRoutineInsightsIfNeeded(context: context)
                assistant.deliverPendingSupplementAcknowledgmentIfNeeded()
                assistant.deliverPendingRestDayMessageIfNeeded()
                // Aniversário / Natal / Ano Novo: após o bootstrap.
                deliverBirthdayCongratsSoon()
                deliverHolidayGreetingSoon()
            }
            .task(id: "climbing-hrv") {
                latestHRVMs = await HealthKitManager.shared.fetchLatestHRV()
            }
            .onDisappear {
                dismissChatKeyboard()
            }
            .onReceive(NotificationCenter.default.publisher(for: .healthFitRestDayMarked)) { notification in
                if let message = notification.userInfo?["message"] as? String {
                    assistant.deliverRestDayMarkedMessage(message)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .healthFitSupplementLogged)) { notification in
                if let message = notification.userInfo?["message"] as? String {
                    assistant.deliverSupplementLoggedMessage(message)
                }
            }
            .onReceive(KeyboardDismiss.willHidePublisher) { _ in
                // Ensure FocusState clears when system dismisses the keyboard (background, alerts).
                if isInputFocused {
                    isInputFocused = false
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    dismissChatKeyboard()
                    assistant.refreshGuidedCheckInsIfNeeded(context: context)
                    assistant.checkInactivityFollowUpIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory
                    )
                    assistant.checkCardioMeditationNudgeIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory,
                        accountCreatedAt: authService.currentUser?.createdAt
                    )
                    assistant.checkPulseNudgeIfNeeded(context: context)
                    assistant.checkStudyFocusInsightsIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory
                    )
                    assistant.checkSupplementNudgeIfNeeded(
                        context: context,
                        todayIntakes: wellnessService.todaySupplementIntakes
                    )
                    assistant.checkCoachComplianceNudgeIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory,
                        coachSheets: workoutStore.workoutSheets.filter(\.isCoachPrescribed)
                    )
                    assistant.checkSevenDayTrainingStreakIfNeeded(context: context)
                    assistant.checkTideAlertIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory
                    )
                    assistant.checkBirthdayCongratsIfNeeded(context: context)
                    assistant.checkHolidayGreetingIfNeeded(context: context)
                    assistant.checkRoutineInsightsIfNeeded(context: context)
                } else if phase == .background || phase == .inactive {
                    dismissChatKeyboard()
                }
            }
            .onChange(of: checkInService.pendingCheckIn?.phase) { _, _ in
                assistant.refreshGuidedCheckInsIfNeeded(context: context)
            }
            .onChange(of: dailyMorningService.state?.phase) { _, _ in
                assistant.refreshGuidedCheckInsIfNeeded(context: context)
            }
            .onChange(of: dailyEveningService.state?.phase) { _, _ in
                assistant.refreshGuidedCheckInsIfNeeded(context: context)
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    guard !Task.isCancelled else { break }
                    // Só roda em foreground — em background o onChange(scenePhase) já cobre.
                    guard scenePhase == .active else { continue }
                    assistant.refreshGuidedCheckInsIfNeeded(context: context)
                    assistant.checkInactivityFollowUpIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory
                    )
                    assistant.checkCardioMeditationNudgeIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory,
                        accountCreatedAt: authService.currentUser?.createdAt
                    )
                    assistant.checkPulseNudgeIfNeeded(context: context)
                    assistant.checkStudyFocusInsightsIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory
                    )
                    assistant.checkSupplementNudgeIfNeeded(
                        context: context,
                        todayIntakes: wellnessService.todaySupplementIntakes
                    )
                    assistant.checkCoachComplianceNudgeIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory,
                        coachSheets: workoutStore.workoutSheets.filter(\.isCoachPrescribed)
                    )
                    assistant.checkSevenDayTrainingStreakIfNeeded(context: context)
                    assistant.checkTideAlertIfNeeded(
                        context: context,
                        sessions: workoutStore.sessionHistory
                    )
                    assistant.checkBirthdayCongratsIfNeeded(context: context)
                    assistant.checkHolidayGreetingIfNeeded(context: context)
                    assistant.checkRoutineInsightsIfNeeded(context: context)
                }
            }
            .onChange(of: draft) { _, newValue in
                if !newValue.isEmpty {
                    assistant.recordUserInteraction()
                }
            }
            .onChange(of: assistantNavigation.pendingStartWorkoutBuilderTick) { _, _ in
                handlePendingWorkoutBuilderCTA()
            }
            .onAppear {
                handlePendingWorkoutBuilderCTA()
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(highlight: paywallFeature)
                    .environmentObject(subscriptions)
            }
        }
    }

    private func handlePendingWorkoutBuilderCTA() {
        guard let pending = assistantNavigation.consumePendingStart() else { return }
        // Aguarda a aba montar e o bootstrap do chat antes de iniciar o fluxo.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            bootstrapOrResumeCheckIn()
            let preferred = pending.preferredGender ?? authService.currentUser?.gender
            assistant.startWorkoutBuilderFromExternalCTA(
                context: context,
                preferredGender: preferred
            )
        }
    }

    private func bootstrapOrResumeCheckIn() {
        if let checkIn = checkInService.dueCheckIn, checkIn.phase == .scheduled {
            assistant.beginPostWorkoutCheckInIfNeeded(checkIn: checkIn, context: context)
        } else if checkInService.isAwaitingFeelingReply,
                  let checkIn = checkInService.pendingCheckIn {
            assistant.restoreInterruptedPostWorkoutCheckIn(checkIn: checkIn, context: context)
        } else if dailyEveningService.isDue,
                  dailyEveningService.state?.phase == .pending {
            assistant.beginDailyEveningCheckInIfNeeded(context: context)
        } else if dailyEveningService.isAwaitingReply {
            assistant.restoreInterruptedDailyEveningCheckIn(context: context)
        } else if dailyMorningService.isDue,
                  dailyMorningService.state?.phase == .pending {
            assistant.beginDailyMorningCheckInIfNeeded(context: context)
        } else if dailyMorningService.isAwaitingFeelingReply {
            assistant.restoreInterruptedDailyMorningCheckIn(context: context)
        } else {
            assistant.bootstrap(context: context)
            assistant.deliverPendingBodyEvolutionAnnouncementIfNeeded()
            assistant.deliverPendingSupplementAcknowledgmentIfNeeded()
            assistant.deliverPendingExternalWorkoutAnnouncementIfNeeded()
            assistant.checkBirthdayCongratsIfNeeded(context: context)
            assistant.checkHolidayGreetingIfNeeded(context: context)
        }
    }

    private func deliverBirthdayCongratsSoon() {
        AssistantBirthdayCongratsEngine.queueIfNeeded(
            athleteName: authService.currentUser?.greetingName ?? "Atleta",
            dateOfBirth: authService.currentUser?.dateOfBirth
        )
        assistant.checkBirthdayCongratsIfNeeded(context: context)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            assistant.checkBirthdayCongratsIfNeeded(context: context)
        }
    }

    private func deliverHolidayGreetingSoon() {
        AssistantHolidayGreetingEngine.queueIfNeeded(
            athleteName: authService.currentUser?.greetingName ?? "Atleta"
        )
        assistant.checkHolidayGreetingIfNeeded(context: context)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            assistant.checkHolidayGreetingIfNeeded(context: context)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        let scroll = {
            if assistant.isTyping {
                proxy.scrollTo("typing-indicator", anchor: .bottom)
            } else {
                proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
            }
        }
        // Aguarda o layout do composer (sugestões) para a última bolha ficar acima dele.
        Task { @MainActor in
            await Task.yield()
            if animated {
                withAnimation(.easeOut(duration: 0.25), scroll)
            } else {
                scroll()
            }
        }
    }

    private func dismissChatKeyboard() {
        isInputFocused = false
        KeyboardDismiss.hide()
    }

    private var canSendDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !assistant.isTyping
    }

    private var composerChrome: some View {
        VStack(spacing: 0) {
            Divider()
                .opacity(0.35)

            if !suggestedReplies.isEmpty {
                suggestionStrip
            }

            inputBar
        }
        .background(AppTheme.background)
    }

    private var suggestionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(suggestedReplies, id: \.self) { question in
                    Button {
                        draft = ""
                        dismissChatKeyboard()
                        assistant.send(
                            question,
                            context: context,
                            workoutStore: workoutStore,
                            mealPlanService: mealPlanService,
                            authService: authService
                        )
                    } label: {
                        Text(question)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(assistant.isInGuidedCheckIn ? .white : AppTheme.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(assistant.isInGuidedCheckIn ? AppTheme.accent : AppTheme.cardBackground)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        assistant.isInGuidedCheckIn
                                            ? Color.clear
                                            : AppTheme.accent.opacity(0.45),
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(assistant.isTyping)
                    .opacity(assistant.isTyping ? 0.5 : 1)
                }
            }
            .padding(.horizontal, DeviceLayout.adaptivePadding(for: horizontalSizeClass))
            .padding(.top, 10)
            .padding(.bottom, 4)
        }
    }

    private var suggestedReplies: [String] {
        if assistant.isInPostWorkoutCheckIn {
            return PostWorkoutCheckInEngine.feelingQuickReplies
        }
        if assistant.isInDailyEveningCheckIn {
            if dailyEveningService.state?.phase == .askedRestReadiness {
                return DailyEveningCheckInEngine.restReadinessQuickReplies
            }
            return DailyEveningCheckInEngine.dayReflectionQuickReplies
        }
        if assistant.isInDailyMorningCheckIn {
            return DailyMorningCheckInEngine.feelingQuickReplies
        }
        if assistant.isInWorkoutBuilder {
            return assistant.workoutBuilderQuickReplies
        }
        if assistant.isInMealPlanBuilder {
            return assistant.mealPlanBuilderQuickReplies
        }
        return HealthAssistantEngine.suggestedQuestions(context: context)
    }

    private var inputPlaceholder: String {
        if assistant.isInDailyEveningCheckIn {
            if dailyEveningService.state?.phase == .askedRestReadiness {
                return "Como está seu corpo e mente agora?"
            }
            return "Conte como foi seu dia..."
        }
        if assistant.isInWorkoutBuilder || assistant.isInMealPlanBuilder {
            return "Responda à pergunta do IAssistente..."
        }
        if assistant.isInGuidedCheckIn {
            return "Conte como você está se sentindo..."
        }
        return "Digite sua dúvida..."
    }

    private var inputBar: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField(inputPlaceholder, text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.send)
                    .focused($isInputFocused)
                    .onSubmit {
                        sendDraftIfPossible()
                    }
                    .disabled(assistant.isTyping)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(AppTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .foregroundStyle(AppTheme.textPrimary)

                if isInputFocused {
                    Button {
                        dismissChatKeyboard()
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.title3)
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 40, height: 40)
                            .background(AppTheme.cardBackground)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fechar teclado")
                }

                Button {
                    sendDraftIfPossible()
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(canSendDraft ? AppTheme.accent : AppTheme.textSecondary.opacity(0.55))
                        .clipShape(Circle())
                }
                .disabled(!canSendDraft)
                .accessibilityLabel("Enviar")
            }

            Text(HealthAssistantEngine.healthSafetyDisclaimer)
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary.opacity(0.85))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, DeviceLayout.adaptivePadding(for: horizontalSizeClass))
        .padding(.top, 8)
        .padding(.bottom, 8)
        .opacity(assistant.isTyping ? 0.9 : 1)
    }

    private func sendDraftIfPossible() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !assistant.isTyping else {
            dismissChatKeyboard()
            return
        }

        let tier = subscriptions.currentTier
        if !AssistantUsageQuota.canSend(tier: tier) {
            dismissChatKeyboard()
            paywallFeature = tier >= .fit ? .aiChatUnlimited : .aiChatLimited
            showPaywall = true
            return
        }

        draft = ""
        dismissChatKeyboard()
        AssistantUsageQuota.registerSend()
        assistant.send(
            text,
            context: context,
            workoutStore: workoutStore,
            mealPlanService: mealPlanService,
            authService: authService
        )
    }
}

private struct TypingIndicatorBubble: View {
    private let dotSize: CGFloat = 8

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    TypingDot(size: dotSize, delay: Double(index) * 0.16)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(AppTheme.cardBackground)
            .clipShape(ChatBubbleChrome.shape(isUser: false))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Assistente digitando")

            Spacer(minLength: 48)
        }
    }
}

private struct TypingDot: View {
    let size: CGFloat
    let delay: Double
    @State private var isAnimating = false

    var body: some View {
        Circle()
            .fill(AppTheme.textSecondary)
            .frame(width: size, height: size)
            // Scale + opacity only — no vertical offset, so dots never leave the bubble.
            .scaleEffect(isAnimating ? 1.0 : 0.55)
            .opacity(isAnimating ? 1.0 : 0.35)
            .animation(
                .easeInOut(duration: 0.42)
                    .repeatForever(autoreverses: true)
                    .delay(delay),
                value: isAnimating
            )
            .onAppear { isAnimating = true }
    }
}

private enum ChatBubbleChrome {
    static func shape(isUser: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 16,
            bottomLeadingRadius: isUser ? 16 : 6,
            bottomTrailingRadius: isUser ? 6 : 16,
            topTrailingRadius: 16,
            style: .continuous
        )
    }
}

private struct ChatBubble: View {
    let message: HealthChatMessage

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if message.isUser { Spacer(minLength: 48) }

            VStack(alignment: message.isUser ? .trailing : .leading, spacing: 4) {
                Text(message.text)
                    .font(.subheadline)
                    .foregroundStyle(message.isUser ? .white : AppTheme.textPrimary)
                    .multilineTextAlignment(message.isUser ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)

                Text(message.timestamp, format: .dateTime.hour().minute())
                    .font(.caption2)
                    .foregroundStyle(message.isUser ? .white.opacity(0.75) : AppTheme.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(message.isUser ? AppTheme.accent : AppTheme.cardBackground)
            .clipShape(ChatBubbleChrome.shape(isUser: message.isUser))
            .layoutPriority(1)

            if !message.isUser { Spacer(minLength: 48) }
        }
    }
}

#Preview {
    HealthChatView()
        .environmentObject(AuthService())
        .environmentObject(MealPlanService())
        .environmentObject(DailyWellnessService.shared)
        .environmentObject(WorkoutStore())
}
