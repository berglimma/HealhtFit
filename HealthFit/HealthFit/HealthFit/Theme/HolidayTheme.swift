import Foundation

/// Temas sazonais da marca (ícone da home + vídeo de Boas Festas).
enum HolidayTheme {
    /// Temporada natalina: 30/11 → 06/01 (inclui véspera e Ano Novo).
    static var isActive: Bool {
        isActive(on: Date())
    }

    static func isActive(on date: Date, calendar: Calendar = .current) -> Bool {
        let m = calendar.component(.month, from: date)
        let d = calendar.component(.day, from: date)
        if m == 11, d >= 30 { return true }
        if m == 12 { return true }
        if m == 1, d <= 6 { return true }
        return false
    }

    /// Alternate icon name for `UIApplication.setAlternateIconName`.
    static var christmasAlternateIconName: String { "AppIconChristmas" }

    /// Sempre que a tela de carregamento / welcome aparecer na temporada.
    static func shouldPresentGreetingVideo(now: Date = .now, calendar: Calendar = .current) -> Bool {
        isActive(on: now, calendar: calendar)
    }
}
