import Foundation

// An email as it's sent (RFC 5322 and MIME): its headers, and its text, HTML and calendar parts.

public func parseMail(_ raw: Data, id fallback: String = "") -> Mail? {
    let part = Part(raw[...])
    guard !part.headers.isEmpty else { return nil }
    var html = "", text = "", events: [String] = []
    func walk(_ p: Part, _ depth: Int) {
        if p.type.hasPrefix("multipart/"), depth < 8 { p.parts.forEach { walk($0, depth + 1) }; return }
        if p.type == "message/rfc822", depth < 8 { walk(Part(p.decoded[...]), depth + 1); return }
        if p.type == "text/calendar" || p.name.lowercased().hasSuffix(".ics") { events.append(p.string); return }
        guard !p.attached else { return }
        if p.type == "text/html" { html += p.string } else if p.type == "text/plain" { text += p.string + "\n" }
    }
    walk(part, 0)
    let id = part.header("message-id").trimmingCharacters(in: CharacterSet(charactersIn: "<> \t"))
    return Mail(id: id.isEmpty ? fallback : id, from: decodeHeader(part.header("from")), subject: decodeHeader(part.header("subject")),
                sent: mailDate(part.header("date")) ?? Date(), html: html, text: text, events: events)
}

/// The From, Subject and Date of an email from its first lines.
public func parseMailHeaders(_ raw: Data) -> (id: String, from: String, subject: String, sent: Date?) {
    let p = Part(raw[...])
    return (p.header("message-id").trimmingCharacters(in: CharacterSet(charactersIn: "<> \t")), decodeHeader(p.header("from")), decodeHeader(p.header("subject")), mailDate(p.header("date")))
}

/// The emails in a mailbox file (.mbox), as Mail, Thunderbird and Google Takeout save them.
public func splitMbox(_ data: Data) -> [Data] {
    var out: [Data] = [], start: Data.Index?
    let mark = Data("From ".utf8), nl = UInt8(ascii: "\n")
    var i = data.startIndex
    var blank = true
    while i < data.endIndex {
        let end = data[i...].firstIndex(of: nl).map { data.index(after: $0) } ?? data.endIndex
        if blank, data[i..<end].starts(with: mark) {
            if let s = start { out.append(data.subdata(in: s..<i)) }
            start = end
        }
        blank = data[i..<end].allSatisfy { $0 == nl || $0 == 13 }
        i = end
    }
    if let s = start, s < data.endIndex { out.append(data.subdata(in: s..<data.endIndex)) }
    return out
}

private struct Part {
    var headers: [String: String] = [:]
    var body: Data

    init(_ raw: Data.SubSequence) {
        var i = raw.startIndex
        let nl = UInt8(ascii: "\n")
        var name = ""
        body = Data()
        while i < raw.endIndex {
            let end = raw[i...].firstIndex(of: nl) ?? raw.endIndex
            var line = String(decoding: raw[i..<end], as: UTF8.self)
            if line.hasSuffix("\r") { line.removeLast() }
            i = end < raw.endIndex ? raw.index(after: end) : raw.endIndex
            if line.isEmpty { break }
            if line.first == " " || line.first == "\t" {
                headers[name]? += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let c = line.firstIndex(of: ":") {
                name = line[..<c].lowercased()
                if headers[name] == nil { headers[name] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces) } else { name = "" }
            }
        }
        body = Data(raw[i...])
    }

    func header(_ n: String) -> String { headers[n] ?? "" }

