import Foundation
import SwiftUI
import UIKit

/// Desafio sazonal: cardio em **todos os dias** de 06/12 a 25/12/2026 (20 dias).
/// Meta: 1 sessão de cardio por dia → voucher de 30 dias Completo (lote `desafio-natal-30d-2026`).
enum ChristmasCardioChallenge {
    static let year = 2026
    /// 06…25/12 inclusive.
    static let goalSessions = 20
    static let rewardDays = 30
    static let rewardPlanLabel = "Completo"
    static let batchId = "desafio-natal-30d-2026"

    private static let completedKeyPrefix = "healthfit.xmas.cardio.completed."
    private static let claimedKeyPrefix = "healthfit.xmas.cardio.claimed."
    private static let prizeCodeKeyPrefix = "healthfit.xmas.cardio.prizeCode."

    /// Códigos Completo do lote do desafio (uso único; atribuídos 1× por usuário ao concluir).
    private static let prizePool: [String] = [
        "HF-COMPLETE-YSC38P", "HF-COMPLETE-NCW957", "HF-COMPLETE-WUDYN4", "HF-COMPLETE-PM3F8J",
        "HF-COMPLETE-MAQFDC", "HF-COMPLETE-JKVJ23", "HF-COMPLETE-MFY55F", "HF-COMPLETE-29PM2F",
        "HF-COMPLETE-XJSH54", "HF-COMPLETE-KT6PSG", "HF-COMPLETE-R5KEJM", "HF-COMPLETE-JHDT8H",
        "HF-COMPLETE-J7TXPH", "HF-COMPLETE-TASCBD", "HF-COMPLETE-3EJQXM", "HF-COMPLETE-2TXTBQ",
        "HF-COMPLETE-ANS8FE", "HF-COMPLETE-GY23Z5", "HF-COMPLETE-WEW2C7", "HF-COMPLETE-W28PUA",
        "HF-COMPLETE-G8FNEU", "HF-COMPLETE-ADX6XV", "HF-COMPLETE-PUFZAC", "HF-COMPLETE-PTVW3M",
        "HF-COMPLETE-D4EPSG", "HF-COMPLETE-BBG42Q", "HF-COMPLETE-PB9Y5E", "HF-COMPLETE-WHTMSX",
        "HF-COMPLETE-95D2BY", "HF-COMPLETE-BEBCWF", "HF-COMPLETE-DA75VX", "HF-COMPLETE-X5EZT4",
        "HF-COMPLETE-2R7YUP", "HF-COMPLETE-HHP6MM", "HF-COMPLETE-XKFCSW", "HF-COMPLETE-ANR6Y7",
        "HF-COMPLETE-XYWBUA", "HF-COMPLETE-TKH7GG", "HF-COMPLETE-4D5XG4", "HF-COMPLETE-X574J2",
    ]

    static var isCampaignWindow: Bool {
        guard let start = campaignStart, let end = campaignEndExclusive else { return false }
        let now = Date()
        return now >= start && now < end
    }

    /// Visível no Dashboard até o fim do Natal (mesmo após completar).
    static var shouldShowCard: Bool {
        guard let start = campaignStart, let end = campaignEndExclusive else { return false }
        let now = Date()
        return now >= start && now < end
    }

    static var campaignStart: Date? {
        var c = DateComponents()
        c.calendar = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.year = year
        c.month = 12
        c.day = 6
        c.hour = 0
        return c.date
    }

    /// Exclusivo: 26/12 00:00
    static var campaignEndExclusive: Date? {
        var c = DateComponents()
        c.calendar = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.year = year
        c.month = 12
        c.day = 26
        c.hour = 0
        return c.date
    }

    /// Conta **dias únicos** com ao menos 1 cardio (não sessões extras no mesmo dia).
    static func progress(sessions: [WorkoutSession]) -> Int {
        guard let start = campaignStart, let end = campaignEndExclusive else { return 0 }
        let cal = Calendar.autoupdatingCurrent
        var days = Set<Date>()
        for session in sessions where session.startedAt >= start && session.startedAt < end && isChallengeCardio(session) {
            days.insert(cal.startOfDay(for: session.startedAt))
        }
        return days.count
    }

    static func isComplete(sessions: [WorkoutSession], userId: String) -> Bool {
        if UserDefaults.standard.bool(forKey: completedKeyPrefix + userId) { return true }
        return progress(sessions: sessions) >= goalSessions
    }

    static func markCompletedIfNeeded(sessions: [WorkoutSession], userId: String) {
        guard !userId.isEmpty else { return }
        guard progress(sessions: sessions) >= goalSessions else { return }
        UserDefaults.standard.set(true, forKey: completedKeyPrefix + userId)
    }

