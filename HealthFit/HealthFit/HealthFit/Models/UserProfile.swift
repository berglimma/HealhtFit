import SwiftUI
import Foundation

enum Biotype: String, CaseIterable, Codable, Identifiable {
    case ectomorph = "Ectomorfo"
    case mesomorph = "Mesomorfo"
    case endomorph = "Endomorfo"

    var id: String { rawValue }

    var description: String {
        switch self {
        case .ectomorph: return "Metabolismo acelerado, dificuldade em ganhar massa"
        case .mesomorph: return "Facilidade em ganhar músculo e perder gordura"
        case .endomorph: return "Tendência a acumular gordura, ganho de massa moderado"
        }
    }

    /// Como identificar o biotipo no espelho e no dia a dia.
    var identificationGuide: String {
        switch self {
        case .ectomorph:
            return "Corpo magro, ombros e quadris estreitos, pulsos e tornozelos finos. Ganha pouco peso mesmo comendo bastante."
        case .mesomorph:
            return "Ombros largos, cintura marcada e estrutura atlética. Ganha músculo e perde gordura com relativa facilidade."
        case .endomorph:
            return "Estrutura mais arredondada, acumula gordura com facilidade (cintura e quadril). Ganha peso mais rápido que os outros biotipos."
        }
    }

    var icon: String {
        switch self {
        case .ectomorph: return "figure.walk"
        case .mesomorph: return "figure.strengthtraining.traditional"
        case .endomorph: return "figure.arms.open"
        }
    }
    var color: Color {
        switch self {
        case .ectomorph:
            return .blue
        case .mesomorph:
            return .green
        case .endomorph:
            return .orange
        }
    }
}

enum FitnessGoal: String, CaseIterable, Codable, Identifiable {
    case muscleGain = "Ganho de Massa"
    case fatLoss = "Perda de Gordura"
    case maintenance = "Manutenção"
    case endurance = "Resistência"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .muscleGain: return "dumbbell.fill"
        case .fatLoss: return "flame.fill"
        case .maintenance: return "equal.circle.fill"
        case .endurance: return "heart.fill"
        }
    }
    
    var color: Color {
        switch self {
        case .muscleGain:
            return .green

        case .fatLoss:
            return .red

        case .maintenance:
            return .blue

        case .endurance:
            return .orange
        }
    }
}

enum Gender: String, CaseIterable, Codable, Identifiable, Hashable {
    case male = "Masculino"
    case female = "Feminino"

    var id: String { rawValue }
}

/// Papel informado no perfil: aluno, personal, nutricionista ou os dois profissionais.
enum UserAccountRole: String, CaseIterable, Codable, Identifiable {
    case student = "Aluno"
    case personal = "Personal"
    case nutritionist = "Nutricionista"
    case personalAndNutritionist = "Personal e Nutrição"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .student: return "figure.run"
        case .personal: return "figure.strengthtraining.traditional"
        case .nutritionist: return "leaf.fill"
        case .personalAndNutritionist: return "person.2.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .student:
            return Color.green
        case .personal:
            return Color.blue
        case .nutritionist:
            return Color.orange
        case .personalAndNutritionist:
            return Color.red
        }
    }

    var localizedTitle: String {
        switch self {
        case .student: return L10n.Profile.accountRoleStudent
        case .personal: return L10n.Profile.accountRolePersonal
        case .nutritionist: return L10n.Profile.accountRoleNutritionist
        case .personalAndNutritionist: return L10n.Profile.accountRolePersonalAndNutrition
        }
    }

    var isPersonalProfessional: Bool {
        self == .personal || self == .personalAndNutritionist
    }

    var isNutritionProfessional: Bool {
        self == .nutritionist || self == .personalAndNutritionist
    }
}

// MARK: - Ciclo menstrual (perfil feminino)

/// Dados informados pela usuária para estimar a fase do ciclo.
/// Ficam só no perfil da conta — não entram no diretório público.
struct MenstrualCycleProfile: Codable, Equatable {
    var tracksCycle: Bool
    var lastPeriodStart: Date?
    var cycleLengthDays: Int
    var periodLengthDays: Int

    static let inactive = MenstrualCycleProfile(
        tracksCycle: false,
        lastPeriodStart: nil,
        cycleLengthDays: 28,
        periodLengthDays: 5
    )

    static let minCycleLength = 21
    static let maxCycleLength = 45
    static let minPeriodLength = 2
    static let maxPeriodLength = 10

    var isConfigured: Bool {
        tracksCycle && lastPeriodStart != nil
    }

    func clamped() -> MenstrualCycleProfile {
        var copy = self
        copy.cycleLengthDays = min(max(cycleLengthDays, Self.minCycleLength), Self.maxCycleLength)
        copy.periodLengthDays = min(max(periodLengthDays, Self.minPeriodLength), Self.maxPeriodLength)
        if let start = lastPeriodStart {
            copy.lastPeriodStart = Calendar.current.startOfDay(for: start)
        }
        return copy
    }
}

enum MenstrualCyclePhase: String, Equatable {
    case menstrual
    case follicular
    case ovulation
    case luteal
    case unknown

    var displayName: String {
        switch self {
        case .menstrual: return "Menstruação"
        case .follicular: return "Fase folicular"
        case .ovulation: return "Ovulação"
        case .luteal: return "Fase lútea"
        case .unknown: return "Não informado"
        }
    }

    /// Menstruação e fase lútea concentram retenção de líquido e inchaço.
    var isUnfavorableForBodyMeasurements: Bool {
        self == .menstrual || self == .luteal || self == .ovulation
    }
}

