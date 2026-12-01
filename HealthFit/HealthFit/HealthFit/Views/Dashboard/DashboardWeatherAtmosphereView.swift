import SwiftUI
import UIKit

/// Fundo climático suave do topo do Dashboard (até o card Pulse).
struct DashboardWeatherAtmosphereView: View {
    var condition: DashboardWeatherService.Condition
    var dayPeriod: DashboardWeatherService.DayPeriod
    var temperatureCelsius: Double?
    var cityName: String?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let paused = reduceMotion || scenePhase != .active
        ZStack {
            skyGradient
                .opacity(0.78)

            TimelineView(.animation(minimumInterval: paused ? 1 : 1.0 / 18.0, paused: paused)) { context in
                let t = paused ? 0 : context.date.timeIntervalSinceReferenceDate
                Canvas { canvas, size in
                    guard size.width > 1, size.height > 1 else { return }
                    // Lua / sol conforme período.
                    switch dayPeriod {
                    case .day, .dusk:
                        if condition == .clear || condition == .cloudy {
                            Self.drawSun(in: &canvas, size: size, time: t, soft: true)
                        }
                    case .night, .dawn:
                        Self.drawMoon(in: &canvas, size: size, time: t)
                        Self.drawStars(in: &canvas, size: size, time: t)
                    }

                    switch condition {
                    case .clear:
                        break
                    case .cloudy:
                        Self.drawClouds(in: &canvas, size: size, time: t, density: 0.9, soft: true)
                    case .rain:
                        Self.drawClouds(in: &canvas, size: size, time: t, density: 1.05, soft: true)
                        Self.drawRain(in: &canvas, size: size, time: t, heavy: false)
                    case .storm:
                        Self.drawClouds(in: &canvas, size: size, time: t, density: 1.2, soft: true)
                        Self.drawRain(in: &canvas, size: size, time: t, heavy: true)
                        Self.drawLightningFlash(in: &canvas, size: size, time: t)
                    case .snow:
                        Self.drawClouds(in: &canvas, size: size, time: t, density: 1.0, soft: true)
                        Self.drawSnow(in: &canvas, size: size, time: t)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts: [String] = ["Clima local"]
        if let cityName { parts.append(cityName) }
        if let temperatureCelsius {
            parts.append(String(format: "%.0f graus", temperatureCelsius))
        }
        parts.append(periodLabel)
        switch condition {
        case .clear: parts.append("céu limpo")
        case .cloudy: parts.append("nublado")
        case .rain: parts.append("chuva")
        case .storm: parts.append("tempestade")
        case .snow: parts.append("neve")
        }
        return parts.joined(separator: ", ")
    }

    private var periodLabel: String {
        switch dayPeriod {
        case .dawn: return "madrugada"
        case .day: return "dia"
        case .dusk: return "entardecer"
        case .night: return "noite"
        }
    }

    private var skyGradient: some View {
        LinearGradient(
            colors: skyColors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Cores suaves misturando condição + dia/noite/madrugada.
    private var skyColors: [Color] {
        let base = periodBaseColors
        let tint = conditionTint
        return [
            base[0].opacity(0.88).mix(with: tint, amount: 0.22),
            base[1].opacity(0.78).mix(with: tint, amount: 0.14),
            AppTheme.background.opacity(0.42),
        ]
    }

    private var periodBaseColors: [Color] {
        switch dayPeriod {
        case .dawn:
            return [
                Color(red: 0.22, green: 0.18, blue: 0.36),
                Color(red: 0.42, green: 0.28, blue: 0.38),
            ]
        case .day:
            return [
                Color(red: 0.22, green: 0.48, blue: 0.74),
                Color(red: 0.14, green: 0.32, blue: 0.52),
            ]
        case .dusk:
            return [
                Color(red: 0.42, green: 0.28, blue: 0.48),
                Color(red: 0.28, green: 0.20, blue: 0.36),
            ]
        case .night:
            return [
                Color(red: 0.08, green: 0.10, blue: 0.22),
                Color(red: 0.06, green: 0.08, blue: 0.16),
            ]
        }
    }

    private var conditionTint: Color {
        switch condition {
        case .clear: return Color.yellow.opacity(0.35)
        case .cloudy: return Color.white.opacity(0.2)
        case .rain: return Color(red: 0.35, green: 0.55, blue: 0.85)
        case .storm: return Color(red: 0.35, green: 0.40, blue: 0.75)
        case .snow: return Color.white.opacity(0.35)
        }
    }

    // MARK: - Drawing

    private static func drawSun(in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval, soft: Bool) {
        let center = CGPoint(x: size.width * 0.86, y: size.height * 0.55)
        let pulse = 0.92 + 0.08 * sin(time * 0.55)
        let radius = min(size.width, size.height) * 0.09 * pulse
        let glowRect = CGRect(
            x: center.x - radius * 2.6,
            y: center.y - radius * 2.6,
            width: radius * 5.2,
            height: radius * 5.2
        )
        canvas.fill(
            Path(ellipseIn: glowRect),
            with: .radialGradient(
                Gradient(colors: [
                    Color.yellow.opacity(soft ? 0.28 : 0.45),
                    Color.orange.opacity(soft ? 0.08 : 0.12),
                    .clear,
                ]),
                center: center,
                startRadius: 2,
                endRadius: radius * 2.6
            )
        )
        canvas.fill(
            Path(ellipseIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )),
            with: .color(Color.yellow.opacity(soft ? 0.32 : 0.55))
        )
    }

    private static func drawMoon(in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let center = CGPoint(x: size.width * 0.86, y: size.height * 0.52)
        let glow = 0.9 + 0.08 * sin(time * 0.4)
        let radius = min(size.width, size.height) * 0.08
        let glowRect = CGRect(
            x: center.x - radius * 2.4,
            y: center.y - radius * 2.4,
            width: radius * 4.8,
            height: radius * 4.8
        )
        canvas.fill(
            Path(ellipseIn: glowRect),
            with: .radialGradient(
                Gradient(colors: [
                    Color.white.opacity(0.18 * glow),
                    Color(red: 0.55, green: 0.60, blue: 0.9).opacity(0.06),
                    .clear,
                ]),
                center: center,
                startRadius: 2,
                endRadius: radius * 2.4
            )
        )
        canvas.fill(
            Path(ellipseIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )),
            with: .color(Color(red: 0.92, green: 0.94, blue: 1.0).opacity(0.4 * glow))
        )
    }

    private static func drawStars(in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        for i in 0..<18 {
            let seed = Double(i) * 9.17
            let x = (sin(seed) * 0.5 + 0.5) * size.width * 0.72
            let y = (cos(seed * 1.3) * 0.5 + 0.5) * size.height * 0.7
            let twinkle = 0.25 + 0.35 * (0.5 + 0.5 * sin(time * 1.2 + seed))
            let r: CGFloat = 1.0 + CGFloat(i % 3) * 0.4
            canvas.fill(
                Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                with: .color(Color.white.opacity(twinkle))
            )
        }
    }

    private static func drawClouds(
        in canvas: inout GraphicsContext,
        size: CGSize,
        time: TimeInterval,
        density: Double,
        soft: Bool
    ) {
        let clouds: [(CGFloat, CGFloat, CGFloat, Double)] = [
            (0.08, 0.22, 0.24, 0.0),
            (0.42, 0.16, 0.30, 1.2),
            (0.72, 0.30, 0.26, 2.1),
            (0.24, 0.42, 0.22, 0.7),
            (0.58, 0.48, 0.28, 1.6),
        ]
        for (i, cloud) in clouds.enumerated() {
            let drift = CGFloat(sin(time * 0.1 + cloud.3) * 14 + time * (4.5 + Double(i) * 0.4))
                .truncatingRemainder(dividingBy: size.width + 70)
            let x = cloud.0 * size.width + drift - 35
            let y = cloud.1 * size.height
            let w = cloud.2 * size.width * CGFloat(0.85 + 0.15 * density)
            drawCloudBlob(
                in: &canvas,
                origin: CGPoint(x: x, y: y),
                width: w,
                opacity: (soft ? 0.14 : 0.22) + 0.06 * density
            )
        }
    }

    private static func drawCloudBlob(
        in canvas: inout GraphicsContext,
        origin: CGPoint,
        width: CGFloat,
        opacity: Double
    ) {
        let h = width * 0.38
        let color = Color.white.opacity(opacity)
        let blobs: [(CGFloat, CGFloat, CGFloat)] = [
            (0.0, 0.35, 0.42),
            (0.28, 0.10, 0.52),
            (0.55, 0.28, 0.40),
            (0.18, 0.48, 0.36),
        ]
        for blob in blobs {
            let r = width * blob.2 * 0.5
            let rect = CGRect(
                x: origin.x + width * blob.0,
                y: origin.y + h * blob.1,
                width: r * 2,
                height: r * 1.55
            )
            canvas.fill(Path(ellipseIn: rect), with: .color(color))
        }
    }

    private static func drawRain(
        in canvas: inout GraphicsContext,
        size: CGSize,
        time: TimeInterval,
        heavy: Bool
    ) {
        let count = heavy ? 36 : 24
        for i in 0..<count {
            let seed = Double(i) * 12.9898
            let xBase = (sin(seed) * 0.5 + 0.5) * size.width
            let speed = heavy ? 180.0 : 130.0
            let y = ((time * speed + seed * 40).truncatingRemainder(dividingBy: size.height + 40)) - 20
            let x = xBase + CGFloat(sin(time * 1.2 + seed) * 5)
            var drop = Path()
            drop.move(to: CGPoint(x: x, y: y))
            drop.addLine(to: CGPoint(x: x - 1.0, y: y + (heavy ? 12 : 9)))
            canvas.stroke(
                drop,
                with: .color(Color.white.opacity(heavy ? 0.28 : 0.2)),
                lineWidth: heavy ? 1.2 : 1.0
            )
        }
    }

    private static func drawSnow(
        in canvas: inout GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        for i in 0..<22 {
            let seed = Double(i) * 7.13
            let xBase = (sin(seed * 1.7) * 0.5 + 0.5) * size.width
            let y = ((time * 48 + seed * 30).truncatingRemainder(dividingBy: size.height + 20)) - 10
            let x = xBase + CGFloat(sin(time * 0.8 + seed) * 9)
            let r: CGFloat = 1.4 + CGFloat(i % 3) * 0.6
            canvas.fill(
                Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                with: .color(Color.white.opacity(0.35))
            )
        }
    }

    private static func drawLightningFlash(
        in canvas: inout GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let flash = sin(time * 6.8)
        guard flash > 0.93 else { return }
        canvas.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .color(Color.white.opacity(0.08 * flash))
        )
    }
}

private extension Color {
    /// Mistura simples para suavizar tintas do céu.
    func mix(with other: Color, amount: Double) -> Color {
        let t = max(0, min(1, amount))
        let a = UIColor(self)
        let b = UIColor(other)
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        b.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return Color(
            red: Double(ar + (br - ar) * t),
            green: Double(ag + (bg - ag) * t),
            blue: Double(ab + (bb - ab) * t),
            opacity: Double(aa + (ba - aa) * t)
        )
    }
}

/// Temperatura + cidade na linha do header (entra/sai a cada 10s).
struct DashboardWeatherTempChip: View {
    var temperatureCelsius: Double?
    var cityName: String?
    var condition: DashboardWeatherService.Condition
    var dayPeriod: DashboardWeatherService.DayPeriod

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = true
    @State private var cycleTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let temperatureCelsius {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.0f°", temperatureCelsius))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.95))
                    HStack(spacing: 4) {
                        Image(systemName: conditionSymbol)
                            .font(.system(size: 9, weight: .semibold))
                        Text(cityName ?? periodShortLabel)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial.opacity(0.55), in: Capsule())
                .opacity(visible ? 1 : 0)
                .offset(x: visible ? 0 : 16)
                .animation(.easeInOut(duration: 1.0), value: visible)
            }
        }
        .onAppear { startCycle() }
        .onDisappear {
            cycleTask?.cancel()
            cycleTask = nil
        }
        .onChange(of: temperatureCelsius) { _, _ in startCycle() }
        .accessibilityHidden(temperatureCelsius == nil)
    }

    private var conditionSymbol: String {
        switch condition {
        case .clear:
            return dayPeriod == .night || dayPeriod == .dawn ? "moon.stars.fill" : "sun.max.fill"
        case .cloudy: return "cloud.fill"
        case .rain: return "cloud.rain.fill"
        case .storm: return "cloud.bolt.rain.fill"
        case .snow: return "cloud.snow.fill"
        }
    }

    private var periodShortLabel: String {
        switch dayPeriod {
        case .dawn: return "Madrugada"
        case .day: return "Dia"
        case .dusk: return "Entardecer"
        case .night: return "Noite"
        }
    }

    private func startCycle() {
        cycleTask?.cancel()
        guard temperatureCelsius != nil else { return }
        if reduceMotion {
            visible = true
            return
        }
        visible = true
        cycleTask = Task { @MainActor in
            while !Task.isCancelled {
                // Visível por ~10s, depois sai e volta suavemente.
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { break }
                withAnimation(.easeInOut(duration: 1.0)) { visible = false }
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { break }
                withAnimation(.easeInOut(duration: 1.0)) { visible = true }
            }
        }
    }
}
