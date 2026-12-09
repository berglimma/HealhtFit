import SwiftUI
import Combine

/// Overlay do tour: escurece o fundo, cartão com dicas e troca a aba atual.
/// Sem GeometryReader de raiz (no iPad deixava tela preta ao fechar).
struct AppTourOverlayView: View {
    @ObservedObject var store: AppTourStore
    let onSelectTab: (Int) -> Void
    var onFinished: (() -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var cardAppeared = false

    private var step: AppTourStep { store.currentStep }

    private var horizontalPadding: CGFloat {
        DeviceLayout.adaptivePadding(for: horizontalSizeClass)
    }

    private var cardMaxWidth: CGFloat {
        DeviceLayout.contentMaxWidth(for: horizontalSizeClass) ?? 560
    }

    private var tipsMaxHeight: CGFloat {
        if DeviceLayout.isPad {
            return verticalSizeClass == .compact ? 160 : 280
        }
        return verticalSizeClass == .compact ? 120 : 220
    }

    private var iconSize: CGFloat { DeviceLayout.isPad ? 52 : 44 }
    private var iconGlyph: CGFloat { DeviceLayout.isPad ? 20 : 18 }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Dimming: some View, não GeometryReader — evita tela preta no iPad ao dismiss.
            Color.black.opacity(cardAppeared ? 0.52 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(true)
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                card
                    .frame(maxWidth: cardMaxWidth)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.bottom, 12)
                    .offset(y: cardAppeared ? 0 : 28)
                    .opacity(cardAppeared ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // iPad: barra de abas é no topo (shell próprio) — não reservar altura de tab bar inferior.
            .padding(.bottom, DeviceLayout.isPad ? 16 : DeviceLayout.mainTabBarContentHeight + 8)
            .allowsHitTesting(cardAppeared)
        }
        .onAppear {
            // Evita animação de layout no iPad que deixa o fundo preto “preso”.
            cardAppeared = true
            onSelectTab(step.tabIndex)
        }
        .onChange(of: store.stepIndex) { _, _ in
            onSelectTab(step.tabIndex)
        }
        .onChange(of: store.isPresented) { _, presented in
            if !presented {
                cardAppeared = false
                onFinished?()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: DeviceLayout.isPad ? 16 : 14) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(AppTheme.accent.opacity(0.16))
                        .frame(width: iconSize, height: iconSize)
                    Image(systemName: step.systemImage)
                        .font(.system(size: iconGlyph, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .symbolRenderingMode(.hierarchical)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                        .font(DeviceLayout.isPad ? .title3.weight(.bold) : .headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    Text(store.progressLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer(minLength: 8)

                Button {
                    store.skip()
                } label: {
                    Text("Pular")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pular tour")
            }

            progressDots

            Text(step.summary)
                .font(DeviceLayout.isPad ? .body : .subheadline)
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(step.tips.enumerated()), id: \.offset) { _, tip in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(AppTheme.accent)
                                .padding(.top, 1)
                            Text(tip)
                                .font(DeviceLayout.isPad ? .subheadline : .footnote)
                                .foregroundStyle(AppTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: tipsMaxHeight)

            HStack(spacing: 10) {
                if store.stepIndex > 0 {
                    Button {
                        store.goBack()
                    } label: {
                        Text("Voltar")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, DeviceLayout.isPad ? 14 : 12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )
                            .foregroundStyle(AppTheme.textPrimary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    store.goNext()
                } label: {
                    Text(store.isLastStep ? "Começar" : "Próximo")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DeviceLayout.isPad ? 14 : 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AppTheme.accent)
                        )
                        .foregroundStyle(Color.white)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(store.isLastStep ? "Fecha o tour" : "Vai para a próxima aba")
            }
        }
        .padding(DeviceLayout.isPad ? 22 : 18)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AppTheme.cardBackground)
                .shadow(color: Color.black.opacity(0.4), radius: 24, y: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.22), value: store.stepIndex)
    }

    private var progressDots: some View {
        HStack(spacing: 6) {
            ForEach(0..<AppTourStep.all.count, id: \.self) { index in
                Capsule()
                    .fill(index == store.stepIndex ? AppTheme.accent : AppTheme.textSecondary.opacity(0.28))
                    .frame(width: index == store.stepIndex ? 18 : 7, height: 7)
                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.stepIndex)
            }
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }
}

/// Botão de tour na toolbar: estrelas + “Tour” (alvo de toque ≥ 44pt).
struct AppTourSparkleButton: View {
    var action: () -> Void = { AppTourStore.shared.replay() }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: "sparkles")
                    .font(.body.weight(.semibold))
                    .symbolEffect(.variableColor.iterative.reversing, options: .repeating, isActive: !reduceMotion)
                Text("Tour")
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(AppTheme.accent)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tour do app")
        .accessibilityHint("Mostra de novo o guia das abas")
    }
}
