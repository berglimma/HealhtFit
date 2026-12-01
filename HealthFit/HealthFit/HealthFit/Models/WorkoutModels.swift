import Foundation

struct Exercise: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var sets: Int
    var reps: Int
    /// Carga recomendada na ficha (kg).
    var weight: Double?
    var restSeconds: Int
    var notes: String
    var muscleGroup: MuscleGroup
    /// Técnica especial prescrita (conjugado / drop set).
    var techniqueMode: ExerciseTechniqueMode

    init(
        id: UUID = UUID(),
        name: String,
        sets: Int = 3,
        reps: Int = 12,
        weight: Double? = nil,
        restSeconds: Int = 60,
        notes: String = "",
        muscleGroup: MuscleGroup = .chest,
        techniqueMode: ExerciseTechniqueMode = .normal
    ) {
        self.id = id
        self.name = name
        self.sets = sets
        self.reps = reps
        self.weight = weight
        self.restSeconds = restSeconds
        self.notes = notes
        self.muscleGroup = muscleGroup
        self.techniqueMode = techniqueMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        sets = try container.decodeIfPresent(Int.self, forKey: .sets) ?? 3
        reps = try container.decodeIfPresent(Int.self, forKey: .reps) ?? 12
        weight = try container.decodeIfPresent(Double.self, forKey: .weight)
        restSeconds = try container.decodeIfPresent(Int.self, forKey: .restSeconds) ?? 60
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        muscleGroup = try container.decodeIfPresent(MuscleGroup.self, forKey: .muscleGroup) ?? .chest
        techniqueMode = try container.decodeIfPresent(ExerciseTechniqueMode.self, forKey: .techniqueMode) ?? .normal
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, sets, reps, weight, restSeconds, notes, muscleGroup, techniqueMode
    }

    var recommendedWeight: Double? {
        get { weight }
        set { weight = newValue }
    }

    var recommendedWeightLabel: String {
        guard let weight else { return "—" }
        return weight.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(weight)) kg"
            : String(format: "%.1f kg", weight)
    }

    var techniqueLabel: String? {
        techniqueMode == .normal ? nil : techniqueMode.rawValue
    }

    /// Aplica fator nas cargas recomendadas (ex.: iniciante → mais leve).
    func withScaledRecommendedWeight(factor: Double) -> Exercise {
        guard let weight, weight > 0, factor != 1 else { return self }
        var copy = self
        let scaled = (weight * factor * 2).rounded() / 2
        copy.weight = max(scaled, 2.5)
        return copy
    }
}

/// Como o exercício deve ser executado na série.
enum ExerciseTechniqueMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case normal = "Normal"
    case conjugado = "Conjugado"
    case dropSet = "Drop set"

    var id: String { rawValue }

    var shortHint: String {
        switch self {
        case .normal: return "Execução padrão"
        case .conjugado: return "Dois exercícios em sequência sem descanso"
        case .dropSet: return "Reduz a carga e continua até a falha"
        }
    }
}

enum MuscleGroup: String, CaseIterable, Codable, Identifiable, Hashable {
    case chest = "Peito"
    case back = "Costas"
    case legs = "Pernas"
    case shoulders = "Ombros"
    case arms = "Braços"
    case core = "Abdômen"
    case fullBody = "Corpo Inteiro"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .chest: return "figure.arms.open"
        case .back: return "figure.climbing"
        case .legs: return "figure.run"
        case .shoulders: return "figure.boxing"
        case .arms: return "figure.strengthtraining.functional"
        case .core: return "figure.core.training"
        case .fullBody: return "figure.mixed.cardio"
        }
    }
}

enum CustomWorkoutFocusGroup: String, CaseIterable, Codable, Identifiable, Hashable {
    case chest = "Peito"
    case triceps = "Tríceps"
    case back = "Costas"
    case shoulders = "Ombros"
    case biceps = "Bíceps"
    case legs = "Pernas"
    case trapezius = "Trapézio"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .chest: return "figure.arms.open"
        case .triceps: return "figure.strengthtraining.traditional"
        case .back: return "figure.climbing"
        case .shoulders: return "figure.boxing"
        case .biceps: return "figure.strengthtraining.functional"
        case .legs: return "figure.run"
        case .trapezius: return "figure.walk"
        }
    }

    var bundleResourceName: String {
        switch self {
        case .chest: return "peito"
        case .triceps: return "triceps"
        case .back: return "costas"
        case .shoulders: return "ombros"
        case .biceps: return "biceps"
        case .legs: return "pernas"
        case .trapezius: return "trapezio"
        }
    }

    static func focusGroup(for exerciseName: String) -> CustomWorkoutFocusGroup? {
        if exerciseNames[exerciseName] != nil {
            return exerciseNames[exerciseName]
        }

        let normalized = exerciseName
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))

        if normalized.contains("triceps") || normalized.contains("tríceps") || normalized.contains("mergulho") {
            return .triceps
        }
        if normalized.contains("rosca") {
            return .biceps
        }
        if normalized.contains("encolhimento") || normalized.contains("remada alta") {
            return .trapezius
        }
        if normalized.contains("supino") || normalized.contains("crucifixo reto") || normalized.contains("crucifixo inclinado")
            || normalized.contains("crossover") || normalized.contains("flexao") || normalized.contains("flexão") {
            return .chest
        }
        if normalized.contains("desenvolvimento") || normalized.contains("elevacao") || normalized.contains("elevação")
            || normalized.contains("arnold") || normalized.contains("face pull") || normalized.contains("crucifixo inverso") {
            return .shoulders
        }
        if normalized.contains("agachamento") || normalized.contains("leg press") || normalized.contains("hack")
            || normalized.contains("extensora") || normalized.contains("flexora") || normalized.contains("stiff")
            || normalized.contains("afundo") || normalized.contains("adutora") || normalized.contains("abdutora")
            || normalized.contains("panturrilha") {
            return .legs
        }
        if normalized.contains("remada") || normalized.contains("puxada") || normalized.contains("barra fixa")
            || normalized.contains("pulldown") || normalized.contains("terra romeno") {
            return .back
        }
        return nil
    }

    private static let exerciseNames: [String: CustomWorkoutFocusGroup] = [
        "Supino Reto": .chest,
        "Supino Inclinado": .chest,
        "Supino Declinado": .chest,
        "Crucifixo Reto": .chest,
        "Crucifixo Inclinado": .chest,
        "Crossover": .chest,
        "Flexão de Braços": .chest,
        "Tríceps Pulley": .triceps,
        "Tríceps Testa": .triceps,
        "Tríceps Francês": .triceps,
        "Mergulho no Banco": .triceps,
        "Barra Fixa": .back,
        "Remada Curvada": .back,
        "Puxada Frontal": .back,
        "Remada Unilateral": .back,
        "Pulldown Triângulo": .back,
        "Levantamento Terra Romeno": .back,
        "Puxada Alta": .back,
        "Rosca Direta": .biceps,
        "Rosca Martelo": .biceps,
        "Rosca Scott": .biceps,
        "Rosca Concentrada": .biceps,
        "Agachamento Livre": .legs,
        "Leg Press 45°": .legs,
        "Hack Squat": .legs,
        "Cadeira Extensora": .legs,
        "Mesa Flexora": .legs,
        "Stiff": .legs,
        "Afundo": .legs,
        "Cadeira Adutora": .legs,
        "Cadeira Abdutora": .legs,
        "Panturrilha em Pé": .legs,
        "Panturrilha Sentado": .legs,
        "Encolhimento com Barra": .trapezius,
        "Desenvolvimento Militar": .shoulders,
        "Elevação Lateral": .shoulders,
        "Remada Alta": .trapezius,
        "Encolhimento com Halteres": .trapezius,
        "Elevação Frontal": .shoulders,
        "Crucifixo Inverso": .shoulders,
        "Face Pull": .shoulders,
        "Desenvolvimento com Halteres": .shoulders,
        "Arnold Press": .shoulders,
        "Elevação Posterior": .shoulders,
        "Elevação Lateral na Polia": .shoulders,
        "Desenvolvimento na Máquina": .shoulders,
        "Crucifixo Inverso no Cabo": .shoulders,
    ]
}