struct MenstrualCycleSnapshot: Equatable {
    let cycleDay: Int
    let cycleLengthDays: Int
    let phase: MenstrualCyclePhase
    let projectedPeriodStart: Date
}

enum MenstrualCycleCalendar {
    /// Dia 1 = primeiro dia da menstruação (início do ciclo).
    static func snapshot(
        _ cycle: MenstrualCycleProfile,
        on date: Date = .now,
        calendar: Calendar = .current
    ) -> MenstrualCycleSnapshot? {
        let cycle = cycle.clamped()
        guard cycle.isConfigured, let lastStart = cycle.lastPeriodStart else { return nil }
        let length = cycle.cycleLengthDays
        let dayStart = calendar.startOfDay(for: date)
        let recorded = calendar.startOfDay(for: lastStart)
        let projected = projectedPeriodStart(
            lastRecorded: recorded,
            cycleLengthDays: length,
            on: dayStart,
            calendar: calendar
        )
        let elapsed = calendar.dateComponents([.day], from: projected, to: dayStart).day ?? 0
        let cycleDay = min(max(elapsed + 1, 1), length)
        let phase = phase(
            cycleDay: cycleDay,
            cycleLengthDays: length,
            periodLengthDays: cycle.periodLengthDays
        )
        return MenstrualCycleSnapshot(
            cycleDay: cycleDay,
            cycleLengthDays: length,
            phase: phase,
            projectedPeriodStart: projected
        )
    }

    static func projectedPeriodStart(
        lastRecorded: Date,
        cycleLengthDays: Int,
        on date: Date,
        calendar: Calendar = .current
    ) -> Date {
        let day = calendar.startOfDay(for: date)
        let start = calendar.startOfDay(for: lastRecorded)
        guard start <= day else { return start }
        let days = calendar.dateComponents([.day], from: start, to: day).day ?? 0
        let elapsedCycles = days / max(cycleLengthDays, 1)
        return calendar.date(byAdding: .day, value: elapsedCycles * cycleLengthDays, to: start) ?? start
    }

    static func phase(
        cycleDay: Int,
        cycleLengthDays: Int,
        periodLengthDays: Int
    ) -> MenstrualCyclePhase {
        let periodEnd = max(periodLengthDays, 1)
        if cycleDay <= periodEnd { return .menstrual }
        let ovulationDay = max(periodEnd + 2, cycleLengthDays - 14)
        if abs(cycleDay - ovulationDay) <= 1 { return .ovulation }
        if cycleDay < ovulationDay { return .follicular }
        return .luteal
    }

    static func nextPeriodStart(
        from snapshot: MenstrualCycleSnapshot,
        calendar: Calendar = .current
    ) -> Date {
        calendar.date(
            byAdding: .day,
            value: snapshot.cycleLengthDays,
            to: snapshot.projectedPeriodStart
        ) ?? snapshot.projectedPeriodStart
    }
}

struct MenstrualCycleMeasurementAdvice: Equatable {
    let title: String
    let message: String
    let phaseLabel: String
    let cycleDay: Int
    let hasMeasurementChanges: Bool

    /// Texto educativo (não é diagnóstico). Baseado em retenção de líquido na fase lútea e na menstruação.
    static let bodyMeasurementExplanation = """
    Na menstruação e na fase lútea (depois da ovulação até o próximo ciclo), estrogênio e progesterona alteram o equilíbrio de sódio e água. O corpo retém líquido — inchaço em abdômen, cintura, quadril e mamas é comum — e o intestino pode ficar mais lento. Isso costuma subir o peso e as circunferências em cerca de 0,5 a 2 kg (às vezes um pouco mais), sem ser ganho de gordura ou músculo.

    A variação tende a recuar quando os hormônios se estabilizam, em geral na fase folicular, alguns dias após o fim do fluxo. Por isso esta não é a melhor época para uma avaliação comparativa: a diferença pode ser retenção de líquido, não evolução real. Prefira repetir as medidas depois da menstruação, sempre na mesma fase do ciclo.

    Esta informação é educativa e não substitui orientação médica.
    """

    static func make(
        gender: Gender,
        cycle: MenstrualCycleProfile,
        measurementDate: Date = .now,
        hasMeasurementChanges: Bool
    ) -> MenstrualCycleMeasurementAdvice? {
        guard gender == .female else { return nil }
        guard let snapshot = MenstrualCycleCalendar.snapshot(cycle, on: measurementDate) else { return nil }
        guard snapshot.phase.isUnfavorableForBodyMeasurements else { return nil }

        let title = hasMeasurementChanges
            ? "Não é a melhor época para avaliar estas mudanças"
            : "Não é a melhor época para avaliar medidas"

        let lead = hasMeasurementChanges
            ? "As circunferências variaram, mas você está no dia \(snapshot.cycleDay) do ciclo (\(snapshot.phase.displayName.lowercased()))."
            : "Hoje é o dia \(snapshot.cycleDay) do ciclo (\(snapshot.phase.displayName.lowercased()))."

        return MenstrualCycleMeasurementAdvice(
            title: title,
            message: "\(lead) \(Self.bodyMeasurementExplanation)",
            phaseLabel: snapshot.phase.displayName,
            cycleDay: snapshot.cycleDay,
            hasMeasurementChanges: hasMeasurementChanges
        )
    }
}

// MARK: - Modalidades praticadas

