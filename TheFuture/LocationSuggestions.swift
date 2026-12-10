import SwiftUI
import MapKit
import CoreLocation

/// A place or address suggested while typing a location.
struct PlaceSuggestion: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let subtitle: String

    /// What goes in the event's location: "Name, full address", the way
    /// Google Calendar writes a place picked from its own suggestions.
    var locationText: String {
        subtitle.isEmpty ? title : "\(title), \(subtitle)"
    }
}

/// Looks up places and addresses with Apple Maps as the location is typed.
/// Needs no API key. Results lean toward where the phone is, once the person
/// allows location while the app is open; without it they still work, just
/// less locally.
@MainActor
final class LocationSuggester: NSObject, ObservableObject {
    @Published private(set) var suggestions: [PlaceSuggestion] = []

    private let completer = MKLocalSearchCompleter()
    private let locationManager = CLLocationManager()
    private var askedForLocation = false

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.pointOfInterest, .address]
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Looks up `text`, or clears the list when it's too short to be useful.
    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            completer.cancel()
            suggestions = []
            return
        }
        completer.queryFragment = query
    }

    func clear() {
        completer.cancel()
        suggestions = []
    }

    /// Called when the location field is first used, so the permission prompt
    /// comes with an obvious reason.
    func startNearby() {
        guard !askedForLocation else { return }
        askedForLocation = true
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.requestLocation()
        default:
            break
        }
    }

    fileprivate func setNearby(_ coordinate: CLLocationCoordinate2D) {
        completer.region = MKCoordinateRegion(center: coordinate, latitudinalMeters: 50_000, longitudinalMeters: 50_000)
        if !completer.queryFragment.isEmpty {
            // Look again so results already shown lean local too.
            let query = completer.queryFragment
            completer.queryFragment = ""
            completer.queryFragment = query
        }
    }
}

extension LocationSuggester: MKLocalSearchCompleterDelegate {
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results.prefix(6).map {
            PlaceSuggestion(title: $0.title, subtitle: $0.subtitle)
        }
        MainActor.assumeIsolated {
            suggestions = Array(results)
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            suggestions = []
        }
    }
}

extension LocationSuggester: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        MainActor.assumeIsolated {
            setNearby(coordinate)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

/// Suggestion rows shown under the location field while it's being typed in.
struct PlaceSuggestionRows: View {
    let suggestions: [PlaceSuggestion]
    let onPick: (PlaceSuggestion) -> Void

    var body: some View {
        ForEach(suggestions) { place in
            Button {
                onPick(place)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "mappin.circle.fill")
                        .foregroundStyle(Color.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.title)
                            .foregroundStyle(Color.primary)
                        if !place.subtitle.isEmpty {
                            Text(place.subtitle)
                                .font(.footnote)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Which app opens when a location is tapped. Chosen in the side menu.
enum MapsApp: String, CaseIterable, Identifiable {
    case apple, google, waze

    static let storageKey = "mapsApp"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .apple: "Apple Maps"
        case .google: "Google Maps"
        case .waze: "Waze"
        }
    }

    /// Universal links: each opens its app when installed, otherwise the website
    /// (Apple Maps is always installed).
    func url(for location: String) -> URL? {
        var comps: URLComponents?
        switch self {
        case .apple:
            comps = URLComponents(string: "https://maps.apple.com/")
            comps?.queryItems = [URLQueryItem(name: "q", value: location)]
        case .google:
            comps = URLComponents(string: "https://www.google.com/maps/search/")
            comps?.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: location)]
        case .waze:
            comps = URLComponents(string: "https://waze.com/ul")
            comps?.queryItems = [URLQueryItem(name: "q", value: location)]
        }
        return comps?.url
    }
}
