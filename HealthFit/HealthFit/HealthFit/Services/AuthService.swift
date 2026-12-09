import Foundation
import Combine
import UIKit
import ImageIO
import AuthenticationServices
import FirebaseAuth
import FirebaseFirestore

@MainActor
final class AuthService: ObservableObject {
    @Published var currentUser: UserProfile?
    @Published var profileImage: UIImage?
    @Published var profileBackgroundImage: UIImage?
    @Published var isAuthenticated = false
    @Published var isLoading = false
    @Published var isRestoringSession = true
    @Published var errorMessage: String?

    var isFirebaseReady: Bool { FirebaseBootstrap.isConfigured }

    private let legacyUserDefaultsKey = "healthfit_current_user"
    private var profileCloudSyncInFlight = false
    /// Logout/delete explícito — Firebase nil nesses casos limpa a sessão de imediato.
    private var expectsSignedOut = false
    /// Debounce do blip nil→user do Firebase (evita tela preta no RootView).
    private var pendingAuthNilTask: Task<Void, Never>?
    private var profileListener: ListenerRegistration?
    private var profileListenerUserId: String?

    init() {
        FirebaseBootstrap.configure()
        observeAuthState()
        // Failsafe: listener do Firebase às vezes não dispara → UI presa em "Carregando…".
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, self.isRestoringSession else { return }
            self.isRestoringSession = false
        }
    }

    deinit {
        FirebaseAuthProvider.stopObservingState()
    }

    func login(email: String, password: String) async {
        guard ensureFirebaseReady() else { return }

        isLoading = true
        errorMessage = nil

        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard normalizedEmail.contains("@"), password.count >= 6 else {
            errorMessage = "E-mail ou senha inválidos"
            isLoading = false
            return
        }

        do {
            let authUser = try await FirebaseAuthProvider.signIn(email: normalizedEmail, password: password)
            applyAuthenticatedUser(authUser, fallbackName: nil)
            AppAnalytics.login(method: "password")
            Task {
                await MarcoCivilAccessLogService.record(event: .login, userId: authUser.uid)
            }
            isLoading = false
        } catch {
            errorMessage = AuthErrorMapper.message(for: error)
            isLoading = false
        }
    }

    func register(
        name: String,
        email: String,
        password: String,
        biotype: Biotype,
        goal: FitnessGoal,
        dateOfBirth: Date,
        countryCode: String = CountryOption.defaultCode(),
        accountRole: UserAccountRole = .student
    ) async {
        guard ensureFirebaseReady() else { return }

        isLoading = true
        errorMessage = nil

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard !trimmedName.isEmpty, normalizedEmail.contains("@") else {
            errorMessage = "Preencha todos os campos corretamente"
            isLoading = false
            return
        }

        guard UserProfile.isValidPersonName(trimmedName) else {
            errorMessage = UserProfile.personNameFailureMessage
            isLoading = false
            return
        }

        guard UserProfile.isValidDateOfBirth(dateOfBirth) else {
            errorMessage = "Informe uma data de nascimento válida (\(UserProfile.minimumAgeYears) a \(UserProfile.maximumAgeYears) anos)."
            isLoading = false
            return
        }

        guard PasswordPolicy.isValid(password) else {
            errorMessage = PasswordPolicy.failureMessage
            isLoading = false
            return
        }

        do {
            let authUser = try await FirebaseAuthProvider.createUser(email: normalizedEmail, password: password)
            let profile = UserProfile(
                id: authUser.uid,
                name: trimmedName,
                email: normalizedEmail,
                accountRole: accountRole,
                biotype: biotype,
                goal: goal,
                dateOfBirth: dateOfBirth,
                countryCode: countryCode
            )
            persistSession(with: profile)
            AppAnalytics.signUp(method: "password")
            Task {
                await MarcoCivilAccessLogService.record(event: .register, userId: profile.id)
            }
            isLoading = false
            syncProfileToCloud(profile)
        } catch {
            errorMessage = AuthErrorMapper.message(for: error)
            isLoading = false
        }
    }

    @discardableResult
    func resetPassword(email: String) async -> Bool {
        guard ensureFirebaseReady() else { return false }

        isLoading = true
        errorMessage = nil

        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard normalizedEmail.contains("@") else {
            errorMessage = "Informe um e-mail válido."
            isLoading = false
            return false
        }

        do {
            try await FirebaseAuthProvider.sendPasswordReset(email: normalizedEmail)
            isLoading = false
            return true
        } catch {
            errorMessage = AuthErrorMapper.message(for: error)
            isLoading = false
            return false
        }
    }

    func signInWithGoogle() async {
        guard ensureFirebaseReady() else { return }

        isLoading = true
        errorMessage = nil

        do {
            let authUser = try await SocialSignInService.signInWithGoogle()
            applyAuthenticatedUser(authUser, fallbackName: authUser.displayName)
            AppAnalytics.login(method: "google")
            Task {
                await MarcoCivilAccessLogService.record(event: .login, userId: authUser.uid)
            }
            isLoading = false
        } catch let error as SocialSignInError where error == .cancelled {
            isLoading = false
        } catch {
            errorMessage = AuthErrorMapper.message(for: error)
            isLoading = false
        }
    }

    func signInWithApple(result: Result<ASAuthorization, Error>, rawNonce: String) async {
        guard ensureFirebaseReady() else { return }

        switch result {
        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == ASAuthorizationError.errorDomain,
               nsError.code == ASAuthorizationError.canceled.rawValue {
                return
            }
            errorMessage = AuthErrorMapper.message(for: error)
            return
        case .success(let authorization):
            isLoading = true
            errorMessage = nil

            do {
                let signInResult = try await SocialSignInService.signInWithApple(
                    authorization: authorization,
                    rawNonce: rawNonce
                )
                applyAuthenticatedUser(signInResult.user, fallbackName: signInResult.suggestedName)
                AppAnalytics.login(method: "apple")
                Task {
                    await MarcoCivilAccessLogService.record(event: .login, userId: signInResult.user.uid)
                }
                isLoading = false
            } catch let error as SocialSignInError where error == .cancelled {
                isLoading = false
            } catch {
                errorMessage = AuthErrorMapper.message(for: error)
                isLoading = false
            }
        }
    }

    func logout(
        workoutStore: WorkoutStore? = nil,
        mealPlanService: MealPlanService? = nil,
        wellnessService: DailyWellnessService? = nil,
        evolutionService: BodyEvolutionService? = nil
    ) {
        let uid = currentUser?.id ?? ""
        let email = currentUser?.email ?? ""

        NotificationService.shared.cancelWorkoutInactivityReminder()
        NotificationService.shared.cancelCardioInactivityReminder()
        NotificationService.shared.cancelMeditationInactivityReminder()
        NotificationService.shared.cancelHealthIconRedReminder()
        NotificationService.shared.cancelDailyMotivationNotifications()
        NotificationService.shared.cancelWaterReminders()
        NotificationService.shared.cancelSupplementReminders()
        NotificationService.shared.updateMealReminders(hasMealPlan: false)
        EveningTrainingNudgeService.cancelAll()
        WorkoutLiveActivitySync.end()

        if let workoutStore, let mealPlanService, let wellnessService {
            purgeLocalData(
                uid: uid,
                email: email,
                workoutStore: workoutStore,
                mealPlanService: mealPlanService,
                wellnessService: wellnessService
            )
        } else if !uid.isEmpty {
            UserDataCleaner.clearAllLocalData(uid: uid, email: email)
        }

        evolutionService?.resetForAccountSwitch()
        ClimbingGearService.shared.bind(userId: nil)
        SubscriptionService.shared.clearCourtesyState(userId: uid.isEmpty ? nil : uid)

        // Melhor esforço: grava o log de saída enquanto o Auth ainda pode estar ativo.
        if !uid.isEmpty {
            Task {
                await MarcoCivilAccessLogService.record(event: .logout, userId: uid)
            }
            MarcoCivilAccessLogService.rotateSessionId()
        }

        expectsSignedOut = true
        pendingAuthNilTask?.cancel()
        pendingAuthNilTask = nil

        if FirebaseBootstrap.isConfigured {
            try? FirebaseAuthProvider.signOut()
        }

        AppAnalytics.setUserID(nil)
        clearLocalSession()
        NotificationCenter.default.post(name: .healthFitDidExplicitLogout, object: nil)
    }

    func deleteAccount(
        password: String?,
        workoutStore: WorkoutStore,
        mealPlanService: MealPlanService,
        wellnessService: DailyWellnessService,
        skipReauthentication: Bool = false
    ) async -> Bool {
        guard ensureFirebaseReady(), let user = currentUser else {
            errorMessage = "Nenhuma conta ativa encontrada."
            return false
        }

        isLoading = true
        errorMessage = nil

        do {
            if !skipReauthentication {
                try await reauthenticateForDeletion(password: password)
            }
            try await deleteRemoteData(userId: user.id)
            AppAnalytics.accountDelete()
            purgeLocalData(
                uid: user.id,
                email: user.email,
                workoutStore: workoutStore,
                mealPlanService: mealPlanService,
                wellnessService: wellnessService
            )
            expectsSignedOut = true
            pendingAuthNilTask?.cancel()
            pendingAuthNilTask = nil
            try await FirebaseAuthProvider.deleteCurrentUser()
            clearLocalSession()
            NotificationCenter.default.post(name: .healthFitDidExplicitLogout, object: nil)
            isLoading = false
            return true
        } catch {
            errorMessage = AuthErrorMapper.message(for: error)
            isLoading = false
            return false
        }
    }

    func reauthenticateWithApple(result: Result<ASAuthorization, Error>, rawNonce: String) async -> Bool {
        guard ensureFirebaseReady() else { return false }

        switch result {
        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == ASAuthorizationError.errorDomain,
               nsError.code == ASAuthorizationError.canceled.rawValue {
                return false
            }
            errorMessage = AuthErrorMapper.message(for: error)
            return false
        case .success(let authorization):
            isLoading = true
            errorMessage = nil
            do {
                try await SocialSignInService.reauthenticateWithApple(
                    authorization: authorization,
                    rawNonce: rawNonce
                )
                isLoading = false
                return true
            } catch let error as SocialSignInError where error == .cancelled {
                isLoading = false
                return false
            } catch {
                errorMessage = AuthErrorMapper.message(for: error)
                isLoading = false
                return false
            }
        }
    }

    var usesPasswordProvider: Bool {
        guard FirebaseBootstrap.isConfigured else { return false }
        let provider = FirebaseAuthProvider.primarySignInProvider
        return provider == EmailAuthProviderID || provider == nil
    }

    var usesAppleProvider: Bool {
        FirebaseAuthProvider.primarySignInProvider == "apple.com"
    }

    func updateProfile(_ profile: UserProfile) {
        var profile = profile
        profile.updatedAt = .now
        currentUser = profile
        saveCachedProfile(profile)
        markProfileDirty(true, userId: profile.id)
        DailyWellnessService.shared.refreshWaterGoal(from: profile)
        NotificationService.shared.refreshRecurringNotifications()
        syncProfileToCloud(profile)
        Task {
            await DuoTeamService.shared.refreshMyMemberProfileAcrossTeams(
                countryCode: profile.countryCode
            )
        }
    }

    /// Garante envio pendente ao Firebase (ex.: ao ir para background).
    func flushProfileToCloudIfNeeded() {
        guard let user = currentUser, isProfileDirty(userId: user.id) else { return }
        syncProfileToCloud(user)
    }

    func updateProfileImage(_ image: UIImage?) {
        guard let uid = currentUser?.id else { return }

        if let image {
            // Sempre publicar versão reduzida — foto original do picker/jetsam ao abrir Perfil.
            let resized = image.downsampledForProfile(maxSide: Self.profilePhotoMaxSide)
            Self.saveImage(resized, for: uid)
            profileImage = resized
            syncProfilePhotoToCloud(userId: uid)
        } else {
            Self.deleteImage(for: uid)
            profileImage = nil
            Task {
                try? await ProfilePhotoStorageService.deletePhoto(userId: uid)
                try? await ProfileFirestoreService.updateDirectoryPhotoURL(userId: uid, photoURL: nil)
                await DuoTeamService.shared.refreshMyMemberProfileAcrossTeams(photoURL: "")
                await CoachService.shared.refreshMyPhotoAcrossLinks(photoURL: nil)
            }
        }
    }

    /// Envia a foto local ao Storage e atualiza o diretório / equipes.
    func syncProfilePhotoToCloudIfNeeded() {
        guard let uid = currentUser?.id, profileImage != nil else { return }
        syncProfilePhotoToCloud(userId: uid)
    }

    /// Sincroniza avatar entre dispositivo e nuvem (sobe local ou baixa do Storage).
    func syncProfilePhotoFromCloud(userId: String) async {
        if let local = Self.loadImage(for: userId) {
            await MainActor.run { profileImage = local }
            syncProfilePhotoToCloud(userId: userId)
            return
        }

        guard let data = await ProfilePhotoStorageService.downloadPhotoJPEG(userId: userId),
              let image = UIImage.downsampledForProfile(data: data, maxSide: Self.profilePhotoMaxSide) else {
            return
        }

        Self.saveImage(image, for: userId)
        await MainActor.run { profileImage = image }
    }

    /// Mescla perfil (dados, medidas, peso…) com o Firestore.
    func syncProfileFromCloudIfNeeded() async {
        guard let user = currentUser else { return }
        guard !profileCloudSyncInFlight else { return }
        profileCloudSyncInFlight = true
        defer { profileCloudSyncInFlight = false }
        await refreshProfileFromCloud(userId: user.id, email: user.email)
    }

    private func syncProfilePhotoToCloud(userId: String) {
        Task {
            let data: Data?
            if let image = profileImage {
                data = image.downsampledForProfile(maxSide: Self.profilePhotoMaxSide)
                    .jpegData(compressionQuality: 0.85)
            } else {
                data = try? Data(contentsOf: Self.profileImageURL(for: userId))
            }
            guard let data, !data.isEmpty else { return }
            do {
                let url = try await ProfilePhotoStorageService.uploadJPEG(data: data, userId: userId)
                try await ProfileFirestoreService.updateDirectoryPhotoURL(userId: userId, photoURL: url.absoluteString)
                if let user = currentUser, user.id == userId {
                    try? await ProfileFirestoreService.syncUserDirectory(user, photoURL: url.absoluteString)
                }
                await DuoTeamService.shared.refreshMyMemberProfileAcrossTeams(
                    photoURL: url.absoluteString,
                    countryCode: currentUser?.countryCode
                )
                await CoachService.shared.refreshMyPhotoAcrossLinks(photoURL: url.absoluteString)
            } catch {
                print("[HealthFit] Falha ao sincronizar foto de perfil: \(error.localizedDescription)")
            }
        }
    }

    func updateProfileBackgroundImage(_ image: UIImage?) {
        guard let uid = currentUser?.id else { return }

        if let image {
            // Banner compacto — evita bitmap 12MP em @Published (jetsam ao abrir Perfil).
            let resized = image.downsampledForProfile(maxSide: Self.profileBackgroundMaxSide)
            Self.saveBackgroundImage(resized, for: uid)
            profileBackgroundImage = resized
            syncProfileBackgroundToCloud(userId: uid, image: resized)
        } else {
            Self.deleteBackgroundImage(for: uid)
            profileBackgroundImage = nil
            Task {
                try? await ProfilePhotoStorageService.deleteBackground(userId: uid)
            }
        }
    }

    func syncProfileBackgroundFromCloud(userId: String) async {
        // Se já há fundo local, só sobe; senão baixa da nuvem.
        if let local = Self.loadBackgroundImage(for: userId) {
            profileBackgroundImage = local
            syncProfileBackgroundToCloud(userId: userId, image: local)
            return
        }
        guard let data = await ProfilePhotoStorageService.downloadBackgroundJPEG(userId: userId),
              let image = UIImage.downsampledForProfile(data: data, maxSide: Self.profileBackgroundMaxSide) else {
            return
        }
        Self.saveBackgroundImage(image, for: userId)
        profileBackgroundImage = image
    }

    private func syncProfileBackgroundToCloud(userId: String, image: UIImage) {
        guard ProfilePhotoStorageService.isAvailable else { return }
        let upload = image.downsampledForProfile(maxSide: Self.profileBackgroundMaxSide)
        guard let data = upload.jpegData(compressionQuality: 0.82) else { return }
        Task {
            do {
                _ = try await ProfilePhotoStorageService.uploadBackgroundJPEG(data: data, userId: userId)
            } catch {
                print("[HealthFit] Falha ao sincronizar fundo do perfil: \(error.localizedDescription)")
            }
        }
    }

    /// Solta bitmaps grandes já em memória antes de montar a aba Perfil (evita jetsam).
    func releaseOversizedProfileImagesForDisplay() {
        if profileImage?.isLargerThanProfileMax(maxSide: Self.profilePhotoMaxSide + 32) == true {
            profileImage = nil
        }
        if profileBackgroundImage?.isLargerThanProfileMax(maxSide: Self.profileBackgroundMaxSide + 32) == true {
            profileBackgroundImage = nil
        }
    }

    /// Recarrega avatar/fundo via ImageIO (sem decodificar JPEG full-res).
    func reloadProfileImagesDownsampled() async {
        await Task.yield()
        loadProfileImage()
    }

    func loadProfileImage() {
        guard let user = currentUser else {
            profileImage = nil
            profileBackgroundImage = nil
            return
        }
        // ImageIO thumbnail — nunca UIImage(data:) full-res (jetsam no Perfil).
        profileImage = Self.loadImage(for: user.id) ?? Self.loadLegacyImage(for: user.email)
        profileBackgroundImage = Self.loadBackgroundImage(for: user.id)
    }

    private static let profilePhotoMaxSide: CGFloat = 400
    private static let profileBackgroundMaxSide: CGFloat = 720

    // MARK: - Private

    private func observeAuthState() {
        guard FirebaseBootstrap.isConfigured else {
            restoreLegacyLocalSessionIfNeeded()
            isRestoringSession = false
            return
        }

        FirebaseAuthProvider.startObservingState { [box = WeakMainActorBox(self)] authUser in
            box.run { this in
                if let authUser {
                    this.expectsSignedOut = false
                    this.pendingAuthNilTask?.cancel()
                    this.pendingAuthNilTask = nil
                    this.applyAuthenticatedUser(authUser, fallbackName: nil)
                    this.isRestoringSession = false
                } else {
                    this.handleFirebaseSignedOut()
                }
            }
        }
    }

    /// Firebase emite `nil` transitório no resume; limpar na hora derruba o MainTab (tela preta).
    private func handleFirebaseSignedOut() {
        if expectsSignedOut {
            pendingAuthNilTask?.cancel()
            pendingAuthNilTask = nil
            clearLocalSession()
            isRestoringSession = false
            return
        }

        // Já autenticado: espera o user voltar antes de limpar.
        if isAuthenticated, currentUser != nil {
            pendingAuthNilTask?.cancel()
            pendingAuthNilTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard let self, !Task.isCancelled else { return }
                // Ainda nil após o debounce → sessão realmente acabou.
                guard FirebaseAuthProvider.currentUser == nil else { return }
                self.clearLocalSession()
                self.isRestoringSession = false
            }
            isRestoringSession = false
            return
        }

        clearLocalSession()
        isRestoringSession = false
    }

    private func applyAuthenticatedUser(_ authUser: AuthenticatedFirebaseUser, fallbackName: String?) {
        if let cached = loadCachedProfile(uid: authUser.uid) {
            var profile = cached
            if profile.email != authUser.email {
                profile.email = authUser.email
                saveCachedProfile(profile)
            }
            persistSession(with: profile)
            Task { await refreshProfileFromCloud(userId: authUser.uid, email: authUser.email) }
            return
        }

        if let migrated = migrateLegacyProfile(for: authUser) {
            persistSession(with: migrated)
            Task { await refreshProfileFromCloud(userId: authUser.uid, email: authUser.email) }
            return
        }

        let defaultName = fallbackName
            ?? authUser.displayName
            ?? authUser.email.components(separatedBy: "@").first?.capitalized
            ?? "Atleta"

        let profile = UserProfile(
            id: authUser.uid,
            name: defaultName,
            email: authUser.email
        )
        persistSession(with: profile)
        Task { await refreshProfileFromCloud(userId: authUser.uid, email: authUser.email) }
    }

    private func syncProfileToCloud(_ profile: UserProfile) {
        guard ProfileFirestoreService.isAvailable else { return }
        let profileToSave = profile
        Task {
            do {
                try await ProfileFirestoreService.saveProfile(profileToSave)
                await MainActor.run {
                    reconcileSuccessfulCloudSave(profileToSave)
                }
            } catch {
                print("[HealthFit] Falha ao salvar perfil no Firebase: \(error.localizedDescription)")
            }
        }
    }

    private func reconcileSuccessfulCloudSave(_ saved: UserProfile) {
        guard let current = currentUser, current.id == saved.id else {
            markProfileDirty(false, userId: saved.id)
            return
        }

        if current.updatedAt > saved.updatedAt {
            // Há alteração local mais nova — mantém dirty e reenvia.
            markProfileDirty(true, userId: current.id)
            syncProfileToCloud(current)
            return
        }

        markProfileDirty(false, userId: saved.id)
    }

    private func refreshProfileFromCloud(userId: String, email: String) async {
        guard ProfileFirestoreService.isAvailable else { return }

        do {
            if let remote = try await ProfileFirestoreService.fetchProfile(userId: userId) {
                var remoteProfile = remote
                remoteProfile.id = userId
                if remoteProfile.email != email {
                    remoteProfile.email = email
                }

                let local = currentUser?.id == userId
                    ? currentUser
                    : loadCachedProfile(uid: userId)
                let dirty = isProfileDirty(userId: userId)

                if let local, dirty || local.updatedAt > remoteProfile.updatedAt {
                    // Local é mais recente (ou sync pendente): não sobrescreve e empurra ao Firebase.
                    var kept = local
                    // Meta de água é do personal — não descartar o valor remoto.
                    kept.customDailyWaterML = remoteProfile.customDailyWaterML
                    if kept.email != email {
                        kept.email = email
                        kept.updatedAt = .now
                        saveCachedProfile(kept)
                        currentUser = kept
                    }
                    try await ProfileFirestoreService.saveProfile(kept)
                    await MainActor.run {
                        markProfileDirty(false, userId: userId)
                        persistSession(with: kept)
                    }
                } else {
                    try? await ProfileFirestoreService.syncUserDirectory(remoteProfile)
                    await MainActor.run {
                        markProfileDirty(false, userId: userId)
                        persistSession(with: remoteProfile)
                    }
                }
            } else if let local = currentUser, local.id == userId {
                try await ProfileFirestoreService.saveProfile(local)
                await MainActor.run {
                    markProfileDirty(false, userId: userId)
                }
            }
        } catch {
            print("[HealthFit] Falha ao carregar perfil do Firebase: \(error.localizedDescription)")
            if let local = currentUser, local.id == userId {
                syncProfileToCloud(local)
            }
        }
    }

    private func profileDirtyKey(for userId: String) -> String {
        "healthfit_profile_dirty_\(userId)"
    }

    private func markProfileDirty(_ dirty: Bool, userId: String) {
        UserDefaults.standard.set(dirty, forKey: profileDirtyKey(for: userId))
    }

    private func isProfileDirty(userId: String) -> Bool {
        UserDefaults.standard.bool(forKey: profileDirtyKey(for: userId))
    }

    private func persistSession(with profile: UserProfile) {
        let profileChanged = currentUser != profile
        currentUser = profile
        isAuthenticated = true
        AppAnalytics.setUserID(profile.id)
        startListeningToProfile(profile.id)
        DailyWellnessService.shared.refreshWaterGoal(from: profile)

        guard profileChanged else { return }

        saveCachedProfile(profile)
        loadProfileImage()
        Task {
            await syncProfilePhotoFromCloud(userId: profile.id)
        }
        // Garante país/bandeira no diretório público (dupla/equipe).
        Task {
            try? await ProfileFirestoreService.syncUserDirectory(profile)
            await DuoTeamService.shared.refreshMyMemberProfileAcrossTeams(
                countryCode: profile.countryCode
            )
            // Marco Civil: registro de acesso com retenção de 6 meses (no máx. 1x/dia).
            await MarcoCivilAccessLogService.recordSessionStartIfNeeded(userId: profile.id)
        }
        PushNotificationService.shared.bind(userId: profile.id)
        NotificationService.shared.refreshRecurringNotifications(force: true)
        NotificationService.shared.refreshWorkoutInactivityReminder(
            lastWorkoutAt: nil,
            accountCreatedAt: profile.createdAt
        )
        NotificationService.shared.refreshCardioInactivityReminder(
            lastCardioAt: nil,
            accountCreatedAt: profile.createdAt
        )
        NotificationService.shared.refreshMeditationInactivityReminder(
            lastMeditationAt: nil,
            accountCreatedAt: profile.createdAt
        )
    }

    private func clearLocalSession() {
        stopListeningToProfile()
        PushNotificationService.shared.clearBinding()
        currentUser = nil
        profileImage = nil
        profileBackgroundImage = nil
        isAuthenticated = false
    }

    private func startListeningToProfile(_ userId: String) {
        guard profileListenerUserId != userId else { return }
        stopListeningToProfile()
        profileListenerUserId = userId
        profileListener = ProfileFirestoreService.listenProfile(userId: userId) { [weak self] remote in
            guard let remote else { return }
            Task { @MainActor in
                self?.applyRemoteProfileSnapshot(remote)
            }
        }
    }

    private func stopListeningToProfile() {
        profileListener?.remove()
        profileListener = nil
        profileListenerUserId = nil
    }

    /// Aplica a meta de água (e o peso se o perfil local não estiver sujo) sem apagar edições locais.
    private func applyRemoteProfileSnapshot(_ remote: UserProfile) {
        guard var local = currentUser, local.id == remote.id else { return }
        local.customDailyWaterML = remote.customDailyWaterML
        if !isProfileDirty(userId: local.id) {
            local.weight = remote.weight
        }
        guard local != currentUser else { return }
        currentUser = local
        saveCachedProfile(local)
        DailyWellnessService.shared.refreshWaterGoal(from: local)
    }

    private func profileCacheKey(for uid: String) -> String {
        "healthfit_profile_\(uid)"
    }

    private func saveCachedProfile(_ user: UserProfile) {
        let key = profileCacheKey(for: user.id)
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func loadCachedProfile(uid: String) -> UserProfile? {
        guard let data = UserDefaults.standard.data(forKey: profileCacheKey(for: uid)),
              let user = try? JSONDecoder().decode(UserProfile.self, from: data) else {
            return nil
        }
        return user
    }

    private func migrateLegacyProfile(for authUser: AuthenticatedFirebaseUser) -> UserProfile? {
        guard let data = UserDefaults.standard.data(forKey: legacyUserDefaultsKey),
              var legacy = try? JSONDecoder().decode(UserProfile.self, from: data),
              legacy.email.lowercased() == authUser.email.lowercased() else {
            return nil
        }

        legacy.id = authUser.uid
        legacy.email = authUser.email
        saveCachedProfile(legacy)
        UserDefaults.standard.removeObject(forKey: legacyUserDefaultsKey)
        return legacy
    }

    private func restoreLegacyLocalSessionIfNeeded() {
        guard let data = UserDefaults.standard.data(forKey: legacyUserDefaultsKey),
              let user = try? JSONDecoder().decode(UserProfile.self, from: data) else {
            return
        }
        currentUser = user
        isAuthenticated = true
        loadProfileImage()
        NotificationService.shared.refreshRecurringNotifications(force: true)
    }

    @discardableResult
    private func ensureFirebaseReady() -> Bool {
        guard FirebaseBootstrap.isConfigured else {
            errorMessage = "Firebase não configurado. Adicione o GoogleService-Info.plist do seu projeto."
            return false
        }
        return true
    }

    private func reauthenticateForDeletion(password: String?) async throws {
        guard let provider = FirebaseAuthProvider.primarySignInProvider else {
            if let email = currentUser?.email, let password, !password.isEmpty {
                try await FirebaseAuthProvider.reauthenticate(email: email, password: password)
            }
            return
        }

        switch provider {
        case EmailAuthProviderID:
            guard let email = currentUser?.email,
                  let password,
                  !password.isEmpty else {
                throw NSError(
                    domain: AuthErrorDomain,
                    code: AuthErrorCode.requiresRecentLogin.rawValue
                )
            }
            try await FirebaseAuthProvider.reauthenticate(email: email, password: password)
        case "google.com":
            try await SocialSignInService.reauthenticateWithGoogle()
        case "apple.com":
            throw AccountDeletionError.appleReauthenticationRequired
        default:
            if let email = currentUser?.email, let password, !password.isEmpty {
                try await FirebaseAuthProvider.reauthenticate(email: email, password: password)
            }
        }
    }

    private func deleteRemoteData(userId: String) async throws {
        guard WorkoutFirestoreService.isAvailable else { return }

        // Ordem: subcollections → Storage → documento raiz.
        let bodyPaths = try await BodyEvolutionFirestoreService.deleteAllUserData(userId: userId)
        await BodyEvolutionStorageService.deleteAllUserData(userId: userId, knownPaths: bodyPaths)
        await WorkoutCheckInPhotoStorageService.deleteAllUserData(userId: userId)
        try await DailyWellnessFirestoreService.deleteAllEntries(userId: userId)
        try await MealPlanFirestoreService.deleteAllUserData(userId: userId)
        try await MealPhotoAnalysisFirestoreService.deleteAllUserData(userId: userId)
        try await DuoTeamFirestoreService.deleteAllUserData(userId: userId)
        try? await ProfilePhotoStorageService.deletePhoto(userId: userId)
        try? await ProfilePhotoStorageService.deleteBackground(userId: userId)
        try? await CrossDeviceSyncFirestoreService.deleteAllUserData(userId: userId)
        try await ProfileFirestoreService.deleteUserDirectory(userId: userId)
        try await WorkoutFirestoreService.deleteAllUserData(userId: userId)
        try await WorkoutFirestoreService.deleteUserDocument(userId: userId)
        // Pulse: mesmo com flag de sync OFF (pode haver dados de Labs / sync anterior).
        try await PulseFirestoreService.deleteAllUserData(userId: userId)
    }

    private func purgeLocalData(
        uid: String,
        email: String,
        workoutStore: WorkoutStore,
        mealPlanService: MealPlanService,
        wellnessService: DailyWellnessService
    ) {
        NotificationService.shared.cancelWorkoutInactivityReminder()
        NotificationService.shared.cancelCardioInactivityReminder()
        NotificationService.shared.cancelMeditationInactivityReminder()
        NotificationService.shared.cancelHealthIconRedReminder()
        NotificationService.shared.cancelDailyMotivationNotifications()
        NotificationService.shared.cancelWaterReminders()
        NotificationService.shared.cancelSupplementReminders()
        NotificationService.shared.updateMealReminders(hasMealPlan: false)
        NotificationService.shared.cancelDailyAssistantCheckIn()
        NotificationService.shared.cancelDailyEveningAssistantCheckIn()
        EveningTrainingNudgeService.cancelAll()
        WorkoutLiveActivitySync.end()

        workoutStore.clearAllLocalData()
        mealPlanService.clearAllLocalData()
        MealPhotoAnalysisService.shared.clearAllLocalData()
        DuoTeamService.shared.clearAllLocalData()
        ExternalWorkoutSyncService.shared.clearAllLocalData()
        wellnessService.clearAllLocalData()
        TrainingNutritionSyncService.shared.clear()
        WeeklyReportService.shared.reset()
        MonthlyReportService.shared.reset()
        AssistantSupplementNudgeEngine.reset()
        AssistantRestDayEngine.reset()
        AssistantBirthdayCongratsEngine.reset()
        AssistantHolidayGreetingEngine.reset()
        WorkoutShareCardStore.shared.reset()
        PostWorkoutCheckInService.shared.resetForAccountDeletion()
        DailyMorningCheckInService.shared.resetForAccountDeletion()
        DailyEveningCheckInService.shared.resetForAccountDeletion()
        AppIconInactivityService.shared.resetForAccountDeletion()

        PulseMusicPreviewPlayer.shared.stop()
        PulseLocalStore.shared.clearAllLocalPulseData(reloadDemoIfEnabled: false)
        PulseExperimental.clearAccountPreferences(userId: uid)

        UserDataCleaner.clearAllLocalData(uid: uid, email: email)
    }

    private static func loadLegacyImage(for email: String) -> UIImage? {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let safeEmail = email.lowercased().replacingOccurrences(of: "@", with: "_at_")
        let url = directory.appendingPathComponent("profile_\(safeEmail).jpg")
        return downsampledImage(at: url, maxSide: profilePhotoMaxSide)
    }

    private static func profileImageURL(for uid: String) -> URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let safeUID = uid.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent("profile_\(safeUID).jpg")
    }

    private static func loadImage(for uid: String) -> UIImage? {
        let url = profileImageURL(for: uid)
        guard let image = downsampledImage(at: url, maxSide: profilePhotoMaxSide) else { return nil }
        // Regrava arquivos legados enormes para a próxima abertura ser barata.
        rewriteIfNeeded(image, at: url, maxSide: profilePhotoMaxSide, quality: 0.85)
        return image
    }

    private static func saveImage(_ image: UIImage, for uid: String) {
        let resized = image.downsampledForProfile(maxSide: profilePhotoMaxSide)
        guard let data = resized.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: profileImageURL(for: uid), options: .atomic)
    }

    private static func deleteImage(for uid: String) {
        let url = profileImageURL(for: uid)
        try? FileManager.default.removeItem(at: url)
    }

    private static func profileBackgroundURL(for uid: String) -> URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let safeUID = uid.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent("profile_bg_\(safeUID).jpg")
    }

    private static func loadBackgroundImage(for uid: String) -> UIImage? {
        let url = profileBackgroundURL(for: uid)
        guard let image = downsampledImage(at: url, maxSide: profileBackgroundMaxSide) else { return nil }
        rewriteIfNeeded(image, at: url, maxSide: profileBackgroundMaxSide, quality: 0.82)
        return image
    }

    private static func saveBackgroundImage(_ image: UIImage, for uid: String) {
        let resized = image.downsampledForProfile(maxSide: profileBackgroundMaxSide)
        guard let data = resized.jpegData(compressionQuality: 0.82) else { return }
        try? data.write(to: profileBackgroundURL(for: uid), options: .atomic)
    }

    private static func deleteBackgroundImage(for uid: String) {
        let url = profileBackgroundURL(for: uid)
        try? FileManager.default.removeItem(at: url)
    }

    /// Decodifica só o thumbnail via ImageIO — não materializa o bitmap full-res.
    private static func downsampledImage(at url: URL, maxSide: CGFloat) -> UIImage? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }

    private static func rewriteIfNeeded(_ image: UIImage, at url: URL, maxSide: CGFloat, quality: CGFloat) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = attrs[.size] as? NSNumber else { return }
        // Arquivos > ~350KB provavelmente são fotos antigas full-res; regrava thumbnail.
        guard fileSize.intValue > 350_000 else { return }
        guard let data = image.jpegData(compressionQuality: quality) else { return }
        try? data.write(to: url, options: .atomic)
        _ = maxSide // documenta intenção do clamp já aplicado no load
    }
}

private extension UIImage {
    func isLargerThanProfileMax(maxSide: CGFloat) -> Bool {
        max(size.width * scale, size.height * scale) > maxSide
    }

    func downsampledForProfile(maxSide: CGFloat) -> UIImage {
        Self.downsampledForProfile(data: jpegData(compressionQuality: 0.92) ?? pngData(), maxSide: maxSide)
            ?? resizedForProfileFallback(maxSide: maxSide)
    }

    static func downsampledForProfile(data: Data?, maxSide: CGFloat) -> UIImage? {
        guard let data, !data.isEmpty else { return nil }
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, srcOptions as CFDictionary) else {
            return UIImage(data: data)?.resizedForProfileFallback(maxSide: maxSide)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)?.resizedForProfileFallback(maxSide: maxSide)
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }

    func resizedForProfileFallback(maxSide: CGFloat) -> UIImage {
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        let longestSide = max(pixelWidth, pixelHeight)
        guard longestSide > maxSide else { return self }

        let scaleFactor = maxSide / longestSide
        let newSize = CGSize(width: size.width * scaleFactor, height: size.height * scaleFactor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
