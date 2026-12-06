import SwiftUI
import MessageUI
import CoreLocation
import UIKit

private struct TrainerMailDraft: Identifiable {
    let id = UUID()
    let recipients: [String]
    let subject: String
    let body: String
    var isHTML: Bool = false
    var attachments: [MailAttachment] = []
}

struct WorkoutSummaryView: View {
    @EnvironmentObject var authService: AuthService
    @EnvironmentObject var workoutStore: WorkoutStore
    @EnvironmentObject var shareCardStore: WorkoutShareCardStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var appUpdateService = AppUpdateService.shared

    let session: WorkoutSession
    let onFinish: () -> Void
    /// Chamado ao tocar em Fechar — tipicamente volta à lista de treinos.
    var onReturnToWorkoutList: (() -> Void)? = nil

    @State private var mailDraft: TrainerMailDraft?
    @State private var pendingMailResult: MFMailComposeResult?
    @State private var showMailUnavailableAlert = false
    @State private var showEmailSentAlert = false
    @State private var showEmailFailedAlert = false
    @State private var emailWasSent = false
    @State private var showPulsePublishAlert = false
    @State private var pulsePublishMessage = ""
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false
    @State private var shareItems: [Any] = []
    @State private var isPreparingShare = false
    @State private var scrollToShareToken = 0

    // Mídia pós-treino (opcional — foto/vídeo com overlay estilo Strava)
    @State private var resultMedia: WorkoutResultPickedMedia?
    @State private var showMediaSourceDialog = false
    @State private var isPreparingMediaShare = false
    @State private var mediaLoadFailed = false
    @State private var resultMediaOverlayLayout = WorkoutResultMediaOverlayLayout.default
    @State private var pendingGalleryImage: UIImage?
    @State private var showSavePhotoToGalleryPrompt = false
    @State private var gallerySaveAlertTitle = ""
    @State private var gallerySaveAlertMessage = ""
    @State private var showGallerySaveAlert = false
    @State private var reportPDFURL: URL?
    @State private var showReportPDFShare = false
    @State private var isGeneratingReportPDF = false
    @State private var pdfExportFailed = false
    @State private var selectedEffort: Int?
    @State private var shareMapStyle: ShareCardRouteMapStyle = .flat2D
    @State private var isPreparingMapShare = false
    @State private var showMissingTrainerEmailAlert = false
    @State private var showPulsePaywall = false
    @State private var showPulseTrialExpiredAlert = false
    @State private var showRouteFlyover = false
    @State private var constancyCalendarFeedback: String?
    @State private var isSendingToConstancyCalendar = false
    /// No background: tira MapKit + bitmaps da memória (evita jetsam/tela preta no resume).
    @State private var suspendHeavyUI = false
    /// Evita Alert → PHPicker empilhados (Crashlytics: PlatformAlertController → PHPicker → freeze).
    @State private var pendingMediaSource: PendingMediaSource?
    /// Cancela present atrasado (0.4s) se o app for para background no meio do fluxo.
    @State private var mediaPresentGeneration = 0

    private enum PendingMediaSource {
        case camera
        case gallery
        case videoGallery
        case videoCamera
    }

    private let shareCardAnchorID = "workoutShareCard"
    /// Preview em memória — disco já guarda até 1280px via WorkoutCheckInPhotoStore.
    private static let displayPhotoMaxSide: CGFloat = 720

    private var athleteDisplayName: String {
        authService.currentUser?.greetingName
            ?? authService.currentUser?.name
            ?? "Atleta"
    }

    private var shareMotivation: String {
        WorkoutShareCardRenderer.motivationLine(for: session)
    }

    private var isCardioSession: Bool {
        WorkoutReportBuilder.isCardioSession(session)
    }

    private var marathonReport: MarathonPerformanceReport? {
        MarathonReportBuilder.build(session: session, allSessions: workoutStore.sessionHistory)
    }

    private var surfKiteReport: SurfKiteComparisonReport? {
        SurfKiteReportBuilder.build(session: session, allSessions: workoutStore.sessionHistory)
    }

    private var waterSpotCoordinate: CLLocationCoordinate2D? {
        session.waterSport?.spot?.coordinate
    }

    private var shouldShowRouteMap: Bool {
        !session.routePoints.isEmpty
            || session.waterSport?.jumps.contains(where: { $0.coordinate != nil }) == true
            || waterSpotCoordinate != nil
    }

