import Foundation

// Reads flights out of emails, on the phone. Most airlines put the booking in the email as data as well
// (schema.org FlightReservation, which is how Gmail knows to show a flight), and that's exact. Without it,
// the text is read by the same rules as a pasted confirmation.

public struct Mail: Hashable, Sendable {
    public var id: String
    public var from: String
    public var subject: String
    /// When it was sent, "2027-03-01".
    public var date: String
    public var sent: Date
    public var html: String
    public var text: String
    /// Calendar files attached to it.
    public var events: [String]

    public init(id: String, from: String = "", subject: String = "", sent: Date, html: String = "", text: String = "", events: [String] = []) {
        self.id = id; self.from = from; self.subject = subject; self.sent = sent; self.html = html; self.text = text; self.events = events
        date = msToZoned(Int(sent.timeIntervalSince1970 * 1000), "UTC").date
    }
}

/// Whose flights an email somebody sent on is about, if it names them: people forward their own tickets to say when they land.
private func forwarder(_ mail: Mail, _ text: String) -> String? {
    guard let at = mail.from.firstIndex(of: "<"), text.contains(/(?i)-{2,} ?forwarded message|begin forwarded message|^fwd?:/) || mail.subject.contains(/(?i)^\s*fwd?:/) else { return nil }
    let name = mail.from[..<at].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
    let words = name.split(separator: " ").map(String.init)
    guard words.count >= 2, let first = words[0].first, let last = words.last, last.count >= 2, first.isLetter, airline(sending: mail.from) == nil else { return nil }
    let (f, l) = (NSRegularExpression.escapedPattern(for: words[0].count > 2 ? words[0] : String(first)), NSRegularExpression.escapedPattern(for: last))
    // "ROBIN ALEX VALE", or "VALE/ROBIN" as on a ticket.
    let named = "\\b\(f)\\p{L}*\\.?(?: +\\p{L}+\\.?){0,2} +\(l)\\b|\\b\(l) ?[/,] ?\(f)\\p{L}*"
    // Only in what was sent on: people sign what they write above it.
    let ticket = text.firstRange(of: /(?i)forwarded message/).map { String(text[$0.upperBound...]) } ?? text
    return unwrapped(ticket).range(of: named, options: [.regularExpression, .caseInsensitive]) == nil ? nil : name
}

/// What one email says.
public struct MailFlights: Hashable, Sendable {
    public var sent: Date
    public var found: [FoundFlight] = []
    /// It says these aren't happening.
    public var cancelled: [LoggedFlight] = []
    /// A booking called off as a whole.
    public var cancelledCode = ""
}

public func readFlights(_ mail: Mail) -> MailFlights {
    var out = flights(in: mail)
    if !out.found.isEmpty, let who = forwarder(mail, mail.html.isEmpty ? mail.text : plainText(mail.html)) {
        for i in out.found.indices where out.found[i].doubt == nil { out.found[i].doubt = "Forwarded by \(who), so it may be their flight" }
    }
    return out
}