/// Programa de musculação nos hubs Treinos → Masculino / Feminino / Mobilidade.
enum MusculacaoProgram: Equatable {
    case male
    case female
    case mobility

    init(_ gender: Gender) {
        switch gender {
        case .male: self = .male
        case .female: self = .female
        }
    }

    /// Infere o programa a partir do título da sessão (histórico) e da ficha atual, se existir.
    static func resolve(sheet: WorkoutSheet?, fallbackTitle: String) -> MusculacaoProgram? {
        if isExcludedFromMusculacaoHubs(fallbackTitle) {
            return nil
        }
        if let fromTitle = program(fromTitle: fallbackTitle) {
            return fromTitle
        }
        if let gender = sheet?.resolvedProgramGender {
            return MusculacaoProgram(gender)
        }
        if let sheetTitle = sheet?.title {
            if isExcludedFromMusculacaoHubs(sheetTitle) {
                return nil
            }
            return program(fromTitle: sheetTitle)
        }
        return nil
    }

    private static func isExcludedFromMusculacaoHubs(_ title: String) -> Bool {
        let lower = title.lowercased()
        return lower.hasPrefix("casa")
            || lower.hasPrefix("cardio")
            || lower.hasPrefix("medita")
    }

    private static func program(fromTitle title: String) -> MusculacaoProgram? {
        let lower = title.lowercased()
        if lower.hasPrefix("mobilidade") { return .mobility }
        if lower.hasPrefix("masculino")
            || lower.hasPrefix("shape masculino")
            || lower.hasPrefix("militar masculino") { return .male }
        if lower.hasPrefix("feminino")
            || lower.hasPrefix("shape feminino")
            || lower.hasPrefix("militar feminino") { return .female }
        return nil
    }
}

