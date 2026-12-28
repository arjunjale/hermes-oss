import Foundation

// Flight logs kept elsewhere: exports from Flighty, myFlightradar24, OpenFlights, App in the Air and the
// like, a list Claude made, or this app's own. Columns go by their names, so most spreadsheets work too.

public struct FlightFile: Sendable {
    public var found: [FoundFlight] = []
    /// Rows that aren't flights the app can use, with why, for showing.
    public var skipped: [String] = []
    /// A whole log saved by this app, airports and all.
    public var log: FlightLog?
    /// What it looks like it's from.
    public var kind = ""
}

public enum FlightFileError: Error, LocalizedError {
    case empty, notFlights
    public var errorDescription: String? {
        switch self {
        case .empty: "There's nothing in that file."
        case .notFlights: "There are no flights the app can read in that. It takes a CSV or JSON export, a calendar file, or saved emails."
        }
    }
}

public func readFlightFile(_ data: Data, name: String = "") throws -> FlightFile {
    guard !data.isEmpty else { throw FlightFileError.empty }
    let ext = (name as NSString).pathExtension.lowercased()
    if ext == "eml" || ext == "emlx" || ext == "mbox" || data.starts(with: Data("From ".utf8)) {
        // Mail's own files start with a line count.
        let one = ext == "emlx" ? data[(data.firstIndex(of: 10).map { data.index(after: $0) } ?? data.startIndex)...] : data[...]
        let mails = data.starts(with: Data("From ".utf8)) ? splitMbox(data) : [Data(one)]
        let read = mails.enumerated().compactMap { i, m -> MailFlights? in
            let h = parseMailHeaders(m.prefix(40_000))
            guard mails.count == 1 || mayHaveFlight(subject: h.subject, from: h.from) else { return nil }
            return parseMail(m, id: "\(name):\(i)").map(readFlights)
        }
        var out = FlightFile(found: settled(read))
        out.kind = mails.count == 1 ? "email" : "mailbox"
        if out.found.isEmpty { throw FlightFileError.notFlights }
        return out
    }
    let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? String(data: data, encoding: .windowsCP1252) ?? ""
    return try readFlightText(text, name: name)
}

/// The same from text: a file's, or something pasted.
public func readFlightText(_ raw: String, name: String = "", now: Date = Date()) throws -> FlightFile {
    let text = raw.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw FlightFileError.empty }
    if text.hasPrefix("BEGIN:VCALENDAR") {
        var out = FlightFile(kind: "calendar")
        out.found = FlightLog().completed(readICS(text).compactMap(readFlight)).filter { !$0.flight.from.isEmpty && !$0.flight.to.isEmpty }
        if out.found.isEmpty { throw FlightFileError.notFlights }
        return out
    }
    if let json = jsonPart(text), let out = fromJSON(json) { return out }
    var out = table(text)
    if out.found.isEmpty { out.found = airLines(text); out.kind = "App in the Air" }
    if out.found.isEmpty {
        // A pasted email, or a few.
        let today = msToZoned(Int(now.timeIntervalSince1970 * 1000), "UTC").date
        let mail = readFlights(Mail(id: "paste", subject: "Pasted", sent: Date(timeIntervalSince1970: Double((epochDay(today) ?? 0) * 86_400)), text: text))
        out.found = mail.found.isEmpty ? pastBooking(text, today: today) : mail.found
        out.kind = "text"
    }
    if out.found.isEmpty { throw FlightFileError.notFlights }
    return out
}

/// Old emails pasted now: the year in the text is right even if it's long ago.
private func pastBooking(_ text: String, today: String) -> [FoundFlight] {
    guard let y = text.matches(of: /\b(19[89]\d|20\d\d)\b/).compactMap({ Int($0.1) }).filter({ $0 <= (Int(today.prefix(4)) ?? 2100) + 1 }).max() else { return [] }
    let sent = Date(timeIntervalSince1970: Double(daysFromCivil(y, 1, 1) * 86_400))
    return readFlights(Mail(id: "paste", subject: "Pasted", sent: sent, text: text)).found
}