private func flights(in mail: Mail) -> MailFlights {
    var out = MailFlights(sent: mail.sent)
    let ref = "mail:\(mail.id)"
    let off = mail.subject.contains(/(?i)\b(cancel{1,2}(ed|ation)|refund(ed)?|has been cancel)/)

    var exact = structured(mail.html)
    for e in mail.events.flatMap(readICS) where exact.isEmpty || !e.title.isEmpty {
        if let f = readFlight(e), !f.flight.from.isEmpty, !f.flight.to.isEmpty, !exact.contains(where: { sameFlight($0.flight, f.flight) }) {
            exact.append((f.flight, false))
        }
    }
    if !exact.isEmpty {
        for (i, x) in exact.enumerated() {
            var f = x.flight
            f.source = .email; f.ref = "\(ref):\(i)"
            if x.cancelled || off { out.cancelled.append(f) } else { out.found.append(FoundFlight(flight: f, origin: mail.subject)) }
        }
        return out
    }

    let text = mail.html.isEmpty ? mail.text : plainText(mail.html)
    let trip = Trip(id: "", name: "", startDate: mail.date, endDate: addDays(mail.date, 330), tz: "UTC")
    let sender = airline(sending: mail.from) ?? forwarded(text) ?? ""
    let read = readFlights(String(text.prefix(60_000)), trip: trip, airline: sender)
    if off { out.cancelledCode = read.confirmation }
    for s in read.journeys.flatMap({ $0 }) {
        guard let a = airport(named: s.from.name), let b = airport(named: s.to.name), a != b, !s.from.date.isEmpty,
              // Nobody is told about a flight years ahead or long gone.
              s.from.date >= addDays(mail.date, -45), s.from.date <= addDays(mail.date, 400) else { continue }
        var f = LoggedFlight(from: a.code, to: b.code, date: s.from.date, depMin: s.from.min, arrDate: s.to.min == nil ? nil : s.to.date, arrMin: s.to.min,
                             number: s.number, seat: read.seat, code: read.confirmation, source: .email, ref: "\(ref):\(out.found.count + out.cancelled.count)")
        var doubt: String?
        let km = distanceKm(a.spot, b.spot)
        if let m = journeyMinutes([s]) {
            if !plausible(minutes: m, km: km) { doubt = "The times don't fit the distance"; f.arrMin = nil; f.arrDate = nil }
        } else {
            doubt = "No times in the email"
        }
        if off { out.cancelled.append(f); continue }
        // "NH0160", then "UA7924": one flight, with a partner's number too. The airline writing knows its own.
        if let i = out.found.firstIndex(where: { sameFlight($0.flight, f) }) {
            let first = out.found[i].flight, better = !sender.isEmpty && f.number.hasPrefix(sender + " ") && !first.number.hasPrefix(sender + " ")
            var one = better ? filled(f, from: first) : filled(first, from: f)
            (one.id, one.ref) = (first.id, first.ref)
            out.found[i].flight = one
            if doubt == nil { out.found[i].doubt = nil }
            continue
        }
        out.found.append(FoundFlight(flight: f, doubt: doubt, origin: mail.subject))
    }
    return out
}

/// What a mailbox adds up to. A booking changes as emails come in: the newest word on it stands.
public func settled(_ mails: [MailFlights]) -> [FoundFlight] {
    var out: [(sent: Date, f: FoundFlight)] = []
    for m in mails.sorted(by: { $0.sent < $1.sent }) {
        for f in m.found {
            // The same booking and the same way, on another day: it was moved.
            out.removeAll { o in
                !f.flight.code.isEmpty && o.f.flight.code == f.flight.code && o.f.flight.from == f.flight.from && o.f.flight.to == f.flight.to
                    && o.sent != m.sent && !sameFlight(o.f.flight, f.flight) && !m.found.contains { sameFlight($0.flight, o.f.flight) }
            }
            if let i = out.firstIndex(where: { sameFlight($0.f.flight, f.flight) }) {
                // The later email has the times that held, unless it was only a guess.
                let (a, b) = f.doubt == nil || out[i].f.doubt != nil ? (f, out[i].f) : (out[i].f, f)
                var g = a
                g.flight = filled(a.flight, from: b.flight)
                (g.flight.id, g.flight.ref) = (out[i].f.flight.id, out[i].f.flight.ref)
                out[i] = (m.sent, g)
            } else {
                out.append((m.sent, f))
            }
        }
        for c in m.cancelled { out.removeAll { sameFlight($0.f.flight, c) } }
        if !m.cancelledCode.isEmpty { out.removeAll { $0.f.flight.code == m.cancelledCode && $0.f.flight.date >= addDays(msToZoned(Int(m.sent.timeIntervalSince1970 * 1000), "UTC").date, -1) } }
    }
    return out.map(\.f)
}

