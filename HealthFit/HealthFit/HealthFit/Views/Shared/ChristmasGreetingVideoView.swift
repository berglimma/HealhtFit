import AVKit
import SwiftUI

/// Vídeo de Boas Festas após o welcome “Bora treinar…”.
struct ChristmasGreetingVideoView: View {
    let onFinished: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var player: AVPlayer?
    @State private var endObserver: NSObjectProtocol?
    @State private var showEndBadge = false
    @State private var didFinish = false
    @State private var textAppeared = false

    var body: some View {
        ZStack {
            // Fundo do app (não Color.black puro): se o player falhar no resume,
            // a tela não fica preta “morta” cobrindo o MainTab.
            AppTheme.background.ignoresSafeArea()

            // Crossfade suave: Papai Noel → logo HealthFit.
            if let player {
                ChristmasAVPlayerLayerView(player: player)
                    .ignoresSafeArea()
                    .opacity(showEndBadge ? 0 : 1)
                    .animation(.easeInOut(duration: 1.15), value: showEndBadge)
            } else if !showEndBadge {
                ProgressView()
                    .tint(.white)
            }

            LinearGradient(
                colors: [
                    .black.opacity(showEndBadge ? 0.72 : 0.55),
                    .black.opacity(showEndBadge ? 0.55 : 0.08),
                    .black.opacity(showEndBadge ? 0.78 : 0.35),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 1.15), value: showEndBadge)

            VStack(spacing: 0) {
                modernGreetingHeader
                    .padding(.top, 56)
                    .opacity(textAppeared ? (showEndBadge ? 0.35 : 1) : 0)
                    .offset(y: textAppeared ? 0 : 12)
                    .animation(.easeInOut(duration: 1.0), value: showEndBadge)

                Spacer(minLength: 0)

                if showEndBadge {
                    centeredLogoWithFireworks
                        .transition(
                            .asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.92)),
                                removal: .opacity
                            )
                        )
                }

                Spacer(minLength: 0)

                Color.clear.frame(height: 48)
            }
            .padding(.horizontal, 28)
            .animation(.easeInOut(duration: 1.15), value: showEndBadge)

            skipButton
        }
        .onAppear {
            start()
            withAnimation(.easeOut(duration: 0.55).delay(0.15)) {
                textAppeared = true
            }
            // Failsafe: se o player/timer travar, não fica overlay eterno.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(14))
                finish()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Só background real — Control Center (.inactive) não deve matar o vídeo.
            // AVPlayerLayer no resume costuma ficar num frame preto cobrindo o MainTab.
            if phase == .background {
                finish()
            }
        }
        .onDisappear(perform: cleanup)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Feliz Natal e Próspero Ano Novo. Boas Festas. Bons Treinos. Em 2027 vamos evoluir juntos.")
    }

    private var modernGreetingHeader: some View {
        VStack(spacing: 10) {
            Text("BOAS FESTAS")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .tracking(4.2)
                .foregroundStyle(AppTheme.accent)

            Text("Feliz Natal")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text("e Próspero Ano Novo")
                .font(.system(size: 18, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.88))

            Capsule()
                .fill(
                    LinearGradient(
                        colors: [AppTheme.accent.opacity(0.15), AppTheme.accent, AppTheme.accent.opacity(0.15)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 72, height: 3)
                .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .shadow(color: .black.opacity(0.45), radius: 10, y: 2)
    }

    /// Único logo na tela — compacto, centro, fogos atrás.
    private var centeredLogoWithFireworks: some View {
        VStack(spacing: 18) {
            ZStack {
                ChristmasFireworksView()
                    .frame(width: 220, height: 220)
                    .allowsHitTesting(false)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                AppTheme.accent.opacity(0.5),
                                AppTheme.accent.opacity(0.14),
                                .clear,
                            ],
                            center: .center,
                            startRadius: 4,
                            endRadius: 64
                        )
                    )
                    .frame(width: 128, height: 128)
                    .blur(radius: 4)

                Image("BrandHeart")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 56, height: 56)
                    .shadow(color: AppTheme.accent.opacity(0.8), radius: 14)
                    .shadow(color: .white.opacity(0.3), radius: 6)
            }

            VStack(spacing: 8) {
                Text("Bons Treinos!!!")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("Em 2027 vamos evoluir juntos !!!")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppTheme.accent)
                    .multilineTextAlignment(.center)
            }
            .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
        }
        .frame(maxWidth: .infinity)
    }

    private var skipButton: some View {
        VStack {
            HStack {
                Spacer()
                Button("Pular") {
                    finish()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.trailing, 20)
                .padding(.top, 16)
            }
            Spacer()
        }
    }

    private func start() {
        guard let url = Bundle.main.url(
            forResource: "HealthFitChristmasGreeting",
            withExtension: "mp4"
        ) else {
            // Sem arquivo: ainda mostra o logo central e encerra.
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
                showEndBadge = true
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1800))
                finish()
            }
            return
        }
        let item = AVPlayerItem(url: url)
        let av = AVPlayer(playerItem: item)
        av.isMuted = false
        player = av
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            revealCenteredLogoThenFinish()
        }
        // Troca para o logo do meio antes de qualquer frame final do clipe.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6.2))
            guard player === av, !didFinish else { return }
            revealCenteredLogoThenFinish(holdSeconds: 3.2)
        }
        av.play()
    }

    private func revealCenteredLogoThenFinish(holdSeconds: Double = 2.0) {
        guard !didFinish, !showEndBadge else { return }
        // Fade-out lento do trenó antes de pausar o último frame.
        withAnimation(.easeInOut(duration: 1.15)) {
            showEndBadge = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            player?.pause()
            try? await Task.sleep(for: .seconds(holdSeconds))
            finish()
        }
    }

    private func finish() {
        guard !didFinish else { return }
        didFinish = true
        // Dismiss imediato — fade de opacity + AVPlayerLayer no iPad deixava
        // só o Color.black (tela escura) ao abrir/fechar ou voltar do background.
        cleanup()
        onFinished()
    }

    private func cleanup() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        player = nil
    }
}

