import Foundation

struct Weather: Equatable {
    var city: String
    var temperatureC: Int
    var code: Int
    var isDay: Bool

    var description: String {
        switch code {
        case 0: return "Despejado"
        case 1: return "Mayormente despejado"
        case 2: return "Parcialmente nublado"
        case 3: return "Nublado"
        case 45, 48: return "Niebla"
        case 51, 53, 55: return "Llovizna"
        case 56, 57: return "Llovizna helada"
        case 61, 63: return "Lluvia"
        case 65: return "Lluvia intensa"
        case 66, 67: return "Lluvia helada"
        case 71, 73, 75, 77: return "Nieve"
        case 80, 81, 82: return "Chubascos"
        case 85, 86: return "Chubascos de nieve"
        case 95: return "Tormenta"
        case 96, 99: return "Tormenta con granizo"
        default: return "—"
        }
    }
}

/// Meteorología por ciudad. **No hace ninguna petición si `settings.weather.city` está vacío**, así
/// que el módulo solo consume red cuando el usuario lo activa en Ajustes.
/// Fuente: Open-Meteo (sin clave de API), refresco cada 15 minutos.
final class WeatherService {
    var onUpdate: ((Weather?) -> Void)?

    private(set) var current: Weather?
    private static let refreshInterval: TimeInterval = 15 * 60
    private var timer: Timer?
    private var city = ""
    /// Coordenadas «lat,lon» de la ciudad elegida en el autocompletado de Ajustes. Con ellas la
    /// consulta va directa a la previsión; sin ellas se geocodifica el nombre (primera coincidencia).
    private var coords = ""

    func setCity(_ value: String, coords: String = "") {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != city || coords != self.coords else { return }
        city = trimmed
        self.coords = coords
        if city.isEmpty {
            timer?.invalidate()
            timer = nil
            current = nil
            onUpdate?(nil)
            return
        }
        refresh()
        startTimer()
    }

    func startTimer() {
        guard timer == nil, !city.isEmpty else { return }
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard !city.isEmpty else { return }
        if let parsed = Self.parseCoords(coords) {
            fetchForecast(latitude: parsed.latitude, longitude: parsed.longitude, name: city)
            return
        }
        guard let location = URL(string: Self.geocodingURL(for: city)) else { return }
        let task = URLSession.shared.dataTask(with: Self.request(location)) { [weak self] data, _, _ in
            guard let self, let data, let place = Self.decodePlace(data, fallback: self.city) else {
                return
            }
            self.fetchForecast(latitude: place.latitude, longitude: place.longitude, name: place.name)
        }
        task.resume()
    }

    private func fetchForecast(latitude: Double, longitude: Double, name: String) {
        guard let forecast = URL(string: Self.forecastURL(latitude: latitude, longitude: longitude)) else {
            return
        }
        URLSession.shared.dataTask(with: Self.request(forecast)) { [weak self] data, _, _ in
            guard let self, let data, let weather = Self.decodeWeather(data, city: name) else { return }
            DispatchQueue.main.async {
                self.current = weather
                self.onUpdate?(weather)
            }
        }.resume()
    }

    /// «lat,lon» estricto: dos números separados por coma dentro de rango, o nada.
    static func parseCoords(_ raw: String) -> (latitude: Double, longitude: Double)? {
        let parts = raw.split(separator: ",")
        guard parts.count == 2,
              let latitude = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let longitude = Double(parts[1].trimmingCharacters(in: .whitespaces)),
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return (latitude, longitude)
    }

    /// Petición corta y sin caché: el clima debe reflejar lo que hay ahora, no lo de hace una hora.
    private static func request(_ url: URL) -> URLRequest {
        URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
    }

    struct Place { var name: String; var latitude: Double; var longitude: Double }

    /// La ciudad se escapa por componentes, no por sustitución de texto.
    static func geocodingURL(for city: String) -> String {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "geocoding-api.open-meteo.com"
        components.path = "/v1/search"
        components.queryItems = [URLQueryItem(name: "name", value: city),
                                 URLQueryItem(name: "count", value: "1"),
                                 URLQueryItem(name: "language", value: "es")]
        return components.url?.absoluteString ?? ""
    }

    static func forecastURL(latitude: Double, longitude: Double) -> String {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.open-meteo.com"
        components.path = "/v1/forecast"
        components.queryItems = [URLQueryItem(name: "latitude", value: String(latitude)),
                                 URLQueryItem(name: "longitude", value: String(longitude)),
                                 URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
                                 URLQueryItem(name: "timezone", value: "auto")]
        return components.url?.absoluteString ?? ""
    }

    static func decodePlace(_ data: Data, fallback: String) -> Place? {
        guard let root = try? JSONDecoder().decode(Geocoding.self, from: data),
              let result = root.results?.first
        else { return nil }
        return Place(name: result.name.isEmpty ? fallback : result.name,
                     latitude: result.latitude,
                     longitude: result.longitude)
    }

    static func decodeWeather(_ data: Data, city: String) -> Weather? {
        guard let root = try? JSONDecoder().decode(Forecast.self, from: data) else { return nil }
        return Weather(city: city,
                       temperatureC: Int(root.current.temperature.rounded()),
                       code: root.current.code,
                       isDay: root.current.isDay == 1)
    }

    private struct Geocoding: Decodable {
        struct Result: Decodable {
            let name: String
            let latitude: Double
            let longitude: Double
        }
        let results: [Result]?
    }

    private struct Forecast: Decodable {
        struct Current: Decodable {
            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case code = "weather_code"
                case isDay = "is_day"
            }
            let temperature: Double
            let code: Int
            let isDay: Int?
        }
        let current: Current
    }
}