struct WorkoutSheet: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var description: String
    var exercises: [Exercise]
    var assignedTo: String?
    var createdAt: Date
    /// Usado no merge iPhone↔iPad (Firestore).
    var updatedAt: Date
    var isActive: Bool
    var isUserCreated: Bool
    /// Perfil do programa (masculino/feminino). Padrões e personalizados filtrados por isso.
    var targetGender: Gender?
    /// Ficha gerada pelo IAssistente (não criada manualmente em Nova Ficha).
    var createdByAssistant: Bool
    /// Ficha prescrita pelo HealthFit Coach (personal).
    var isCoachPrescribed: Bool
    var coachLinkId: String?
    var prescribedByUid: String?
    var prescribedByName: String?
    /// Método/programa opcional definido pelo personal (ex.: “Foco no Shape”).
    var coachMethodId: String?
    var coachMethodName: String?

    /// Fichas personalizadas / IA / coach — sincronizam na nuvem. Catálogo local fica no device.
    var isCloudSyncable: Bool {
        isUserCreated || createdByAssistant || isCoachPrescribed
    }

    func withExercises(_ exercises: [Exercise]) -> WorkoutSheet {
        guard !exercises.isEmpty else { return self }
        var copy = self
        copy.exercises = exercises
        return copy
    }

    init(
        id: UUID = UUID(),
        title: String,
        description: String = "",
        exercises: [Exercise] = [],
        assignedTo: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date? = nil,
        isActive: Bool = true,
        isUserCreated: Bool = false,
        targetGender: Gender? = nil,
        createdByAssistant: Bool = false,
        isCoachPrescribed: Bool = false,
        coachLinkId: String? = nil,
        prescribedByUid: String? = nil,
        prescribedByName: String? = nil,
        coachMethodId: String? = nil,
        coachMethodName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.exercises = exercises
        self.assignedTo = assignedTo
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.isActive = isActive
        self.isUserCreated = isUserCreated
        self.targetGender = targetGender ?? Self.inferredGender(from: title)
        self.createdByAssistant = createdByAssistant
        self.isCoachPrescribed = isCoachPrescribed
        self.coachLinkId = coachLinkId
        self.prescribedByUid = prescribedByUid
        self.prescribedByName = prescribedByName
        self.coachMethodId = coachMethodId
        self.coachMethodName = coachMethodName
    }

    enum CodingKeys: String, CodingKey {
        case id, title, description, exercises, assignedTo, createdAt, updatedAt, isActive, isUserCreated, targetGender, createdByAssistant
        case isCoachPrescribed, coachLinkId, prescribedByUid, prescribedByName, coachMethodId, coachMethodName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        description = try container.decode(String.self, forKey: .description)
        exercises = try container.decode([Exercise].self, forKey: .exercises)
        assignedTo = try container.decodeIfPresent(String.self, forKey: .assignedTo)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        isUserCreated = try container.decodeIfPresent(Bool.self, forKey: .isUserCreated) ?? false
        targetGender = try container.decodeIfPresent(Gender.self, forKey: .targetGender)
            ?? Self.inferredGender(from: title)
        createdByAssistant = try container.decodeIfPresent(Bool.self, forKey: .createdByAssistant) ?? false
        isCoachPrescribed = try container.decodeIfPresent(Bool.self, forKey: .isCoachPrescribed) ?? false
        coachLinkId = try container.decodeIfPresent(String.self, forKey: .coachLinkId)
        prescribedByUid = try container.decodeIfPresent(String.self, forKey: .prescribedByUid)
        prescribedByName = try container.decodeIfPresent(String.self, forKey: .prescribedByName)
        coachMethodId = try container.decodeIfPresent(String.self, forKey: .coachMethodId)
        coachMethodName = try container.decodeIfPresent(String.self, forKey: .coachMethodName)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(description, forKey: .description)
        try container.encode(exercises, forKey: .exercises)
        try container.encodeIfPresent(assignedTo, forKey: .assignedTo)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(isActive, forKey: .isActive)
        try container.encode(isUserCreated, forKey: .isUserCreated)
        try container.encodeIfPresent(targetGender, forKey: .targetGender)
        try container.encode(createdByAssistant, forKey: .createdByAssistant)
        try container.encode(isCoachPrescribed, forKey: .isCoachPrescribed)
        try container.encodeIfPresent(coachLinkId, forKey: .coachLinkId)
        try container.encodeIfPresent(prescribedByUid, forKey: .prescribedByUid)
        try container.encodeIfPresent(prescribedByName, forKey: .prescribedByName)
        try container.encodeIfPresent(coachMethodId, forKey: .coachMethodId)
        try container.encodeIfPresent(coachMethodName, forKey: .coachMethodName)
    }

    var resolvedProgramGender: Gender? {
        targetGender ?? Self.inferredGender(from: title)
    }

    /// Hub de musculação desta ficha (nil = casa, cardio, meditação ou sem programa).
    var musculacaoProgram: MusculacaoProgram? {
        MusculacaoProgram.resolve(sheet: self, fallbackTitle: title)
    }

    private static func inferredGender(from title: String) -> Gender? {
        let lower = title.lowercased()
        if lower.hasPrefix("masculino")
            || lower.hasPrefix("shape masculino")
            || lower.hasPrefix("militar masculino")
            || lower.hasPrefix("atleta masculino") { return .male }
        if lower.hasPrefix("feminino")
            || lower.hasPrefix("shape feminino")
            || lower.hasPrefix("militar feminino")
            || lower.hasPrefix("atleta feminino") { return .female }
        return nil
    }

    var totalExercises: Int { exercises.count }
    var estimatedDuration: Int {
        exercises.reduce(0) { $0 + ($1.sets * 45) + ($1.sets * $1.restSeconds) }
    }
}

struct ExerciseSessionRecord: Identifiable, Codable, Hashable {
    var exerciseId: UUID
    var exerciseName: String
    var elapsedSeconds: Int
    var restSeconds: Int
    var isCompleted: Bool
    var completedSets: Int
    var recommendedWeight: Double?
    var performedWeight: Double?

    var id: UUID { exerciseId }

    init(
        exerciseId: UUID,
        exerciseName: String,
        elapsedSeconds: Int = 0,
        restSeconds: Int = 0,
        isCompleted: Bool = false,
        completedSets: Int = 0,
        recommendedWeight: Double? = nil,
        performedWeight: Double? = nil
    ) {
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.elapsedSeconds = elapsedSeconds
        self.restSeconds = restSeconds
        self.isCompleted = isCompleted
        self.completedSets = max(0, completedSets)
        self.recommendedWeight = recommendedWeight
        self.performedWeight = performedWeight
    }

    enum CodingKeys: String, CodingKey {
        case exerciseId, exerciseName, elapsedSeconds, restSeconds, isCompleted
        case completedSets, recommendedWeight, performedWeight
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exerciseId = try container.decode(UUID.self, forKey: .exerciseId)
        exerciseName = try container.decode(String.self, forKey: .exerciseName)
        elapsedSeconds = try container.decodeIfPresent(Int.self, forKey: .elapsedSeconds) ?? 0
        restSeconds = try container.decodeIfPresent(Int.self, forKey: .restSeconds) ?? 0
        isCompleted = try container.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        completedSets = try container.decodeIfPresent(Int.self, forKey: .completedSets) ?? 0
        recommendedWeight = try container.decodeIfPresent(Double.self, forKey: .recommendedWeight)
        performedWeight = try container.decodeIfPresent(Double.self, forKey: .performedWeight)
    }

    var weightComparisonLabel: String? {
        let recommended = recommendedWeight.map { formatKg($0) }
        let performed = performedWeight.map { formatKg($0) }
        switch (recommended, performed) {
        case let (rec?, perf?):
            return "Rec. \(rec) · Feita \(perf)"
        case let (rec?, nil):
            return "Rec. \(rec)"
        case let (nil, perf?):
            return "Feita \(perf)"
        default:
            return nil
        }
    }

    private func formatKg(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(value)) kg"
            : String(format: "%.1f kg", value)
    }
}