/// IDs estáveis das modalidades que o usuário pode marcar no perfil.
enum PracticeModalityID {
    static let strength = "strength"
    static let home = "home"
    static let meditation = "meditation"
    /// Card "Luta" (hub de modalidades de combate) — fora do catálogo de cardio.
    static let fight = "cardio.Luta"
    /// Card "CrossFit" na musculação (hub Treino Crossfit + Método Hyrox).
    static let crossfit = "strength.CrossFit"
    /// ID antigo (cardio) — migrado para `crossfit` no perfil.
    static let crossfitLegacy = "cardio.CrossFit"

    static func cardio(_ exerciseName: String) -> String {
        "cardio.\(exerciseName)"
    }

    /// Lista completa usada como padrão (perfil antigo / vazio = todas).
    static var allDefaultIDs: [String] {
        [strength, home, crossfit, meditation] + CardioExercise.catalog.map { cardio($0.name) } + [fight]
    }
}

enum PracticeModalityGroup: String, CaseIterable, Identifiable {
    case training = "Treino"
    case cardio = "Cardio"
    case recovery = "Recuperação"

    var id: String { rawValue }
}

struct PracticeModalityOption: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let group: PracticeModalityGroup
    let detail: String

    static let catalog: [PracticeModalityOption] = {
        var items: [PracticeModalityOption] = [
            PracticeModalityOption(
                id: PracticeModalityID.strength,
                title: "Musculação",
                icon: "dumbbell.fill",
                group: .training,
                detail: "Programas academia e mobilidade"
            ),
            PracticeModalityOption(
                id: PracticeModalityID.home,
                title: "Treino em casa",
                icon: "house.fill",
                group: .training,
                detail: "Peso corporal, HIIT e core"
            ),
            PracticeModalityOption(
                id: PracticeModalityID.crossfit,
                title: "CrossFit",
                icon: "figure.cross.training",
                group: .training,
                detail: "WODs (AMRAP/EMOM) e Método Hyrox"
            )
        ]
        items += CardioExercise.catalog.map { exercise in
            PracticeModalityOption(
                id: PracticeModalityID.cardio(exercise.name),
                title: exercise.name,
                icon: exercise.icon,
                group: .cardio,
                detail: exercise.description
            )
        }
        items.append(
            PracticeModalityOption(
                id: PracticeModalityID.fight,
                title: "Luta",
                icon: "figure.boxing",
                group: .cardio,
                detail: "Boxe, Muay Thai, Jiu-Jitsu, MMA e outras modalidades"
            )
        )
        items.append(
            PracticeModalityOption(
                id: PracticeModalityID.meditation,
                title: "Meditação",
                icon: "brain.head.profile",
                group: .recovery,
                detail: "Respiração, foco e relaxamento"
            )
        )
        return items
    }()

    static func options(in group: PracticeModalityGroup) -> [PracticeModalityOption] {
        catalog.filter { $0.group == group }
    }
}

/// Circunferências corporais em centímetros (valores opcionais).
struct BodyMeasurements: Codable, Equatable {
    var neckCm: Double?
    var shouldersCm: Double?
    var chestCm: Double?
    var rightArmCm: Double?
    var leftArmCm: Double?
    var waistCm: Double?
    var abdomenCm: Double?
    var hipCm: Double?
    var rightThighCm: Double?
    var leftThighCm: Double?
    var rightCalfCm: Double?
    var leftCalfCm: Double?
    var measuredAt: Date?

    // Percentual de gordura por região (avaliação profissional, %).
    var chestFatPercent: Double? = nil
    var coreFatPercent: Double? = nil
    var deltoidsFatPercent: Double? = nil
    var bicepsFatPercent: Double? = nil
    var forearmsFatPercent: Double? = nil
    var quadsFatPercent: Double? = nil
    var adductorsFatPercent: Double? = nil
    var calvesFatPercent: Double? = nil
    /// % gordura corporal total (Navy ou média regional / override do personal).
    var bodyFatPercent: Double? = nil

    static let empty = BodyMeasurements()
    static let comparisonIntervalDays = 30

    var hasAnyValue: Bool {
        labeledValues.contains { $0.value != nil } || hasAnyFatPercent
    }

    var hasAnyFatPercent: Bool {
        regionalFatLabeledValues.contains { $0.value != nil } || (bodyFatPercent ?? 0) > 0
    }

    func hasSameCircumferences(as other: BodyMeasurements) -> Bool {
        zip(labeledValues, other.labeledValues).allSatisfy { $0.value == $1.value }
    }

    var labeledValues: [(label: String, value: Double?)] {
        [
            ("Pescoço", neckCm),
            ("Ombros", shouldersCm),
            ("Peito", chestCm),
            ("Braço direito", rightArmCm),
            ("Braço esquerdo", leftArmCm),
            ("Cintura", waistCm),
            ("Abdômen", abdomenCm),
            ("Quadril", hipCm),
            ("Coxa direita", rightThighCm),
            ("Coxa esquerda", leftThighCm),
            ("Panturrilha direita", rightCalfCm),
            ("Panturrilha esquerda", leftCalfCm)
        ]
    }

    var regionalFatLabeledValues: [(label: String, value: Double?)] {
        [
            ("Peito", chestFatPercent),
            ("Core", coreFatPercent),
            ("Deltoides", deltoidsFatPercent),
            ("Bíceps", bicepsFatPercent),
            ("Antebraços", forearmsFatPercent),
            ("Quadríceps", quadsFatPercent),
            ("Adutores", adductorsFatPercent),
            ("Panturrilhas", calvesFatPercent)
        ]
    }