// MARK: - Airports and dates as other apps write them

/// "SFO", "San Francisco (SFO/KSFO)", "KSFO", "San Francisco International Airport": its code, known to the app or not.
func airportCode(reading text: String) -> String? {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.contains(/^[A-Z]{3}$/) { return s }
    if let m = s.firstMatch(of: /\(([A-Z]{3})(?:\s*\/\s*[A-Z]{4})?\)/) { return String(m.1) }
    if let m = s.firstMatch(of: /\([A-Z]{4}\s*\/\s*([A-Z]{3})\)/) { return String(m.1) }
    if s.contains(/^[a-z]{3}$/), let a = airport(code: s) { return a.code }
    if s.contains(/^[KC][A-Z]{3}$/), let a = airport(code: String(s.dropFirst())), ["US", "CA"].contains(a.country) { return a.code }
    if let m = s.firstMatch(of: /^([A-Z]{3})\s*[-–:,]/) , airport(code: String(m.1)) != nil { return String(m.1) }
    return airport(named: s)?.code ?? airports(city: s).first?.code
}

/// "2019-07-04", "2019-07-04 10:35:00", "2019-07-04T10:35", "7/4/2019" (month first unless it can't be), "4 Jul 2019".
func dayAndTime(reading text: String, monthFirst: Bool = true) -> (day: String, min: Int?)? {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    var day: String?
    if let m = s.firstMatch(of: /(\d{4})[-\/.](\d{1,2})[-\/.](\d{1,2})/) {
        day = "\(m.1)-\(pad2(Int(m.2)!))-\(pad2(Int(m.3)!))"
    } else if let m = s.firstMatch(of: /(\d{1,2})[-\/.](\d{1,2})[-\/.](\d{4}|\d\d)\b/) {
        let a = Int(m.1)!, b = Int(m.2)!, y = Int(m.3)!, first = (monthFirst && a <= 12) || b > 12
        day = "\(y < 100 ? (y > 70 ? 1900 : 2000) + y : y)-\(pad2(first ? a : b))-\(pad2(first ? b : a))"
    } else {
        day = source(s, on: "2020-01-01").dates().first?.value
    }
    guard let day, epochDay(day) != nil, addDays(day, 0) == day else { return nil }
    let time = s.firstMatch(of: /[T ](\d{1,2}):(\d\d)/).flatMap { m in Int(m.1).flatMap { h in Int(m.2).map { h * 60 + $0 } } }
    return (day, time.flatMap { $0 < 1440 ? $0 : nil })
}

func minutes(reading text: String) -> Int? {
    guard let m = text.trimmingCharacters(in: .whitespaces).lowercased().firstMatch(of: /(?:^|[t ])(\d{1,2})[:.](\d\d)(?::\d\d)?\s*([ap])?\.?m?/) ?? nil, var h = Int(m.1), let min = Int(m.2), min < 60 else { return nil }
    if let half = m.3 { h = h % 12 + (half == "p" ? 12 : 0) }
    return h < 24 ? h * 60 + min : nil
}

// MARK: - A row, from a table or from JSON, by its fields' names

private enum Field: CaseIterable {
    case date, from, to, number, airline, dep, arr, arrDate, aircraft, tail, seat, seatType, cabin, reason, note, code, cancelled