/// Origem da sessão no histórico (HealthFit vs importada do Apple Saúde / Fitness).
enum WorkoutSessionSource: String, Codable, Equatable {
    case healthFit
    case appleHealthExternal
}

struct WorkoutSession: Identifiable, Codable {
    var id: UUID
    var workoutSheetId: UUID
    var workoutTitle: String
    var startedAt: Date
    var endedAt: Date?
    var heartRateSamples: [HeartRateSample]
    var caloriesBurned: Double
    var completedExercises: Int
    var totalExercises: Int
    var exerciseRecords: [ExerciseSessionRecord]
    var tookPreWorkout: Bool?
    /// Proveniência: app HealthFit ou treino externo (Fitness / outro app via Saúde).
    var source: WorkoutSessionSource
    /// UUID do `HKWorkout` quando importado do Apple Saúde (dedupe).
    var healthKitUUID: UUID?
    /// Nome do app de origem (ex.: Fitness, Nike Run Club).
    var externalSourceName: String?
    var targetDistanceKm: Double?
    var completedDistanceKm: Double?
    var averagePaceSecondsPerKm: Int?
    var cardioIntensityLabel: String?
    /// Esforço percebido ao final (1…10), estilo Apple Fitness.
    var perceivedEffort: Int?
    var targetCalories: Int?
    /// Pontos GPS da rota (corrida ao ar livre).
    var routePoints: [RouteCoordinate]
    /// Passos contados durante a sessão de corrida.
    var stepCount: Int?
    /// Comprimento da piscina em metros (natação).
    var poolLengthMeters: Double?
    /// Voltas completadas na natação.
    var swimLapCount: Int?
    /// Meta de voltas (natação).
    var targetSwimLaps: Int?
    /// Ritmo médio em segundos por 100 m (natação).
    var swimPaceSecondsPer100m: Int?
    /// Segundos totais de pausa durante cardio (bike, caminhada, outdoor, indoor).
    var pausedDurationSeconds: Int
    /// Snapshot Surf / Kitesurf (equipamento, spot, saltos, aceleração).
    var waterSport: WaterSportSessionSnapshot?
    /// Snapshot remo (SPM, split, eficiência, simetria).
    var rowing: RowingSessionSnapshot?
    /// Snapshot escalada (vias, graus, tempo em parede, clima e saúde).
    var climbing: ClimbingSessionSnapshot?
    /// Snapshot esteira ergométrica (elevação / inclinação).
    var treadmill: TreadmillSessionSnapshot?
    /// Snapshot tênis (tipo, placar, zonas, picos, carga).
    var tennis: TennisSessionSnapshot?
    /// Encerrado antes de concluir todos os exercícios.
    var endedEarly: Bool
    /// Motivo informado pelo aluno ao encerrar antecipadamente.
    var earlyEndJustification: String?
    /// Encerrado automaticamente por inatividade (mais de 2h30 sem finalizar).
    var autoEndedByInactivity: Bool
    /// Se preenchido, o treino foi iniciado em contexto de dupla/equipe (conta no relatório do grupo).
    var duoTeamId: String?
    var duoTeamName: String?
    /// Nome do arquivo JPEG local da foto de check-in (calendário estilo GymRats).
    var checkInPhotoFileName: String?
    /// Caminho no Firebase Storage para sincronizar a foto entre iPhone e iPad.
    var checkInPhotoStoragePath: String?

    var isDuoTeamSession: Bool {
        guard let duoTeamId else { return false }
        return !duoTeamId.isEmpty
    }

    /// Mínimo de exercícios concluídos para o card social tratar a sessão como “concluiu”.
    static let shareCardMinCompletedExercises = 3

    /// Card / legenda de postagem: com 3+ exercícios feitos, motiva como treino concluído
    /// mesmo se a ficha foi encerrada antes do fim (melhor para compartilhar e atrair usuários).
    var presentsAsCompletedOnShareCard: Bool {
        if !endedEarly && !autoEndedByInactivity { return true }
        return completedExercises >= Self.shareCardMinCompletedExercises
    }

    /// Tom de “não concluiu” no card — só quando encerrou cedo E fez menos de 3 exercícios.
    var presentsAsIncompleteOnShareCard: Bool {
        !presentsAsCompletedOnShareCard
    }