    static func hasClaimedReward(userId: String) -> Bool {
        guard !userId.isEmpty else { return false }
        return UserDefaults.standard.bool(forKey: claimedKeyPrefix + userId)
    }

    static func markRewardClaimed(userId: String) {
        guard !userId.isEmpty else { return }
        UserDefaults.standard.set(true, forKey: claimedKeyPrefix + userId)
    }

    /// Entrega (ou reabre) o voucher do prêmio para digitar em Assinaturas.
    @discardableResult
    static func assignPrizeCode(userId: String) -> String? {
        guard !userId.isEmpty, !prizePool.isEmpty else { return nil }
        let key = prizeCodeKeyPrefix + userId
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            markRewardClaimed(userId: userId)
            return existing
        }
        let idx = abs(userId.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }) % prizePool.count
        let code = prizePool[idx]
        UserDefaults.standard.set(code, forKey: key)
        markRewardClaimed(userId: userId)
        return code
    }

    static func prizeCode(userId: String) -> String? {
        guard !userId.isEmpty else { return nil }
        return UserDefaults.standard.string(forKey: prizeCodeKeyPrefix + userId)
    }

    static func isChallengeCardio(_ session: WorkoutSession) -> Bool {
        if WeeklyProgressAnalyzer.isCardioSession(session) { return true }
        if session.isRunningSession { return true }
        if session.isOutdoorWalkingSession { return true }
        if session.isOutdoorCyclingSession { return true }
        if session.isRowingSession { return true }
        if session.isWaterSportSession { return true }
        let title = session.workoutTitle.lowercased()
        return title.contains("natação")
            || title.contains("natacao")
            || title.contains("swim")
            || title.contains("elíptico")
            || title.contains("eliptico")
            || title.contains("esteira")
            || title.contains("bike")
            || title.contains("ciclismo")
            || title.contains("pular corda")
            || title.contains("corda")
            || title.contains("escada")
            || title.contains("burpee")
    }
}

struct ChristmasCardioChallengeCard: View {
    @EnvironmentObject private var workoutStore: WorkoutStore
    @EnvironmentObject private var authService: AuthService
    @EnvironmentObject private var subscriptions: SubscriptionService

    @State private var showDetails = false
    @State private var showCourtesyRedeem = false
    @State private var redeemPrefill = ""

    private var userId: String { authService.currentUser?.id ?? "" }
    private var doneCount: Int {
        ChristmasCardioChallenge.progress(sessions: workoutStore.sessionHistory)
    }
    private var complete: Bool {
        ChristmasCardioChallenge.isComplete(sessions: workoutStore.sessionHistory, userId: userId)
    }
    private var claimed: Bool {
        ChristmasCardioChallenge.hasClaimedReward(userId: userId)
    }
    private var goal: Int { ChristmasCardioChallenge.goalSessions }
    private var fraction: CGFloat {
        min(1, CGFloat(doneCount) / CGFloat(max(goal, 1)))
    }

    var body: some View {
        Button {
            ChristmasCardioChallenge.markCompletedIfNeeded(
                sessions: workoutStore.sessionHistory,
                userId: userId
            )
            if ChristmasCardioChallenge.isComplete(sessions: workoutStore.sessionHistory, userId: userId) {
                _ = ChristmasCardioChallenge.assignPrizeCode(userId: userId)
            }
            showDetails = true
        } label: {
            cardContent
        }
        .buttonStyle(.plain)
        .onAppear {
            ChristmasCardioChallenge.markCompletedIfNeeded(
                sessions: workoutStore.sessionHistory,
                userId: userId
            )
        }
        .onChange(of: workoutStore.sessionHistory.count) { _, _ in
            ChristmasCardioChallenge.markCompletedIfNeeded(
                sessions: workoutStore.sessionHistory,
                userId: userId
            )
        }
        .sheet(isPresented: $showDetails) {
            ChristmasCardioChallengeDetailSheet(
                doneCount: doneCount,
                complete: complete,
                prizeCode: ChristmasCardioChallenge.prizeCode(userId: userId),
                onRedeemInSubscriptions: { code in
                    showDetails = false
                    redeemPrefill = code
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        showCourtesyRedeem = true
                    }
                },
                onRedeemAppStore: {
                    showDetails = false
                    Task { await subscriptions.presentOfferCodeRedeemSheet() }
                }
            )
            .environmentObject(subscriptions)
        }
        .sheet(isPresented: $showCourtesyRedeem) {
            CourtesyRedeemSheet(initialCode: redeemPrefill)
                .environmentObject(subscriptions)
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Image("ChristmasCardioClimate")
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 148)
                    .clipped()