    var names: [String] {
        switch self {
        case .date: ["date", "flightdate", "departuredate", "depdate", "day", "datelocal", "flightdatelocal"]
        case .from: ["from", "origin", "departure", "departureairport", "fromairport", "dep", "fromiata", "orig", "depairport", "departureiata", "fromcode", "origincode"]
        case .to: ["to", "destination", "arrival", "arrivalairport", "toairport", "arr", "toiata", "dest", "arrairport", "arrivaliata", "tocode", "destinationcode"]
        case .number: ["flightnumber", "flight", "flightno", "number", "flightnum", "flt"]
        case .airline: ["airline", "carrier", "airlinename", "airlinecode", "operator"]
        case .dep: ["deptime", "departuretime", "depart", "departs", "gatedeparturescheduled", "scheduleddeparture", "std", "timeout", "departuretimelocal", "takeoffscheduled", "departurelocal"]
        case .arr: ["arrtime", "arrivaltime", "arrive", "arrives", "gatearrivalscheduled", "scheduledarrival", "sta", "timein", "arrivaltimelocal", "landingscheduled", "arrivallocal"]
        case .arrDate: ["arrdate", "arrivaldate"]
        case .aircraft: ["aircraft", "plane", "aircrafttype", "aircrafttypename", "planetype", "type", "equipment", "model"]
        case .tail: ["registration", "tail", "tailnumber", "reg", "aircraftregistration"]
        case .seat: ["seat", "seatnumber", "seatno"]
        case .seatType: ["seattype"]
        case .cabin: ["class", "cabin", "flightclass", "cabinclass", "travelclass", "classofservice"]
        case .reason: ["reason", "flightreason", "purpose", "triptype"]
        case .note: ["note", "notes", "comment", "comments", "remarks"]
        case .code: ["pnr", "confirmation", "bookingcode", "bookingreference", "confirmationcode", "recordlocator", "reservation", "code", "bookingref"]
        case .cancelled: ["canceled", "cancelled"]
        }
    }
}

private func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