    init(
        id: UUID = UUID(),
        workoutSheetId: UUID,
        workoutTitle: String,
        startedAt: Date = .now,
        endedAt: Date? = nil,
        heartRateSamples: [HeartRateSample] = [],
        caloriesBurned: Double = 0,
        completedExercises: Int = 0,
        totalExercises: Int = 0,
        exerciseRecords: [ExerciseSessionRecord] = [],
        tookPreWorkout: Bool? = nil,
        targetDistanceKm: Double? = nil,
        completedDistanceKm: Double? = nil,
        averagePaceSecondsPerKm: Int? = nil,
        cardioIntensityLabel: String? = nil,
        perceivedEffort: Int? = nil,
        targetCalories: Int? = nil,
        routePoints: [RouteCoordinate] = [],
        stepCount: Int? = nil,
        poolLengthMeters: Double? = nil,
        swimLapCount: Int? = nil,
        targetSwimLaps: Int? = nil,
        swimPaceSecondsPer100m: Int? = nil,
        pausedDurationSeconds: Int = 0,
        waterSport: WaterSportSessionSnapshot? = nil,
        rowing: RowingSessionSnapshot? = nil,
        climbing: ClimbingSessionSnapshot? = nil,
        treadmill: TreadmillSessionSnapshot? = nil,
        tennis: TennisSessionSnapshot? = nil,
        endedEarly: Bool = false,
        earlyEndJustification: String? = nil,
        autoEndedByInactivity: Bool = false,
        source: WorkoutSessionSource = .healthFit,
        healthKitUUID: UUID? = nil,
        externalSourceName: String? = nil,
        duoTeamId: String? = nil,
        duoTeamName: String? = nil,
        checkInPhotoFileName: String? = nil,
        checkInPhotoStoragePath: String? = nil
    ) {
        self.id = id
        self.workoutSheetId = workoutSheetId
        self.workoutTitle = workoutTitle
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.heartRateSamples = heartRateSamples
        self.caloriesBurned = caloriesBurned
        self.completedExercises = completedExercises
        self.totalExercises = totalExercises
        self.exerciseRecords = exerciseRecords
        self.tookPreWorkout = tookPreWorkout
        self.source = source
        self.healthKitUUID = healthKitUUID
        self.externalSourceName = externalSourceName
        self.targetDistanceKm = targetDistanceKm
        self.completedDistanceKm = completedDistanceKm
        self.averagePaceSecondsPerKm = averagePaceSecondsPerKm
        self.cardioIntensityLabel = cardioIntensityLabel
        self.perceivedEffort = perceivedEffort.map { min(max($0, 1), 10) }
        self.targetCalories = targetCalories
        self.routePoints = routePoints
        self.stepCount = stepCount
        self.poolLengthMeters = poolLengthMeters
        self.swimLapCount = swimLapCount
        self.targetSwimLaps = targetSwimLaps
        self.swimPaceSecondsPer100m = swimPaceSecondsPer100m
        self.pausedDurationSeconds = pausedDurationSeconds
        self.waterSport = waterSport
        self.rowing = rowing
        self.climbing = climbing
        self.treadmill = treadmill
        self.tennis = tennis
        self.endedEarly = endedEarly
        self.earlyEndJustification = earlyEndJustification
        self.autoEndedByInactivity = autoEndedByInactivity
        self.duoTeamId = duoTeamId
        self.duoTeamName = duoTeamName
        self.checkInPhotoFileName = checkInPhotoFileName
        self.checkInPhotoStoragePath = checkInPhotoStoragePath
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        workoutSheetId = try container.decode(UUID.self, forKey: .workoutSheetId)
        workoutTitle = try container.decode(String.self, forKey: .workoutTitle)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        heartRateSamples = try container.decodeIfPresent([HeartRateSample].self, forKey: .heartRateSamples) ?? []
        caloriesBurned = try container.decodeIfPresent(Double.self, forKey: .caloriesBurned) ?? 0
        completedExercises = try container.decodeIfPresent(Int.self, forKey: .completedExercises) ?? 0
        totalExercises = try container.decodeIfPresent(Int.self, forKey: .totalExercises) ?? 0
        exerciseRecords = try container.decodeIfPresent([ExerciseSessionRecord].self, forKey: .exerciseRecords) ?? []
        tookPreWorkout = try container.decodeIfPresent(Bool.self, forKey: .tookPreWorkout)
        source = try container.decodeIfPresent(WorkoutSessionSource.self, forKey: .source) ?? .healthFit
        healthKitUUID = try container.decodeIfPresent(UUID.self, forKey: .healthKitUUID)
        externalSourceName = try container.decodeIfPresent(String.self, forKey: .externalSourceName)
        targetDistanceKm = try container.decodeIfPresent(Double.self, forKey: .targetDistanceKm)
        completedDistanceKm = try container.decodeIfPresent(Double.self, forKey: .completedDistanceKm)
        averagePaceSecondsPerKm = try container.decodeIfPresent(Int.self, forKey: .averagePaceSecondsPerKm)
        cardioIntensityLabel = try container.decodeIfPresent(String.self, forKey: .cardioIntensityLabel)
        if let effort = try container.decodeIfPresent(Int.self, forKey: .perceivedEffort) {
            perceivedEffort = min(max(effort, 1), 10)
        } else {
            perceivedEffort = nil
        }
        targetCalories = try container.decodeIfPresent(Int.self, forKey: .targetCalories)
        routePoints = try container.decodeIfPresent([RouteCoordinate].self, forKey: .routePoints) ?? []
        stepCount = try container.decodeIfPresent(Int.self, forKey: .stepCount)
        poolLengthMeters = try container.decodeIfPresent(Double.self, forKey: .poolLengthMeters)
        swimLapCount = try container.decodeIfPresent(Int.self, forKey: .swimLapCount)
        targetSwimLaps = try container.decodeIfPresent(Int.self, forKey: .targetSwimLaps)
        swimPaceSecondsPer100m = try container.decodeIfPresent(Int.self, forKey: .swimPaceSecondsPer100m)
        pausedDurationSeconds = try container.decodeIfPresent(Int.self, forKey: .pausedDurationSeconds) ?? 0
        waterSport = try container.decodeIfPresent(WaterSportSessionSnapshot.self, forKey: .waterSport)
        rowing = try container.decodeIfPresent(RowingSessionSnapshot.self, forKey: .rowing)
        climbing = try container.decodeIfPresent(ClimbingSessionSnapshot.self, forKey: .climbing)
        treadmill = try container.decodeIfPresent(TreadmillSessionSnapshot.self, forKey: .treadmill)
        tennis = try container.decodeIfPresent(TennisSessionSnapshot.self, forKey: .tennis)
        endedEarly = try container.decodeIfPresent(Bool.self, forKey: .endedEarly) ?? false
        earlyEndJustification = try container.decodeIfPresent(String.self, forKey: .earlyEndJustification)
        autoEndedByInactivity = try container.decodeIfPresent(Bool.self, forKey: .autoEndedByInactivity) ?? false
        duoTeamId = try container.decodeIfPresent(String.self, forKey: .duoTeamId)
        duoTeamName = try container.decodeIfPresent(String.self, forKey: .duoTeamName)
        checkInPhotoFileName = try container.decodeIfPresent(String.self, forKey: .checkInPhotoFileName)
        checkInPhotoStoragePath = try container.decodeIfPresent(String.self, forKey: .checkInPhotoStoragePath)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(workoutSheetId, forKey: .workoutSheetId)
        try container.encode(workoutTitle, forKey: .workoutTitle)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encodeIfPresent(endedAt, forKey: .endedAt)
        try container.encode(heartRateSamples, forKey: .heartRateSamples)
        try container.encode(caloriesBurned, forKey: .caloriesBurned)
        try container.encode(completedExercises, forKey: .completedExercises)
        try container.encode(totalExercises, forKey: .totalExercises)
        try container.encode(exerciseRecords, forKey: .exerciseRecords)
        try container.encodeIfPresent(tookPreWorkout, forKey: .tookPreWorkout)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(healthKitUUID, forKey: .healthKitUUID)
        try container.encodeIfPresent(externalSourceName, forKey: .externalSourceName)
        try container.encodeIfPresent(targetDistanceKm, forKey: .targetDistanceKm)
        try container.encodeIfPresent(completedDistanceKm, forKey: .completedDistanceKm)
        try container.encodeIfPresent(averagePaceSecondsPerKm, forKey: .averagePaceSecondsPerKm)
        try container.encodeIfPresent(cardioIntensityLabel, forKey: .cardioIntensityLabel)
        try container.encodeIfPresent(perceivedEffort, forKey: .perceivedEffort)
        try container.encodeIfPresent(targetCalories, forKey: .targetCalories)
        if !routePoints.isEmpty {
            try container.encode(routePoints, forKey: .routePoints)
        }
        try container.encodeIfPresent(stepCount, forKey: .stepCount)
        try container.encodeIfPresent(poolLengthMeters, forKey: .poolLengthMeters)
        try container.encodeIfPresent(swimLapCount, forKey: .swimLapCount)
        try container.encodeIfPresent(targetSwimLaps, forKey: .targetSwimLaps)
        try container.encodeIfPresent(swimPaceSecondsPer100m, forKey: .swimPaceSecondsPer100m)
        if pausedDurationSeconds > 0 {
            try container.encode(pausedDurationSeconds, forKey: .pausedDurationSeconds)
        }
        try container.encodeIfPresent(waterSport, forKey: .waterSport)
        try container.encodeIfPresent(rowing, forKey: .rowing)
        try container.encodeIfPresent(climbing, forKey: .climbing)
        try container.encodeIfPresent(treadmill, forKey: .treadmill)
        try container.encodeIfPresent(tennis, forKey: .tennis)
        try container.encode(endedEarly, forKey: .endedEarly)
        try container.encodeIfPresent(earlyEndJustification, forKey: .earlyEndJustification)
        try container.encode(autoEndedByInactivity, forKey: .autoEndedByInactivity)
        try container.encodeIfPresent(duoTeamId, forKey: .duoTeamId)
        try container.encodeIfPresent(duoTeamName, forKey: .duoTeamName)
        try container.encodeIfPresent(checkInPhotoFileName, forKey: .checkInPhotoFileName)
        try container.encodeIfPresent(checkInPhotoStoragePath, forKey: .checkInPhotoStoragePath)
    }

