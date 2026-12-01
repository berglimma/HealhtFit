import Foundation

/// Mensagens sazonais do IAssistente — 25/12 (Natal) e 01/01 (Ano Novo), 1× cada data.
enum AssistantHolidayGreetingEngine {
    private static let lastDeliveredDayKey = "assistant.holidayGreeting.lastDeliveredDay"
    private static let pendingMessageKey = "assistant.holidayGreeting.pendingMessage"
    private static let pendingDayKey = "assistant.holidayGreeting.pendingDay"

    enum Occasion: Equatable {
        case christmas
        case newYear
    }

    static func occasion(on day: Date = .now, calendar: Calendar = .current) -> Occasion? {
        let m = calendar.component(.month, from: day)
        let d = calendar.component(.day, from: day)
        // Natal (qualquer ano) — pedido: 25/12/2026
        if m == 12, d == 25 { return .christmas }
        // Ano Novo — 01/01 (inclui 01/01/2027)
        if m == 1, d == 1 { return .newYear }
        return nil
    }

    static func shouldDeliver(now: Date = .now) -> Bool {
        guard occasion(on: now) != nil else {
            clearStalePending(now: now)
            return false
        }
        if hasPendingMessage(for: now) { return true }
        let todayKey = DailyWellnessEntry.dayKey(for: now)
        return UserDefaults.standard.string(forKey: lastDeliveredDayKey) != todayKey
    }

    static func markDelivered(now: Date = .now) {
        let todayKey = DailyWellnessEntry.dayKey(for: now)
        UserDefaults.standard.set(todayKey, forKey: lastDeliveredDayKey)
        clearPendingMessage()
    }

    /// Abertura do app no Natal / Ano Novo: enfileira para o chat + notificação.
    @MainActor
    static func queueIfNeeded(athleteName: String, now: Date = .now) {
        guard let kind = occasion(on: now) else {
            clearStalePending(now: now)
            return
        }
        let todayKey = DailyWellnessEntry.dayKey(for: now)
        if UserDefaults.standard.string(forKey: lastDeliveredDayKey) == todayKey {
            return
        }
        if hasPendingMessage(for: now) {
            PostWorkoutCheckInService.shared.notifyAssistantMessagePending()
            return
        }

        let text = message(for: kind, athleteName: athleteName)
        UserDefaults.standard.set(text, forKey: pendingMessageKey)
        UserDefaults.standard.set(todayKey, forKey: pendingDayKey)
        PostWorkoutCheckInService.shared.notifyAssistantMessagePending()

        let shortName = athleteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let who = shortName.isEmpty ? "Atleta" : shortName
        let notifBody: String
        switch kind {
        case .christmas:
            notifBody = "🎄 Feliz Natal, \(who)! Abra o IAssistente — tem uma mensagem especial para você."
        case .newYear:
            notifBody = "✨ Feliz 2027, \(who)! O IAssistente deixou um desejo de ano novo para você."
        }
        NotificationService.shared.deliverAssistantMessageNotification(body: notifBody)
    }

    static func consumePendingMessage(now: Date = .now) -> String? {
        clearStalePending(now: now)
        let todayKey = DailyWellnessEntry.dayKey(for: now)
        guard UserDefaults.standard.string(forKey: pendingDayKey) == todayKey,
              let message = UserDefaults.standard.string(forKey: pendingMessageKey),
              !message.isEmpty else { return nil }
        UserDefaults.standard.removeObject(forKey: pendingMessageKey)
        UserDefaults.standard.removeObject(forKey: pendingDayKey)
        return message
    }

    static func hasPendingMessage(for now: Date = .now) -> Bool {
        let todayKey = DailyWellnessEntry.dayKey(for: now)
        guard UserDefaults.standard.string(forKey: pendingDayKey) == todayKey else { return false }
        let text = UserDefaults.standard.string(forKey: pendingMessageKey) ?? ""
        return !text.isEmpty
    }

    static func hasDelivered(on now: Date = .now) -> Bool {
        let todayKey = DailyWellnessEntry.dayKey(for: now)
        return UserDefaults.standard.string(forKey: lastDeliveredDayKey) == todayKey
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: lastDeliveredDayKey)
        UserDefaults.standard.removeObject(forKey: pendingMessageKey)
        UserDefaults.standard.removeObject(forKey: pendingDayKey)
    }

    static func message(for kind: Occasion, athleteName: String) -> String {
        let name = athleteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let who = name.isEmpty ? "você" : name

        switch kind {
        case .christmas:
            return """
            🎄 Feliz Natal, \(who)!

            Que esta data aqueça o corpo e a mente: o treino de hoje não precisa ser o mais pesado do ano — precisa ser o mais sincero. Cada repetição consciente é um presente que você dá a si mesmo: presença, disciplina e respeito pelo próprio tempo.

            Filosofia do dia: a árvore não cresce puxando os galhos — cresce nutrindo a raiz. Cuide do sono, da água e da recuperação; a força visível nasce do que ninguém vê.

            Motive-se com leveza: respire fundo, escolha um movimento que te faça bem e lembre — constância vence intensidade sem direção. O HealthFit caminha com você neste Natal.

            Com carinho,
            IAssistente 💚
            """

        case .newYear:
            return """
            ✨ Que você tenha um excelente ano de 2027, \(who)!

            Vamos evoluir ainda mais juntos: não como uma corrida contra o calendário, mas como uma caminhada firme — um treino de cada vez, um hábito de cada vez, uma escolha de cada vez.

            Mensagem filosófica: o novo ano não apaga o que você já construiu; ele convida a continuar com mais consciência. Evoluir é aceitar que o melhor de você ainda está em construção — e que a jornada vale mais do que a linha de chegada.

            Que 2027 seja de foco, recuperação inteligente e alegria no movimento. Estou aqui no HealthFit, do seu lado.

            Com carinho,
            IAssistente 💚
            """
        }
    }

    // MARK: - Private

    private static func clearPendingMessage() {
        UserDefaults.standard.removeObject(forKey: pendingMessageKey)
        UserDefaults.standard.removeObject(forKey: pendingDayKey)
    }

    private static func clearStalePending(now: Date = .now) {
        let todayKey = DailyWellnessEntry.dayKey(for: now)
        if let pendingDay = UserDefaults.standard.string(forKey: pendingDayKey), pendingDay != todayKey {
            clearPendingMessage()
        }
    }
}