private func flight(_ row: [Field: String], monthFirst: Bool = true) -> Result<LoggedFlight, Skip> {
    func t(_ f: Field) -> String { (row[f] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    if ["true", "yes", "1"].contains(t(.cancelled).lowercased()) { return .failure(Skip("cancelled")) }
    guard let when = dayAndTime(reading: t(.date).isEmpty ? t(.dep) : t(.date), monthFirst: monthFirst) else { return .failure(Skip("no date")) }
    guard let from = airportCode(reading: t(.from)) else { return .failure(Skip(t(.from).isEmpty ? "no departure airport" : "“\(t(.from))” isn't an airport the app knows")) }
    guard let to = airportCode(reading: t(.to)) else { return .failure(Skip(t(.to).isEmpty ? "no arrival airport" : "“\(t(.to))” isn't an airport the app knows")) }
    guard from != to else { return .failure(Skip("it lands where it left")) }
    let line = airlineCode(t(.airline))
    var number = t(.number)
    // "7" and "NH", "ANA7", "UAL837".
    if number.contains(/^\d{1,4}$/) { number = line.map { "\($0) \(number)" } ?? "" } else if let m = number.uppercased().wholeMatch(of: /([A-Z]{3})\s*(\d{1,4})/), let c = airlineCode(String(m.1)) { number = "\(c) \(m.2)" }
    number = tidyFlightNumber(number)
    let dep = minutes(reading: t(.dep)), arr = minutes(reading: t(.arr))
    let reasons: [String: FlightReason] = ["l": .leisure, "b": .business, "c": .crew, "o": .other, "1": .leisure, "2": .business, "3": .crew, "4": .other,
                                           "leisure": .leisure, "personal": .leisure, "vacation": .leisure, "business": .business, "work": .business, "crew": .crew, "other": .other]
    let classes: [String: Cabin] = ["1": .economy, "2": .business, "3": .first, "4": .premium, "y": .economy, "p": .premium, "c": .business, "f": .first]
    var f = LoggedFlight(from: from, to: to, date: when.day, depMin: dep ?? when.min, number: number, airline: airline(of: number) == nil ? (line.flatMap { airlineName(code: $0) } ?? t(.airline)) : "",
                         aircraft: aircraftName(t(.aircraft)), tail: t(.tail).uppercased(), seat: t(.seat).uppercased(),
                         cabin: classes[t(.cabin).lowercased()] ?? Cabin(reading: t(.cabin)), reason: reasons[t(.reason).lowercased()],
                         code: t(.code), note: t(.note), source: .file)
    // Midnight is how some write "no time".
    if f.depMin == 0 && (arr ?? 0) == 0 { f.depMin = nil } else { f.arrMin = arr }
    if f.arrMin != nil {
        // "2027-03-20T15:20" has its own day; otherwise the first time it comes round.
        let day = dayAndTime(reading: t(.arrDate))?.day ?? dayAndTime(reading: t(.arr))?.day
        f.arrDate = day ?? FlightLog().landingDay(f)
    }
    f.ref = "file:\(f.date):\(f.from):\(f.to):\(f.number)"
    return .success(f)
}

private struct Skip: Error { var why: String; init(_ w: String) { why = w } }

extension FlightLog {
    /// The day a flight lands, going by its times.
    public func landingDay(_ f: LoggedFlight) -> String? {
        var g = f
        g.arrDate = nil
        guard let b = airport(f.to), let ms = lands(g) else { return nil }
        return msToZoned(ms, b.tz).date
    }
}

// MARK: - CSV

private func table(_ text: String) -> FlightFile {
    var out = FlightFile()
    let first = text.split(whereSeparator: \.isNewline).prefix(6).joined()
    let comma: Character = [",", ";", "\t"].max { a, b in first.filter { $0 == a }.count < first.filter { $0 == b }.count }!
    let rows = parseCSV(text, comma)
    // The names of the columns, within the first few lines: some files start with a title.
    guard let head = rows.prefix(6).firstIndex(where: { r in
        let k = Set(r.map(key))
        return !k.isDisjoint(with: Field.from.names) && !k.isDisjoint(with: Field.to.names)
    }) else { return out }
    let keys = rows[head].map(key)
    var at: [Field: Int] = [:]
    for f in Field.allCases { for n in f.names where at[f] == nil { if let i = keys.firstIndex(of: n) { at[f] = i } } }
    if keys.contains("fromoid") { out.kind = "OpenFlights" } else if keys.contains("depid") { out.kind = "myFlightradar24" } else if keys.contains(where: { $0.contains("flighty") }) || keys.contains("gatedeparturescheduled") { out.kind = "Flighty" }
    let body = rows[(head + 1)...]
    // Day first if any row can only be read that way.
    let dates = at[.date].map { i in body.compactMap { $0.indices.contains(i) ? $0[i] : nil } } ?? []
    let monthFirst = !dates.contains { $0.firstMatch(of: /^\s*(\d{1,2})[-\/.]\d{1,2}[-\/.]\d{2,4}/).flatMap { Int($0.1) }.map { $0 > 12 } ?? false } && !dates.contains { $0.contains(/^\s*\d{1,2}\.\d{1,2}\.\d{4}/) }
    for (n, r) in body.enumerated() where r.contains(where: { !$0.isEmpty }) {
        var row: [Field: String] = [:]
        for (f, i) in at where r.indices.contains(i) { row[f] = r[i] }
        switch flight(row, monthFirst: monthFirst) {
        case .success(let f): out.found.append(FoundFlight(flight: f, origin: out.kind))
        case .failure(let e): out.skipped.append("Row \(head + n + 2): \(e.why)")
        }
    }
    return out
}

func parseCSV(_ text: String, _ comma: Character) -> [[String]] {
    var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
    var i = text.startIndex
    while i < text.endIndex {
        let c = text[i]
        if quoted {
            if c == "\"" {
                let next = text.index(after: i)
                if next < text.endIndex, text[next] == "\"" { cell.append("\""); i = next } else { quoted = false }
            } else { cell.append(c) }
        } else if c == "\"" && cell.isEmpty { quoted = true } else if c == comma { row.append(cell); cell = "" } else if c.isNewline { row.append(cell); rows.append(row); row = []; cell = "" } else { cell.append(c) }
        i = text.index(after: i)
    }
    if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
    return rows
}

/// App in the Air's export has a line a flight with no headings: "economy;12A;;;U2;6004;Airbus A320;LGW;MAD;2017-07-11T20:45:00;…"
private func airLines(_ text: String) -> [FoundFlight] {
    text.split(whereSeparator: \.isNewline).compactMap { line in
        let c = line.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard c.count >= 6, let i = c.indices.dropLast().first(where: { c[$0].contains(/^[A-Z]{3}$/) && c[$0 + 1].contains(/^[A-Z]{3}$/) }) else { return nil }
        let times = c.dropFirst(i + 2).filter { $0.contains(/^\d{4}-\d\d-\d\d/) }
        guard let left = times.first else { return nil }
        var row: [Field: String] = [.from: c[i], .to: c[i + 1], .date: left, .dep: left]
        if times.count > 1 { row[.arr] = Array(times)[1] }
        if i >= 3 { row[.airline] = c[i - 3]; row[.number] = c[i - 2]; row[.aircraft] = c[i - 1] }
        row[.cabin] = c[0]
        if let s = c.prefix(i).first(where: { $0.contains(/^\d{1,2}[A-L]$/) }) { row[.seat] = s }
        guard case .success(let f) = flight(row) else { return nil }
        return FoundFlight(flight: f, origin: "App in the Air")
    }
}

// MARK: - JSON

/// The JSON in a chat reply: all of it, or what's between the outermost brackets.
private func jsonPart(_ text: String) -> JSONValue? {
    func decode(_ s: Substring) -> JSONValue? { s.data(using: .utf8).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } }
    guard text.contains("{") else { return nil }
    if let v = decode(text[...]), v.array != nil || v.object != nil { return v }
    for (a, b) in [("{", "}"), ("[", "]")] as [(Character, Character)] {
        if let i = text.firstIndex(of: a), let j = text.lastIndex(of: b), i < j, let v = decode(text[i...j]), v.array != nil || v.object != nil { return v }
    }
    return nil
}

private func fromJSON(_ v: JSONValue) -> FlightFile? {
    var out = FlightFile(kind: "JSON")
    // The app's own, with everything.
    if v.object?["dismissed"] != nil, let data = try? JSONSerialization.data(withJSONObject: v.any), let log = try? JSONDecoder().decode(FlightLog.self, from: data), !log.flights.isEmpty {
        out.log = log
        out.kind = "Hermes"
        out.found = log.flights.map {
            var f = FoundFlight(flight: $0, origin: "Hermes")
            f.tripStart = log.tripStarts[$0.id]
            f.tripName = log.tripNames[$0.id]
            return f
        }
        return out
    }
    guard let list = v.array ?? v.object?["flights"]?.array ?? v.object?["segments"]?.array else { return nil }
    for (n, x) in list.enumerated() {
        guard let o = x.object else { continue }
        var row: [Field: String] = [:]
        for (k, v) in o {
            let k = key(k), s = v.string ?? v.int.map(String.init) ?? v.object.flatMap { $0["code"]?.string ?? $0["iata"]?.string ?? $0["name"]?.string } ?? ""
            if !s.isEmpty, let f = Field.allCases.first(where: { $0.names.contains(k) }) { row[f] = s }
        }
        switch flight(row) {
        case .success(let f): out.found.append(FoundFlight(flight: f, origin: "JSON"))
        case .failure(let e): out.skipped.append("Flight \(n + 1): \(e.why)")
        }
    }
    return out.found.isEmpty && out.skipped.isEmpty ? nil : out
}

// MARK: - Saving

extension FlightLog {
    /// Every flight as a spreadsheet, which this app and others can read back.
    public func csv() -> String {
        func cell(_ s: String) -> String { s.contains(where: { ",\"\n".contains($0) }) ? "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" : s }
        let head = "Date,From,To,Flight_Number,Airline,Dep_Time,Arr_Date,Arr_Time,Distance_km,Duration_min,Aircraft,Registration,Seat,Class,Reason,Confirmation,Note"
        return ([head] + inOrder.map { f in
            [f.date, f.from, f.to, f.number, f.airlineName, f.depMin.map(hhmm) ?? "", f.arrMin == nil ? "" : f.arrDate ?? "", f.arrMin.map(hhmm) ?? "", String(Int(km(f).rounded())), String(minutes(f)),
             f.aircraft, f.tail, f.seat, f.cabin?.rawValue ?? "", f.reason?.rawValue ?? "", f.code, f.note].map(cell).joined(separator: ",")
        }).joined(separator: "\n") + "\n"
    }

    /// Everything, for moving to another phone.
    public func json() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? e.encode(self)) ?? Data()
    }
}
