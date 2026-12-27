import MapKit
import HermesCore

/// Finds hotels and airports with Apple Maps, so it works on trips with no server too. Only what you
/// type is sent, and roughly where the trip is.
enum MapSearch {
    struct Hit: Identifiable, Hashable {
        var id: String
        var name: String
        /// Under the name, to tell two apart.
        var detail: String
        var address: String?
        var city: String
        var region: String
        var lat: Double
        var lng: Double
        var tz: String?
        /// "JP"
        var country = ""
    }

    static func hotels(_ text: String, near: CLLocationCoordinate2D?) async -> [Hit] {
        await search(text, kinds: [.hotel, .campground, .rvPark], near: near)
    }

    static func airports(_ text: String) async -> [Hit] {
        await search(text.localizedCaseInsensitiveContains("airport") ? text : "\(text) airport", kinds: [.airport], near: nil)
    }

    private static func search(_ text: String, kinds: [MKPointOfInterestCategory], near: CLLocationCoordinate2D?) async -> [Hit] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds)
        if let near { request.region = MKCoordinateRegion(center: near, latitudinalMeters: 60_000, longitudinalMeters: 60_000) }
        guard let found = try? await MKLocalSearch(request: request).start() else { return [] }
        return found.mapItems.prefix(5).compactMap(hit)
    }

    /// The same place with its address and town in the app's language: maps answer some countries in theirs.
    static func inEnglish(_ h: Hit) async -> Hit {
        guard [h.address ?? "", h.city, h.region].contains(where: { !isLatin($0) }) else { return h }
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: h.lat, longitude: h.lng)) else { return h }
        request.preferredLocale = Locale(identifier: "en")
        guard let there = try? await request.mapItems.first.flatMap(hit) else { return h }
        var h = h
        // Building names stay in Japanese even so; the rest of the address says enough.
        let parts = (there.address ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let latin = parts.filter(isLatin)
        h.address = latin.count > 1 ? latin.joined(separator: ", ") : there.address
        h.city = there.city
        h.region = there.region
        return h
    }

    private static func hit(_ m: MKMapItem) -> Hit? {
        guard let name = m.name, !name.isEmpty else { return nil }
        let at = m.location.coordinate
        let where_ = m.addressRepresentations
        let city = where_?.cityName ?? ""
        return Hit(id: m.identifier?.rawValue ?? "\(name)|\(at.latitude)|\(at.longitude)", name: name,
                   detail: where_?.cityWithContext.flatMap { $0.isEmpty ? nil : $0 } ?? m.address?.shortAddress ?? city,
                   address: m.address?.fullAddress, city: city, region: region(m), lat: at.latitude, lng: at.longitude, tz: m.timeZone?.identifier,
                   country: where_?.region?.identifier ?? "")
    }

    /// "Tokyo" from "Minato, Tokyo, Japan".
    private static func region(_ m: MKMapItem) -> String {
        let parts = (m.addressRepresentations?.cityWithContext ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let country = m.addressRepresentations?.regionName
        return parts.last { $0 != country } ?? ""
    }

    private static func isLatin(_ s: String) -> Bool {
        !s.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value > 0x024F && !(0x1E00...0x1EFF).contains($0.value) }
    }
}
