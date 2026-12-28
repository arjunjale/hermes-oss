import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers
import HermesCore

/// A picture you've put with an airport.
public struct AirportPicture: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// "NRT"
    public var airport: String
    /// The day it was taken, by the camera; nil if it doesn't say.
    public var taken: String?
    public var width: Int
    public var height: Int
}

/// Your pictures of airports, on this phone: under Application Support/Hermes/Flights/Pictures, with a list of
/// which is where. They're copies, so nothing happens to the ones in Photos.
@MainActor @Observable
public final class AirportPictures {
    /// In the order they're shown. An airport's first one is its cover.
    public private(set) var all: [AirportPicture] = []

    @ObservationIgnored private let folder: URL
    private var list: URL { folder.appending(path: "pictures.json") }

    /// The longest side of what's kept: enough to fill the inner screen, and to zoom in some.
    public nonisolated static let longest = 2600

    public init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appending(path: "Hermes/Flights/Pictures", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: list) else { return }
        if let l = try? JSONDecoder().decode([AirportPicture].self, from: data) { all = l } else {
            try? FileManager.default.moveItem(at: list, to: folder.appending(path: "pictures-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    public func of(_ airport: String) -> [AirportPicture] { all.filter { $0.airport == airport } }

    /// Those taken on a trip, at the airports it went through.
    public func on(_ trip: FlightTrip) -> [AirportPicture] {
        let there = Set(trip.stops.map(\.code)), last = addDays(trip.end, 1)
        return all.filter { p in there.contains(p.airport) && p.taken.map { $0 >= trip.start && $0 <= last } == true }
            .sorted { $0.taken! < $1.taken! }
    }

    /// Where the file is. Its name is what's shown when it's open.
    public func file(_ p: AirportPicture) -> URL {
        folder.appending(path: p.id, directoryHint: .isDirectory).appending(path: "\(p.airport)\(p.taken.map { " \($0)" } ?? "").jpg")
    }

    /// Keeps a copy of a picture, made smaller in the background. `taken` is for one that doesn't say itself.
    @discardableResult
    public func add(_ data: Data, to airport: String, taken: String? = nil) async throws -> AirportPicture {
        let made = try await Task.detached(priority: .userInitiated) { try Self.prepare(data) }.value
        let p = AirportPicture(id: UUID().uuidString.lowercased(), airport: airport, taken: made.taken ?? taken, width: made.width, height: made.height)
        let url = file(p)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try made.jpeg.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        all.append(p)
        save()
        return p
    }

    public func remove(_ id: String) {
        guard let p = all.first(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: file(p).deletingLastPathComponent())
        all.removeAll { $0.id == id }
        save()
    }

    /// Makes it its airport's first.
    public func putFirst(_ id: String) {
        guard let i = all.firstIndex(where: { $0.id == id }), let first = all.firstIndex(where: { $0.airport == all[i].airport }), first != i else { return }
        all.insert(all.remove(at: i), at: first)
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? data.write(to: list, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public struct Unreadable: LocalizedError {
        public init() {}
        public var errorDescription: String? { "That picture couldn't be read." }
    }

    struct Prepared: Sendable { var jpeg: Data; var width: Int; var height: Int; var taken: String? }

    /// Upright, no bigger than it needs to be, and without where it was taken or with what.
    nonisolated static func prepare(_ data: Data) throws -> Prepared {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest,
              ] as CFDictionary) else { throw Unreadable() }
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { throw Unreadable() }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { throw Unreadable() }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let exif = info?[kCGImagePropertyExifDictionary] as? [CFString: Any], tiff = info?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let when = (exif?[kCGImagePropertyExifDateTimeOriginal] ?? tiff?[kCGImagePropertyTIFFDateTime]) as? String
        return Prepared(jpeg: out as Data, width: image.width, height: image.height, taken: when.flatMap(day))
    }

    /// "2027:03:19 11:40:00", as cameras write it.
    nonisolated static func day(_ s: String) -> String? {
        guard let m = s.firstMatch(of: /^(\d{4})[:\-](\d\d)[:\-](\d\d)/), m.1 > "1900" else { return nil }
        return "\(m.1)-\(m.2)-\(m.3)"
    }
}