/// Whether an email could be about a flight you're taking, from its first lines: the rest isn't fetched.
public func mayHaveFlight(subject: String, from: String) -> Bool {
    let s = subject.lowercased()
    if s.contains(/\b(sale|deals?|offers?|% off|save (up|big|\$)|bonus|survey|feedback|how was|rate your|tell us|earn|sweepstakes|statement|newsletter|win |last chance|gift|credit card|from \$|starting at|miles expir|password|security code|verification)/),
       !s.contains(/\b(confirm|itinerary|e-?ticket|receipt|booking ref|record locator)/) { return false }
    if s.contains(/\b(flights?|itinerar(y|ies)|e-?tickets?|boarding pass(es)?|trip (confirm|to|details|reminder|summary)|travel (confirm|receipt|document|itinerary|reservation)|check[ -]?in|your trip|booking|reservation|record locator|pnr|reise|vuelo|vol |flug|departure|airline|airways)/) { return true }
    // An airline's receipts don't always say what they're for.
    return mailFromAirline(from) && s.contains(/\b(confirm|receipt|purchase|order|ticket|trip|travel|upgrade|seat|change|update|schedule)/)
}

func mailFromAirline(_ from: String) -> Bool { let f = from.lowercased(); return airlineDomains.contains { f.contains($0) } }

/// The airline an email's address belongs to, as its code.
func airline(sending from: String) -> String? {
    guard let at = from.lastIndex(of: "@") else { return nil }
    let host = from[from.index(after: at)...].lowercased().prefix { $0.isLetter || $0.isNumber || ".-".contains($0) }
    return senders.first { $0.key.contains(".") ? host == $0.key || host.hasSuffix(".\($0.key)") : host.contains($0.key) }?.value
}

/// The same for one somebody sent on: "From: Spirit Airlines <booking@…>" near its top.
private func forwarded(_ text: String) -> String? {
    text.prefix(6_000).matches(of: /From:[^\n@]{0,80}@[A-Za-z0-9.-]+/).lazy.compactMap { airline(sending: String($0.output)) }.first
}

private let senders = [
    "united.com": "UA", "aa.com": "AA", "delta.com": "DL", "southwest.com": "WN", "jetblue": "B6", "alaskaair": "AS", "hawaiianairlines": "HA", "spirit-airlines": "NK", "spirit.com": "NK",
    "flyfrontier": "F9", "allegiantair": "G4", "aircanada": "AC", "westjet": "WS", "flyporter": "PD", "britishairways": "BA", "ba.com": "BA", "virginatlantic": "VS", "aerlingus": "EI", "ryanair": "FR",
    "easyjet": "U2", "airfrance": "AF", "klm.com": "KL", "lufthansa": "LH", "swiss.com": "LX", "austrian.com": "OS", "iberia": "IB", "vueling": "VY", "flytap": "TP", "flysas": "SK", "finnair": "AY",
    "icelandair": "FI", "norwegian": "DY", "turkishairlines": "TK", "emirates": "EK", "etihad": "EY", "qatarairways": "QR", "airindia": "AI", "goindigo": "6E", "singaporeair": "SQ", "cathaypacific": "CX",
    "evaair": "BR", "koreanair": "KE", "flyasiana": "OZ", "ana.co.jp": "NH", "jal.com": "JL", "qantas": "QF", "airnewzealand": "NZ", "aeromexico": "AM", "avianca": "AV", "copaair": "CM",
]

/// Who sends flight confirmations: airlines, and the sites that sell their tickets.
public let airlineDomains = ["united.com", "aa.com", "delta.com", "southwest.com", "jetblue.com", "alaskaair.com", "hawaiianairlines", "spirit", "flyfrontier", "allegiant", "aircanada", "westjet",
    "flyporter", "britishairways", "ba.com", "virginatlantic", "easyjet", "ryanair", "aerlingus", "jet2", "airfrance", "klm", "lufthansa", "eurowings", "swiss.com", "austrian.com", "brusselsairlines",
    "iberia", "vueling", "flytap", "ita-airways", "flysas", "norwegian", "finnair", "icelandair", "airbaltic", "lot.com", "wizzair", "aegeanair", "turkishairlines", "flypgs", "elal", "emirates", "etihad",
    "qatarairways", "saudia", "omanair", "egyptair", "ethiopianairlines", "kenya-airways", "flysaa", "airindia", "goindigo", "spicejet", "airvistara", "akasaair", "singaporeair", "flyscoot", "malaysiaairlines",
    "airasia", "thaiairways", "bangkokair", "vietnamairlines", "vietjetair", "garuda", "philippineairlines", "cebupacific", "cathaypacific", "hkexpress", "evaair", "china-airlines", "starlux", "airchina",
    "ceair", "csair", "koreanair", "flyasiana", "ana.co.jp", "jal.com", "flypeach", "jetstar", "qantas", "virginaustralia", "airnewzealand", "airnz", "latam", "avianca", "copaair", "aeromexico", "volaris",
    "vivaaerobus", "voegol", "voeazul", "expedia", "booking.com", "kayak", "orbitz", "travelocity", "priceline", "chasetravel", "capitalone", "amextravel", "hopper", "kiwi.com", "trip.com", "edreams",
    "opodo", "gotogate", "mytrip", "cheapoair", "justfly", "makemytrip", "cleartrip", "goibibo", "tripit", "concur", "navan", "egencia", "google.com/travel"]

