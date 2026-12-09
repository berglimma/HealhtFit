import SwiftUI
import UIKit
import UserNotifications

@main
struct HealthFitApp: App {
    @UIApplicationDelegateAdaptor(HealthFitAppDelegate.self) private var appDelegate
    @StateObject private var authService = AuthService()
    @StateObject private var healthKitManager = HealthKitManager.shared
    @StateObject private var workoutStore = WorkoutStore()
    @StateObject private var mealPlanService = MealPlanService()
    @StateObject private var timerService = RestTimerService()
    @StateObject private var watchConnectivity = WatchConnectivityManager.shared
    @StateObject private var weeklyReportService = WeeklyReportService.shared
    @StateObject private var monthlyReportService = MonthlyReportService.shared
    @StateObject private var wellnessService = DailyWellnessService.shared
    @StateObject private var shareCardStore = WorkoutShareCardStore.shared
    @StateObject private var exerciseVideoRepository = ExerciseVideoRepository.shared
    @ObservedObject private var languageStore = AppLanguageStore.shared
    @ObservedObject private var appUpdateService = AppUpdateService.shared

    init() {
        AppIconInactivityService.shared.registerBackgroundTasks()
        _ = AppLanguageStore.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(authService)
                .environmentObject(healthKitManager)
                .environmentObject(workoutStore)
                .environmentObject(mealPlanService)
                .environmentObject(timerService)
                .environmentObject(watchConnectivity)
                .environmentObject(LiveMetricsHub.shared)
                .environmentObject(BluetoothHeartRateService.shared)
                .environmentObject(weeklyReportService)
                .environmentObject(monthlyReportService)
                .environmentObject(wellnessService)
                .environmentObject(shareCardStore)
                .environmentObject(exerciseVideoRepository)
                .environmentObject(TrainingNutritionSyncService.shared)
                .environmentObject(BodyEvolutionService.shared)
                .environmentObject(languageStore)
                .environmentObject(SubscriptionService.shared)
                .environmentObject(CoachService.shared)
                .environment(\.locale, languageStore.locale)
                .preferredColorScheme(.dark)
                .tint(AppTheme.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.background.ignoresSafeArea())
                .overlay {
                    if appUpdateService.requiresUpdate {
                        ForceAppUpdateView(updateService: appUpdateService)
                            .zIndex(1000)
                    }
                }
                .onOpenURL { url in
                    _ = SocialSignInService.handleIncomingURL(url)
                }
                .onAppear {
                    watchConnectivity.bind(workoutStore: workoutStore)
                    CoachService.shared.bind(
                        authService: authService,
                        workoutStore: workoutStore,
                        mealPlanService: mealPlanService
                    )
                    Task { await appUpdateService.checkForRequiredUpdate(force: true) }
                    StageManagerSupport.repairForegroundWindow()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        WelcomeSessionGate.didEnterBackground = true
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                    Task { await appUpdateService.checkForRequiredUpdate() }
                    StageManagerSupport.repairForegroundWindow()
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        NotificationCenter.default.post(name: .healthFitIPadResumePaint, object: nil)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    StageManagerSupport.repairForegroundWindow()
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        NotificationCenter.default.post(name: .healthFitIPadResumePaint, object: nil)
                    }
                }
                .task(priority: .utility) {
                    await Task.yield()
                    await AppDistribution.refreshEnvironment()
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    NotificationService.shared.requestAuthorization()
                    watchConnectivity.ensureSessionActivated()
                    watchConnectivity.bind(workoutStore: workoutStore)
                    await SubscriptionService.shared.refreshIfNeeded()
                    await appUpdateService.checkForRequiredUpdate(force: true)
                }
        }
    }
}
