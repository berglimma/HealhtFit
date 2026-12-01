import SwiftUI
import UIKit

/// Configuração visual para Stage Manager / Organizer visual (iPhone e iPad).
/// O ícone no canto superior esquerdo da miniatura é desenhado pelo sistema a partir do App Icon.
enum StageManagerSupport {
    static var defaultWidth: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 520 : 390
    }

    static var defaultHeight: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 780 : 780
    }

    /// Aplica fundo e tint das cores reais do HealthFit em todas as janelas ativas.
    @MainActor
    static func applyWindowChrome() {
        let bg = UIColor(named: "Background") ?? UIColor(red: 0.06, green: 0.08, blue: 0.09, alpha: 1)
        let accent = UIColor(named: "AccentGreen") ?? UIColor(red: 0.20, green: 0.85, blue: 0.45, alpha: 1)

        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.backgroundColor = bg
                window.tintColor = accent
                window.overrideUserInterfaceStyle = .dark
            }
        }
    }

    /// Cena sem janela key visível → só o fundo escuro (repro iPhone + Stage Manager no iPad).
    @MainActor
    static func repairForegroundWindow() {
        applyWindowChrome()

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScenes = scenes.filter { $0.activationState == .foregroundActive }
        let targets = activeScenes.isEmpty ? scenes : activeScenes

        for scene in targets {
            let hasKeyVisible = scene.windows.contains { $0.isKeyWindow && !$0.isHidden && $0.rootViewController != nil }
            // iPhone: só intervém se realmente não houver key window (evita churn no cold start).
            if UIDevice.current.userInterfaceIdiom != .pad, hasKeyVisible { continue }

            let window = scene.windows.first(where: { $0.rootViewController != nil && !$0.isHidden })
                ?? scene.windows.first(where: \.isKeyWindow)
                ?? scene.windows.first(where: { $0.rootViewController != nil })
                ?? scene.windows.first
            guard let window else { continue }
            window.isHidden = false
            window.makeKeyAndVisible()
        }
    }
}