                LinearGradient(
                    colors: [
                        Color.black.opacity(0.05),
                        Color.black.opacity(0.55),
                        Color.black.opacity(0.82),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text("DESAFIO DE NATAL")
                        .font(.caption2.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(Color.white.opacity(0.85))
                    Text("Cardio até o Natal")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    Text("1 cardio por dia · 06 → 25/12 · toque para regras")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.88))
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 148)
            .clipped()

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(min(doneCount, goal))/\(goal) dias")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(complete ? AppTheme.accent : AppTheme.textPrimary)
                    Spacer(minLength: 0)
                    Text(complete ? (claimed ? "Voucher pronto" : "Toque p/ receber") : "Toque p/ ver regras")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                }

                ProgressView(value: Double(fraction))
                    .tint(AppTheme.accent)

                Text(statusCopy)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(16)
        }
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.red.opacity(0.5),
                            Color.white.opacity(0.22),
                            Color.green.opacity(0.4),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    private var statusCopy: String {
        if complete {
            return "Desafio concluído! Toque no card para receber o voucher de \(ChristmasCardioChallenge.rewardDays) dias grátis e digitar em Assinaturas."
        }
        let left = max(0, goal - doneCount)
        if left == 1 {
            return "Falta 1 dia de cardio. Ao concluir, você recebe 30 dias grátis no app."
        }
        return "Faltam \(left) dias de cardio até 25/12. Ao concluir o desafio, você recebe um voucher de 30 dias grátis."
    }
}

private struct ChristmasCardioChallengeDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var subscriptions: SubscriptionService

    let doneCount: Int
    let complete: Bool
    let prizeCode: String?
    let onRedeemInSubscriptions: (String) -> Void
    let onRedeemAppStore: () -> Void

    @State private var copied = false

    private var goal: Int { ChristmasCardioChallenge.goalSessions }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Image("ChristmasCardioClimate")
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 160)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Text(complete ? "Presente liberado" : "Regras do desafio")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Text("Progresso: \(min(doneCount, goal))/\(goal) dias de cardio")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)

                    VStack(alignment: .leading, spacing: 10) {
                        ruleRow("1", "Faça 1 sessão de cardio por dia de 06/12 a 25/12 (20 dias).")
                        ruleRow("2", "Contam: corrida, caminhada, bike, natação, remo, luta, CrossFit/Hyrox e outros cardios do app.")
                        ruleRow("3", "Só 1 dia conta por data — treinar 2× no mesmo dia não antecipa a meta.")
                        ruleRow("4", "Ao concluir os 20 dias, toque neste card e receba um voucher de \(ChristmasCardioChallenge.rewardDays) dias grátis do plano \(ChristmasCardioChallenge.rewardPlanLabel).")
                        ruleRow("5", "Digite o voucher em Perfil → Meu plano / Assinaturas → código de cortesia (TestFlight) ou Offer Code da App Store.")
                    }

                    if complete, let code = prizeCode, !code.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Seu voucher de \(ChristmasCardioChallenge.rewardDays) dias")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text(code)
                                .font(.title3.weight(.bold).monospaced())
                                .foregroundStyle(AppTheme.accent)
                                .textSelection(.enabled)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                            Button {
                                UIPasteboard.general.string = code
                                copied = true
                            } label: {
                                Text(copied ? "Código copiado" : "Copiar código")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .foregroundStyle(Color.black)
                                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            if AppDistribution.allowsCourtesyVoucherRedeem {
                                Button {
                                    onRedeemInSubscriptions(code)
                                } label: {
                                    Text("Digitar em Assinaturas")
                                        .font(.subheadline.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(AppTheme.accent, lineWidth: 1.5)
                                        )
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button {
                                    onRedeemAppStore()
                                } label: {
                                    Text("Resgatar na App Store")
                                        .font(.subheadline.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(AppTheme.accent, lineWidth: 1.5)
                                        )
                                }
                                .buttonStyle(.plain)
                            }

                            Text("Cole o código em Assinaturas para ativar \(ChristmasCardioChallenge.rewardDays) dias grátis no app.")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .padding(14)
                        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        Text("Conclua os \(goal) dias e toque novamente neste card para receber o voucher de \(ChristmasCardioChallenge.rewardDays) dias grátis.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(20)
            }
            .background(AppTheme.background)
            .navigationTitle("Desafio Cardio de Natal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func ruleRow(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.black)
                .frame(width: 22, height: 22)
                .background(AppTheme.accent, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