// MARK: - The booking as data

private func structured(_ html: String) -> [(flight: LoggedFlight, cancelled: Bool)] {
    guard html.contains("FlightReservation") else { return [] }
    var out: [(LoggedFlight, Bool)] = []
    func add(_ f: (flight: LoggedFlight, cancelled: Bool)?) {
        guard let f else { return }
        // One reservation a passenger: the first is enough.
        if !out.contains(where: { sameFlight($0.0, f.flight) }) { out.append((f.flight, f.cancelled)) }
    }
    // <script type="application/ld+json">
    for m in html.matches(of: /(?is)<script[^>]*ld\+json[^>]*>(.*?)<\/script>/) {
        let raw = String(m.1).replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        for text in [raw, entities(raw), "[" + raw.replacing(/\}\s*\{/, with: "},{") + "]"] {
            guard let data = text.data(using: .utf8), let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { continue }
            var found: [JSONValue] = []
            collect(json, into: &found)
            found.forEach { add(reservation($0)) }
            break
        }
    }
    if out.isEmpty { microdata(html).forEach { add(reservation($0)) } }
    return out
}

private func collect(_ v: JSONValue, into out: inout [JSONValue]) {
    if let a = v.array { a.forEach { collect($0, into: &out) } }
    guard let o = v.object else { return }
    let type = o["@type"]?.string ?? o["@type"]?.array?.first?.string ?? ""
    if type.hasSuffix("FlightReservation") { out.append(v); return }
    for k in ["@graph", "subReservation", "reservations", "reservation", "itemListElement", "item", "mainEntity"] { if let x = o[k] { collect(x, into: &out) } }
}

private func reservation(_ v: JSONValue) -> (flight: LoggedFlight, cancelled: Bool)? {
    guard let r = v.object, let f = (r["reservationFor"]?.array?.first ?? r["reservationFor"])?.object else { return nil }
    func text(_ v: JSONValue?) -> String { (v?.string ?? v?.int.map(String.init) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    func end(_ k: String) -> Airport? {
        let o = f[k]?.object
        let code = text(o?["iataCode"]).uppercased()
        return airport(code: code) ?? airport(named: text(o?["name"])) ?? airport(named: text(f[k]))
    }
    guard let a = end("departureAirport"), let b = end("arrivalAirport"), a != b, let left = moment(text(f["departureTime"]), a.tz) else { return nil }
    let landed = moment(text(f["arrivalTime"]), b.tz)
    let line = (f["airline"] ?? f["provider"] ?? f["seller"] ?? r["provider"])?.object
    var code = text(line?["iataCode"]).uppercased()
    if code.isEmpty { code = airlineCode(text(line?["name"])) ?? "" }
    let digits = text(f["flightNumber"])
    let number = digits.contains(/^\d+$/) ? (code.isEmpty ? "" : tidyFlightNumber("\(code) \(digits)")) : tidyFlightNumber(digits)
    let seat = text(r["airplaneSeat"] ?? r["ticketedSeat"]?.object?["seatNumber"] ?? r["reservedTicket"]?.object?["ticketedSeat"]?.object?["seatNumber"]).uppercased()
    let cabin = text(r["airplaneSeatClass"]?.object?["name"] ?? r["airplaneSeatClass"] ?? r["reservedTicket"]?.object?["ticketedSeat"]?.object?["seatingType"])
    let status = text(r["reservationStatus"])
    let out = LoggedFlight(from: a.code, to: b.code, date: left.day, depMin: left.min, arrDate: landed?.min == nil ? nil : landed?.day, arrMin: landed?.min,
                           number: number, airline: number.isEmpty ? text(line?["name"]) : "", aircraft: aircraftName(text(f["aircraft"]?.object?["name"] ?? f["aircraft"])),
                           seat: seat.contains(/^\d{1,2}[A-L]$/) ? seat : "", cabin: Cabin(reading: cabin), code: text(r["reservationNumber"] ?? r["reservationId"]).uppercased(), source: .email)
    return (out, status.localizedCaseInsensitiveContains("cancel"))
}

/// "2027-03-19T11:05:00-07:00" is 11:05 there: the clock as written. Only UTC needs working out.
private func moment(_ s: String, _ tz: String) -> (day: String, min: Int?)? {
    guard let m = s.firstMatch(of: /(\d{4})-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d)(?::\d\d(?:\.\d+)?)?\s*(Z|[+-]\d\d:?\d\d)?)?/) else { return nil }
    let day = "\(m.1)-\(m.2)-\(m.3)"
    guard epochDay(day) != nil else { return nil }
    guard let h = m.4.flatMap({ Int($0) }), let min = m.5.flatMap({ Int($0) }) else { return (day, nil) }
    let written = h * 60 + min
    let zone = m.6.map(String.init) ?? ""
    if zone == "Z" || zone.hasPrefix("+00") && !["Europe/London", "Europe/Lisbon", "Europe/Dublin", "Atlantic/Reykjavik", "Africa/Casablanca", "Africa/Accra"].contains(tz),
       let ms = zonedToMs(day, written, "UTC") {
        let z = msToZoned(ms, tz)
        return (z.date, z.min)
    }
    return (day, written)
}