    /// Média ponderada simples das regiões preenchidas.
    var averageRegionalFatPercent: Double? {
        let values = regionalFatLabeledValues.compactMap(\.value).filter { $0 > 0 }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// US Navy body-fat estimate (cm). Retorna nil se faltar dado.
    func navyBodyFatPercent(heightCm: Double, gender: Gender) -> Double? {
        guard heightCm > 0,
              let neck = neckCm, neck > 0,
              let waist = waistCm ?? abdomenCm, waist > 0 else { return nil }
        let log10 = { (x: Double) -> Double in Foundation.log10(x) }
        let value: Double
        if gender == .female {
            guard let hip = hipCm, hip > 0, waist + hip - neck > 0 else { return nil }
            value = 495 / (1.29579 - 0.35004 * log10(waist + hip - neck) + 0.22100 * log10(heightCm)) - 450
        } else {
            guard waist - neck > 0 else { return nil }
            value = 495 / (1.0324 - 0.19077 * log10(waist - neck) + 0.15456 * log10(heightCm)) - 450
        }
        guard value.isFinite, value > 1, value < 70 else { return nil }
        return (value * 10).rounded() / 10
    }

    /// Preferência: override manual → Navy → média regional.
    func resolvedBodyFatPercent(heightCm: Double, gender: Gender) -> Double? {
        if let bodyFatPercent, bodyFatPercent > 0 { return bodyFatPercent }
        if let navy = navyBodyFatPercent(heightCm: heightCm, gender: gender) { return navy }
        return averageRegionalFatPercent
    }

    func reportLines(dateFormatter: DateFormatter) -> [String] {
        guard hasAnyValue else { return [] }

        var lines = ["", "Medidas corporais:"]
        if let measuredAt {
            lines.append("Atualizado em: \(dateFormatter.string(from: measuredAt))")
        }

        for (label, value) in labeledValues {
            guard let value else { continue }
            lines.append("\(label): \(Self.formatCm(value))")
        }
        if hasAnyFatPercent {
            lines.append("Gordura por região:")
            for (label, value) in regionalFatLabeledValues {
                guard let value else { continue }
                lines.append("\(label): \(Self.formatPercent(value))")
            }
            if let total = bodyFatPercent ?? averageRegionalFatPercent {
                lines.append("Gordura corporal: \(Self.formatPercent(total))")
            }
        }
        return lines
    }

    static func formatCm(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(value)) cm"
            : String(format: "%.1f cm", value)
    }

    static func formatPercent(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(value))%"
            : String(format: "%.1f%%", value)
    }

    static func formatDelta(_ value: Double) -> String {
        let sign = value > 0 ? "+" : ""
        let formatted = value.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(value))"
            : String(format: "%.1f", value)
        return "\(sign)\(formatted) cm"
    }

    /// Compara medidas anteriores com as atuais e retorna apenas as que variaram.
    static func changes(
        from previous: BodyMeasurements,
        to current: BodyMeasurements
    ) -> [BodyMeasurementChange] {
        zip(previous.labeledValues, current.labeledValues).compactMap { prev, curr in
            guard prev.label == curr.label,
                  let before = prev.value,
                  let after = curr.value else { return nil }
            let delta = after - before
            guard abs(delta) >= 0.05 else { return nil }
            return BodyMeasurementChange(
                label: prev.label,
                previous: before,
                current: after,
                delta: delta
            )
        }
    }

    static func daysBetween(_ from: Date, _ to: Date = .now) -> Int {
        Calendar.current.dateComponents([.day], from: from, to: to).day ?? 0
    }

    /// True quando a medição anterior tem pelo menos 30 dias.
    static func isEligibleForPeriodComparison(
        previous: BodyMeasurements,
        referenceDate: Date = .now
    ) -> Bool {
        guard let measuredAt = previous.measuredAt, previous.hasAnyValue else { return false }
        return daysBetween(measuredAt, referenceDate) >= comparisonIntervalDays
    }
}

struct BodyMeasurementChange: Identifiable, Equatable, Codable {
    let label: String
    let previous: Double
    let current: Double
    let delta: Double

    var id: String { label }

    var directionLabel: String {
        if delta > 0 { return "Aumentou" }
        if delta < 0 { return "Diminuiu" }
        return "Estável"
    }
}

struct BodyMeasurementComparison: Equatable {
    let previous: BodyMeasurements
    let current: BodyMeasurements
    let changes: [BodyMeasurementChange]
    let periodDays: Int

    var hasChanges: Bool { !changes.isEmpty }

    static func make(
        previous: BodyMeasurements,
        current: BodyMeasurements
    ) -> BodyMeasurementComparison? {
        guard previous.hasAnyValue, current.hasAnyValue else { return nil }
        let days: Int = {
            if let from = previous.measuredAt, let to = current.measuredAt {
                return BodyMeasurements.daysBetween(from, to)
            }
            if let from = previous.measuredAt {
                return BodyMeasurements.daysBetween(from)
            }
            return BodyMeasurements.comparisonIntervalDays
        }()

        return BodyMeasurementComparison(
            previous: previous,
            current: current,
            changes: BodyMeasurements.changes(from: previous, to: current),
            periodDays: max(days, 0)
        )
    }

    func reportLines(dateFormatter: DateFormatter) -> [String] {
        var lines = [
            "",
            "Comparativo de medidas (\(periodDays) dia(s)):"
        ]

        if let from = previous.measuredAt, let to = current.measuredAt {
            lines.append("De \(dateFormatter.string(from: from)) até \(dateFormatter.string(from: to))")
        }

        if changes.isEmpty {
            lines.append("Nenhuma medida variou no período.")
            return lines
        }

        lines.append("Medidas que variaram:")
        for change in changes {
            lines.append(
                "• \(change.label): \(BodyMeasurements.formatCm(change.previous)) → \(BodyMeasurements.formatCm(change.current)) (\(BodyMeasurements.formatDelta(change.delta)))"
            )
        }
        return lines
    }
}

