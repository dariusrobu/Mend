import CoreLocation
import Foundation

struct WeatherReading {
    let temperature: Double
    let feelsLike: Double
    let humidity: Int
    let code: Int
    let isDay: Bool
    let precipitationProbability: Int?

    var symbol: String {
        switch code {
        case 0: isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1...3: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }

    var description: String {
        switch code {
        case 0: "Clear sky"
        case 1...3: "Partly cloudy"
        case 45, 48: "Foggy"
        case 51...67, 80...82: "Rainy"
        case 71...77, 85, 86: "Snowy"
        case 95...99: "Thunderstorm"
        default: "Cloudy"
        }
    }
}

@MainActor
final class WeatherStore: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    enum Status { case inactive, loading, ready(WeatherReading), denied, unavailable }
    @Published private(set) var status: Status = .inactive
    private let manager = CLLocationManager()
    private var lastLocation: CLLocation?
    private var lastRefresh = Date.distantPast
    private var visible = false
    private var request: URLSessionDataTask?
    private var requestingLocation = false
    private var generation = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }

    func setVisible(_ value: Bool) {
        guard visible != value else { return }
        visible = value
        if value { refreshIfStale() }
        else {
            generation += 1
            request?.cancel(); request = nil
            requestingLocation = false
            manager.stopUpdatingLocation()
            if case .loading = status { status = .inactive }
        }
    }
    func activate() {
        guard visible else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorized, .authorizedAlways:
            refreshIfStale()
        default:
            status = .denied
        }
    }

    func refreshIfStale() {
        guard visible, request == nil, !requestingLocation else { return }
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways: break
        case .denied, .restricted: status = .denied; return
        default: return
        }
        guard Date().timeIntervalSince(lastRefresh) > 900 else { return }
        if let lastLocation { fetch(at: lastLocation) }
        else { requestingLocation = true; status = .loading; manager.requestLocation() }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard visible else { return }
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways: refreshIfStale()
        case .denied, .restricted: status = .denied
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        requestingLocation = false
        guard visible, let location = locations.last else { return }
        lastLocation = location
        fetch(at: location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        requestingLocation = false
        guard visible else { return }
        status = .unavailable
    }

    private func fetch(at location: CLLocation) {
        guard visible, request == nil else { return }
        generation += 1
        let token = generation
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(location.coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,is_day,precipitation_probability")
        ]
        guard let url = components.url else { status = .unavailable; return }
        status = .loading
        let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            let reading: WeatherReading? = {
                guard error == nil, let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let current = json["current"] as? [String: Any],
                      let temperature = current["temperature_2m"] as? Double,
                      let feelsLike = current["apparent_temperature"] as? Double,
                      let humidity = current["relative_humidity_2m"] as? Int,
                      let code = current["weather_code"] as? Int,
                      let day = current["is_day"] as? Int else { return nil }
                return WeatherReading(temperature: temperature, feelsLike: feelsLike,
                                      humidity: humidity, code: code, isDay: day == 1,
                                      precipitationProbability: current["precipitation_probability"] as? Int)
            }()
            Task { @MainActor [weak self] in
                guard let self, self.visible, self.generation == token else { return }
                self.request = nil
                if let reading { self.status = .ready(reading); self.lastRefresh = Date() }
                else { self.status = .unavailable }
            }
        }
        request = task
        task.resume()
    }
}