/// The older way of putting data in an email: `itemprop` on the tags themselves.
private func microdata(_ html: String) -> [JSONValue] {
    guard let tags = try? NSRegularExpression(pattern: "<([a-z0-9]+)\\b([^>]*\\bitem(?:prop|type)\\s*=[^>]*)>([^<]*)", options: [.caseInsensitive]),
          let attrs = try? NSRegularExpression(pattern: "\\b(itemprop|itemtype|content|href|datetime)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')", options: [.caseInsensitive]) else { return [] }
    let ns = html as NSString
    var out: [JSONValue] = []
    var r: [String: JSONValue] = [:], f: [String: JSONValue] = [:], part = ""
    func close() {
        if !f.isEmpty { r["reservationFor"] = .object(f); out.append(.object(r)) }
        r = [:]; f = [:]; part = ""
    }
    for t in tags.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
        let inside = ns.substring(with: t.range(at: 2)), ins = inside as NSString
        var a: [String: String] = [:]
        for m in attrs.matches(in: inside, range: NSRange(location: 0, length: ins.length)) {
            let v = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 3)
            a[ins.substring(with: m.range(at: 1)).lowercased()] = entities(ins.substring(with: v))
        }
        let type = a["itemtype"] ?? "", prop = a["itemprop"] ?? ""
        if type.hasSuffix("FlightReservation") { close(); continue }
        if type.hasSuffix("/Airport") || type.hasSuffix("/Airline") || type.hasSuffix("/Person") || type.hasSuffix("/Organization") || type.hasSuffix("/AirplaneSeatClass") { part = prop; if !prop.isEmpty { continue } }
        if type.hasSuffix("/Flight") { part = ""; continue }
        let value = (a["content"] ?? a["datetime"] ?? a["href"] ?? entities(ns.substring(with: t.range(at: 3)))).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { continue }
        switch prop {
        case "reservationNumber", "reservationId", "reservationStatus", "airplaneSeat": if r[prop] == nil { r[prop] = .string(value) }
        case "flightNumber", "departureTime", "arrivalTime": if f[prop] == nil { f[prop] = .string(value) }
        case "iataCode", "name":
            guard ["departureAirport", "arrivalAirport", "airline", "provider", "seller"].contains(part) else { continue }
            var o = f[part]?.object ?? [:]
            if o[prop] == nil { o[prop] = .string(value) }
            f[part] = .object(o)
        default: break
        }
    }
    close()
    return out
}

