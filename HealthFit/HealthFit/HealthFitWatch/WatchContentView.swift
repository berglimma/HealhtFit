import SwiftUI
import WatchKit

struct WatchContentView: View {
    @EnvironmentObject var workoutManager: WatchWorkoutManager
    /// 0 = Now Playing (swipe ←→), 1 = métricas / controles (swipe ↑↓).
    @State private var workoutHorizontalPage = 1

    var body: some View {
        Group {
            if workoutManager.isActive {
                activeWorkoutRoot
                    .onAppear { workoutHorizontalPage = 1 }
            } else {
                NavigationStack {
                    homeMenu
                }
            }
        }
    }

    // MARK: - Menu principal

    private var homeMenu: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    Image(systemName: "heart.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    Text("HealthFit")
                        .font(.headline)
                    Text("Escolha o que fazer")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section("Iniciar") {
                NavigationLink {
                    strengthList
                } label: {
                    Label("Treinos", systemImage: "dumbbell.fill")
                }

                NavigationLink {
                    cardioList
                } label: {
                    Label("Cardio", systemImage: "figure.run")
                }

                NavigationLink {
                    crossFitList
                } label: {
                    Label("CrossFit", systemImage: "figure.cross.training")
                }

                NavigationLink {
                    meditationList
                } label: {
                    Label("Meditação", systemImage: "brain.head.profile")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label(
                        workoutManager.isPhoneReachable ? "iPhone conectado" : "Modo solo no relógio",
                        systemImage: workoutManager.isPhoneReachable
                            ? "iphone.and.arrow.forward"
                            : "applewatch"
                    )
                    .font(.caption2)
                    .foregroundStyle(workoutManager.isPhoneReachable ? .green : .secondary)
                    Text("Você pode iniciar treinos mesmo sem o iPhone. BPM e kcal usam o Watch.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("HealthFit")
    }

    // MARK: - Listas

    private var strengthList: some View {
        List {
            ForEach(WatchCatalog.strengthPrograms) { program in
                Button {
                    workoutManager.beginLocalStrength(program)
                } label: {
                    Label(program.title, systemImage: program.icon)
                        .font(.caption)
                }
            }
        }
        .navigationTitle("Treinos")
    }

    private var cardioList: some View {
        List {
            Section("Água · Surf / Kitesurf") {
                ForEach(WatchCatalog.cardioActivities.filter(\.isWaterSport)) { activity in
                    NavigationLink {
                        waterSportStartView(activity: activity)
                    } label: {
                        Label(activity.name, systemImage: activity.icon)
                            .font(.caption)
                    }
                }
                Button {
                    workoutManager.ejectWaterFromSpeaker()
                } label: {
                    Label(
                        workoutManager.isEjectingWater ? "Ejetando água…" : "Retirar água",
                        systemImage: "drop.fill"
                    )
                    .font(.caption)
                }
                .disabled(workoutManager.isEjectingWater)
                .foregroundStyle(.cyan)
            }

            Section("Cardio") {
                ForEach(WatchCatalog.cardioActivities.filter { !$0.isWaterSport }) { activity in
                    NavigationLink {
                        if activity.isSwimming {
                            cardioDurationPicker(activity: activity)
                        } else {
                            cardioDurationPicker(activity: activity)
                        }
                    } label: {
                        Label(activity.name, systemImage: activity.icon)
                            .font(.caption)
                    }
                }
            }

            Section("Escalada") {
                Toggle(isOn: $workoutManager.isClimbingAutoDetectEnabled) {
                    Label("Detectar automático", systemImage: "figure.climbing")
                        .font(.caption)
                }
                if !workoutManager.climbingDetectionStatus.isEmpty {
                    Text(workoutManager.climbingDetectionStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Cardio")
    }

    /// Setup estilo Surf para Surf e Kitesurf (mesmo fluxo, opções paralelas).
    private func waterSportStartView(activity: WatchCatalog.CardioActivity) -> some View {
        WaterSportWatchStartView(activity: activity) { mode, board in
            workoutManager.beginLocalCardio(
                activity,
                targetSeconds: 0,
                setupModeName: mode,
                setupBoardName: board
            )
        }
    }

    private func cardioDurationPicker(activity: WatchCatalog.CardioActivity) -> some View {
        List {
            Section {
                Text(activity.name)
                    .font(.headline)
                Text("Duração alvo (opcional — livre se não escolher)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("Duração") {
                Button("Livre (sem meta de tempo)") {
                    workoutManager.beginLocalCardio(activity, targetSeconds: 0)
                }
                .font(.caption)

                ForEach(WatchCatalog.DurationOption.allCases) { option in
                    Button(option.label) {
                        workoutManager.beginLocalCardio(activity, targetSeconds: option.seconds)
                    }
                    .font(.caption)
                }
            }
        }
        .navigationTitle(activity.name)
    }

    private var crossFitList: some View {
        List {
            Section {
                Text("Escolha a trilha e o formato — o iPhone abre o WOD em sync.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach(WatchCatalog.crossFitTracks) { track in
                NavigationLink {
                    crossFitFormatPicker(track: track)
                } label: {
                    Label(track.name, systemImage: track.icon)
                        .font(.caption)
                }
            }
        }
        .navigationTitle("CrossFit")
    }

    private func crossFitFormatPicker(track: WatchCatalog.CrossFitTrack) -> some View {
        List {
            Section {
                Text(track.name)
                    .font(.headline)
                Text("10 s de PREP · depois o cronômetro do WOD")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Section("Formato") {
                ForEach(track.formats) { format in
                    Button {
                        workoutManager.beginLocalCrossFit(track: track, format: format)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(format.title)
                                .font(.caption.weight(.semibold))
                            Text(format.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(track.name)
    }

    private var meditationList: some View {
        List {
            ForEach(WatchCatalog.meditationTopics) { topic in
                NavigationLink {
                    meditationDurationPicker(topic: topic)
                } label: {
                    Label(topic.name, systemImage: topic.icon)
                        .font(.caption)
                }
            }
        }
        .navigationTitle("Meditação")
    }

    private func meditationDurationPicker(topic: WatchCatalog.MeditationTopic) -> some View {
        List {
            Section {
                Text(topic.name)
                    .font(.headline)
            }
            Section("Duração") {
                ForEach([WatchCatalog.DurationOption.five, .ten, .fifteen, .twenty], id: \.id) { option in
                    Button(option.label) {
                        workoutManager.beginLocalMeditation(topic, targetSeconds: option.seconds)
                    }
                    .font(.caption)
                }
            }
        }
        .navigationTitle(topic.name)
    }

    // MARK: - Sessão ativa

    private var activeWorkoutRoot: some View {
        // Horizontal: L→R mostra o player do sistema (Spotify, Music, Deezer, YouTube, etc.).
        TabView(selection: $workoutHorizontalPage) {
            NowPlayingView()
                .tag(0)

            TabView {
                if workoutManager.isWaterSportMode {
                    // Surf / Kite: números grandes primeiro e Pausar/Encerrar logo abaixo
                    // (antes eram 3 deslizes até os botões, difícil com a tela molhada).
                    waterSportMainPage
                    sessionControlsPage
                    waterSportStatsPage
                    if workoutManager.isKitesurfMode {
                        KiteSpotBuddyWatchRootView(workoutManager: workoutManager)
                    }
                } else {
                    activeMetricsPage
                    sessionControlsPage
                }
            }
            .tabViewStyle(.verticalPage)
            .tag(1)
        }
        .tabViewStyle(.page)
    }

    /// Página 1: cronômetro e métricas (sem botões empilhados).
    private var activeMetricsPage: some View {
        ScrollView {
            VStack(spacing: 8) {
                if workoutManager.isPaused {
                    HStack {
                        Spacer(minLength: 0)
                        Text("PAUSADO")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2))
                            .clipShape(Capsule())
                    }
                }

                if workoutManager.isResting {
                    restSection
                } else if workoutManager.isMeditationWorkout {
                    meditationSection
                } else if workoutManager.isCardioWorkout {
                    cardioSection
                } else {
                    strengthSection
                }

                // BPM/Kcal já vão dentro do cronômetro segmentado — evita sobreposição.
                if !workoutManager.isMeditationWorkout,
                   !(workoutManager.isCardioWorkout && workoutManager.usesSegmentedChronometer) {
                    compactMetricsRow
                }

                Text("← Música  ·  ↑ Pausar / Encerrar")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }

    /// Tela principal do Surf / Kite: o que o atleta precisa ver no meio da sessão,
    /// grande e legível — altura do último salto, tempo, km e hora (+ velocidade média).
    private var waterSportMainPage: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: workoutManager.isKitesurfMode ? "wind" : "figure.surfing")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.cyan)
                if workoutManager.isPaused {
                    Text("PAUSADO")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 0)
                TimelineView(.everyMinute) { context in
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }

            VStack(spacing: 0) {
                Text(workoutManager.waterJumpCount > 0
                     ? String(format: "%.1f", workoutManager.waterLastJumpMeters)
                     : "--")
                    .font(.system(size: 46, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.cyan)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("m · ÚLTIMO SALTO")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                waterMainStat(formatDuration(workoutManager.workoutElapsedSeconds), "TEMPO")
                waterMainStat(
                    String(format: "%.1f", workoutManager.waterDistanceMeters / 1000),
                    "KM"
                )
            }
            .padding(.top, 2)

            Text(String(
                format: "Média %.0f km/h · Máx %.1f m · %d saltos",
                workoutManager.waterAverageSpeedKmh,
                workoutManager.waterMaxJumpMeters,
                workoutManager.waterJumpCount
            ))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 4)
    }

    private func waterMainStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// Detalhes / sensores do Surf e Kitesurf (página secundária).
    private var waterSportStatsPage: some View {
        ScrollView {
            VStack(spacing: 8) {
                Label(
                    workoutManager.isKitesurfMode ? "Kitesurf ao vivo" : "Surf ao vivo",
                    systemImage: workoutManager.isKitesurfMode ? "wind" : "figure.surfing"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.cyan)

                if !workoutManager.waterSetupModeName.isEmpty || !workoutManager.waterSetupBoardName.isEmpty {
                    VStack(spacing: 2) {
                        if !workoutManager.waterSetupModeName.isEmpty {
                            Text(workoutManager.isKitesurfMode
                                 ? "Modo: \(workoutManager.waterSetupModeName)"
                                 : "Prancha: \(workoutManager.waterSetupModeName)")
                                .font(.system(size: 11, weight: .medium))
                        }
                        if !workoutManager.waterSetupBoardName.isEmpty {
                            Text(workoutManager.isKitesurfMode
                                 ? "Prancha: \(workoutManager.waterSetupBoardName)"
                                 : workoutManager.waterSetupBoardName)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.center)
                }

                if workoutManager.waterGPSPointCount > 0 {
                    Label(
                        String(format: "GPS Watch · %d pts", workoutManager.waterGPSPointCount),
                        systemImage: "location.fill"
                    )
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.green)
                } else if workoutManager.isWaterSportMode {
                    Text("GPS Watch traçando rota no mar…")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    waterStat("\(workoutManager.waterJumpCount)", "saltos")
                    waterStat(String(format: "%.1f", workoutManager.waterMaxJumpMeters), "m max")
                    waterStat(String(format: "%.1f", workoutManager.waterLastJumpMeters), "último")
                }

                HStack(spacing: 10) {
                    waterStat(String(format: "%.1f", workoutManager.waterLiveAccelG), "g")
                    waterStat(
                        String(format: "%+.1f", workoutManager.waterRelativeAltitude),
                        "alt m"
                    )
                    waterStat("\(Int(workoutManager.heartRate))", "BPM")
                }

                Text(workoutManager.isKitesurfMode
                     ? "Saltos: giroscópio + acelerômetro (como no Surf)"
                     : "Sensores ativos · saltos automáticos e manuais")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if workoutManager.isKitesurfMode {
                    Text("Deslize ↑ para Spot Buddy")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.cyan)
                }

                if !workoutManager.waterSensorStatus.isEmpty {
                    Text(workoutManager.waterSensorStatus)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if !workoutManager.lastAutoJumpNote.isEmpty {
                    Text(workoutManager.lastAutoJumpNote)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.cyan)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }

                Button {
                    workoutManager.markWaterSportJump()
                } label: {
                    Label("Marcar salto", systemImage: "hand.tap")
                        .font(.caption2)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(workoutManager.isPaused)

                ejectWaterButton

                Button {
                    workoutManager.requestPhoneSyncFromWatch()
                } label: {
                    Label(
                        workoutManager.isPhoneReachable
                            ? "Sincronizar iPhone"
                            : "Enviar p/ iPhone",
                        systemImage: "iphone.and.arrow.forward"
                    )
                    .font(.caption2)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                if !workoutManager.waterEjectionStatus.isEmpty {
                    Text(workoutManager.waterEjectionStatus)
                        .font(.system(size: 9))
                        .foregroundStyle(.cyan)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }

                if !workoutManager.watchSyncStatus.isEmpty {
                    Text(workoutManager.watchSyncStatus)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }

    private func waterStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.title3.bold())
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// Página de controles: Pausar e Encerrar em linha, sem sobreposição.
    private var sessionControlsPage: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)

            Text(formatDuration(workoutManager.workoutElapsedSeconds))
                .font(.system(size: 28, weight: .bold, design: .monospaced))
                .foregroundStyle(workoutManager.isPaused ? .orange : .primary)

            Text(workoutManager.isPaused ? "Sessão pausada" : "Sessão em andamento")
                .font(.caption2)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button {
                    workoutManager.togglePause()
                } label: {
                    Label(
                        workoutManager.isPaused ? "Retomar" : "Pausar",
                        systemImage: workoutManager.isPaused ? "play.fill" : "pause.fill"
                    )
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(workoutManager.isPaused ? .green : .orange)

                Button {
                    workoutManager.stopWorkout()
                } label: {
                    Label("Encerrar", systemImage: "xmark")
                        .font(.caption2.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
    }

    private var strengthSection: some View {
        VStack(spacing: 6) {
            Label("Cronômetro", systemImage: "stopwatch.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Text(formatDuration(workoutManager.workoutElapsedSeconds))
                .font(.system(size: 44, weight: .bold, design: .monospaced))
                .foregroundStyle(workoutManager.isPaused ? .yellow : .green)
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            if !workoutManager.currentExerciseName.isEmpty {
                Text(workoutManager.currentExerciseName)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(formatDuration(workoutManager.exerciseElapsedSeconds))
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if workoutManager.strengthOwnedByWatch {
                if workoutManager.strengthProgramFinished {
                    Text("Treino concluído")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                    Text("Deslize ↑ p/ Encerrar")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                } else if workoutManager.strengthExerciseCount > 0 {
                    Text("Ex. \(workoutManager.strengthExerciseNumber)/\(workoutManager.strengthExerciseCount)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(
                        "Série \(workoutManager.strengthCurrentSet)/\(workoutManager.strengthTotalSets)"
                        + (workoutManager.strengthRepsLabel.isEmpty
                            ? ""
                            : " · \(workoutManager.strengthRepsLabel)")
                    )
                    .font(.system(size: 11, weight: .semibold))

                    Button {
                        workoutManager.completeStrengthSet()
                    } label: {
                        Label("Série ok", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(workoutManager.isPaused)
                }
            }
        }
    }

    private var meditationSection: some View {
        let accent = meditationColor(from: workoutManager.meditationColorName)
        let remaining = max(workoutManager.meditationTargetSeconds - workoutManager.workoutElapsedSeconds, 0)
        let progress = workoutManager.meditationTargetSeconds > 0
            ? Double(workoutManager.workoutElapsedSeconds) / Double(workoutManager.meditationTargetSeconds)
            : 0

        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: workoutManager.meditationTopicIcon)
                    .font(.caption)
                Text(workoutManager.meditationTopicName)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(accent.opacity(0.2))
            .clipShape(Capsule())

            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 6)
                    .frame(width: 100, height: 100)
                Circle()
                    .trim(from: 0, to: min(progress, 1.0))
                    .stroke(accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .frame(width: 100, height: 100)
                    .rotationEffect(.degrees(-90))

                VStack(spacing: 2) {
                    Text(formatDuration(remaining))
                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                        .foregroundStyle(accent)
                    Text("restante")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }

            Text("Etapa \(workoutManager.meditationPromptIndex + 1)/\(workoutManager.meditationTotalPrompts)")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(accent.opacity(0.85))

            if !workoutManager.meditationPrompt.isEmpty {
                Text(workoutManager.meditationPrompt)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 4)
    }

    private func meditationColor(from name: String) -> Color {
        switch name {
        case "blue": return .blue
        case "green": return .green
        case "orange": return .orange
        case "pink": return .pink
        case "indigo": return .indigo
        case "teal": return .teal
        default: return .purple
        }
    }

    private var cardioSection: some View {
        let hasCalorieGoal = workoutManager.cardioTargetCalories > 0
        let calorieProgress = hasCalorieGoal
            ? min(workoutManager.calories / Double(workoutManager.cardioTargetCalories), 1.0)
            : 0

        return VStack(spacing: 6) {
            if workoutManager.isWaterSportMode {
                waterSportCompactChip
            }
            if workoutManager.isTennisMode {
                tennisCompactChip
            }
            if workoutManager.isSwimmingMode {
                swimmingCardioExtras
            }
            if workoutManager.isCrossFitMode {
                crossFitCardioExtras
            }

            if workoutManager.isCrossFitPrepActive {
                crossFitPrepSection
            } else if workoutManager.usesSegmentedChronometer {
                segmentedChronometerCardio
                if hasCalorieGoal {
                    ProgressView(value: calorieProgress)
                        .tint(.orange)
                    if !workoutManager.cardioSuperationMessage.isEmpty {
                        Text(workoutManager.cardioSuperationMessage)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                } else if workoutManager.cardioTargetSeconds > 0 {
                    ProgressView(
                        value: Double(workoutManager.workoutElapsedSeconds),
                        total: Double(max(workoutManager.cardioTargetSeconds, 1))
                    )
                    .tint(workoutManager.chronometerPerformance.accent)
                }
            } else if hasCalorieGoal {
                Label("Meta calórica", systemImage: "flame.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)

                Text("\(Int(workoutManager.calories))")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(workoutManager.calories >= Double(workoutManager.cardioTargetCalories) ? .orange : .primary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)

                Text("de \(workoutManager.cardioTargetCalories) kcal")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                ProgressView(value: calorieProgress)
                    .tint(.orange)

                if !workoutManager.cardioSuperationMessage.isEmpty {
                    Text(workoutManager.cardioSuperationMessage)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            } else {
                Label(
                    workoutManager.isCrossFitMode ? "WOD" : "Cronômetro",
                    systemImage: "stopwatch.fill"
                )
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text(formatDuration(workoutManager.crossFitDisplaySeconds))
                    .font(.system(size: 40, weight: .bold, design: .monospaced))
                    .foregroundStyle(
                        workoutManager.isPaused
                        ? Color.yellow
                        : (workoutManager.isCrossFitCountdown
                           && workoutManager.crossFitDisplaySeconds <= 10
                           ? Color.red
                           : Color.orange)
                    )
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)

                if workoutManager.isCrossFitCountdown {
                    Text(
                        workoutManager.crossFitDisplaySeconds == 0
                        ? "Tempo esgotado"
                        : "Restantes"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    ProgressView(
                        value: Double(
                            max(0, workoutManager.cardioTargetSeconds - workoutManager.crossFitDisplaySeconds)
                        ),
                        total: Double(max(workoutManager.cardioTargetSeconds, 1))
                    )
                    .tint(.orange)
                } else if workoutManager.cardioTargetSeconds > 0 {
                    Text("Meta: \(formatDuration(workoutManager.cardioTargetSeconds))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    ProgressView(
                        value: Double(workoutManager.workoutElapsedSeconds),
                        total: Double(max(workoutManager.cardioTargetSeconds, 1))
                    )
                    .tint(.orange)
                }
            }
        }
    }

    private var crossFitPrepSection: some View {
        VStack(spacing: 4) {
            Text("PREP")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.orange)
            Text("\(workoutManager.crossFitPrepRemaining)")
                .font(.system(size: 48, weight: .bold, design: .rounded))
            Text(workoutManager.crossFitFormatTitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button("Pular") {
                workoutManager.skipCrossFitPrep()
            }
            .font(.caption2.weight(.semibold))
            .tint(.orange)
        }
    }

    private var crossFitCardioExtras: some View {
        VStack(spacing: 6) {
            if !workoutManager.crossFitFormatTitle.isEmpty {
                Text(workoutManager.crossFitFormatTitle)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
            if workoutManager.isCrossFitAMRAP, !workoutManager.isCrossFitPrepActive {
                HStack(spacing: 10) {
                    Button {
                        workoutManager.decrementCrossFitRound()
                    } label: {
                        Image(systemName: "minus.circle.fill")
                    }
                    .tint(.orange)
                    .disabled(workoutManager.crossFitRounds == 0)

                    VStack(spacing: 0) {
                        Text("\(workoutManager.crossFitRounds)")
                            .font(.title3.bold())
                        Text("rounds")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        workoutManager.incrementCrossFitRound()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .tint(.orange)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Anel de 60 segmentos + timers + BPM/Kcal — escala com o tamanho da tela.
    private var segmentedChronometerCardio: some View {
        VStack(spacing: 10) {
            WatchSegmentedChronometer(
                elapsedSeconds: workoutManager.workoutElapsedSeconds,
                performance: workoutManager.isPaused
                    ? .paused
                    : workoutManager.chronometerPerformance,
                secondaryText: workoutManager.chronometerSecondaryText,
                statusOverride: workoutManager.isPaused
                    ? "Pausado"
                    : (workoutManager.chronometerPerformance == .unknown ? "Registrando" : nil)
            )
            .padding(.top, 2)

            WatchChronometerMetricsRow(
                heartRate: workoutManager.heartRate,
                calories: workoutManager.calories
            )
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }

    /// Chip resumido na página de métricas; detalhe + sync ficam na página de água.
    private var waterSportCompactChip: some View {
        HStack(spacing: 6) {
            Image(systemName: workoutManager.isKitesurfMode ? "wind" : "figure.surfing")
            Text("\(workoutManager.waterJumpCount) saltos")
            Text("·")
            Text(String(format: "%.1f m", workoutManager.waterMaxJumpMeters))
            if !workoutManager.waterSetupModeName.isEmpty {
                Text("·")
                Text(workoutManager.waterSetupModeName)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.cyan)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.cyan.opacity(0.15))
        .clipShape(Capsule())
    }

    private var tennisCompactChip: some View {
        HStack(spacing: 6) {
            Image(systemName: "figure.tennis")
            Text("\(workoutManager.tennisBurstCount) picos")
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.green)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.green.opacity(0.15))
        .clipShape(Capsule())
    }

    private var swimmingCardioExtras: some View {
        VStack(spacing: 4) {
            Label("Natação", systemImage: "figure.pool.swim")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.cyan)

            HStack(spacing: 10) {
                VStack(spacing: 1) {
                    Text("\(workoutManager.swimLapCount)")
                        .font(.title3.bold())
                    Text("voltas")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 1) {
                    Text("\(Int(workoutManager.swimDistanceMeters.rounded()))")
                        .font(.title3.bold())
                    Text("m")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 1) {
                    Text("\(Int(workoutManager.poolLengthMeters))")
                        .font(.title3.bold())
                    Text("m/volta")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }

            Text("Voltas automáticas do relógio")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            ejectWaterButton
        }
    }

    /// Botão compartilhado: Surf, Kitesurf e Natação.
    private var ejectWaterButton: some View {
        Button {
            workoutManager.ejectWaterFromSpeaker()
        } label: {
            Label(
                workoutManager.isEjectingWater ? "Ejetando água…" : "Retirar água",
                systemImage: "drop.fill"
            )
            .font(.caption2.weight(.semibold))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(.cyan)
        .disabled(workoutManager.isEjectingWater)
    }

    private var restSection: some View {
        VStack(spacing: 6) {
            Text(formatDuration(workoutManager.workoutElapsedSeconds))
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)

            Text("Descanso")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if !workoutManager.restExerciseName.isEmpty {
                Text(workoutManager.restExerciseName)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            Text(restTimeText)
                .font(.system(size: 40, weight: .bold, design: .monospaced))
                .foregroundStyle(workoutManager.isRestOvertime ? .red : .green)

            if workoutManager.isRestOvertime {
                Text("Hora de voltar!")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            if workoutManager.strengthOwnedByWatch {
                Button {
                    workoutManager.dismissLocalRest()
                } label: {
                    Label("Continuar", systemImage: "arrow.right.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(workoutManager.isPaused)
            }
        }
    }

    private var compactMetricsRow: some View {
        HStack(spacing: 16) {
            VStack(spacing: 2) {
                Text("\(Int(workoutManager.heartRate))")
                    .font(.title3.bold())
                    .foregroundStyle(.red)
                Text("BPM")
                    .font(.caption2)
            }

            VStack(spacing: 2) {
                Text("\(Int(workoutManager.calories))")
                    .font(.title3.bold())
                Text("kcal")
                    .font(.caption2)
            }
        }
    }

    private var restTimeText: String {
        if workoutManager.isRestOvertime {
            let seconds = workoutManager.restOvertimeSeconds
            let minutes = max(seconds, 0) / 60
            let secs = max(seconds, 0) % 60
            return String(format: "+%02d:%02d", minutes, secs)
        }
        let seconds = workoutManager.restRemainingSeconds
        let minutes = max(seconds, 0) / 60
        let secs = max(seconds, 0) % 60
        return String(format: "%02d:%02d", minutes, secs)
    }

    private func formatDuration(_ seconds: Int) -> String {
        let total = max(seconds, 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

}

// MARK: - Setup Surf / Kitesurf (paridade com sessão Surf)

/// Mesmo fluxo para Surf e Kitesurf: escolhe setup leve e inicia sessão livre.
private struct WaterSportWatchStartView: View {
    let activity: WatchCatalog.CardioActivity
    let onStart: (_ modeName: String, _ boardName: String) -> Void

    @State private var selectedMode: WatchCatalog.WaterRideOption?
    @State private var selectedBoard: WatchCatalog.WaterRideOption?

    private var modeOptions: [WatchCatalog.WaterRideOption] {
        activity.isKitesurf ? WatchCatalog.kiteRidingModes : WatchCatalog.surfBoards
    }

    private var boardOptions: [WatchCatalog.WaterRideOption] {
        activity.isKitesurf ? WatchCatalog.kiteBoards : []
    }

    private var modeSectionTitle: String {
        activity.isKitesurf ? "Modo de velejo" : "Tipo de prancha"
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label(activity.name, systemImage: activity.icon)
                        .font(.headline)
                        .foregroundStyle(.cyan)
                    Text(activity.isKitesurf
                          ? "Mesmas funções do Surf: saltos, sensores, sync iPhone, pausar e encerrar."
                          : "Sessão livre com saltos opcionais (giroscópio) e sync com o iPhone.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(modeSectionTitle) {
                ForEach(modeOptions) { option in
                    Button {
                        selectedMode = option
                    } label: {
                        HStack {
                            Label(option.name, systemImage: option.icon)
                                .font(.caption)
                            Spacer()
                            if selectedMode?.id == option.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.cyan)
                                    .font(.caption)
                            }
                        }
                    }
                }
                if selectedMode == nil {
                    Text("Toque para escolher (opcional)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if activity.isKitesurf, !boardOptions.isEmpty {
                Section("Prancha") {
                    ForEach(boardOptions) { option in
                        Button {
                            selectedBoard = option
                        } label: {
                            HStack {
                                Label(option.name, systemImage: option.icon)
                                    .font(.caption)
                                Spacer()
                                if selectedBoard?.id == option.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.cyan)
                                        .font(.caption)
                                }
                            }
                        }
                    }
                }
            }

            Section {
                Button {
                    onStart(
                        selectedMode?.name ?? (activity.isKitesurf ? "Big Air" : "Shortboard"),
                        selectedBoard?.name ?? (activity.isKitesurf ? "Twin Tip" : "")
                    )
                } label: {
                    Label(
                        activity.isKitesurf ? "Iniciar Kitesurf" : "Iniciar Surf",
                        systemImage: "play.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .tint(.cyan)
            } footer: {
                Text("Sessão livre · sensors de salto iguais ao Surf · métricas no iPhone pareado.")
                    .font(.system(size: 10))
            }
        }
        .navigationTitle(activity.name)
        .onAppear {
            if selectedMode == nil {
                selectedMode = modeOptions.first
            }
            if activity.isKitesurf, selectedBoard == nil {
                selectedBoard = boardOptions.first
            }
        }
    }
}

#Preview {
    WatchContentView()
        .environmentObject(WatchWorkoutManager.shared)
}