    private enum CodingKeys: String, CodingKey {
        case id, workoutSheetId, workoutTitle, startedAt, endedAt
        case heartRateSamples, caloriesBurned, completedExercises, totalExercises
        case exerciseRecords, tookPreWorkout
        case source, healthKitUUID, externalSourceName
        case targetDistanceKm, completedDistanceKm, averagePaceSecondsPerKm, cardioIntensityLabel, perceivedEffort
        case targetCalories, routePoints, stepCount, pausedDurationSeconds
        case poolLengthMeters, swimLapCount, targetSwimLaps, swimPaceSecondsPer100m
        case waterSport, rowing, climbing, treadmill, tennis
        case endedEarly, earlyEndJustification, autoEndedByInactivity
        case duoTeamId, duoTeamName, checkInPhotoFileName, checkInPhotoStoragePath
    }

    var hasCheckInPhoto: Bool {
        if let checkInPhotoFileName, !checkInPhotoFileName.isEmpty { return true }
        if let checkInPhotoStoragePath, !checkInPhotoStoragePath.isEmpty { return true }
        return false
    }

    var isExternalHealthKitSession: Bool {
        source == .appleHealthExternal || healthKitUUID != nil
    }

    var duration: TimeInterval {
        (endedAt ?? .now).timeIntervalSince(startedAt)
    }

    /// Tempo ativo de treino (duração de parede menos pausas).
    var activeDurationSeconds: Int {
        max(0, Int(duration) - max(0, pausedDurationSeconds))
    }

    var averageHeartRate: Double {
        guard !heartRateSamples.isEmpty else { return 0 }
        return heartRateSamples.map(\.bpm).reduce(0, +) / Double(heartRateSamples.count)
    }

    /// Rótulo de esforço 1…10 (estilo Apple Fitness).
    var perceivedEffortLabel: String? {
        guard let perceivedEffort else { return nil }
        switch perceivedEffort {
        case 1...2: return "Muito fácil"
        case 3...4: return "Fácil"
        case 5...6: return "Moderado"
        case 7...8: return "Difícil"
        default: return "Máximo"
        }
    }

    /// Natação (título ou dados de piscina/voltas).
    var isSwimmingSession: Bool {
        let title = workoutTitle.lowercased()
        if title.contains("natação") || title.contains("natacao") { return true }
        if swimLapCount != nil || poolLengthMeters != nil { return true }
        return false
    }

    /// Sessão com mapa GPS outdoor (Corrida, caminhada, Bicicleta pedal, Mountain bike, Surf, Kite, Remo, Tênis outdoor).
    /// Esteira ergométrica é indoor e nunca entra aqui.
    var isOutdoorGPSCardio: Bool {
        if isTreadmillSession { return false }
        if isRunningSession { return true }
        if isOutdoorWalkingSession { return true }
        if isOutdoorCyclingSession { return true }
        if isWaterSportSession { return true }
        if isRowingSession { return true }
        if isTennisSession, let tennis, tennis.surface.isOutdoor { return true }
        if !routePoints.isEmpty { return true }
        return false
    }

    var isTreadmillSession: Bool {
        if treadmill != nil { return true }
        let title = workoutTitle.lowercased()
        return title.contains("esteira")
    }

    var isWaterSportSession: Bool {
        isKitesurfSession || isSurfSession
    }

    var isKitesurfSession: Bool {
        if let waterSport { return waterSport.isKitesurf }
        if exerciseRecordsIndicateKitesurf { return true }
        return Self.titleIndicatesKitesurf(workoutTitle)
    }