extension Cabin {
    /// "Business Class", "Economy (K)", "Premium Select", "J".
    public init?(reading text: String) {
        let s = text.lowercased()
        if s.isEmpty { return nil }
        if s.contains(/premium eco|premium select|economy plus|economy premium|comfort|world traveller plus|premium plus|main cabin extra|^p$|^w$|^y\+$/) { self = .premium } else if s.contains(/business|polaris|upper class|club|delta one|mint|^j$|^c$/) {
            self = .business
        } else if s.contains(/first|suite|^f$/) { self = .first } else if s.contains(/economy|coach|main cabin|world traveller|^y$|^e$/) { self = .economy } else { return nil }
    }
}

/// "Boeing 777-300ER" from the ways it's written: "77W", "B77W", "Boeing 777-300ER (77W)".
public func aircraftName(_ text: String) -> String {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let n = aircraftCodes[s.uppercased()] { return n }
    // myFlightradar24 adds the code.
    if let m = s.wholeMatch(of: /(.+?)\s*\(([A-Z0-9]{3,4})\)/) { return aircraftCodes[String(m.2)] ?? String(m.1) }
    if let m = s.wholeMatch(of: /(?i)(?:boeing\s*|b)?(7[0-8]7)(?:-?([0-9]{1,3}[A-Z]{0,2}|max ?\d+|max))?/) {
        return "Boeing \(m.1)" + (m.2.map { $0.lowercased().hasPrefix("max") ? " \($0.uppercased().replacingOccurrences(of: "MAX", with: "MAX ").replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces))" : "-\($0.uppercased())" } ?? "")
    }
    if let m = s.wholeMatch(of: /(?i)(?:airbus\s*)?a(3[0-8]\d|220)(?:-?(\d{3,4}|neo))?/) { return "Airbus A\(m.1)" + (m.2.map { $0.lowercased() == "neo" ? "neo" : "-\($0)" } ?? "") }
    return s
}

