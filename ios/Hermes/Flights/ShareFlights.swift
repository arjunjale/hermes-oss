import SwiftUI
import UniformTypeIdentifiers
import HermesCore
import HermesSync

/// Something from the passport as a picture to send.
enum FlightShare: Hashable {
    case passport(Int?)
    case flight(LoggedFlight)
    case distance, time, countries

    var id: String {
        switch self {
        case .passport(let y): "passport\(y ?? 0)"
        case .flight(let f): f.id
        case .distance: "distance"
        case .time: "time"
        case .countries: "countries"
        }
    }

    /// What the picture is called where it's sent.
    var title: String {
        switch self {
        case .passport(let y): y.map { "My \($0) flights" } ?? "My flights"
        case .flight(let f): "\(f.from) to \(f.to)"
        case .distance: "How far I've flown"
        case .time: "My time in the air"
        case .countries: "Countries I've been to"
        }
    }
}

struct ShareFlightsSheet: View {
    enum Look: String, CaseIterable, Identifiable {
        case dark, light, clear, blacklight
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
    }

    let what: FlightShare
    @Environment(AppModel.self) private var model
    @Environment(FlightsUI.self) private var ui
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shareLook") private var look = Look.dark
    @State private var picture: (file: URL, image: Image)?

    private var looks: [Look] { if case .passport = what { Look.allCases } else { [.dark, .light, .clear] } }
    private var shown: Look { looks.contains(look) ? look : .dark }
    private var year: Int? { if case .passport(let y) = what { y } else { ui.year } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("Background", selection: $look) { ForEach(looks) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented)
                    card
                        .background { if shown == .clear { Checks() } }
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                    if let picture {
                        ShareLink(item: picture.file, preview: SharePreview(what.title, image: picture.image)) {
                            Label("Share picture", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .prominentButton()
                    }
                }
                .frame(maxWidth: 420)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .task(id: shown) { picture = draw() }
    }

    private var card: some View {
        ShareCard(what: what, look: shown, stats: model.flights.stats(year: year), log: model.flights.log, year: year)
    }

    /// A PNG, so a clear background stays clear.
    private func draw() -> (file: URL, image: Image)? {
        let r = ImageRenderer(content: card.frame(width: 400))
        r.scale = 3
        r.isOpaque = false
        guard let image = r.uiImage, let png = image.pngData() else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(what.title).png")
        return (try? png.write(to: url, options: .atomic)) == nil ? nil : (url, Image(uiImage: image))
    }
}

/// What shows through a clear picture.
private struct Checks: View {
    var body: some View {
        Canvas { c, size in
            let n = 14.0
            for x in 0..<Int(size.width / n + 1) { for y in 0..<Int(size.height / n + 1) where (x + y) % 2 == 0 { c.fill(Path(CGRect(x: Double(x) * n, y: Double(y) * n, width: n, height: n)), with: .color(.gray.opacity(0.22))) } }
        }
    }
}

private struct ShareCard: View {
    let what: FlightShare
    let look: ShareFlightsSheet.Look
    let stats: FlightStats
    let log: FlightLog
    let year: Int?
    @AppStorage(Dist.key) private var unit = Dist.standard
    @AppStorage("timeFormat") private var timeFormat = "12h"
    @AppStorage(AppModel.myNameKey) private var name = ""

    var body: some View {
        content
            .padding(22)
            .frame(maxWidth: .infinity)
            .background {
                switch look {
                case .dark, .blacklight: LinearGradient(colors: [Color(red: 0.05, green: 0.07, blue: 0.15), .black], startPoint: .top, endPoint: .bottom)
                case .light: Color.white
                case .clear: Color.clear
                }
            }
            .environment(\.colorScheme, look == .light || look == .clear ? .light : .dark)
    }

    @ViewBuilder private var content: some View {
        switch what {
        case .passport:
            if look == .blacklight { BlacklightPage(stats: stats, log: log).frame(height: 330) } else { PassportPage(stats: stats, log: log, year: year, name: name) }
        case .flight(let f):
            VStack(spacing: 18) {
                ball(Arcs([f], log), over: log.airport(f.from).flatMap { a in log.airport(f.to).map { along(a.spot, $0.spot, 0.5) } } ?? Spot(lat: 0, lon: 0)).frame(height: 240)
                BoardingPass(flight: f, log: log, twelveHour: timeFormat != "24h")
            }
        case .distance: stat(unit.text(stats.km), "flown\(when)", "\(stats.timesAround.formatted(.number.precision(.fractionLength(1)))) times around the world")
        case .time: stat(airTime(stats.minutes), "in the air\(when)", counted(stats.count, "flight"))
        case .countries:
            VStack(spacing: 14) {
                Text(counted(stats.countries.count, "country", "countries")).font(.system(size: 34, weight: .bold, design: .rounded))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) { ForEach(stats.countries.suffix(30)) { CountryStamp(country: $0, size: 108) } }
            }
            .foregroundStyle(Color.primary)
        }
    }

    private var when: String { year.map { " in \($0)" } ?? "" }

    private func stat(_ value: String, _ of: String, _ detail: String) -> some View {
        VStack(spacing: 14) {
            ball(Arcs(stats.flights, log), over: middle(Arcs(stats.flights, log).ends) ?? Spot(lat: 20, lon: 0)).frame(height: 250)
            VStack(spacing: 2) {
                Text(value).font(.system(size: 44, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                Text(of).font(.title3.weight(.medium))
                Text(detail).font(.subheadline).foregroundStyle(.secondary).padding(.top, 4)
            }
            .foregroundStyle(Color.primary)
        }
    }

    private func ball(_ arcs: Arcs, over: Spot) -> some View {
        BallMap(arcs: arcs, over: over, land: Color.primary.opacity(0.45), grid: Color.primary.opacity(0.12), line: .chart, end: look == .dark ? .white : Color.dynamic(light: 0x18181B, dark: 0xFFFFFF), width: 2)
    }
}

/// The flight log as a file, made when it's sent.
struct FlightExport: Transferable {
    enum Kind { case csv, json }
    let log: FlightLog
    let kind: Kind

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { e in
            let url = FileManager.default.temporaryDirectory.appending(path: e.kind == .csv ? "My flights.csv" : "My flights.json")
            try (e.kind == .csv ? Data(e.log.csv().utf8) : e.log.json()).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