// MARK: - Fogos (SwiftUI)

private struct ChristmasFireworksView: View {
    private let bursts: [(x: CGFloat, y: CGFloat, hue: Double, delay: Double)] = [
        (0.18, 0.22, 0.02, 0.0),
        (0.82, 0.18, 0.55, 0.25),
        (0.50, 0.08, 0.33, 0.12),
        (0.28, 0.70, 0.12, 0.35),
        (0.74, 0.68, 0.78, 0.18),
        (0.50, 0.52, 0.45, 0.08),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: false)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                for (index, burst) in bursts.enumerated() {
                    let phase = (t * 1.35 + burst.delay + Double(index) * 0.17)
                        .truncatingRemainder(dividingBy: 1.6)
                    drawBurst(
                        context: context,
                        size: size,
                        origin: CGPoint(x: burst.x * size.width, y: burst.y * size.height),
                        hue: burst.hue,
                        phase: phase / 1.6
                    )
                }
            }
        }
    }

    private func drawBurst(
        context: GraphicsContext,
        size: CGSize,
        origin: CGPoint,
        hue: Double,
        phase: Double
    ) {
        let particleCount = 14
        let expand = 18 + phase * 58
        let alpha = max(0, 1 - phase) * 0.9
        guard alpha > 0.04 else { return }

        for i in 0..<particleCount {
            let angle = (Double(i) / Double(particleCount)) * .pi * 2
            let jitter = sin(Double(i) * 1.7 + phase * 6) * 4
            let radius = expand + jitter
            let point = CGPoint(
                x: origin.x + CGFloat(cos(angle) * radius),
                y: origin.y + CGFloat(sin(angle) * radius)
            )
            let sparkSize = max(1.6, 3.4 * (1 - phase * 0.7))
            let color = Color(
                hue: hue + Double(i) * 0.01,
                saturation: 0.85,
                brightness: 1.0
            ).opacity(alpha)

            var path = Path()
            path.addEllipse(in: CGRect(
                x: point.x - sparkSize / 2,
                y: point.y - sparkSize / 2,
                width: sparkSize,
                height: sparkSize
            ))
            context.fill(path, with: .color(color))

            var trail = Path()
            let trailEnd = CGPoint(
                x: origin.x + CGFloat(cos(angle) * (radius * 0.55)),
                y: origin.y + CGFloat(sin(angle) * (radius * 0.55))
            )
            trail.move(to: trailEnd)
            trail.addLine(to: point)
            context.stroke(
                trail,
                with: .color(color.opacity(0.45)),
                lineWidth: 1.1
            )
        }

        var core = Path()
        let coreSize = 5 + (1 - phase) * 6
        core.addEllipse(in: CGRect(
            x: origin.x - coreSize / 2,
            y: origin.y - coreSize / 2,
            width: coreSize,
            height: coreSize
        ))
        context.fill(core, with: .color(Color.white.opacity(alpha * 0.85)))
    }
}

private struct ChristmasAVPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .clear
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.backgroundColor = UIColor.clear.cgColor
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.playerLayer.player = player
    }

    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: ()) {
        uiView.playerLayer.player = nil
        uiView.playerLayer.backgroundColor = UIColor.clear.cgColor
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