    var isSurfSession: Bool {
        if let waterSport { return !waterSport.isKitesurf }
        if isKitesurfSession { return false }
        if exerciseRecordsIndicateSurf { return true }
        return Self.titleIndicatesSurf(workoutTitle)
    }

    var isTennisSession: Bool {
        if tennis != nil { return true }
        let title = workoutTitle.lowercased()
        if title.contains("tênis") || title.contains("tenis") { return true }
        return exerciseRecords.contains { record in
            let n = record.exerciseName.lowercased()
            return n.contains("tênis") || n.contains("tenis")
        }
    }

    private var exerciseRecordsIndicateKitesurf: Bool {
        exerciseRecords.contains { record in
            let n = record.exerciseName.lowercased()
            return n.contains("kitesurf") || n.contains("kite surf")
        }
    }

    private var exerciseRecordsIndicateSurf: Bool {
        exerciseRecords.contains { record in
            let n = record.exerciseName.lowercased()
            if n.contains("kitesurf") || n.contains("kite surf") { return false }
            let tokens = n.split { !$0.isLetter }.map(String.init)
            return tokens.contains("surf") || tokens.contains("surfing")
        }
    }

    private static func titleIndicatesKitesurf(_ title: String) -> Bool {
        let t = title.lowercased()
        return t.contains("kitesurf") || t.contains("kite surf")
    }

    private static func titleIndicatesSurf(_ title: String) -> Bool {
        if titleIndicatesKitesurf(title) { return false }
        let t = title.lowercased()
        if t.contains("— surf") || t.contains("- surf") { return true }
        let tokens = t.split { !$0.isLetter && $0 != "'" }.map(String.init)
        return tokens.contains("surf") || tokens.contains("surfing")
    }

    var isRowingSession: Bool {
        if rowing != nil { return true }
        let title = workoutTitle.lowercased()
        return title.contains("remo") || title.contains("rowing") || title.contains("skiff")
    }

    /// Caminhada outdoor pelo título (Caminhada, Caminhada Rápida, Walking…; não "Farmer's Walk").
    var isOutdoorWalkingSession: Bool {
        if isWaterSportSession || isRowingSession { return false }
        let title = workoutTitle.lowercased()
        if title.contains("caminhada") { return true }
        if title.contains("walking") { return true }
        // "Walk" só em contexto de cardio (evita exercícios como Farmer's Walk).
        if title.contains("walk"), title.contains("cardio") { return true }
        return false
    }

    /// Mountain bike / Bicicleta pedal pelo título.
    var isOutdoorCyclingSession: Bool {
        if isWaterSportSession || isRowingSession { return false }
        let title = workoutTitle.lowercased()
        if title.contains("ergométrica") || title.contains("ergometrica") || title.contains("indoor cycle") {
            return false
        }
        return title.contains("mountain bike")
            || title.contains("bicicleta pedal")
            || title.contains("bike outdoor")
            || title.contains("ciclismo")
            || (title.contains("bike") && title.contains("cardio"))
            || (title.contains("pedal") && title.contains("cardio"))
    }

    /// Corrida (título ou heurística legado).
    var isRunningSession: Bool {
        if isSwimmingSession { return false }
        if isTreadmillSession { return false }
        if isTennisSession { return false }
        if isOutdoorWalkingSession || isOutdoorCyclingSession || isWaterSportSession || isRowingSession {
            return false
        }
        let title = workoutTitle.lowercased()
        if title.contains("corrida") { return true }
        // Rota GPS sem título de bike/caminhada ainda conta como corrida legado.
        if !routePoints.isEmpty {
            return true
        }
        if stepCount != nil, completedDistanceKm != nil || targetDistanceKm != nil {
            return true
        }
        return false
    }

    /// Métrica para colorir a rota no mapa / card.
    var routePerformanceMetric: RoutePerformanceMetric {
        if isOutdoorCyclingSession || isWaterSportSession || isRowingSession { return .speed }
        return .pace
    }

    /// Distância exibida: GPS concluída ou soma da polyline (sem pausa).
    /// Não usa a meta como “km percorridos” (evita card 5,00 km sem GPS).
    var displayDistanceKm: Double {
        let fromRoute = RunTrackingMath.distanceKm(from: routePoints, excludingPaused: true)
        let gpsKm: Double = {
            if let completed = completedDistanceKm, completed > 0 {
                // Se a rota for maior (ex.: completed gravado parcial), preferir a polyline.
                return max(completed, fromRoute)
            }
            return fromRoute
        }()
        // Corrida/caminhada histórica: corrige km GPS subestimado com pedômetro (ex.: 0,12 km / 32 min).
        guard isOutdoorGPSCardio, isRunningSession || isOutdoorWalkingSession else {
            return gpsKm
        }
        return RunTrackingMath.reconciledOutdoorDistanceKm(
            gpsKm: gpsKm,
            stepCount: stepCount,
            elapsedSeconds: activeDurationSeconds,
            usesFootTracking: true
        )
    }

    /// Velocidade média em km/h (bike / outdoor com distância).
    var displayAverageSpeedKmh: Double? {
        let km = displayDistanceKm
        guard km > 0.05, activeDurationSeconds > 0 else { return nil }
        let hours = Double(activeDurationSeconds) / 3600.0
        guard hours > 0 else { return nil }
        return km / hours
    }

    /// Ritmo em s/km: gravado ou tempo ativo ÷ distância.
    var displayPaceSecondsPerKm: Int? {
        if let pace = averagePaceSecondsPerKm, pace > 0 { return pace }
        let km = displayDistanceKm
        guard km > 0.05 else { return nil }
        return max(1, Int((Double(activeDurationSeconds) / km).rounded()))
    }

    var totalRestSeconds: Int {
        exerciseRecords.reduce(0) { $0 + $1.restSeconds }
    }

    var totalExerciseSeconds: Int {
        exerciseRecords.reduce(0) { $0 + $1.elapsedSeconds }
    }

