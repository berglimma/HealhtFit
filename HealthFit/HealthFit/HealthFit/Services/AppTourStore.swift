import Foundation
import SwiftUI
import Combine

/// Tour progressivo das abas — 1º acesso + replay no Perfil.
@MainActor
final class AppTourStore: ObservableObject {
    static let shared = AppTourStore()

    private let completedKey = "healthfit.appTour.completed.v3"

    @Published var isPresented = false
    @Published private(set) var stepIndex = 0

    var hasCompleted: Bool {
        get { UserDefaults.standard.bool(forKey: completedKey) }
        set { UserDefaults.standard.set(newValue, forKey: completedKey) }
    }

    var currentStep: AppTourStep {
        AppTourStep.all[min(stepIndex, AppTourStep.all.count - 1)]
    }

    var isLastStep: Bool { stepIndex >= AppTourStep.all.count - 1 }

    var progressLabel: String {
        "\(stepIndex + 1) de \(AppTourStep.all.count)"
    }

    /// Após welcome / MainTab estável. Só na 1ª vez.
    func presentIfNeeded(delayNanoseconds: UInt64 = 1_100_000_000) {
        guard !hasCompleted, !isPresented else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !hasCompleted, !isPresented else { return }
            stepIndex = 0
            isPresented = true
        }
    }

    func replay() {
        stepIndex = 0
        isPresented = true
    }

    func goNext() {
        if isLastStep {
            finish(completed: true)
        } else {
            stepIndex += 1
        }
    }

    func goBack() {
        guard stepIndex > 0 else { return }
        stepIndex -= 1
    }

    func skip() {
        finish(completed: true)
    }

    private func finish(completed: Bool) {
        if completed { hasCompleted = true }
        isPresented = false
        stepIndex = 0
    }
}

struct AppTourStep: Identifiable, Equatable {
    let id: String
    let tabIndex: Int
    let title: String
    let summary: String
    let tips: [String]
    let systemImage: String

    static let all: [AppTourStep] = [
        AppTourStep(
            id: "home",
            tabIndex: 0,
            title: "Início",
            summary: "Painel do dia e calendário de constância — tudo começa nesta aba.",
            tips: [
                "Caminho: aba Início (ícone da casa)",
                "Calendário de constância: role o Início e acompanhe treinos, descanso e sequência",
                "Cards de sono, água e bem-estar ficam no topo do painel",
                "Desafios e atalhos do dia também abrem a partir destes cards",
            ],
            systemImage: "house.fill"
        ),
        AppTourStep(
            id: "pulse",
            tabIndex: 0,
            title: "HealthFit Pulse",
            summary: "Rede social fitness do app: feed, stories, cards e pessoas.",
            tips: [
                "Caminho: Início → toque no card HealthFit Pulse (topo do dashboard)",
                "No Feed: veja posts e stories de atletas (cards ficam ativos por 24h)",
                "Crie um post com foto ou vídeo pelo botão + no Pulse",
                "Aba Pessoas: busque e siga atletas e profissionais",
                "Depois de um treino, no resumo você também pode publicar no Pulse",
                "Comunidades e desafios do dia aparecem dentro do Pulse",
            ],
            systemImage: "bolt.fill"
        ),
        AppTourStep(
            id: "workouts",
            tabIndex: 1,
            title: "Treinos",
            summary: "Musculação, cardio outdoor, meditação, fotos e Flyover 3D.",
            tips: [
                "Caminho: aba Treinos",
                "Meditação e Foco em Estudo: na lista de modalidades, abra Meditação",
                "Cardio outdoor (corrida, bike, etc.): GPS ao vivo + heatmap",
                "No resumo do cardio: Fotos do treino e Flyover 3D do percurso",
                "Flyover: Resumo → Ver Flyover — ideal para Stories e WhatsApp",
                "Fichas de musculação: toque no exercício para o guia passo a passo",
            ],
            systemImage: "dumbbell.fill"
        ),
        AppTourStep(
            id: "nutrition",
            tabIndex: 2,
            title: "Nutrição",
            summary: "Dieta, anamnese e lista de compras gerada a partir do cardápio.",
            tips: [
                "Caminho: aba Nutrição",
                "Segmentos no topo: Plano · Cardápio · Suplementos · Análise · Acompanhar",
                "Anamnese: Nutrição → Acompanhar → Anamnese completa (questionários e metas)",
                "Com nutricionista no HealthFit Coach, a anamnese pode sincronizar com ele",
                "Lista de compras: no topo de Nutrição, toque no ícone do carrinho",
                "A lista é atrelada à dieta: gera itens (proteínas, frutas, grãos, suplementos) a partir do cardápio",
                "Ajuste quantidades com +/− e use o relatório semanal de compras",
                "Em Análise (planos com IA): registre refeição por foto",
            ],
            systemImage: "fork.knife"
        ),
        AppTourStep(
            id: "assistant",
            tabIndex: 3,
            title: "IAssistente",
            summary: "Check-ins do dia e ajuda para montar treinos e hábitos.",
            tips: [
                "Caminho: aba IAssistente (ícone de chat) na barra inferior",
                "Responda check-ins de manhã/noite para personalizar o dia",
                "Peça fichas, tire dúvidas de treino ou peça ideias de refeição",
                "Badge vermelho na aba = algo pendente — abra o IAssistente",
            ],
            systemImage: "bubble.left.and.bubble.right.fill"
        ),
        AppTourStep(
            id: "profile",
            tabIndex: 4,
            title: "Perfil",
            summary: "Evolução, fotos de comparação e HealthFit Coach.",
            tips: [
                "Caminho: aba Perfil na barra inferior",
                "Fotos de comparação / evolução corporal: role o Perfil até Evolução",
                "Calendário de fotos dos treinos também fica no Perfil",
                "HealthFit Coach: Perfil → seção Coach — vincule personal ou nutri e abra o chat",
                "Dados (peso, altura, biotipo), Apple Saúde e assinatura ficam nesta aba",
                "Repetir este tour: Perfil → Sobre → Tour do app",
            ],
            systemImage: "person.fill"
        ),
    ]
}
