import SwiftUI
import UIKit

/// Chrome de janela para iPhone/iPad. Evita mexer em `frame` (Stage Manager quebra e fica tela preta).
enum StageManagerSupport {
    static var defaultWidth: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 520 : 390
    }

    static var defaultHeight: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 780 : 780
    }

    @MainActor
    static func applyWindowChrome() {
        let bg = UIColor(named: "Background") ?? UIColor(red: 0.06, green: 0.08, blue: 0.09, alpha: 1)
        let accent = UIColor(named: "AccentGreen") ?? UIColor(red: 0.20, green: 0.85, blue: 0.45, alpha: 1)

        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where isAppContentWindow(window) {
                // Não pinta o fundo da UIWindow no iPad — conflita com Stage Manager / compositor.
                if UIDevice.current.userInterfaceIdiom != .pad {
                    window.backgroundColor = bg
                }
                window.tintColor = accent
                window.overrideUserInterfaceStyle = .dark
            }
        }
    }

    /// Só a janela do app (nível normal). Janelas do sistema — `UITextEffectsWindow`
    /// (teclado/texto, nível 10, transparente) e afins — ficam ACIMA do conteúdo:
    /// pintar o fundo delas de `Background` cobria o app inteiro com a cor de fundo
    /// (tela escura sem tab bar ao voltar do background depois de abrir o teclado).
    @MainActor
    private static func isAppContentWindow(_ window: UIWindow) -> Bool {
        guard window.windowLevel == .normal else { return false }
        let name = String(describing: type(of: window))
        return !name.hasPrefix("UIText") && !name.contains("Keyboard")
    }

    /// Só garante key window visível — sem alterar frames (isso gerava tela preta no iPad).
    @MainActor
    static func repairForegroundWindow() {
        // No iPad, makeKeyAndVisible / trocar background da window piora Stage Manager.
        if UIDevice.current.userInterfaceIdiom == .pad {
            return
        }
        applyWindowChrome()

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let targets = scenes.filter { $0.activationState == .foregroundActive }
        let list = targets.isEmpty ? scenes : targets

        for scene in list {
            let candidates = scene.windows.filter { isAppContentWindow($0) && $0.rootViewController != nil && !$0.isHidden }
            let window = candidates.first(where: \.isKeyWindow)
                ?? candidates.max(by: { ($0.rootViewController?.view.subviews.count ?? 0) < ($1.rootViewController?.view.subviews.count ?? 0) })
                ?? scene.windows.first(where: { isAppContentWindow($0) && $0.rootViewController != nil })
            guard let window else { continue }
            window.isHidden = false
            window.alpha = 1
            window.rootViewController?.view.isHidden = false
            window.rootViewController?.view.alpha = 1
            if !window.isKeyWindow {
                window.makeKeyAndVisible()
            }
        }
    }
}