    private func parameter(_ p: String, of h: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "\\b\(p)\\*?\\s*=\\s*(?:\"([^\"]*)\"|([^;\\s]+))", options: .caseInsensitive) else { return "" }
        let v = header(h), ns = v as NSString
        guard let m = re.firstMatch(in: v, range: NSRange(location: 0, length: ns.length)) else { return "" }
        return ns.substring(with: m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2))
    }

    var type: String {
        let t = header("content-type").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        return t.isEmpty ? "text/plain" : t
    }
    var name: String { let f = parameter("filename", of: "content-disposition"); return f.isEmpty ? parameter("name", of: "content-type") : f }
    var attached: Bool { header("content-disposition").lowercased().hasPrefix("attachment") }

    var decoded: Data {
        switch header("content-transfer-encoding").lowercased().trimmingCharacters(in: .whitespaces) {
        case "base64": Data(base64Encoded: body, options: .ignoreUnknownCharacters) ?? truncatedBase64(body)
        case "quoted-printable": quotedPrintable(body)
        default: body
        }
    }

    var string: String { text(decoded, parameter("charset", of: "content-type")) }

    var parts: [Part] {
        let boundary = parameter("boundary", of: "content-type")
        guard !boundary.isEmpty else { return [] }
        let mark = Data("--\(boundary)".utf8)
        var out: [Part] = [], from: Data.Index?
        var at = body.startIndex
        while let r = body.range(of: mark, in: at..<body.endIndex) {
            // A boundary is at the start of a line.
            guard r.lowerBound == body.startIndex || body[body.index(before: r.lowerBound)] == 10 else { at = r.upperBound; continue }
            if let f = from { out.append(Part(body[f..<r.lowerBound])) }
            if body[r.upperBound...].starts(with: Data("--".utf8)) { return out }
            let line = body[r.upperBound...].firstIndex(of: 10).map { body.index(after: $0) } ?? body.endIndex
            from = line; at = line
        }
        // Cut short: the last part is as much as there is.
        if let f = from, f < body.endIndex { out.append(Part(body[f...])) }
        return out
    }
}

/// Base64 cut off partway still reads up to there.
private func truncatedBase64(_ d: Data) -> Data {
    var clean = d.filter { ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 43 || $0 == 47 }
    // Two or three left over are a byte or two without their padding.
    switch clean.count % 4 {
    case 1: clean.removeLast()
    case 2: clean.append(contentsOf: "==".utf8)
    case 3: clean.append(contentsOf: "=".utf8)
    default: break
    }
    return Data(base64Encoded: clean) ?? Data()
}

private func quotedPrintable(_ d: Data) -> Data {
    var out = Data(capacity: d.count)
    let b = [UInt8](d)
    func hex(_ c: UInt8) -> UInt8? { c >= 48 && c <= 57 ? c - 48 : c >= 65 && c <= 70 ? c - 55 : c >= 97 && c <= 102 ? c - 87 : nil }
    var i = 0
    while i < b.count {
        if b[i] == 61 { // =
            if i + 1 < b.count, b[i + 1] == 10 { i += 2; continue }
            if i + 2 < b.count, b[i + 1] == 13, b[i + 2] == 10 { i += 3; continue }
            if i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3; continue }
        }
        out.append(b[i]); i += 1
    }
    return out
}

private func text(_ d: Data, _ charset: String) -> String {
    let c = charset.lowercased()
    if c.isEmpty || c == "utf-8" || c == "us-ascii" { return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self) }
    let e = CFStringConvertIANACharSetNameToEncoding(c as CFString)
    if e != kCFStringEncodingInvalidId, let s = String(data: d, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(e))) { return s }
    return String(decoding: d, as: UTF8.self)
}

/// "=?UTF-8?B?…?=" in a subject.
func decodeHeader(_ s: String) -> String {
    guard s.contains("=?") else { return s }
    // The space between two encoded words isn't part of the text.
    return s.replacing(/\?=\s+=\?/, with: "?==?").replacing(/=\?([^?\s]+)\?([bBqQ])\?([^?]*)\?=/) { m -> String in
        let raw = Data(m.3.utf8)
        let d = m.2.lowercased() == "b" ? truncatedBase64(raw) : quotedPrintable(Data(m.3.replacingOccurrences(of: "_", with: " ").utf8))
        return text(d, String(m.1))
    }
}

/// "Fri, 1 Mar 2027 09:15:00 -0800 (PST)"
func mailDate(_ s: String) -> Date? {
    guard let m = s.firstMatch(of: /(\d{1,2})\s+([A-Za-z]{3})[a-z]*\s+(\d{4})\s+(\d{1,2}):(\d\d)(?::(\d\d))?\s*([+-]\d{4})?/),
          let month = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"].firstIndex(of: m.2.lowercased()),
          let d = Int(m.1), let y = Int(m.3), let h = Int(m.4), let min = Int(m.5) else { return nil }
    let zone = m.7.map { z in (z.hasPrefix("-") ? -1 : 1) * ((Int(z.dropFirst().prefix(2)) ?? 0) * 60 + (Int(z.suffix(2)) ?? 0)) } ?? 0
    return Date(timeIntervalSince1970: Double(daysFromCivil(y, month + 1, d) * 86_400 + (h * 60 + min - zone) * 60 + (m.6.flatMap { Int($0) } ?? 0)))
}