    private var liveSessionHasCheckInPhoto: Bool {
        let live = workoutStore.sessionHistory.first(where: { $0.id == session.id }) ?? session
        return live.hasCheckInPhoto && WorkoutCheckInPhotoStore.exists(fileName: live.checkInPhotoFileName)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 20) {
                        summaryHeader
                        if session.endedEarly {
                            earlyEndSection
                        }
                        perceivedEffortSection
                        if session.targetCalories != nil {
                            calorieGoalResultSection
                        }
                        if marathonReport != nil {
                            marathonPerformanceSection
                        }
                        if let surfKiteReport {
                            surfKitePerformanceSection(report: surfKiteReport)
                            if let water = surfKiteReport.session.waterSport, !water.jumps.isEmpty {
                                SurfProJumpAnalysisSection(
                                    jumps: water.jumps,
                                    windAngleDegrees: nil,
                                    isKitesurf: water.isKitesurf,
                                    accent: AppTheme.accent,
                                    profileImage: authService.profileImage
                                )
                            }
                        }
                        if let rowing = session.rowing {
                            rowingPerformanceSection(rowing)
                        }
                        if let tennis = session.tennis {
                            tennisPerformanceSection(tennis)
                        }
                        if shouldShowRouteMap {
                            if suspendHeavyUI {
                                suspendedRouteMapPlaceholder
                            } else {
                                runRouteSection
                            }
                        }
                        // Musculação-only: pré-treino, breakdown por exercício e totais de força.
                        if !isCardioSession {
                            preWorkoutSection
                            exerciseBreakdown
                            totalsSection
                        }
                        emailSection
                        shareAchievementSection
                            .id(shareCardAnchorID)
                        if suspendHeavyUI, liveSessionHasCheckInPhoto || resultMedia != nil {
                            suspendedMediaPlaceholder
                        } else {
                            workoutResultMediaSection
                        }
                        finishButton
                    }
                    .padding(DeviceLayout.adaptivePadding(for: horizontalSizeClass))
                    .adaptiveContentWidth()
                }
                .background(AppTheme.background)
                .navigationTitle(
                    session.presentsAsIncompleteOnShareCard
                        ? "Treino Encerrado"
                        : "Treino Concluído"
                )
                .navigationBarTitleDisplayMode(.inline)
                .onChange(of: scrollToShareToken) { _, _ in
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(shareCardAnchorID, anchor: .center)
                    }
                }
            }
            .onAppear {
                selectedEffort = session.perceivedEffort
                if session.isKitesurfSession || session.isSurfSession {
                    shareMapStyle = .perspective3D
                }
                // Evita re-render pesado se o card desta sessão já está em cache.
                shareCardStore.remember(
                    session: session,
                    athleteName: athleteDisplayName,
                    motivationLine: shareMotivation,
                    recentSessions: Array(workoutStore.sessionHistory.prefix(12)),
                    profileImage: authService.profileImage
                )
                restoreCheckInPhotoIfNeeded()
                // Early end: bring the share card into view (section is below email / totals).
                if session.endedEarly {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        focusShareCard()
                    }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                // Só fecha picker/alert UIKit. NÃO desmonta mapa/foto — isso + remount
                // no resume congelava a UI (tela preta) mesmo sem foto escolhida.
                dismissMediaPickersForBackground()
            }
            if phase == .active {
                // Se um ciclo antigo deixou placeholders, volta a UI normal.
                if suspendHeavyUI {
                    resumeHeavyUIAfterForeground()
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ActivityShareSheet(items: shareItems) {
                showShareSheet = false
            }
        }
        .sheet(isPresented: $showRouteFlyover) {
            RouteFlyoverSheet(session: session, athleteName: athleteDisplayName)
        }
        .confirmationDialog(
            "Adicionar mídia do treino",
            isPresented: $showMediaSourceDialog,
            titleVisibility: .visible
        ) {
            if PhotoCaptureAvailability.isCameraAvailable {
                Button("Câmera") { pendingMediaSource = .camera }
            }
            Button("Galeria") { pendingMediaSource = .gallery }
            Button("Vídeo") { pendingMediaSource = .videoGallery }
            if PhotoCaptureAvailability.isVideoCameraAvailable {
                Button("Gravar vídeo") { pendingMediaSource = .videoCamera }
            }
            Button("Cancelar", role: .cancel) {
                pendingMediaSource = nil
            }
        } message: {
            Text("A mídia recebe duração, kcal e outros dados da sessão com a marca HealthFit. Opcional — não impede fechar o treino.")
        }
        .onChange(of: showMediaSourceDialog) { _, isPresented in
            // Só abre o picker DEPOIS do PlatformAlertController sumir — evita stack modal + tela preta.
            guard !isPresented, let source = pendingMediaSource else { return }
            pendingMediaSource = nil
            let generation = mediaPresentGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                // Background / dismiss cancelou este ciclo — não apresenta PHPicker órfão.
                guard generation == mediaPresentGeneration else { return }
                switch source {
                case .camera: presentRootCameraPicker()
                case .gallery: presentRootGalleryPicker()
                case .videoGallery: presentRootVideoGalleryPicker()
                case .videoCamera: presentRootVideoCameraPicker()
                }
            }
        }
        .alert("Não foi possível carregar a mídia", isPresented: $mediaLoadFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Tente outra foto ou vídeo da galeria.")
        }
        .alert("Salvar na Galeria?", isPresented: $showSavePhotoToGalleryPrompt) {
            Button("Salvar em Fotos") {
                Task { await savePendingPhotoToGallery() }
            }
            Button("Agora não", role: .cancel) {
                pendingGalleryImage = nil
            }
        } message: {
            Text("Deseja guardar uma cópia desta foto na Galeria do iPhone?")
        }
        .alert(gallerySaveAlertTitle, isPresented: $showGallerySaveAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(gallerySaveAlertMessage)
        }
        .alert("Não foi possível gerar o PDF", isPresented: $pdfExportFailed) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showReportPDFShare) {
            if let reportPDFURL {
                ActivityShareSheet(items: [reportPDFURL]) {
                    showReportPDFShare = false
                }
            }
        }
        .sheet(item: $mailDraft, onDismiss: {
            presentAlertForPendingMailResult()
        }) { draft in
            MailComposeView(
                recipients: draft.recipients,
                subject: draft.subject,
                body: draft.body,
                isHTML: draft.isHTML,
                attachments: draft.attachments
            ) { result in
                pendingMailResult = result
                mailDraft = nil
            }
        }
        .alert("E-mail enviado", isPresented: $showEmailSentAlert) {
            Button("OK") {
                focusShareCard()
            }
        } message: {
            if let user = authService.currentUser {
                Text("Relatório enviado para \(user.personalTrainerName.isEmpty ? user.personalTrainerEmail : user.personalTrainerName). Agora você pode compartilhar o card da conquista.")
            } else {
                Text("Relatório enviado com sucesso. Agora você pode compartilhar o card da conquista.")
            }
        }
        .alert(L10n.Pulse.featureName, isPresented: $showPulsePublishAlert) {
            Button(L10n.Common.ok, role: .cancel) {}
        } message: {
            Text(pulsePublishMessage)
        }
        .alert("Falha no envio", isPresented: $showEmailFailedAlert) {
            Button("OK") {
                focusShareCard()
            }
        } message: {
            Text(MailSetupGuidance.sendFailedMessage + " Você ainda pode compartilhar o card.")
        }
        .alert("E-mail indisponível", isPresented: $showMailUnavailableAlert) {
            Button("OK") {
                focusShareCard()
            }
        } message: {
            Text(MailSetupGuidance.unavailableMessage + " Você também pode compartilhar o card.")
        }
        .alert("E-mail do personal", isPresented: $showMissingTrainerEmailAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Cadastre o e-mail do personal em Perfil para gerar o relatório e enviar. O envio usa o app Mail neste \(MailSetupGuidance.deviceName) (\(MailSetupGuidance.settingsPath)).")
        }
        .sheet(isPresented: $showPulsePaywall) {
            PaywallView(highlight: .healthFitPulse)
        }
        .alert("Trial do Pulse encerrado", isPresented: $showPulseTrialExpiredAlert) {
            Button("Ver planos") { showPulsePaywall = true }
            Button("Agora não", role: .cancel) {}
        } message: {
            Text("Seus 15 dias grátis terminaram. Assine o plano Básico (R$ 9,90/mês) para continuar publicando no Pulse.")
        }
    }

    private var shareAchievementSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(
                session.presentsAsIncompleteOnShareCard
                    ? "Compartilhar o que você fez hoje"
                    : "Compartilhar conquista",
                systemImage: "square.and.arrow.up"
            )
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)

            Text(
                session.presentsAsIncompleteOnShareCard
                    ? "Você não concluiu o treino, mas cada sessão conta — card pronto para Stories e status."
                    : "Card pronto para Stories e status — WhatsApp ou Instagram."
            )
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)

            WorkoutShareCardView(
                session: session,
                athleteName: athleteDisplayName,
                motivationLine: shareMotivation,
                recentSessions: workoutStore.sessionHistory,
                profileImage: authService.profileImage
            )
            .frame(maxWidth: .infinity)
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)

            Button {
                prepareAndShareCard()
            } label: {
                HStack {
                    if isPreparingShare {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                    Text(isPreparingShare ? "Preparando card..." : "Postar no WhatsApp / Instagram")
                        .font(.headline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(AppTheme.gradientPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isPreparingShare)

            if PulseEntitlement.isPulseVisible {
                Button {
                    if PulseEntitlement.canUsePulse {
                        publishSessionToPulse()
                    } else {
                        showPulseTrialExpiredAlert = true
                    }
                } label: {
                    Label(L10n.Pulse.shareOnPulse, systemImage: "heart.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.accent)
            }

            Button {
                Task { await saveShareCardToGallery() }
            } label: {
                Label("Salvar card na Galeria", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
            .tint(AppTheme.accent)
            .disabled(isPreparingShare)

            if session.routePoints.count >= 2 {
                Button {
                    showRouteFlyover = true
                } label: {
                    Label("Flyover 3D do percurso", systemImage: "film.stack")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.accent)
            }

            Text("Escolha WhatsApp ou Instagram na tela de compartilhar. O nome HealthFit já vai no card.")
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private var workoutResultMediaSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Foto ou vídeo do treino", systemImage: "photo.on.rectangle.angled")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)

            Text("Opcional — anexe uma foto ou vídeo com os dados da sessão e a marca HealthFit. Use o botão abaixo para enviar ao calendário Constância.")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)

            if liveSessionHasCheckInPhoto {
                Label("Salva no calendário Constância", systemImage: "calendar.badge.checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
            } else if let constancyCalendarFeedback {
                Label(constancyCalendarFeedback, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            if let resultMedia {
                WorkoutResultMediaOverlayView(
                    image: resultMedia.previewImage,
                    session: session,
                    isCardioSession: isCardioSession || session.isOutdoorGPSCardio,
                    showVideoBadge: resultMedia.isVideo,
                    videoURL: resultMedia.videoURL,
                    layout: resultMediaOverlayLayout,
                    allowsMetricsGestures: true,
                    onLayoutChange: { resultMediaOverlayLayout = $0 }
                )
                .frame(maxWidth: .infinity)
                .aspectRatio(resultMedia.previewImage.size.width / max(resultMedia.previewImage.size.height, 1), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .compositingGroup()
                .shadow(color: .black.opacity(0.28), radius: 14, y: 8)

                mediaOverlaySizeControls

                // Mesmo CTA do card de conquista: postar em redes sociais.
                Button {
                    if resultMedia.isVideo {
                        prepareAndShareVideo()
                    } else {
                        prepareAndShareMediaOverlay()
                    }
                } label: {
                    HStack {
                        if isPreparingMediaShare {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "paperplane.fill")
                        }
                        Text(
                            isPreparingMediaShare
                                ? "Preparando mídia..."
                                : "Postar no WhatsApp / Instagram"
                        )
                        .font(.headline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(AppTheme.gradientPrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(isPreparingMediaShare)

                if PulseEntitlement.isPulseVisible {
                    Button {
                        if PulseEntitlement.canUsePulse {
                            Task { await publishResultMediaToPulse() }
                        } else {
                            showPulseTrialExpiredAlert = true
                        }
                    } label: {
                        Label(L10n.Pulse.shareOnPulse, systemImage: "heart.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(AppTheme.accent)
                    .disabled(isPreparingMediaShare)
                }

                Button {
                    Task { await saveResultMediaToGallery() }
                } label: {
                    Label(
                        resultMedia.isVideo ? "Salvar capa na Galeria" : "Salvar foto na Galeria",
                        systemImage: "square.and.arrow.down"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.accent)
                .disabled(isPreparingMediaShare)

                if resultMedia.isVideo {
                    Button {
                        prepareAndShareMediaOverlay()
                    } label: {
                        mediaShareLabel(
                            icon: "photo.badge.arrow.down",
                            title: isPreparingMediaShare ? "Preparando..." : "Postar capa com dados",
                            secondary: true
                        )
                    }
                    .disabled(isPreparingMediaShare)
                }

                Text(L10n.Pulse.shareHintDefault)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                HStack(spacing: 12) {
                    Button {
                        showMediaSourceDialog = true
                    } label: {
                        Label("Trocar mídia", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(AppTheme.accent)

                    Button(role: .destructive) {
                        clearResultMedia()
                    } label: {
                        Label("Remover", systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                }

                sendToConstancyCalendarButton
            } else {
                Button {
                    showMediaSourceDialog = true
                } label: {
                    HStack {
                        Image(systemName: "plus.circle.fill")
                        Text("Adicionar mídia")
                            .font(.headline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        LinearGradient(
                            colors: [AppTheme.accent.opacity(0.85), AppTheme.accentSecondary.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                sendToConstancyCalendarButton

                Text("Câmera, galeria ou vídeo · overlay com duração, km, kcal e HealthFit")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private var sendToConstancyCalendarButton: some View {
        Button {
            sendMediaToConstancyCalendar()
        } label: {
            HStack {
                if isSendingToConstancyCalendar {
                    ProgressView()
                        .tint(AppTheme.accent)
                } else {
                    Image(systemName: liveSessionHasCheckInPhoto ? "calendar.badge.checkmark" : "calendar.badge.plus")
                }
                Text(
                    liveSessionHasCheckInPhoto
                        ? "Atualizar no calendário Constância"
                        : "Enviar para calendário Constância"
                )
                .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .buttonStyle(.bordered)
        .tint(AppTheme.accent)
        .disabled(isSendingToConstancyCalendar || isPreparingMediaShare)
        .accessibilityHint("Salva a foto deste treino no card Constância do perfil e do dashboard.")
    }

    private var mediaOverlaySizeControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Label("Dados na foto", systemImage: "textformat.size")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                Button {
                    var next = resultMediaOverlayLayout
                    next.bumpScale(-WorkoutResultMediaOverlayLayout.scaleStep)
                    resultMediaOverlayLayout = next
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(resultMediaOverlayLayout.canDecreaseScale ? AppTheme.accent : AppTheme.textSecondary.opacity(0.45))
                }
                .buttonStyle(.plain)
                .disabled(!resultMediaOverlayLayout.canDecreaseScale)
                .accessibilityLabel("Diminuir dados do treino")

                Text("\(Int((resultMediaOverlayLayout.scale * 100).rounded()))%")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(minWidth: 40)

                Button {
                    var next = resultMediaOverlayLayout
                    next.bumpScale(WorkoutResultMediaOverlayLayout.scaleStep)
                    resultMediaOverlayLayout = next
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(resultMediaOverlayLayout.canIncreaseScale ? AppTheme.accent : AppTheme.textSecondary.opacity(0.45))
                }
                .buttonStyle(.plain)
                .disabled(!resultMediaOverlayLayout.canIncreaseScale)
                .accessibilityLabel("Aumentar dados do treino")

                Button {
                    resultMediaOverlayLayout = .default
                } label: {
                    Image(systemName: "arrow.counterclockwise.circle")
                        .font(.title2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Resetar posição e tamanho")
            }

            Text("− diminui os dados do treino/cardio · arraste para mover na foto")
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(.vertical, 4)
    }

    private func mediaShareLabel(icon: String, title: String, secondary: Bool = false) -> some View {
        HStack {
            if isPreparingMediaShare {
                ProgressView()
                    .tint(secondary ? AppTheme.accent : .white)
            } else {
                Image(systemName: icon)
            }
            Text(title)
                .font(.headline)
        }
        .foregroundStyle(secondary ? AppTheme.accent : .white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(
            secondary
                ? AnyShapeStyle(AppTheme.cardBackground)
                : AnyShapeStyle(AppTheme.gradientPrimary)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(secondary ? AppTheme.accent.opacity(0.5) : .clear, lineWidth: 1)
        )
    }

    private func applyPickedVideo(url: URL) {
        Task {
            if let poster = await WorkoutResultMediaOverlayRenderer.posterFrame(fromVideoURL: url) {
                let ready = displayReadyPhoto(poster)
                resultMedia = .video(url: url, poster: ready)
                resultMediaOverlayLayout = .default
                persistCheckInPhoto(poster)
            } else {
                mediaLoadFailed = true
            }
        }
    }

    private func persistCheckInPhoto(_ image: UIImage) {
        let ok = workoutStore.attachCheckInPhoto(sessionId: session.id, image: image)
        constancyCalendarFeedback = ok ? nil : "Não foi possível salvar no calendário Constância."
    }

    private func dismissMediaPickersForBackground() {
        // Invalida present atrasado ANTES de fechar o dialog — senão o onChange agenda PHPicker
        // e o resume fica com modal UIKit preto por cima do resumo.
        mediaPresentGeneration &+= 1
        pendingMediaSource = nil
        showMediaSourceDialog = false
        showShareSheet = false
        showRouteFlyover = false
        showReportPDFShare = false
        showSavePhotoToGalleryPrompt = false
        showGallerySaveAlert = false
        MediaPickerPresentationCleanup.dismissOrphanedPickers()
    }

    private func suspendHeavyUIForBackground() {
        suspendHeavyUI = true
        // Foto já está no disco (check-in); solta UIImage/MapKit da RAM sob Jetsam.
        resultMedia = nil
        shareImage = nil
        pendingGalleryImage = nil
        shareItems = []
        reportPDFURL = nil
    }

    private func resumeHeavyUIAfterForeground() {
        suspendHeavyUI = false
        restoreCheckInPhotoIfNeeded()
    }

    private func restoreCheckInPhotoIfNeeded() {
        guard resultMedia == nil, !suspendHeavyUI else { return }
        let live = workoutStore.sessionHistory.first(where: { $0.id == session.id }) ?? session
        guard let image = WorkoutCheckInPhotoStore.loadThumbnail(
            fileName: live.checkInPhotoFileName,
            maxSide: Self.displayPhotoMaxSide
        ) else { return }
        resultMedia = .photo(image)
    }

    private func displayReadyPhoto(_ image: UIImage) -> UIImage {
        let maxSide = Self.displayPhotoMaxSide
        let longest = max(image.size.width * image.scale, image.size.height * image.scale)
        guard longest > maxSide else { return image }
        let ratio = maxSide / longest
        let size = CGSize(width: image.size.width * image.scale * ratio, height: image.size.height * image.scale * ratio)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func presentRootCameraPicker() {
        RootMediaPickerPresenter.presentCamera { image in
            guard let image else { return }
            let ready = displayReadyPhoto(image)
            resultMedia = .photo(ready)
            resultMediaOverlayLayout = .default
            persistCheckInPhoto(image)
            offerSavePhotoToGallery(image)
        }
    }

    private func presentRootGalleryPicker() {
        RootMediaPickerPresenter.presentPhotoLibrary { image in
            guard let image else { return }
            let ready = displayReadyPhoto(image)
            resultMedia = .photo(ready)
            resultMediaOverlayLayout = .default
            persistCheckInPhoto(image)
            offerSavePhotoToGallery(image)
        }
    }

    private func presentRootVideoGalleryPicker() {
        RootMediaPickerPresenter.presentVideoLibrary { url in
            guard let url else {
                mediaLoadFailed = true
                return
            }
            applyPickedVideo(url: url)
        }
    }

    private func presentRootVideoCameraPicker() {
        RootMediaPickerPresenter.presentVideoCamera { url in
            guard let url else {
                mediaLoadFailed = true
                return
            }
            applyPickedVideo(url: url)
        }
    }

    /// Envia a mídia atual (com overlay) ao calendário Constância; se ainda não houver mídia, abre o seletor.
    private func sendMediaToConstancyCalendar() {
        guard let resultMedia else {
            showMediaSourceDialog = true
            return
        }
        isSendingToConstancyCalendar = true
        constancyCalendarFeedback = nil
        defer { isSendingToConstancyCalendar = false }

        let composed = WorkoutResultMediaOverlayRenderer.renderComposedImage(
            image: resultMedia.previewImage,
            session: session,
            isCardioSession: isCardioSession || session.isOutdoorGPSCardio,
            showVideoBadge: resultMedia.isVideo,
            layout: resultMediaOverlayLayout
        ) ?? resultMedia.previewImage

        let ok = workoutStore.attachCheckInPhoto(sessionId: session.id, image: composed)
        constancyCalendarFeedback = ok ? nil : "Não foi possível salvar no calendário Constância."
    }

    private func clearResultMedia() {
        if case .video(let url, _) = resultMedia {
            try? FileManager.default.removeItem(at: url)
        }
        resultMedia = nil
        resultMediaOverlayLayout = .default
    }

    @MainActor
    private func prepareAndShareMediaOverlay() {
        guard let resultMedia else { return }
        isPreparingMediaShare = true
        let image = WorkoutResultMediaOverlayRenderer.renderComposedImage(
            image: resultMedia.previewImage,
            session: session,
            isCardioSession: isCardioSession || session.isOutdoorGPSCardio,
            showVideoBadge: resultMedia.isVideo,
            layout: resultMediaOverlayLayout
        )
        let caption = WorkoutResultMediaOverlayRenderer.shareCaption(
            session: session,
            athleteName: athleteDisplayName
        )
        isPreparingMediaShare = false
        guard let image else { return }
        shareItems = [image, caption]
        showShareSheet = true
    }

    @MainActor
    private func prepareAndShareVideo() {
        guard case .video(let url, _) = resultMedia else { return }
        isPreparingMediaShare = true
        let caption = WorkoutResultMediaOverlayRenderer.videoShareCaption(
            session: session,
            athleteName: athleteDisplayName
        )
        isPreparingMediaShare = false
        shareItems = [url, caption]
        showShareSheet = true
    }

    @MainActor
    private func prepareAndShareCard() {
        isPreparingShare = true
        let image = WorkoutShareCardRenderer.renderImage(
            session: session,
            athleteName: athleteDisplayName,
            motivationLine: shareMotivation,
            recentSessions: workoutStore.sessionHistory,
            profileImage: authService.profileImage
        )
        let caption = WorkoutShareCardRenderer.shareCaption(
            session: session,
            athleteName: athleteDisplayName
        )
        isPreparingShare = false

        guard let image else { return }
        shareImage = image
        shareCardStore.updatePreviewImage(
            image,
            slot: session.isDuoTeamSession ? .duoTeam : .individual
        )
        shareItems = [image, caption]
        showShareSheet = true
    }

    @MainActor
    private func shareRouteMapImage() async {
        guard session.routePoints.count >= 2 else { return }
        isPreparingMapShare = true
        defer { isPreparingMapShare = false }
        guard let image = await WorkoutRouteMapRenderer.renderImage(
            session: session,
            style: shareMapStyle
        ) else { return }
        let caption = "Mapa \(shareMapStyle.title) · \(session.completedModalityTitle) · HealthFit"
        shareItems = [image, caption]
        showShareSheet = true
    }

    @MainActor
    private func saveRouteMapToGallery() async {
        guard session.routePoints.count >= 2 else { return }
        isPreparingMapShare = true
        defer { isPreparingMapShare = false }
        guard let image = await WorkoutRouteMapRenderer.renderImage(
            session: session,
            style: shareMapStyle
        ) else { return }
        do {
            try await PhotoLibrarySaver.saveImage(image)
            gallerySaveAlertTitle = "Salvo em Fotos"
            gallerySaveAlertMessage = "O mapa \(shareMapStyle.title) foi salvo na sua Galeria."
        } catch {
            gallerySaveAlertTitle = "Não foi possível salvar"
            gallerySaveAlertMessage = error.localizedDescription
        }
        showGallerySaveAlert = true
    }

    @MainActor
    private func publishRouteMapToPulse() async {
        guard PulseExperimental.isUIEnabled, session.routePoints.count >= 2 else { return }
        isPreparingMapShare = true
        defer { isPreparingMapShare = false }
        guard let image = await WorkoutRouteMapRenderer.renderImage(
            session: session,
            style: shareMapStyle
        ) else {
            pulsePublishMessage = L10n.Pulse.prepareImageFailed
            showPulsePublishAlert = true
            return
        }
        let community = PulseCommunity.fromWorkoutTitle(session.completedModalityTitle)
        let duration = Int((session.endedAt ?? Date()).timeIntervalSince(session.startedAt))
        let meta = PulseWorkoutMeta(
            modality: session.completedModalityTitle,
            durationSeconds: max(0, duration),
            intensity: session.perceivedEffort.map { min(max($0, 1), 10) },
            duoTeamName: session.duoTeamName
        )
        let caption = "Mapa \(shareMapStyle.title) · \(session.completedModalityTitle)"
        do {
            _ = try PulseLocalStore.shared.addPhotoPost(
                authorId: authService.currentUser?.id ?? "local",
                authorName: athleteDisplayName,
                authorCountryCode: authService.currentUser?.countryCode ?? "BR",
                caption: caption,
                image: image,
                community: community,
                workoutMeta: meta,
                authorAvatar: authService.profileImage
            )
            pulsePublishMessage = L10n.Pulse.photoPublished
        } catch {
            pulsePublishMessage = error.localizedDescription
        }
        showPulsePublishAlert = true
    }

    @MainActor
    private func publishSessionToPulse() {
        guard PulseExperimental.isUIEnabled else { return }
        let slot: WorkoutShareCardSlot = session.isDuoTeamSession ? .duoTeam : .individual
        let image = shareCardStore.previewImage(for: slot) ?? WorkoutShareCardRenderer.renderImage(
            session: session,
            athleteName: athleteDisplayName,
            motivationLine: shareMotivation,
            recentSessions: workoutStore.sessionHistory,
            profileImage: authService.profileImage
        )
        let card = shareCardStore.card(for: slot) ?? LastWorkoutShareCard(
            sessionId: session.id,
            workoutSheetId: session.workoutSheetId,
            workoutTitle: session.workoutTitle,
            startedAt: session.startedAt,
            endedAt: session.endedAt ?? Date(),
            athleteName: athleteDisplayName,
            motivationLine: shareMotivation,
            caloriesBurned: session.caloriesBurned,
            completedExercises: session.completedExercises,
            totalExercises: session.totalExercises,
            averageHeartRate: session.averageHeartRate,
            endedEarly: session.endedEarly,
            autoEndedByInactivity: session.autoEndedByInactivity,
            savedAt: Date(),
            completedDistanceKm: session.completedDistanceKm,
            averagePaceSecondsPerKm: session.averagePaceSecondsPerKm,
            stepCount: session.stepCount,
            routePoints: session.routePoints,
            duoTeamId: session.duoTeamId,
            duoTeamName: session.duoTeamName
        )
        let community: PulseCommunity = PulseCommunity.fromWorkoutTitle(session.completedModalityTitle)
        do {
            try PulseLocalStore.shared.publishWorkoutCard(
                authorId: authService.currentUser?.id ?? "local",
                authorName: athleteDisplayName,
                authorCountryCode: authService.currentUser?.countryCode ?? "BR",
                card: card,
                preview: image,
                community: community,
                intensity: session.perceivedEffort,
                caption: nil
            )
            pulsePublishMessage = L10n.Pulse.workoutPublished
        } catch {
            pulsePublishMessage = error.localizedDescription
        }
        showPulsePublishAlert = true
    }

    @MainActor
    private func publishResultMediaToPulse() async {
        guard PulseExperimental.isUIEnabled, let resultMedia else { return }
        isPreparingMediaShare = true
        defer { isPreparingMediaShare = false }

        let community = PulseCommunity.fromWorkoutTitle(session.completedModalityTitle)
        let duration = Int((session.endedAt ?? Date()).timeIntervalSince(session.startedAt))
        let meta = PulseWorkoutMeta(
            modality: session.completedModalityTitle,
            durationSeconds: max(0, duration),
            intensity: session.perceivedEffort.map { min(max($0, 1), 10) },
            duoTeamName: session.duoTeamName
        )
        let caption = WorkoutResultMediaOverlayRenderer.shareCaption(
            session: session,
            athleteName: athleteDisplayName
        )
        let authorId = authService.currentUser?.id ?? "local"
        let authorName = athleteDisplayName
        let country = authService.currentUser?.countryCode ?? "BR"

        do {
            if case .video(let url, _) = resultMedia, PulseExperimental.isVideoPostsEnabledInBuild {
                do {
                    _ = try await PulseLocalStore.shared.addVideoPost(
                        authorId: authorId,
                        authorName: authorName,
                        authorCountryCode: country,
                        caption: caption,
                        sourceURL: url,
                        community: community,
                        workoutMeta: meta,
                        authorAvatar: authService.profileImage
                    )
                    pulsePublishMessage = L10n.Pulse.videoPublished
                    showPulsePublishAlert = true
                    return
                } catch PulseStoreError.videoTooLong, PulseStoreError.videoDisabled {
                    // Continua com a capa composta abaixo.
                }
            }

            // Foto, ou capa do vídeo (Release / vídeo longo).
            guard let composed = WorkoutResultMediaOverlayRenderer.renderComposedImage(
                image: resultMedia.previewImage,
                session: session,
                isCardioSession: isCardioSession || session.isOutdoorGPSCardio,
                showVideoBadge: false,
                layout: resultMediaOverlayLayout
            ) else {
                pulsePublishMessage = L10n.Pulse.prepareImageFailed
                showPulsePublishAlert = true
                return
            }
            _ = try PulseLocalStore.shared.addPhotoPost(
                authorId: authorId,
                authorName: authorName,
                authorCountryCode: country,
                caption: caption,
                image: composed,
                community: community,
                workoutMeta: meta,
                authorAvatar: authService.profileImage
            )
            pulsePublishMessage = resultMedia.isVideo
                ? L10n.Pulse.coverPublished
                : L10n.Pulse.photoPublished
        } catch {
            pulsePublishMessage = error.localizedDescription
        }
        showPulsePublishAlert = true
    }

    private func offerSavePhotoToGallery(_ image: UIImage) {
        pendingGalleryImage = image
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            showSavePhotoToGalleryPrompt = true
        }
    }

    private func savePendingPhotoToGallery() async {
        guard let image = pendingGalleryImage else { return }
        pendingGalleryImage = nil
        do {
            try await PhotoLibrarySaver.saveImage(image)
            gallerySaveAlertTitle = "Salvo em Fotos"
            gallerySaveAlertMessage = "A foto foi salva na sua Galeria."
        } catch {
            gallerySaveAlertTitle = "Não foi possível salvar"
            gallerySaveAlertMessage = error.localizedDescription
        }
        showGallerySaveAlert = true
    }

    @MainActor
    private func saveShareCardToGallery() async {
        isPreparingShare = true
        defer { isPreparingShare = false }
        let image = shareImage ?? WorkoutShareCardRenderer.renderImage(
            session: session,
            athleteName: athleteDisplayName,
            motivationLine: shareMotivation,
            recentSessions: workoutStore.sessionHistory,
            profileImage: authService.profileImage
        )
        guard let image else {
            gallerySaveAlertTitle = "Não foi possível salvar"
            gallerySaveAlertMessage = "A imagem do card não está disponível."
            showGallerySaveAlert = true
            return
        }
        shareImage = image
        shareCardStore.updatePreviewImage(
            image,
            slot: session.isDuoTeamSession ? .duoTeam : .individual
        )
        do {
            try await PhotoLibrarySaver.saveImage(image)
            gallerySaveAlertTitle = "Salvo em Fotos"
            gallerySaveAlertMessage = "O card de postagem foi salvo na sua Galeria."
        } catch {
            gallerySaveAlertTitle = "Não foi possível salvar"
            gallerySaveAlertMessage = error.localizedDescription
        }
        showGallerySaveAlert = true
    }

    @MainActor
    private func saveResultMediaToGallery() async {
        guard let resultMedia else { return }
        isPreparingMediaShare = true
        defer { isPreparingMediaShare = false }
        let composed = WorkoutResultMediaOverlayRenderer.renderComposedImage(
            image: resultMedia.previewImage,
            session: session,
            isCardioSession: isCardioSession || session.isOutdoorGPSCardio,
            showVideoBadge: resultMedia.isVideo,
            layout: resultMediaOverlayLayout
        )
        guard let composed else {
            gallerySaveAlertTitle = "Não foi possível salvar"
            gallerySaveAlertMessage = "A mídia com dados do treino não está disponível."
            showGallerySaveAlert = true
            return
        }
        do {
            try await PhotoLibrarySaver.saveImage(composed)
            gallerySaveAlertTitle = "Salvo em Fotos"
            gallerySaveAlertMessage = "A mídia do treino foi salva na sua Galeria."
        } catch {
            gallerySaveAlertTitle = "Não foi possível salvar"
            gallerySaveAlertMessage = error.localizedDescription
        }
        showGallerySaveAlert = true
    }

    private func exportWorkoutPDF() {
        guard !isGeneratingReportPDF else { return }
        guard let athlete = authService.currentUser else {
            pdfExportFailed = true
            return
        }
        isGeneratingReportPDF = true
        let sessionSnapshot = session
        let history = workoutStore.sessionHistory
        Task { @MainActor in
            // Libera o toque e mostra o ProgressView antes do trabalho pesado.
            try? await Task.sleep(nanoseconds: 80_000_000)
            let routeMap: UIImage? = WorkoutReportBuilder.hasRouteMapForEmail(sessionSnapshot)
                ? WorkoutRouteMapRenderer.renderFlatImage(session: sessionSnapshot, width: 1024, height: 640)
                : nil
            let url = WorkoutSessionPDFBuilder.makePDF(
                session: sessionSnapshot,
                athlete: athlete,
                allSessions: history,
                routeMap: routeMap
            )
            isGeneratingReportPDF = false
            guard let url else {
                pdfExportFailed = true
                return
            }
            reportPDFURL = url
            showReportPDFShare = true
        }
    }

    @ViewBuilder
    private var emailSection: some View {
        VStack(spacing: 12) {
            Button {
                exportWorkoutPDF()
            } label: {
                HStack {
                    if isGeneratingReportPDF {
                        ProgressView()
                            .tint(AppTheme.accent)
                    }
                    Label(
                        isGeneratingReportPDF ? "Gerando PDF…" : "Gerar PDF do relatório",
                        systemImage: "doc.richtext"
                    )
                    .font(.headline)
                    .foregroundStyle(AppTheme.accent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(AppTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isGeneratingReportPDF)
            .opacity(isGeneratingReportPDF ? 0.7 : 1)

            // Sempre visível abaixo do PDF — envia se houver e-mail, senão orienta o cadastro.
            Button {
                if let user = authService.currentUser, user.hasPersonalTrainer {
                    sendReportToTrainer(user: user)
                } else {
                    showMissingTrainerEmailAlert = true
                }
            } label: {
                Label(
                    buttonLabel,
                    systemImage: emailWasSent ? "checkmark.circle.fill" : "envelope.fill"
                )
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(emailWasSent ? Color.green : AppTheme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(mailDraft != nil || emailWasSent || isGeneratingReportPDF)

            if emailWasSent {
                Label("E-mail enviado", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.green)
            }

            if let user = authService.currentUser, user.hasPersonalTrainer {
                MailAccountRequiredNotice(audience: .trainer)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !user.personalTrainerName.isEmpty {
                    Text("Para: \(user.personalTrainerName) · \(user.personalTrainerEmail)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                } else {
                    Text("Para: \(user.personalTrainerEmail)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }

                Text("Gera o relatório do treino e abre o e-mail para o personal com o mapa anexado (quando houver).")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else if let user = authService.currentUser,
                      user.hasPersonalTrainerOnProfile || user.usesPersonalTrainer {
                Text("Personal: \(user.personalTrainerName.isEmpty ? "cadastrado no perfil" : user.personalTrainerName). Falta o e-mail em Perfil para enviar o relatório.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else {
                Text("Cadastre o personal e o e-mail em Perfil para enviar o relatório automaticamente.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var finishButton: some View {
        Button {
            // Fechar encerra o fluxo; se houver callback de lista, volta aos treinos.
            if let onReturnToWorkoutList {
                onReturnToWorkoutList()
            } else {
                onFinish()
            }
        } label: {
            Text("Fechar")
                .font(.headline)
                .foregroundStyle(AppTheme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(AppTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    /// Avaliação de intensidade/esforço (estilo Apple Fitness).
    private var perceivedEffortSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Como foi a intensidade?")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)

            Text("Toque de 1 (muito fácil) a 10 (máximo)")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)

            HStack(spacing: 6) {
                ForEach(1...10, id: \.self) { value in
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                            selectedEffort = value
                        }
                        workoutStore.updatePerceivedEffort(sessionId: session.id, effort: value)
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Text("\(value)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(selectedEffort == value ? Color.black : AppTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(selectedEffort == value ? effortColor(for: value) : AppTheme.cardBackground)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            effortIntensityBarChart

            HStack {
                Text("Fácil")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                if let selectedEffort, let label = effortLabel(for: selectedEffort) {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(effortColor(for: selectedEffort))
                }
                Spacer()
                Text("Difícil")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .padding(16)
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    /// Barras 1…10; preenche até a intensidade escolhida. Toque na barra ou no número.
    private var effortIntensityBarChart: some View {
        let selected = selectedEffort ?? 0
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(1...10, id: \.self) { value in
                let isFilled = selected > 0 && value <= selected
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                        selectedEffort = value
                    }
                    workoutStore.updatePerceivedEffort(sessionId: session.id, effort: value)
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isFilled ? effortColor(for: selected) : AppTheme.background.opacity(0.85))
                        .frame(maxWidth: .infinity)
                        .frame(height: 18 + CGFloat(value) * 7)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(
                                    value == selected ? Color.white.opacity(0.35) : Color.clear,
                                    lineWidth: 1.5
                                )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(value)")
            }
        }
        .frame(height: 96)
        .padding(.top, 4)
        .accessibilityLabel(
            selected > 0
                ? "Intensidade \(selected) de 10"
                : "Selecione a intensidade"
        )
    }

    private func effortColor(for value: Int) -> Color {
        switch value {
        case 1...3: return AppTheme.accent
        case 4...6: return AppTheme.accentSecondary
        case 7...8: return .orange
        default: return .red
        }
    }

    private func effortLabel(for value: Int) -> String? {
        switch value {
        case 1...2: return "Muito fácil"
        case 3...4: return "Fácil"
        case 5...6: return "Moderado"
        case 7...8: return "Difícil"
        case 9...10: return "Máximo"
        default: return nil
        }
    }

    private var buttonLabel: String {
        if emailWasSent { return "E-mail enviado" }
        if mailDraft != nil { return "Abrindo e-mail..." }
        return "Gerar relatório e enviar ao personal"
    }

    private func focusShareCard() {
        scrollToShareToken += 1
    }

    private func presentAlertForPendingMailResult() {
        guard let result = pendingMailResult else {
            // Sheet fechou sem resultado (ex.: swipe) — segue para o card.
            focusShareCard()
            return
        }
        pendingMailResult = nil

        switch result {
        case .sent:
            emailWasSent = true
            markTrainerReportSent()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                showEmailSentAlert = true
            }
        case .failed:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                showEmailFailedAlert = true
            }
        case .cancelled, .saved:
            // Mesmo cancelando o e-mail, mostra o card de compartilhar.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                focusShareCard()
            }
        @unknown default:
            focusShareCard()
        }
    }

    @MainActor
    private func sendReportToTrainer(user: UserProfile) {
        let recipient = user.personalTrainerEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipient.isEmpty else {
            showMailUnavailableAlert = true
            return
        }

        let subject = WorkoutReportBuilder.emailSubject(session: session, athleteName: user.name)
        // PNG do mapa: embutido no HTML + anexo de backup (clientes que bloqueiam data URI).
        let mapAttachment = MailComposeView.canSendMail
            ? WorkoutRouteMapRenderer.mailAttachment(for: session)
            : nil
        let mapPNGData = mapAttachment?.data
        let mapIncluded = mapPNGData != nil

        if MailComposeView.canSendMail {
            let htmlBody = WorkoutReportBuilder.emailHTMLBody(
                session: session,
                athlete: user,
                allSessions: workoutStore.sessionHistory,
                routeMapAttachmentIncluded: mapIncluded,
                routeMapPNGData: mapPNGData
            )
            pendingMailResult = nil
            mailDraft = TrainerMailDraft(
                recipients: [recipient],
                subject: subject,
                body: htmlBody,
                isHTML: true,
                attachments: mapAttachment.map { [$0] } ?? []
            )
        } else {
            // Fallback: mailto (corpo curto) ou share sheet (arquivo .txt) se Mail não estiver configurado.
            let plainBody = WorkoutReportBuilder.emailBody(
                session: session,
                athlete: user,
                allSessions: workoutStore.sessionHistory,
                routeMapAttachmentIncluded: false
            )
            if let url = MailComposeView.mailtoURL(
                recipients: [recipient],
                subject: subject,
                body: plainBody
            ) {
                UIApplication.shared.open(url) { accepted in
                    if accepted {
                        markTrainerReportSent()
                        emailWasSent = true
                        // mailto não confirma envio; segue para o card.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            focusShareCard()
                        }
                    } else {
                        shareReportAsFile(subject: subject, body: plainBody, to: recipient)
                    }
                }
            } else {
                shareReportAsFile(subject: subject, body: plainBody, to: recipient)
            }
        }
    }

    private func shareReportAsFile(subject: String, body: String, to recipient: String) {
        let enriched = """
        Para: \(recipient)

        \(body)
        """
        if let fileURL = MailComposeView.writeShareableReportFile(
            subject: subject,
            body: enriched,
            fileNamePrefix: "HealthFit-Treino"
        ) {
            shareItems = [fileURL]
            showShareSheet = true
            markTrainerReportSent()
            emailWasSent = true
        } else {
            showMailUnavailableAlert = true
        }
    }

    private func markTrainerReportSent() {
        guard var profile = authService.currentUser else { return }
        profile.lastTrainerReportSentAt = .now
        profile.updatedAt = .now
        authService.updateProfile(profile)
    }

    private var earlyEndCount: Int {
        let history = workoutStore.sessionHistory
        if history.contains(where: { $0.id == session.id }) {
            return WorkoutReportBuilder.earlyEndCount(from: history)
        }
        return WorkoutReportBuilder.earlyEndCount(from: [session] + history)
    }

    private var earlyEndSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: session.autoEndedByInactivity
                      ? "clock.badge.exclamationmark.fill"
                      : "exclamationmark.triangle.fill")
                    .foregroundStyle(session.autoEndedByInactivity ? .orange : .red)
                Text(session.autoEndedByInactivity
                     ? "Esqueceu de finalizar o treino"
                     : "Encerrado antecipadamente")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
            }

            if session.autoEndedByInactivity {
                Text("Poxa… o treino ficou aberto por mais de 2h30. Eu encerrei por segurança — não se preocupe, estou aqui pra te ajudar no próximo.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            if let justification = session.earlyEndJustification?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !justification.isEmpty {
                Text(justification)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Text("Total de encerramentos antecipados: \(earlyEndCount) vez(es)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((session.autoEndedByInactivity ? Color.orange : Color.red).opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private var summaryHeader: some View {
        VStack(spacing: 12) {
            Image(systemName: session.presentsAsIncompleteOnShareCard
                  ? "exclamationmark.circle.fill"
                  : "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(session.presentsAsIncompleteOnShareCard ? Color.red : AppTheme.accent)

            Text(session.workoutTitle)
                .font(.title2.bold())
                .foregroundStyle(AppTheme.textPrimary)
                .multilineTextAlignment(.center)

            if session.presentsAsIncompleteOnShareCard {
                if session.autoEndedByInactivity {
                    Text("Encerrado automaticamente — você esqueceu de finalizar (mais de 2h30)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                } else if session.endedEarly {
                    Text("Treino encerrado sem conclusão completa")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            } else if session.endedEarly || session.autoEndedByInactivity {
                Text("Você concluiu \(session.completedExercises) exercícios — sessão para postar!")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 20) {
                SummaryStat(
                    value: DurationFormatting.format(seconds: Int(session.duration)),
                    label: "Duração total",
                    icon: "clock.fill"
                )
                if isCardioSession {
                    if session.caloriesBurned > 0 {
                        SummaryStat(
                            value: "\(Int(session.caloriesBurned))",
                            label: "kcal",
                            icon: "flame.fill"
                        )
                    }
                    if session.averageHeartRate > 0 {
                        SummaryStat(
                            value: String(format: "%.0f", session.averageHeartRate),
                            label: "BPM",
                            icon: "heart.fill"
                        )
                    }
                } else {
                    SummaryStat(
                        value: "\(session.completedExercises)/\(session.totalExercises)",
                        label: "Exercícios",
                        icon: "list.bullet"
                    )
                    if session.caloriesBurned > 0 {
                        SummaryStat(
                            value: "\(Int(session.caloriesBurned))",
                            label: "kcal",
                            icon: "flame.fill"
                        )
                    }
                }
            }

            if isCardioSession, session.pausedDurationSeconds > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "pause.circle.fill")
                        .foregroundStyle(Color(red: 0.35, green: 0.58, blue: 1.0))
                    Text("Pausa: \(DurationFormatting.format(seconds: session.pausedDurationSeconds))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text("Ativo: \(DurationFormatting.format(seconds: session.activeDurationSeconds))")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    @ViewBuilder
    private var calorieGoalResultSection: some View {
        if let target = session.targetCalories, target > 0 {
            let burned = Int(session.caloriesBurned)
            let exceeded = burned >= target
            let superation = burned - target

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: exceeded ? "flame.circle.fill" : "target")
                        .foregroundStyle(exceeded ? .orange : AppTheme.accentSecondary)
                    Text("Meta de calorias")
                        .font(.headline)
                }

                HStack {
                    Text("\(burned) / \(target) kcal")
                        .font(.title3.bold())
                        .foregroundStyle(exceeded ? .orange : AppTheme.textPrimary)
                    Spacer()
                    Text(exceeded ? "Atingida" : "Parcial")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(exceeded ? .green : AppTheme.textSecondary)
                }

                ProgressView(value: min(Double(burned) / Double(target), 1.0))
                    .tint(exceeded ? .orange : AppTheme.accentSecondary)

                if superation > 0 {
                    Text(MotivationMessages.cardioCalorieExceededMessage(
                        currentCalories: burned,
                        targetCalories: target
                    ))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .foregroundStyle(AppTheme.textPrimary)
            .padding()
            .background(AppTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
        }
    }

    @ViewBuilder
    private var marathonPerformanceSection: some View {
        if let report = marathonReport {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "figure.run.circle.fill")
                        .foregroundStyle(AppTheme.accent)
                    Text("Performance Maratona")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                }

                HStack(spacing: 16) {
                    SummaryStat(
                        value: String(format: "%.2f km", report.distanceKm),
                        label: "Percorridos",
                        icon: "map.fill"
                    )
                    SummaryStat(
                        value: report.formattedTime,
                        label: "Tempo",
                        icon: "clock.fill"
                    )
                    SummaryStat(
                        value: report.formattedPace.replacingOccurrences(of: " /km", with: ""),
                        label: "Ritmo",
                        icon: "speedometer"
                    )
                }

                Divider().background(Color.white.opacity(0.1))

                HStack {
                    Label("Meta \(String(format: "%.0f", report.targetDistanceKm)) km", systemImage: "target")
                    Spacer()
                    Text(report.goalReached ? "Atingida" : "Parcial")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(report.goalReached ? .green : AppTheme.accentSecondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Projeções com este ritmo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    HStack {
                        Label("Meia (21,1 km)", systemImage: "flag.checkered")
                        Spacer()
                        Text(report.formattedHalfMarathonProjection)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                    }
                    HStack {
                        Label("Maratona (42,2 km)", systemImage: "trophy.fill")
                        Spacer()
                        Text(report.formattedMarathonProjection)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                    }
                }

                HStack {
                    Label("Volume semanal", systemImage: "calendar")
                    Spacer()
                    Text(String(format: "%.1f km", report.weeklyRunningKm))
                        .font(.subheadline.weight(.semibold))
                }

                if let previous = report.previousBestSeconds, let delta = report.improvementSeconds {
                    HStack {
                        Label("Melhor marca anterior", systemImage: "medal.fill")
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(PaceFormatting.formatDuration(seconds: previous))
                                .font(.subheadline.weight(.semibold))
                            if delta < 0 {
                                Text("Novo recorde! −\(abs(delta / 60)) min")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.green)
                            } else if delta > 0 {
                                Text("+\(delta / 60) min vs recorde")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            } else {
                                Text("Empate com recorde")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.accentSecondary)
                            }
                        }
                    }
                }

                Text(report.readinessMessage)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.top, 4)

                if !report.coachingTips.isEmpty {
                    Divider().background(Color.white.opacity(0.1))
                    Text("Orientações")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    ForEach(report.coachingTips, id: \.self) { tip in
                        Label(tip, systemImage: "lightbulb.fill")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                }
            }
            .foregroundStyle(AppTheme.textPrimary)
            .padding()
            .background(AppTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
        }
    }

    private func surfKitePerformanceSection(report: SurfKiteComparisonReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: report.session.waterSport?.isKitesurf == true
                      ? CardioExercise.kitesurfSystemImage
                      : CardioExercise.surfSystemImage)
                    .foregroundStyle(AppTheme.accent)
                Text(report.session.waterSport?.isKitesurf == true ? "Performance Kitesurf" : "Performance Surf")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
            }

            HStack(spacing: 12) {
                SummaryStat(
                    value: "\(report.jumpCount)",
                    label: "Saltos",
                    icon: "arrow.up.to.line"
                )
                SummaryStat(
                    value: String(format: "%.1f m", report.maxJumpMeters),
                    label: "Maior",
                    icon: "arrow.up.circle"
                )
                SummaryStat(
                    value: String(format: "%.1f g", report.maxAccelerationG),
                    label: "Pico g",
                    icon: "waveform.path.ecg"
                )
            }

            if report.distanceKm > 0 {
                Label(String(format: "%.2f km de percurso GPS", report.distanceKm), systemImage: "map")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if let spot = report.spotName {
                Label("SPOT: \(spot)", systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if let wind = report.windSummary {
                Label("Vento: \(wind)", systemImage: "wind")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if let tide = report.tideSummary {
                Label("Maré: \(tide)", systemImage: "water.waves")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if let mode = report.ridingModeLabel {
                Text("Modo: \(mode)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if let board = report.boardLabel {
                Text("Prancha: \(board)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if let eq = report.equipmentLabel {
                Text("Kite: \(eq)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            if let prev = report.previousBestJumpMeters, prev > 0 {
                HStack {
                    Label("Recorde anterior", systemImage: "medal.fill")
                    Spacer()
                    Text(String(format: "%.2f m", prev))
                        .font(.subheadline.weight(.semibold))
                }
                if let delta = report.jumpDeltaVsBest {
                    if delta > 0 {
                        Text(String(format: "Novo recorde de salto! +%.2f m", delta))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.green)
                    } else if delta < 0 {
                        Text(String(format: "%.2f m vs recorde", delta))
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }

            Text("Comparado com \(report.sessionsCompared) sessão(ões) na modalidade")
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)

            Button {
                Task { await shareSurfKitePDF(report: report) }
            } label: {
                HStack {
                    if isGeneratingReportPDF { ProgressView().tint(.white) }
                    Label(
                        isGeneratingReportPDF ? "Gerando PDF…" : "Exportar PDF Surf / Kite",
                        systemImage: "doc.richtext"
                    )
                    .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accentSecondary)
            .disabled(isGeneratingReportPDF)
        }
        .foregroundStyle(AppTheme.textPrimary)
        .padding()
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private func tennisPerformanceSection(_ t: TennisSessionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: CardioExercise.tennisSystemImage)
                    .foregroundStyle(AppTheme.accent)
                Text("Performance Tênis")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(t.sessionType.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(t.surface.color)
            }

            HStack(spacing: 12) {
                SummaryStat(
                    value: "\(t.setsWon)–\(t.setsLost)",
                    label: "Sets",
                    icon: "trophy.fill"
                )
                SummaryStat(
                    value: "\(t.gamesWon)–\(t.gamesLost)",
                    label: "Games",
                    icon: "sportscourt.fill"
                )
                SummaryStat(
                    value: "\(t.burstCount)",
                    label: "Picos",
                    icon: "bolt.fill"
                )
            }

            HStack(spacing: 12) {
                SummaryStat(
                    value: String(format: "%.0f%%", t.highZonePercent),
                    label: "Zona alta",
                    icon: "heart.fill"
                )
                SummaryStat(
                    value: String(format: "%.0f", t.loadScore),
                    label: "Carga",
                    icon: t.loadBand.icon
                )
                SummaryStat(
                    value: t.peakHeartRate > 0 ? "\(Int(t.peakHeartRate))" : "—",
                    label: "Pico BPM",
                    icon: "waveform.path.ecg"
                )
            }

            Label(
                "\(t.matchFormat.rawValue) · \(t.surface.rawValue) · \(t.loadBand.rawValue)",
                systemImage: t.surface.icon
            )
            .font(.caption)
            .foregroundStyle(AppTheme.textSecondary)

            if t.courtCoverageKm > 0.01 {
                Text(String(format: "Cobertura GPS na quadra: %.2f km · %d células no heatmap", t.courtCoverageKm, t.heatmapPoints.count))
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            if !t.recoveryTips.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recuperação")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    ForEach(Array(t.recoveryTips.prefix(3).enumerated()), id: \.offset) { _, tip in
                        Text("• \(tip)")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .foregroundStyle(AppTheme.textPrimary)
        .padding()
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private func rowingPerformanceSection(_ r: RowingSessionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "figure.rower")
                    .foregroundStyle(AppTheme.accent)
                Text("Performance Remo")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(r.boatType.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
            }

            HStack(spacing: 12) {
                SummaryStat(
                    value: RowingMetricsMath.formatSPM(r.averageSPM),
                    label: "SPM méd.",
                    icon: "metronome.fill"
                )
                SummaryStat(
                    value: r.formattedAverageSplit,
                    label: "Split /500 m",
                    icon: "timer"
                )
                SummaryStat(
                    value: "\(r.totalStrokes)",
                    label: "Remadas",
                    icon: "arrow.left.arrow.right"
                )
            }

            HStack(spacing: 12) {
                SummaryStat(
                    value: String(format: "%.1f m", r.metersPerStroke),
                    label: "m/remada",
                    icon: "ruler"
                )
                SummaryStat(
                    value: String(format: "%.0f", r.efficiencyScore),
                    label: "Eficiência",
                    icon: "chart.bar.fill"
                )
                SummaryStat(
                    value: String(format: "%.0f%%", r.asymmetryPercent),
                    label: "Assimetria",
                    icon: "arrow.left.and.right"
                )
            }

            Label(
                String(
                    format: "Estabilidade %.0f · Equilíbrio %.0f · Esq. %.0f%% / Dir. %.0f%%",
                    r.stabilityScore,
                    r.balanceScore,
                    r.leftSideShare * 100,
                    r.rightSideShare * 100
                ),
                systemImage: "gyroscope"
            )
            .font(.caption)
            .foregroundStyle(AppTheme.textSecondary)

            if r.bestSplitSecondsPer500m != nil {
                Text("Melhor split: \(r.formattedBestSplit) /500 m")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
            }

            Text(r.symmetryInsight)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(AppTheme.textPrimary)
        .padding()
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private func shareSurfKitePDF(report: SurfKiteComparisonReport) async {
        guard !isGeneratingReportPDF else { return }
        isGeneratingReportPDF = true
        defer { isGeneratingReportPDF = false }
        try? await Task.sleep(nanoseconds: 80_000_000)
        let name = athleteDisplayName
        guard let url = SurfKiteReportBuilder.makePDF(report: report, athleteName: name) else {
            pdfExportFailed = true
            return
        }
        shareItems = [url]
        showShareSheet = true
    }

    private var suspendedRouteMapPlaceholder: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Rota GPS", systemImage: "map")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)
            RoundedRectangle(cornerRadius: 14)
                .fill(AppTheme.cardBackground)
                .frame(height: 120)
                .overlay {
                    Text("Mapa pausado em segundo plano")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
        }
    }

    private var suspendedMediaPlaceholder: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Mídia do treino", systemImage: "photo")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)
            RoundedRectangle(cornerRadius: 14)
                .fill(AppTheme.cardBackground)
                .frame(height: 100)
                .overlay {
                    Text("Foto salva — recarrega ao voltar")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
        }
    }

    @ViewBuilder
    private var runRouteSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "map.fill")
                    .foregroundStyle(AppTheme.accent)
                Text({
                    if session.isOutdoorCyclingSession { return "Rota do pedal" }
                    if session.isOutdoorWalkingSession { return "Rota da caminhada" }
                    if session.isWaterSportSession {
                        return session.waterSport?.isKitesurf == true ? "Rota do kitesurf" : "Rota do surf"
                    }
                    return "Rota da corrida"
                }())
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if let steps = session.stepCount {
                    Label("\(steps) passos", systemImage: "figure.walk")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            RunRouteMapView(
                routePoints: session.routePoints,
                userCoordinate: session.routePoints.last?.coordinate ?? waterSpotCoordinate,
                followUser: false,
                showsUserLocation: false,
                height: session.isWaterSportSession || session.isOutdoorGPSCardio ? 300 : 260,
                performanceMetric: session.routePerformanceMetric,
                jumpEvents: session.waterSport?.jumps ?? [],
                allows3DMode: true,
                spotCoordinate: waterSpotCoordinate,
                spotTitle: session.waterSport?.spot?.name,
                prefers3DInitially: session.routePoints.count >= 2,
                showsEndPin: true
            )

            if session.routePoints.count >= 2 {
                Text(RoutePerformanceColoring.legendText)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
            } else if session.isWaterSportSession, session.routePoints.isEmpty {
                Text(waterSpotCoordinate != nil
                     ? "Mapa do SPOT de partida · sem rota GPS ainda. No Surf/Kitesurf o GPS vem do Apple Watch na água e sincroniza com o iPhone."
                     : "Sem pontos GPS. No Surf/Kitesurf use o Apple Watch na água — a rota sincroniza com o iPhone.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            if session.routePoints.count >= 2 {
                flyoverEntryCard
            }

            // Sempre visível na seção de rota (não depende de ≥2 pontos GPS).
            mapShareActions

            if session.displayDistanceKm > 0.0005 {
                Text(String(
                    format: "%.2f km percorridos · %d pontos GPS",
                    session.displayDistanceKm,
                    session.routePoints.count
                ))
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            }
            if let jumps = session.waterSport?.jumps, !jumps.isEmpty {
                Text("\(jumps.count) salto(s) · ciano = subida · laranja = descida (sobre o GPS)")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .padding()
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private var flyoverEntryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "film.stack")
                    .foregroundStyle(AppTheme.accent)
                Text("Flyover 3D")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("NOVO")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppTheme.accent)
                    .clipShape(Capsule())
            }

            Text("Transforme o percurso em um sobrevoo 3D com a marca HealthFit e os dados da \(flyoverModalityNoun) — salve ou poste no Instagram Stories e WhatsApp.")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)

            Button {
                showRouteFlyover = true
            } label: {
                HStack {
                    Image(systemName: "play.circle.fill")
                    Text("Ver Flyover")
                        .font(.headline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(AppTheme.gradientPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(12)
        .background(AppTheme.background.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var flyoverModalityNoun: String {
        if session.isTennisSession { return "sessão de tênis" }
        if session.isOutdoorCyclingSession {
            return session.completedModalityTitle.localizedCaseInsensitiveContains("mountain")
                ? "mountain bike"
                : "bike"
        }
        if session.isOutdoorWalkingSession { return "caminhada" }
        if session.isWaterSportSession {
            return session.isKitesurfSession ? "sessão de kite" : "sessão de surf"
        }
        return "corrida"
    }

    private var mapShareActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Postar mapa")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)

            if session.isKitesurfSession || session.isSurfSession {
                Text("Rota do \(session.isKitesurfSession ? "kitesurf" : "surf") · escolha 2D ou 3D para Stories.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Picker("Formato", selection: $shareMapStyle) {
                ForEach(ShareCardRouteMapStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .pickerStyle(.segmented)

            if shareMapStyle == .perspective3D {
                // Mesmo MapKit 3D da seção Rota (hybrid + câmera inclinada).
                RunRouteMapView(
                    routePoints: session.routePoints,
                    userCoordinate: session.routePoints.last?.coordinate,
                    followUser: false,
                    showsUserLocation: false,
                    height: 220,
                    performanceMetric: session.routePerformanceMetric,
                    jumpEvents: session.waterSport?.jumps ?? [],
                    allows3DMode: true,
                    forces3DMode: true,
                    prefers3DInitially: true,
                    showsEndPin: true
                )
            } else {
                ShareCardRouteMapView(
                    routePoints: session.routePoints,
                    distanceKm: session.displayDistanceKm,
                    performanceMetric: session.routePerformanceMetric,
                    style: .flat2D,
                    markMaxSpeedArrow: session.isKitesurfSession
                )
                .frame(height: 150)
            }

            Button {
                Task { await shareRouteMapImage() }
            } label: {
                HStack {
                    if isPreparingMapShare {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                    Text(
                        isPreparingMapShare
                            ? "Preparando mapa..."
                            : "Postar no WhatsApp / Instagram"
                    )
                    .font(.headline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(AppTheme.gradientPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isPreparingMapShare || session.routePoints.count < 2)
            .opacity(session.routePoints.count < 2 ? 0.55 : 1)

            if PulseEntitlement.isPulseVisible {
                Button {
                    if PulseEntitlement.canUsePulse {
                        Task { await publishRouteMapToPulse() }
                    } else {
                        showPulseTrialExpiredAlert = true
                    }
                } label: {
                    Label(L10n.Pulse.shareOnPulse, systemImage: "heart.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.accent)
                .disabled(isPreparingMapShare || session.routePoints.count < 2)
            }

            Button {
                Task { await saveRouteMapToGallery() }
            } label: {
                Label("Salvar mapa na Galeria", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
            .tint(AppTheme.accent)
            .disabled(isPreparingMapShare || session.routePoints.count < 2)

            Text(
                session.routePoints.count < 2
                    ? "É preciso ter rota GPS (2+ pontos) para postar ou salvar o mapa."
                    : "Escolha WhatsApp ou Instagram na tela de compartilhar. Formato \(shareMapStyle.title)."
            )
            .font(.caption2)
            .foregroundStyle(AppTheme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var preWorkoutSection: some View {
        if session.tookPreWorkout != nil || !preWorkoutHistory.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pré-treino")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)

                if let tookPreWorkout = session.tookPreWorkout {
                    HStack {
                        Label("Neste treino", systemImage: "bolt.fill")
                        Spacer()
                        Text(tookPreWorkout ? "Sim, tomei" : "Não tomei")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tookPreWorkout ? AppTheme.accent : AppTheme.textSecondary)
                    }
                }

                HStack {
                    Label("Usou pré-treino", systemImage: "checkmark.circle.fill")
                    Spacer()
                    Text("\(lifetimePreWorkoutSummary.usedCount)x")
                        .font(.subheadline.weight(.semibold))
                }

                HStack {
                    Label("Não usou", systemImage: "xmark.circle.fill")
                    Spacer()
                    Text("\(lifetimePreWorkoutSummary.notUsedCount)x")
                        .font(.subheadline.weight(.semibold))
                }

                if !preWorkoutHistory.isEmpty {
                    Divider().background(Color.white.opacity(0.1))
                    Text("Todas as respostas")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)

                    ForEach(preWorkoutHistory) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.workoutTitle)
                                    .font(.caption.weight(.medium))
                                Text(entry.date, format: .dateTime.day().month().hour().minute())
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            Spacer()
                            Text(entry.tookPreWorkout ? "Sim" : "Não")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(entry.tookPreWorkout ? AppTheme.accent : AppTheme.textSecondary)
                        }
                    }
                }
            }
            .foregroundStyle(AppTheme.textPrimary)
            .padding()
            .background(AppTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
        }
    }

    private var preWorkoutHistory: [PreWorkoutSessionEntry] {
        WorkoutReportBuilder.preWorkoutEntries(from: workoutStore.sessionHistory)
    }

    private var lifetimePreWorkoutSummary: PreWorkoutUsageSummary {
        PreWorkoutUsageSummary.from(sessions: workoutStore.sessionHistory)
    }

    private var exerciseBreakdown: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isCardioSession ? "Detalhes do Cardio" : "Tempo por Exercício")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)

            ForEach(session.exerciseRecords) { record in
                HStack(spacing: 12) {
                    Image(systemName: record.isCompleted ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(record.isCompleted ? AppTheme.accent : AppTheme.textSecondary)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.exerciseName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        if let weightLabel = record.weightComparisonLabel {
                            Text(weightLabel)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        if record.restSeconds > 0 {
                            Text("Descanso: \(DurationFormatting.format(seconds: record.restSeconds))")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }

                    Spacer()

                    Text(DurationFormatting.format(seconds: record.elapsedSeconds))
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .foregroundStyle(record.isCompleted ? AppTheme.accent : AppTheme.textSecondary)
                }
                .padding()
                .background(AppTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    @ViewBuilder
    private var totalsSection: some View {
        if !isCardioSession {
            VStack(spacing: 12) {
                HStack {
                    Label("Tempo nos exercícios", systemImage: "figure.strengthtraining.traditional")
                    Spacer()
                    Text(DurationFormatting.format(seconds: session.totalExerciseSeconds))
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                }

                HStack {
                    Label("Descanso total", systemImage: "timer")
                    Spacer()
                    Text(DurationFormatting.format(seconds: session.totalRestSeconds))
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .foregroundStyle(AppTheme.accentSecondary)
                }
            }
            .foregroundStyle(AppTheme.textPrimary)
            .padding()
            .background(AppTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
        }
    }
}

private struct SummaryStat: View {
    let value: String
    let label: String
    let icon: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundStyle(AppTheme.accent)
            Text(value)
                .font(.subheadline.bold())
                .foregroundStyle(AppTheme.textPrimary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
        }
    }
}

import UIKit