/// Experiência declarada do aluno em musculação (hub + IAssistente).
enum MusculacaoTrainingExperience: String, Codable, CaseIterable, Identifiable, Hashable {
    case beginner
    case trainsAlready

    var id: String { rawValue }

    var title: String {
        switch self {
        case .beginner: return "Iniciante"
        case .trainsAlready: return "Já treino"
        }
    }

    var subtitle: String {
        switch self {
        case .beginner: return "Cargas leves e foco em técnica"
        case .trainsAlready: return "Cargas do programa padrão"
        }
    }

    /// Multiplicador sobre cargas de fichas de catálogo (recomendados, Shape, guiados).
    var catalogLoadFactor: Double {
        switch self {
        case .beginner: return 0.55
        case .trainsAlready: return 1.0
        }
    }

    static func scaleCatalogExercises(
        _ exercises: [Exercise],
        experience: MusculacaoTrainingExperience?,
        isCatalogSheet: Bool
    ) -> [Exercise] {
        guard isCatalogSheet, let experience, experience.catalogLoadFactor != 1 else {
            return exercises
        }
        return exercises.map { $0.withScaledRecommendedWeight(factor: experience.catalogLoadFactor) }
    }
}

struct UserProfile: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var displayName: String
    var email: String
    var personalTrainerName: String
    var personalTrainerEmail: String
    /// Usuário declarou que possui personal trainer (libera edição dos campos).
    var usesPersonalTrainer: Bool
    var nutritionistName: String
    var nutritionistEmail: String
    /// Usuário declarou que possui nutricionista (libera edição dos campos).
    var usesNutritionist: Bool
    var accountRole: UserAccountRole
    var biotype: Biotype
    var goal: FitnessGoal
    var gender: Gender
    var weight: Double
    var height: Double
    /// Meta diária de água definida pelo personal (ml). `nil` = usa 35 ml/kg.
    var customDailyWaterML: Int?
    var age: Int
    /// Data de nascimento (obrigatória). Idade é recalculada a partir dela quando presente.
    var dateOfBirth: Date?
    /// ISO-3166 alpha-2 (ex.: BR) para bandeira no perfil.
    var countryCode: String
    var caloricDeficit: Int
    var bodyMeasurements: BodyMeasurements
    /// Snapshot da medição anterior (usado no comparativo de 30 dias).
    var previousBodyMeasurements: BodyMeasurements?
    /// Avaliações anteriores de circunferência (mais recente primeiro). Máx. 2 — o PDF mostra atual + estas = 3.
    var bodyMeasurementHistory: [BodyMeasurements]
    /// Ciclo menstrual — só usado no perfil feminino.
    var menstrualCycle: MenstrualCycleProfile
    /// IDs das modalidades que o usuário pratica (`PracticeModalityID`).
    /// Vazio = todas (compatível com contas antigas).
    var practicedModalityIDs: [String]
    /// Experiência em musculação (perguntada no hub / IAssistente). `nil` = ainda não respondeu.
    var musculacaoTrainingExperience: MusculacaoTrainingExperience?
    /// Última vez que o aluno enviou relatório de treino ao personal (e-mail / compartilhamento).
    var lastTrainerReportSentAt: Date?
    var createdAt: Date
    /// Última alteração local/remota — usado para não sobrescrever dados novos com Firestore antigo.
    var updatedAt: Date

    static let maxCaloricDeficit = 3_000
    /// Avaliações anteriores persistidas (o PDF junta a atual + estas, no máximo 3 no total).
    static let maxStoredPreviousMeasurementEvaluations = 2
    static let maxMeasurementEvaluationsInPDF = 3

    init(
        id: String = UUID().uuidString,
        name: String,
        email: String,
        displayName: String = "",
        personalTrainerName: String = "",
        personalTrainerEmail: String = "",
        usesPersonalTrainer: Bool = false,
        nutritionistName: String = "",
        nutritionistEmail: String = "",
        usesNutritionist: Bool = false,
        accountRole: UserAccountRole = .student,
        biotype: Biotype = .mesomorph,
        goal: FitnessGoal = .muscleGain,
        gender: Gender = .male,
        weight: Double = 75,
        height: Double = 175,
        customDailyWaterML: Int? = nil,
        age: Int = 28,
        dateOfBirth: Date? = nil,
        countryCode: String = CountryOption.defaultCode(),
        caloricDeficit: Int = 400,
        bodyMeasurements: BodyMeasurements = .empty,
        previousBodyMeasurements: BodyMeasurements? = nil,
        bodyMeasurementHistory: [BodyMeasurements] = [],
        menstrualCycle: MenstrualCycleProfile = .inactive,
        practicedModalityIDs: [String] = [],
        musculacaoTrainingExperience: MusculacaoTrainingExperience? = nil,
        lastTrainerReportSentAt: Date? = nil,
        createdAt: Date = .now,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.email = email
        self.personalTrainerName = personalTrainerName
        self.personalTrainerEmail = personalTrainerEmail
        self.usesPersonalTrainer = usesPersonalTrainer
        self.nutritionistName = nutritionistName
        self.nutritionistEmail = nutritionistEmail
        self.usesNutritionist = usesNutritionist
        self.accountRole = accountRole
        self.biotype = biotype
        self.goal = goal
        self.gender = gender
        self.weight = weight
        self.height = height
        self.customDailyWaterML = customDailyWaterML.map { min(max(500, $0), WaterServing.maxDailyIntakeML) }
        self.dateOfBirth = dateOfBirth
        if let dateOfBirth {
            self.age = Self.age(from: dateOfBirth)
        } else {
            self.age = age
        }
        self.countryCode = CountryOption.resolvedCode(countryCode)
        self.caloricDeficit = caloricDeficit
        self.bodyMeasurements = bodyMeasurements
        self.previousBodyMeasurements = previousBodyMeasurements
        self.bodyMeasurementHistory = Array(bodyMeasurementHistory.prefix(Self.maxStoredPreviousMeasurementEvaluations))
        self.menstrualCycle = menstrualCycle.clamped()
        self.practicedModalityIDs = practicedModalityIDs
        self.musculacaoTrainingExperience = musculacaoTrainingExperience
        self.lastTrainerReportSentAt = lastTrainerReportSentAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        email = try container.decode(String.self, forKey: .email)
        personalTrainerName = try container.decodeIfPresent(String.self, forKey: .personalTrainerName) ?? ""
        personalTrainerEmail = try container.decodeIfPresent(String.self, forKey: .personalTrainerEmail) ?? ""
        nutritionistName = try container.decodeIfPresent(String.self, forKey: .nutritionistName) ?? ""
        nutritionistEmail = try container.decodeIfPresent(String.self, forKey: .nutritionistEmail) ?? ""
        // Migração: se já havia e-mail cadastrado, assume que o usuário possui o profissional.
        usesPersonalTrainer = try container.decodeIfPresent(Bool.self, forKey: .usesPersonalTrainer)
            ?? !personalTrainerEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        usesNutritionist = try container.decodeIfPresent(Bool.self, forKey: .usesNutritionist)
            ?? !nutritionistEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        accountRole = try container.decodeIfPresent(UserAccountRole.self, forKey: .accountRole) ?? .student
        biotype = try container.decode(Biotype.self, forKey: .biotype)
        goal = try container.decode(FitnessGoal.self, forKey: .goal)
        gender = try container.decodeIfPresent(Gender.self, forKey: .gender) ?? .male
        weight = try container.decode(Double.self, forKey: .weight)
        height = try container.decode(Double.self, forKey: .height)
        if let customWater = try container.decodeIfPresent(Int.self, forKey: .customDailyWaterML) {
            customDailyWaterML = min(max(500, customWater), WaterServing.maxDailyIntakeML)
        } else {
            customDailyWaterML = nil
        }
        dateOfBirth = try container.decodeIfPresent(Date.self, forKey: .dateOfBirth)
        let decodedAge = try container.decode(Int.self, forKey: .age)
        if let dateOfBirth {
            age = Self.age(from: dateOfBirth)
        } else {
            age = decodedAge
        }
        let rawCountry = try container.decodeIfPresent(String.self, forKey: .countryCode)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if let rawCountry, !rawCountry.isEmpty {
            countryCode = CountryOption.resolvedCode(rawCountry)
        } else {
            countryCode = CountryOption.defaultCode()
        }
        caloricDeficit = try container.decodeIfPresent(Int.self, forKey: .caloricDeficit) ?? 400
        bodyMeasurements = try container.decodeIfPresent(BodyMeasurements.self, forKey: .bodyMeasurements) ?? .empty
        previousBodyMeasurements = try container.decodeIfPresent(BodyMeasurements.self, forKey: .previousBodyMeasurements)
        bodyMeasurementHistory = try container.decodeIfPresent([BodyMeasurements].self, forKey: .bodyMeasurementHistory) ?? []
        if bodyMeasurementHistory.isEmpty, let previous = previousBodyMeasurements, previous.hasAnyValue {
            bodyMeasurementHistory = [previous]
        }
        bodyMeasurementHistory = Array(bodyMeasurementHistory.prefix(Self.maxStoredPreviousMeasurementEvaluations))
        menstrualCycle = (try container.decodeIfPresent(MenstrualCycleProfile.self, forKey: .menstrualCycle) ?? .inactive).clamped()
        practicedModalityIDs = try container.decodeIfPresent([String].self, forKey: .practicedModalityIDs) ?? []
        musculacaoTrainingExperience = try container.decodeIfPresent(
            MusculacaoTrainingExperience.self,
            forKey: .musculacaoTrainingExperience
        )
        lastTrainerReportSentAt = try container.decodeIfPresent(Date.self, forKey: .lastTrainerReportSentAt)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(email, forKey: .email)
        try container.encode(personalTrainerName, forKey: .personalTrainerName)
        try container.encode(personalTrainerEmail, forKey: .personalTrainerEmail)
        try container.encode(usesPersonalTrainer, forKey: .usesPersonalTrainer)
        try container.encode(nutritionistName, forKey: .nutritionistName)
        try container.encode(nutritionistEmail, forKey: .nutritionistEmail)
        try container.encode(usesNutritionist, forKey: .usesNutritionist)
        try container.encode(accountRole, forKey: .accountRole)
        try container.encode(biotype, forKey: .biotype)
        try container.encode(goal, forKey: .goal)
        try container.encode(gender, forKey: .gender)
        try container.encode(weight, forKey: .weight)
        try container.encode(height, forKey: .height)
        try container.encodeIfPresent(customDailyWaterML, forKey: .customDailyWaterML)
        try container.encode(age, forKey: .age)
        try container.encodeIfPresent(dateOfBirth, forKey: .dateOfBirth)
        try container.encode(countryCode, forKey: .countryCode)
        try container.encode(caloricDeficit, forKey: .caloricDeficit)
        try container.encode(bodyMeasurements, forKey: .bodyMeasurements)
        try container.encodeIfPresent(previousBodyMeasurements, forKey: .previousBodyMeasurements)
        try container.encode(bodyMeasurementHistory, forKey: .bodyMeasurementHistory)
        try container.encode(menstrualCycle, forKey: .menstrualCycle)
        try container.encode(practicedModalityIDs, forKey: .practicedModalityIDs)
        try container.encodeIfPresent(musculacaoTrainingExperience, forKey: .musculacaoTrainingExperience)
        try container.encodeIfPresent(lastTrainerReportSentAt, forKey: .lastTrainerReportSentAt)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, displayName, email, personalTrainerName, personalTrainerEmail, usesPersonalTrainer
        case nutritionistName, nutritionistEmail, usesNutritionist, accountRole
        case biotype, goal, gender, weight, height, customDailyWaterML, age, dateOfBirth, countryCode, caloricDeficit
        case bodyMeasurements, previousBodyMeasurements, bodyMeasurementHistory, menstrualCycle
        case practicedModalityIDs, musculacaoTrainingExperience, lastTrainerReportSentAt, createdAt, updatedAt
    }

    /// Conjunto efetivo: lista salva ou todas as modalidades (perfil sem preferência).
    var effectivePracticedModalityIDs: Set<String> {
        var cleaned = Set(
            practicedModalityIDs
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        if cleaned.contains(PracticeModalityID.crossfitLegacy) {
            cleaned.remove(PracticeModalityID.crossfitLegacy)
            cleaned.insert(PracticeModalityID.crossfit)
        }
        if cleaned.isEmpty {
            return Set(PracticeModalityID.allDefaultIDs)
        }
        return cleaned
    }

    var practicesAllModalities: Bool {
        practicedModalityIDs.isEmpty
            || Set(practicedModalityIDs) == Set(PracticeModalityID.allDefaultIDs)
    }

    func practices(_ modalityID: String) -> Bool {
        effectivePracticedModalityIDs.contains(modalityID)
    }

    func practicesCardio(named exerciseName: String) -> Bool {
        practices(PracticeModalityID.cardio(exerciseName))
    }

    var practicesAnyCardio: Bool {
        let ids = effectivePracticedModalityIDs
        if ids.contains(PracticeModalityID.fight) { return true }
        return CardioExercise.catalog.contains { ids.contains(PracticeModalityID.cardio($0.name)) }
    }

    var practicesFight: Bool {
        practices(PracticeModalityID.fight)
    }

    var practicesCrossFit: Bool {
        practices(PracticeModalityID.crossfit)
    }

    var practicedCardioExercises: [CardioExercise] {
        CardioExercise.catalog.filter { practicesCardio(named: $0.name) }
    }

    var practicedModalityCount: Int {
        effectivePracticedModalityIDs.count
    }

    mutating func setPractices(_ modalityID: String, enabled: Bool) {
        var set = Set(practicedModalityIDs)
        // Se ainda está no modo “todas” implícito (vazio), materializa a lista completa ao editar.
        if practicedModalityIDs.isEmpty {
            set = Set(PracticeModalityID.allDefaultIDs)
        }
        if enabled {
            set.insert(modalityID)
        } else {
            set.remove(modalityID)
        }
        // Impede lista totalmente vazia (sempre pelo menos uma modalidade).
        if set.isEmpty {
            set.insert(modalityID)
        }
        // Se voltou a todas, grava explícito completo (comportamento estável no cloud).
        practicedModalityIDs = PracticeModalityID.allDefaultIDs.filter { set.contains($0) }
    }

    mutating func setPracticesAll(_ enabled: Bool) {
        if enabled {
            practicedModalityIDs = PracticeModalityID.allDefaultIDs
        } else {
            // Mantém musculação como mínimo se desmarcar tudo.
            practicedModalityIDs = [PracticeModalityID.strength]
        }
    }

    var latestMeasurementComparison: BodyMeasurementComparison? {
        guard let previous = previousBodyMeasurements else { return nil }
        return BodyMeasurementComparison.make(previous: previous, current: bodyMeasurements)
    }

    /// Atual + até 2 anteriores (mais recente primeiro), para o PDF.
    func recentMeasurementEvaluations(current: BodyMeasurements? = nil) -> [BodyMeasurements] {
        let latest = current ?? bodyMeasurements
        var list: [BodyMeasurements] = []
        if latest.hasAnyValue {
            list.append(latest)
        }
        for item in bodyMeasurementHistory where item.hasAnyValue {
            if latest.hasAnyValue, item.hasSameCircumferences(as: latest) { continue }
            list.append(item)
            if list.count >= Self.maxMeasurementEvaluationsInPDF { break }
        }
        return list
    }

    /// Empilha a medição vigente no histórico (máx. 2 anteriores) e grava a nova.
    mutating func recordBodyMeasurementEvaluation(_ new: BodyMeasurements) {
        guard new.hasAnyValue else { return }
        if bodyMeasurements.hasAnyValue, bodyMeasurements.hasSameCircumferences(as: new) {
            bodyMeasurements = new
            return
        }
        var history = bodyMeasurementHistory.filter(\.hasAnyValue)
        if bodyMeasurements.hasAnyValue {
            history.insert(bodyMeasurements, at: 0)
        }
        bodyMeasurementHistory = Array(history.prefix(Self.maxStoredPreviousMeasurementEvaluations))
        previousBodyMeasurements = bodyMeasurementHistory.first
        bodyMeasurements = new
    }

    func bodyMeasurementCycleAdvice(
        measurementDate: Date = .now,
        hasMeasurementChanges: Bool
    ) -> MenstrualCycleMeasurementAdvice? {
        MenstrualCycleMeasurementAdvice.make(
            gender: gender,
            cycle: menstrualCycle,
            measurementDate: measurementDate,
            hasMeasurementChanges: hasMeasurementChanges
        )
    }

    var currentMenstrualSnapshot: MenstrualCycleSnapshot? {
        guard gender == .female else { return nil }
        return MenstrualCycleCalendar.snapshot(menstrualCycle)
    }

    /// Perfil masculino não guarda ciclo menstrual (nem no payload local, nem no Firebase).
    mutating func prepareMenstrualCycleForPersistence() {
        if gender != .female {
            menstrualCycle = .inactive
        } else {
            menstrualCycle = menstrualCycle.clamped()
        }
    }

    var hasPersonalTrainer: Bool {
        usesPersonalTrainer
            && !personalTrainerEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Personal já informado no perfil (nome e/ou e-mail), mesmo sem e-mail para relatório.
    var hasPersonalTrainerOnProfile: Bool {
        usesPersonalTrainer
            && (
                !personalTrainerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !personalTrainerEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
    }

    var hasNutritionist: Bool {
        usesNutritionist
            && !nutritionistEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Idade mínima de uso do App (anos completos).
    static let minimumAgeYears = 16
    /// Idade máxima aceita no cadastro/perfil.
    static let maximumAgeYears = 100

    var hasValidDateOfBirth: Bool {
        guard let dateOfBirth else { return false }
        let years = Self.age(from: dateOfBirth)
        return years >= Self.minimumAgeYears && years <= Self.maximumAgeYears
    }

    /// Aniversário no calendário de hoje (mês/dia), com ajuste de 29/fev.
    var isBirthdayToday: Bool {
        AssistantBirthdayCongratsEngine.isBirthday(dateOfBirth: dateOfBirth)
    }

    var countryFlagEmoji: String {
        CountryOption.flagEmoji(for: countryCode)
    }

    var countryDisplayName: String {
        CountryOption.option(for: countryCode)?.name ?? countryCode
    }

    /// Atualiza idade a partir da data de nascimento.
    mutating func applyDateOfBirth(_ date: Date) {
        dateOfBirth = date
        age = Self.age(from: date)
    }

    static func age(from dateOfBirth: Date, now: Date = .now) -> Int {
        let years = Calendar.current.dateComponents([.year], from: dateOfBirth, to: now).year ?? 0
        return max(0, years)
    }

    static func isValidDateOfBirth(_ date: Date, now: Date = .now) -> Bool {
        let years = age(from: date, now: now)
        return years >= minimumAgeYears && years <= maximumAgeYears && date <= now
    }

    /// Nome de pessoa (cadastro / apelido). Rejeita coisas tipo `57Ctdk`.
    static let personNameMinLength = 2
    static let personNameMaxLength = 60

    static var personNameFailureMessage: String {
        "Use um nome real (somente letras). Exemplos: Berg, Ana Silva. Códigos como 57Ctdk não são válidos."
    }

    static func isValidPersonName(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= personNameMinLength, name.count <= personNameMaxLength else { return false }

        // Sem dígitos / símbolos de usuário — só letras (qualquer idioma), espaço, hífen e apóstrofo.
        let allowed = CharacterSet.letters
            .union(.whitespaces)
            .union(CharacterSet(charactersIn: "-'’"))
        guard name.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }

        let letters = name.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= personNameMinLength else { return false }

        // Tem que começar com letra (não hífen/espaço).
        guard let first = name.unicodeScalars.first, CharacterSet.letters.contains(first) else {
            return false
        }

        // Evita "A A" / espaços repetidos no meio.
        if name.contains("  ") { return false }

        return true
    }

    /// Nome usado em saudações e mensagens do app.
    var greetingName: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return name.components(separatedBy: " ").first ?? name
    }

    /// Nome exibido no perfil e cabeçalhos.
    var shownName: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed
    }

    /// Taxa Metabólica Basal (Mifflin-St Jeor)
    var basalMetabolicRate: Int {
        let base = (10 * weight) + (6.25 * height) - (5 * Double(age))
        let bmr = gender == .male ? base + 5 : base - 161
        return max(Int(bmr.rounded()), 1000)
    }

    /// Gasto calórico diário estimado (TDEE) sem ajuste de objetivo
    var estimatedTDEE: Int {
        var tdee = Double(basalMetabolicRate) * 1.55

        switch biotype {
        case .ectomorph: tdee *= 1.10
        case .endomorph: tdee *= 0.90
        case .mesomorph: break
        }

        return max(Int(tdee.rounded()), 1200)
    }

    /// Meta calórica diária considerando objetivo e déficit configurado
    var dailyCalorieTarget: Int {
        switch goal {
        case .fatLoss:
            return max(estimatedTDEE - caloricDeficit, 1200)
        case .muscleGain:
            return estimatedTDEE + 400
        case .endurance:
            return estimatedTDEE + 200
        case .maintenance:
            return max(estimatedTDEE - caloricDeficit, 1200)
        }
    }

    /// Déficit efetivo aplicado sobre o TDEE
    var effectiveCaloricDeficit: Int {
        max(estimatedTDEE - dailyCalorieTarget, 0)
    }

    /// Estimativa de perda de peso semanal (1 kg ≈ 7.700 kcal)
    var estimatedWeeklyWeightLoss: Double {
        guard effectiveCaloricDeficit > 0 else { return 0 }
        return (Double(effectiveCaloricDeficit) * 7.0) / 7_700.0
    }

    var bmi: Double {
        let heightM = height / 100
        guard heightM > 0 else { return 0 }
        return weight / (heightM * heightM)
    }
}