    /// Programa de musculação desta sessão (usa a ficha quando disponível).
    func musculacaoProgram(resolvingSheet sheet: WorkoutSheet?) -> MusculacaoProgram? {
        MusculacaoProgram.resolve(sheet: sheet, fallbackTitle: workoutTitle)
    }

    /// Nome curto da modalidade para cards de postagem (ex.: “Kitesurf”, “Corrida”, “Respiração Consciente”).
    var completedModalityTitle: String {
        let raw = workoutTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "Treino" }
        let lower = raw.lowercased()

        // Meditação — <tópico>
        if lower.hasPrefix("meditação") || lower.hasPrefix("meditacao") {
            if let dash = raw.range(of: "—") ?? raw.range(of: "-") {
                let topic = raw[dash.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !topic.isEmpty { return topic }
            }
            return "Meditação"
        }

        // Cardio — <modalidade> · extras  /  Cardio — Corrida livre
        if lower.hasPrefix("cardio") {
            var rest = raw
            for prefix in ["Cardio — ", "Cardio - ", "Cardio – ", "Cardio: ", "Cardio "] {
                if rest.lowercased().hasPrefix(prefix.lowercased()) {
                    rest = String(rest.dropFirst(prefix.count))
                    break
                }
            }
            rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            // Só o primeiro segmento (antes de · ou |).
            if let sep = rest.range(of: "·") ?? rest.range(of: "|") {
                rest = String(rest[..<sep.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // Casar catálogo de cardio (nome mais longo primeiro).
            if let match = CardioExercise.catalog
                .sorted(by: { $0.name.count > $1.name.count })
                .first(where: { rest.localizedCaseInsensitiveContains($0.name) }) {
                return match.name
            }
            if isKitesurfSession { return "Kitesurf" }
            if isSurfSession { return "Surf" }
            if isSwimmingSession { return "Natação" }
            if isOutdoorCyclingSession { return "Bicicleta pedal" }
            if isOutdoorWalkingSession { return "Caminhada" }
            if isRunningSession { return "Corrida" }
            // Remove sufixos tipo "livre" / distâncias.
            let cleaned = rest
                .replacingOccurrences(of: #"\s+livre$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s+\d+([.,]\d+)?\s*km$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "Cardio" : cleaned
        }

        // Programas de força / casa / mobilidade — manter título do treino.
        return raw
    }

    /// Cópia enxuta para JSON/UserDefaults. Rotas GPS longas travavam a UI ao serializar.
    func compactedForPersistence(
        maxRoutePoints: Int = 500,
        maxHeartRateSamples: Int = 240
    ) -> WorkoutSession {
        var copy = self
        copy.routePoints = routePoints.downsampledPreservingEnds(maxCount: maxRoutePoints)
        copy.heartRateSamples = heartRateSamples.downsampledPreservingEnds(maxCount: maxHeartRateSamples)
        return copy
    }

    var needsPersistenceCompaction: Bool {
        routePoints.count > 500 || heartRateSamples.count > 240
    }
}

enum DurationFormatting {
    static func format(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// Relógio em tempo real H:MM:SS (sempre com horas).
    static func formatElapsedClock(seconds: Int) -> String {
        let safe = max(0, seconds)
        let hours = safe / 3600
        let minutes = (safe % 3600) / 60
        let secs = safe % 60
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
}

/// Contagem de séries no formato "1/1 de 3", "1/2 de 3", "3/3 de 3".
enum SetProgressFormatting {
    /// Série em andamento (1-based). Com todas concluídas, retorna o total.
    static func currentSet(completed: Int, totalSets: Int) -> Int {
        let total = max(totalSets, 1)
        let done = min(max(completed, 0), total)
        if done >= total { return total }
        return done + 1
    }

    /// Ex.: total 3 → "1/1 de 3", "1/2 de 3", "3/3 de 3".
    /// Total 4/5 segue o mesmo modelo (na última: "4/4 de 4", "5/5 de 5").
    static func progressLabel(completed: Int, totalSets: Int) -> String {
        let total = max(totalSets, 1)
        let done = min(max(completed, 0), total)
        if done >= total {
            return "\(total)/\(total) de \(total)"
        }
        let current = done + 1
        if done == 0 {
            return "1/1 de \(total)"
        }
        if current == total {
            return "\(total)/\(total) de \(total)"
        }
        return "\(done)/\(current) de \(total)"
    }

    static func isLastSet(completed: Int, totalSets: Int) -> Bool {
        let total = max(totalSets, 1)
        let done = min(max(completed, 0), total)
        return done >= total - 1
    }
}

private extension Array {
    func downsampledPreservingEnds(maxCount: Int) -> [Element] {
        guard count > maxCount, maxCount >= 2 else { return self }
        let step = Double(count - 1) / Double(maxCount - 1)
        var result: [Element] = []
        result.reserveCapacity(maxCount)
        var lastIndex = -1
        for i in 0..<maxCount {
            let index = Swift.min(count - 1, Int((Double(i) * step).rounded()))
            if index == lastIndex { continue }
            result.append(self[index])
            lastIndex = index
        }
        if lastIndex != count - 1 {
            result.append(self[count - 1])
        }
        return result
    }
}

struct HeartRateSample: Identifiable, Codable {
    var id: UUID
    var timestamp: Date
    var bpm: Double

    init(id: UUID = UUID(), timestamp: Date = .now, bpm: Double) {
        self.id = id
        self.timestamp = timestamp
        self.bpm = bpm
    }
}

struct DailyHealthMetric: Identifiable, Codable, Sendable {
    var id: UUID
    var date: Date
    var steps: Int
    var activeCalories: Double
    var restingHeartRate: Double
    var workoutMinutes: Int

    init(
        id: UUID = UUID(),
        date: Date,
        steps: Int = 0,
        activeCalories: Double = 0,
        restingHeartRate: Double = 0,
        workoutMinutes: Int = 0
    ) {
        self.id = id
        self.date = date
        self.steps = steps
        self.activeCalories = activeCalories
        self.restingHeartRate = restingHeartRate
        self.workoutMinutes = workoutMinutes
    }
}