private let aircraftCodes: [String: String] = {
    let table = """
    B731=Boeing 737-100;B732 732=Boeing 737-200;B733 733=Boeing 737-300;B734 734=Boeing 737-400;B735 735=Boeing 737-500;B736 736=Boeing 737-600;B737 73G 73W=Boeing 737-700;B738 738 73H=Boeing 737-800;B739 739 73J=Boeing 737-900
    B37M 7M7=Boeing 737 MAX 7;B38M 7M8=Boeing 737 MAX 8;B39M 7M9=Boeing 737 MAX 9;B3XM 7MJ=Boeing 737 MAX 10;B712 717=Boeing 717-200;B721=Boeing 727-100;B722 722=Boeing 727-200
    B741=Boeing 747-100;B742 742=Boeing 747-200;B743 743=Boeing 747-300;B744 744=Boeing 747-400;B748 748 74H=Boeing 747-8;B752 752 75W=Boeing 757-200;B753 753=Boeing 757-300;B762 762=Boeing 767-200;B763 763 76W=Boeing 767-300;B764 764=Boeing 767-400
    B772 772 77E=Boeing 777-200;B77L 77L=Boeing 777-200LR;B773 773=Boeing 777-300;B77W 77W=Boeing 777-300ER;B778=Boeing 777-8;B779 779=Boeing 777-9;B788 788=Boeing 787-8;B789 789=Boeing 787-9;B78X 78X 781=Boeing 787-10
    A19N 31N=Airbus A319neo;A20N 32N=Airbus A320neo;A21N 32Q=Airbus A321neo;A318 318=Airbus A318;A319 319=Airbus A319;A320 320 32A=Airbus A320;A321 321 32B=Airbus A321;A306 AB6=Airbus A300-600;A310 310=Airbus A310
    A332 332=Airbus A330-200;A333 333=Airbus A330-300;A338 338=Airbus A330-800;A339 339=Airbus A330-900;A342 342=Airbus A340-200;A343 343=Airbus A340-300;A345 345=Airbus A340-500;A346 346=Airbus A340-600
    A359 359=Airbus A350-900;A35K 351=Airbus A350-1000;A388 388=Airbus A380-800;BCS1 221=Airbus A220-100;BCS3 223=Airbus A220-300
    E135 ER3=Embraer 135;E145 ER4=Embraer 145;E170 E70=Embraer 170;E75L E75S E75 E7W=Embraer 175;E190 E90=Embraer 190;E195 E95=Embraer 195;E290 290=Embraer 190-E2;E295 295=Embraer 195-E2
    CRJ1 CR1=Bombardier CRJ-100;CRJ2 CR2=Bombardier CRJ-200;CRJ5=Bombardier CRJ-550;CRJ7 CR7=Bombardier CRJ-700;CRJ9 CR9=Bombardier CRJ-900;CRJX CRK=Bombardier CRJ-1000
    DH8A DH1=Dash 8-100;DH8B DH2=Dash 8-200;DH8C DH3=Dash 8-300;DH8D DH4=Dash 8-400;AT43 AT4=ATR 42;AT45=ATR 42-500;AT46=ATR 42-600;AT72 AT7=ATR 72;AT75=ATR 72-500;AT76=ATR 72-600
    MD82 M82=McDonnell Douglas MD-82;MD83 M83=McDonnell Douglas MD-83;MD88 M88=McDonnell Douglas MD-88;MD90 M90=McDonnell Douglas MD-90;MD11 M11=McDonnell Douglas MD-11;DC10 D10=McDonnell Douglas DC-10;DC93 D93=McDonnell Douglas DC-9
    F70=Fokker 70;F100 100=Fokker 100;RJ85 AR8=Avro RJ85;RJ1H AR1=Avro RJ100;B461=BAe 146-100;B462=BAe 146-200;SF34 SF3=Saab 340;SB20 S20=Saab 2000;SU95 SU9=Sukhoi Superjet 100;C919 919=Comac C919;AJ27=Comac C909
    C208 CN1=Cessna Caravan;DHC6 DHT=Twin Otter;PC12 PL2=Pilatus PC-12;BN2P BNI=Britten-Norman Islander;CONC=Concorde
    """
    var out: [String: String] = [:]
    for entry in table.split(whereSeparator: { ";\n".contains($0) }) {
        let p = entry.split(separator: "=")
        guard p.count == 2 else { continue }
        for code in p[0].split(separator: " ") { out[String(code)] = String(p[1]) }
    }
    return out
}()

/// Every kind of plane there's a name for, for suggesting as it's typed.
public let aircraftKinds: [String] = Set(aircraftCodes.values).sorted()

// MARK: - From a web page to its words

/// An email's HTML as someone would copy it: a line per block, a gap between cells.
public func plainText(_ html: String) -> String {
    var s = html
    for tag in ["head", "style", "script", "title"] { s = s.replacingOccurrences(of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive]) }
    s = s.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: " ", options: .regularExpression)
    s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    s = s.replacingOccurrences(of: "</?(?:br|p|div|tr|table|h[1-6]|li|ul|ol|section|header|footer|blockquote|hr)\\b[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
    s = s.replacingOccurrences(of: "</?t[dh]\\b[^>]*>", with: "  ", options: [.regularExpression, .caseInsensitive])
    s = s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
    s = entities(s)
    s = s.replacingOccurrences(of: "[ \\t]*\\n[ \\t]*", with: "\n", options: .regularExpression)
    return s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
}

func entities(_ s: String) -> String {
    guard s.contains("&") else { return s }
    let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "rarr": "→", "rsquo": "’", "lsquo": "‘", "middot": "·", "bull": "•", "zwnj": "", "shy": "", "eacute": "é", "uuml": "ü", "ouml": "ö", "auml": "ä", "copy": "©", "reg": "®", "hellip": "…"]
    return s.replacing(/&(#x?[0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});/) { m -> String in
        let e = m.1
        if e.hasPrefix("#") {
            let hex = e.dropFirst().first.map { "xX".contains($0) } ?? false
            guard let n = hex ? UInt32(e.dropFirst(2), radix: 16) : UInt32(e.dropFirst()), let u = Unicode.Scalar(n) else { return String(m.0) }
            return String(Character(u))
        }
        return named[String(e)] ?? named[e.lowercased()] ?? String(m.0)
    }
}
