import Combine
import CoreLocation
import Foundation
import WeatherKit

/// Clima do Dashboard — prioriza WeatherKit (mesma fonte do app Tempo) e cai no Open-Meteo se falhar.
@MainActor
final class DashboardWeatherService: NSObject, ObservableObject {
    static let shared = DashboardWeatherService()

    enum Condition: Equatable {
        case clear
        case cloudy
        case rain
        case storm
        case snow
    }

    /// Período do dia na localidade (aprox. pelo fuso do device).
    enum DayPeriod: Equatable {
        case dawn      // madrugada / amanhecer
        case day
        case dusk
        case night
    }

    @Published private(set) var condition: Condition = .cloudy
    @Published private(set) var dayPeriod: DayPeriod = .day
    @Published private(set) var temperatureCelsius: Double?
    @Published private(set) var cityName: String?
    @Published private(set) var locationLabel: String?
    @Published private(set) var isLoading = false
    @Published private(set) var lastUpdated: Date?

    private let manager = CLLocationManager()
    private var lastFetchAt: Date?
    private let minRefreshInterval: TimeInterval = 12 * 60
    private var continuation: CheckedContinuation<CLLocation?, Never>?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 500
        dayPeriod = Self.dayPeriod(for: .now)
    }

    func refreshIfNeeded(force: Bool = false) async {
        dayPeriod = Self.dayPeriod(for: .now)
        if !force,
           let lastFetchAt,
           Date().timeIntervalSince(lastFetchAt) < minRefreshInterval,
           temperatureCelsius != nil {
            return
        }
        isLoading = true
        defer { isLoading = false }

        let (coordinate, provisionalLabel, location) = await resolveCoordinate()
        let usedNative = await refreshFromWeatherKit(location: location, coordinate: coordinate)
        if !usedNative {
            await refreshFromOpenMeteo(
                coordinate: coordinate,
                provisionalLabel: provisionalLabel,
                location: location,
                force: force
            )
        }

        if let city = await reverseGeocodeCity(location: location, coordinate: coordinate) {
            cityName = city
            locationLabel = city
            OpenMeteoWindService.shared.saveLastKnown(coordinate: coordinate, label: city)
        } else if cityName == nil {
            if let known = OpenMeteoWindService.shared.lastKnownCoordinate()?.1,
               !known.contains("°"),
               !known.lowercased().contains("fallback") {
                cityName = known
                locationLabel = known
            } else {
                locationLabel = provisionalLabel
            }
        }

        lastUpdated = Date()
        lastFetchAt = lastUpdated
    }

    /// WeatherKit = dados do ecossistema do app Tempo da Apple.
    @discardableResult
    private func refreshFromWeatherKit(
        location: CLLocation?,
        coordinate: CLLocationCoordinate2D
    ) async -> Bool {
        let loc = location ?? CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        do {
            let weather = try await WeatherService.shared.weather(for: loc)
            let current = weather.currentWeather
            temperatureCelsius = current.temperature.converted(to: .celsius).value
            condition = Self.mapWeatherKitCondition(current.condition)
            dayPeriod = Self.dayPeriod(for: .now)
            OpenMeteoWindService.shared.saveLastKnown(
                coordinate: coordinate,
                label: provisionalOrKnownLabel(coordinate: coordinate)
            )
            return true
        } catch {
            return false
        }
    }

    private func provisionalOrKnownLabel(coordinate: CLLocationCoordinate2D) -> String {
        if let known = OpenMeteoWindService.shared.lastKnownCoordinate()?.1,
           !known.contains("°") {
            return known
        }
        return "Sua localidade"
    }

    private func refreshFromOpenMeteo(
        coordinate: CLLocationCoordinate2D,
        provisionalLabel: String,
        location: CLLocation?,
        force: Bool
    ) async {
        let snap = await ClimbingWeatherService.shared.refresh(
            coordinate: coordinate,
            locationLabel: provisionalLabel,
            forceRefresh: force
        )
        guard let snap else { return }

        OpenMeteoWindService.shared.saveLastKnown(
            coordinate: CLLocationCoordinate2D(latitude: snap.latitude, longitude: snap.longitude),
            label: snap.locationLabel
        )
        temperatureCelsius = snap.temperatureCelsius
        condition = Self.mapCondition(code: snap.weatherCode, precipitationMm: snap.precipitationMm)
        dayPeriod = Self.dayPeriod(for: .now)
    }

    static func mapWeatherKitCondition(_ condition: WeatherCondition) -> Condition {
        switch condition {
        case .clear, .hot, .mostlyClear:
            return .clear
        case .cloudy, .mostlyCloudy, .partlyCloudy, .foggy, .haze, .smoky, .blowingDust, .breezy, .windy:
            return .cloudy
        case .drizzle, .rain, .heavyRain, .sunShowers, .freezingDrizzle, .freezingRain:
            return .rain
        case .tropicalStorm, .isolatedThunderstorms, .scatteredThunderstorms, .strongStorms,
             .thunderstorms, .hail, .hurricane:
            return .storm
        case .snow, .heavySnow, .flurries, .sleet, .wintryMix, .blowingSnow, .blizzard,
             .sunFlurries, .frigid:
            return .snow
        @unknown default:
            return .cloudy
        }
    }

    static func mapCondition(code: Int?, precipitationMm: Double?) -> Condition {
        if let precipitationMm, precipitationMm >= 0.2 {
            if let code, code >= 95 { return .storm }
            if let code, (71...77).contains(code) || (85...86).contains(code) { return .snow }
            return .rain
        }
        guard let code else { return .cloudy }
        switch code {
        case 0, 1:
            return .clear
        case 2, 3, 45, 48:
            return .cloudy
        case 51...67, 80...82:
            return .rain
        case 71...77, 85...86:
            return .snow
        case 95...99:
            return .storm
        default:
            return .cloudy
        }
    }

    static func dayPeriod(for date: Date, calendar: Calendar = .current) -> DayPeriod {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 0..<5: return .dawn
        case 5..<7: return .dawn
        case 7..<17: return .day
        case 17..<19: return .dusk
        default: return .night
        }
    }

    private func resolveCoordinate() async -> (CLLocationCoordinate2D, String, CLLocation?) {
        if let location = await requestOneShotLocation() {
            return (location.coordinate, "Sua localidade", location)
        }
        if let known = OpenMeteoWindService.shared.lastKnownCoordinate() {
            let loc = CLLocation(latitude: known.0.latitude, longitude: known.0.longitude)
            return (known.0, known.1, loc)
        }
        let fallback = OpenMeteoWindService.fallbackCoordinate
        return (
            fallback,
            "Florianópolis",
            CLLocation(latitude: fallback.latitude, longitude: fallback.longitude)
        )
    }

    private func reverseGeocodeCity(
        location: CLLocation?,
        coordinate: CLLocationCoordinate2D
    ) async -> String? {
        let loc = location ?? CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let geocoder = CLGeocoder()
        do {
            let marks = try await geocoder.reverseGeocodeLocation(loc)
            guard let mark = marks.first else { return nil }
            if let city = mark.locality, !city.isEmpty { return city }
            if let sub = mark.subAdministrativeArea, !sub.isEmpty { return sub }
            if let admin = mark.administrativeArea, !admin.isEmpty { return admin }
            return nil
        } catch {
            return nil
        }
    }

    private func requestOneShotLocation() async -> CLLocation? {
        let status = manager.authorizationStatus
        switch status {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
            return nil
        case .authorizedAlways, .authorizedWhenInUse:
            break
        default:
            return nil
        }

        return await withCheckedContinuation { continuation in
            self.continuation?.resume(returning: nil)
            self.continuation = continuation
            manager.requestLocation()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                if let pending = self.continuation {
                    self.continuation = nil
                    pending.resume(returning: nil)
                }
            }
        }
    }
}

extension DashboardWeatherService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if manager.authorizationStatus == .authorizedWhenInUse
                || manager.authorizationStatus == .authorizedAlways {
                await refreshIfNeeded(force: true)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last
        Task { @MainActor in
            guard let pending = continuation else { return }
            continuation = nil
            pending.resume(returning: location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard let pending = continuation else { return }
            continuation = nil
            pending.resume(returning: nil)
        }
    }
}
