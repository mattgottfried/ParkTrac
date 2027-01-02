import SwiftUI

struct WeatherCardView: View {
    let resort: ParkGroup

    @State private var weather: WeatherSnapshot?
    @State private var isLoading = false

    private var coordinate: (lat: Double, lon: Double) { resort.weatherCoordinate }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("Weather").type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
                Spacer()
                if !isLoading, let weather { Text("\(Int(weather.currentTemp.rounded()))°F").type(16, .bold, .rounded).monospacedDigit() }
            }
            if isLoading {
                ThinkingOrb(size: 20).frame(maxWidth: .infinity)
            } else if let w = weather {
                Text(w.conditionLabel).type(16)
                Text("High \(Int(w.high.rounded()))°, low \(Int(w.low.rounded()))°, \(w.rainChance)% chance of rain").type(13.5).foregroundStyle(.secondary)
            } else {
                Text("The weather didn't load.").type(15).foregroundStyle(.secondary)
            }
        }
        .cardStyle(padding: 14)
        .task { await loadWeather() }
        .onChange(of: resort) { _, _ in Task { await loadWeather() } }
    }

    @MainActor
    private func loadWeather() async {
        isLoading = true
        let (lat, lon) = coordinate
        let urlStr = "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,weathercode,precipitation_probability&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&temperature_unit=fahrenheit&timezone=auto&forecast_days=1"
        guard let url = URL(string: urlStr),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            isLoading = false; return
        }
        if let current = json["current"] as? [String: Any],
           let daily = json["daily"] as? [String: Any] {
            let temp = current["temperature_2m"] as? Double ?? 0
            let code = current["weathercode"] as? Int ?? 0
            let rain = current["precipitation_probability"] as? Int ?? 0
            let highs = daily["temperature_2m_max"] as? [Double] ?? []
            let lows  = daily["temperature_2m_min"] as? [Double] ?? []
            weather = WeatherSnapshot(currentTemp: temp, high: highs.first ?? 0, low: lows.first ?? 0,
                                      rainChance: rain, weatherCode: code)
        }
        isLoading = false
    }
}

struct WeatherSnapshot {
    let currentTemp: Double
    let high: Double
    let low: Double
    let rainChance: Int
    let weatherCode: Int

    var conditionLabel: String {
        switch weatherCode {
        case 0: return "Clear"
        case 1, 2, 3: return "Partly cloudy"
        case 45, 48: return "Foggy"
        case 51...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 95...99: return "Thunderstorm"
        default: return "Cloudy"
        }
    }
}

extension ParkGroup {
    /// Where to ask for the weather (Stats card, rain plan)
    var weatherCoordinate: (lat: Double, lon: Double) {
        switch self {
        case .disney:    return (lat: 28.3772, lon: -81.5707)
        case .universal: return (lat: 28.4793, lon: -81.4643)
        case .seaworld:
            return (lat: defaultCoordinate.latitude, lon: defaultCoordinate.longitude)
        }
    }
}
