import Foundation

// Airlines by the two-letter code that starts a flight number.

/// The ones most people fly. Their codes and names are looked for in emails and events.
let airlineNames: [String: String] = [
    "AA": "American", "DL": "Delta", "UA": "United", "WN": "Southwest", "B6": "JetBlue", "AS": "Alaska", "HA": "Hawaiian",
    "NK": "Spirit", "F9": "Frontier", "G4": "Allegiant", "SY": "Sun Country", "MX": "Breeze", "XP": "Avelo",
    "AC": "Air Canada", "WS": "WestJet", "PD": "Porter", "TS": "Air Transat",
    "AM": "Aeromexico", "Y4": "Volaris", "VB": "Viva", "CM": "Copa", "AV": "Avianca", "LA": "LATAM", "G3": "Gol", "AD": "Azul",
    "AR": "Aerolíneas Argentinas", "H2": "Sky Airline", "JA": "JetSmart",
    "BA": "British Airways", "VS": "Virgin Atlantic", "U2": "easyJet", "FR": "Ryanair", "EI": "Aer Lingus", "LS": "Jet2",
    "BY": "TUI", "AF": "Air France", "TO": "Transavia France", "HV": "Transavia", "KL": "KLM", "LH": "Lufthansa", "EW": "Eurowings",
    "DE": "Condor", "LX": "Swiss", "OS": "Austrian", "SN": "Brussels Airlines", "IB": "Iberia", "I2": "Iberia Express",
    "VY": "Vueling", "UX": "Air Europa", "TP": "TAP Air Portugal", "S4": "Azores Airlines", "AZ": "ITA Airways", "SK": "SAS",
    "DY": "Norwegian", "AY": "Finnair", "FI": "Icelandair", "OG": "Play", "BT": "airBaltic", "LO": "LOT", "OK": "Czech Airlines",
    "W6": "Wizz Air", "RO": "TAROM", "JU": "Air Serbia", "OU": "Croatia Airlines", "A3": "Aegean", "GQ": "Sky Express",
    "TK": "Turkish Airlines", "PC": "Pegasus", "LY": "El Al", "RJ": "Royal Jordanian", "ME": "MEA",
    "EK": "Emirates", "FZ": "flydubai", "EY": "Etihad", "G9": "Air Arabia", "QR": "Qatar Airways", "GF": "Gulf Air", "KU": "Kuwait Airways",
    "SV": "Saudia", "WY": "Oman Air", "MS": "EgyptAir", "AT": "Royal Air Maroc", "ET": "Ethiopian", "KQ": "Kenya Airways",
    "WB": "RwandAir", "SA": "South African", "FA": "FlySafair", "MK": "Air Mauritius",
    "AI": "Air India", "6E": "IndiGo", "IX": "Air India Express", "SG": "SpiceJet", "QP": "Akasa Air", "UL": "SriLankan",
    "RA": "Nepal Airlines", "BG": "Biman", "PK": "PIA", "KB": "Drukair",
    "SQ": "Singapore Airlines", "TR": "Scoot", "MH": "Malaysia Airlines", "AK": "AirAsia", "D7": "AirAsia X", "OD": "Batik Air Malaysia",
    "TG": "Thai Airways", "FD": "Thai AirAsia", "PG": "Bangkok Airways", "DD": "Nok Air", "SL": "Thai Lion Air",
    "VN": "Vietnam Airlines", "VJ": "VietJet", "GA": "Garuda Indonesia", "JT": "Lion Air", "QG": "Citilink",
    "PR": "Philippine Airlines", "5J": "Cebu Pacific", "K6": "Air Cambodia", "QV": "Lao Airlines",
    "CX": "Cathay Pacific", "HX": "Hong Kong Airlines", "UO": "HK Express", "NX": "Air Macau",
    "BR": "EVA Air", "CI": "China Airlines", "JX": "Starlux", "IT": "Tigerair Taiwan",
    "CA": "Air China", "MU": "China Eastern", "CZ": "China Southern", "HU": "Hainan Airlines", "MF": "XiamenAir", "9C": "Spring Airlines",
    "KE": "Korean Air", "OZ": "Asiana", "7C": "Jeju Air", "LJ": "Jin Air", "TW": "T'way Air", "BX": "Air Busan", "YP": "Air Premia",
    "NH": "ANA", "JL": "JAL", "MM": "Peach", "GK": "Jetstar Japan", "BC": "Skymark", "ZG": "Zipair", "HD": "Air Do", "7G": "StarFlyer",
    "NU": "Japan Transocean Air", "6J": "Solaseed Air", "OM": "MIAT",
    "QF": "Qantas", "JQ": "Jetstar", "VA": "Virgin Australia", "NZ": "Air New Zealand", "FJ": "Fiji Airways", "TN": "Air Tahiti Nui",
]

/// Smaller airlines, and some that are gone but turn up in old flights. Their codes look like other things
/// ("PA 123", "US 101"), so these are used only where it's known to be a flight number.
let moreAirlines: [String: String] = [
    "US": "US Airways", "CO": "Continental", "NW": "Northwest", "HP": "America West", "VX": "Virgin America", "FL": "AirTran", "9K": "Cape Air",
    "XE": "JSX", "3M": "Silver Airways", "LF": "Contour", "9X": "Southern Airways Express", "OO": "SkyWest", "YX": "Republic", "9E": "Endeavor",
    "MQ": "Envoy", "OH": "PSA", "QX": "Horizon", "YV": "Mesa", "7H": "Ravn Alaska", "F8": "Flair", "Y9": "Lynx",
    "WG": "Sunwing", "4N": "Air North", "5T": "Canadian North", "JY": "interCaribbean", "BW": "Caribbean Airlines", "KX": "Cayman Airways", "UP": "Bahamasair",
    "CU": "Cubana", "WM": "Winair", "OB": "Boliviana de Aviación", "ZP": "Paranair", "FO": "Flybondi", "DM": "Arajet", "VE": "Easyfly",
    "P5": "Wingo", "XQ": "SunExpress", "SU": "Aeroflot", "S7": "S7 Airlines", "U6": "Ural Airlines", "DP": "Pobeda", "PS": "Ukraine International",
    "AB": "Air Berlin", "ZB": "Monarch", "MT": "Thomas Cook", "4U": "Germanwings", "BE": "Flybe", "WW": "WOW air", "KM": "KM Malta",
    "LG": "Luxair", "V7": "Volotea", "W9": "Wizz Air UK", "W4": "Wizz Air Malta", "EC": "easyJet Europe", "DS": "easyJet Switzerland", "OE": "Lauda",
    "RK": "Ryanair UK", "4Y": "Discover", "WK": "Edelweiss", "2L": "Helvetic", "EN": "Air Dolomiti", "NT": "Binter Canarias", "XK": "Air Corsica",
    "BF": "French bee", "SS": "Corsair", "B0": "La Compagnie", "N0": "Norse Atlantic", "LM": "Loganair", "GR": "Aurigny", "T3": "Eastern Airways",
    "WF": "Widerøe", "TF": "BRA", "RC": "Atlantic Airways", "GL": "Air Greenland", "5F": "FlyOne", "H4": "HiSky", "FB": "Bulgaria Air",
    "PQ": "SkyUp", "VF": "AJet", "NO": "Neos", "WA": "KLM Cityhopper", "A5": "HOP!", "D8": "Norwegian Sweden", "D3": "Norwegian Shuttle",
    "B2": "Belavia", "9U": "Air Moldova", "SM": "Air Cairo", "NP": "Nile Air", "IZ": "Arkia", "6H": "Israir", "IA": "Iraqi Airways",
    "IR": "Iran Air", "W5": "Mahan Air", "OV": "SalamAir", "J9": "Jazeera Airways", "XY": "flynas", "F3": "flyadeal", "RX": "Riyadh Air",
    "3L": "Air Arabia Abu Dhabi", "KC": "Air Astana", "DV": "SCAT", "HY": "Uzbekistan Airways", "J2": "Azerbaijan Airlines", "A9": "Georgian Airways", "JM": "Jambojet",
    "PW": "Precision Air", "TC": "Air Tanzania", "4Z": "Airlink", "HC": "Air Sénégal", "KP": "ASKY", "HF": "Air Côte d'Ivoire", "TU": "Tunisair",
    "AH": "Air Algérie", "DT": "TAAG Angola", "TM": "LAM Mozambique", "HM": "Air Seychelles", "UU": "Air Austral", "MD": "Madagascar Airlines", "VR": "Cabo Verde Airlines",
    "P4": "Air Peace", "UR": "Uganda Airlines", "MN": "Kulula", "UK": "Vistara", "9W": "Jet Airways", "S2": "JetLite", "G8": "Go First",
    "9I": "Alliance Air", "S5": "Star Air", "PA": "Airblue", "ER": "SereneAir", "BS": "US-Bangla", "2T": "BermudAir", "U4": "Buddha Air", "YT": "Yeti Airlines",
    "8D": "FitsAir", "Q2": "Maldivian", "WE": "Thai Smile", "VZ": "Thai VietJet", "QH": "Bamboo Airways", "VU": "Vietravel", "ID": "Batik Air",
    "IU": "Super Air Jet", "IW": "Wings Air", "8B": "TransNusa", "IP": "Pelita Air", "QZ": "Indonesia AirAsia", "Z2": "Philippines AirAsia", "DG": "Cebgo",
    "2P": "PAL Express", "T6": "AirSWIFT", "3K": "Jetstar Asia", "MI": "SilkAir", "TZ": "Scoot", "FY": "Firefly", "XT": "Indonesia AirAsia X",
    "XJ": "Thai AirAsia X", "BI": "Royal Brunei", "8M": "Myanmar Airways International", "UB": "Myanmar National", "KA": "Cathay Dragon", "HB": "Greater Bay Airlines", "ZH": "Shenzhen Airlines",
    "3U": "Sichuan Airlines", "HO": "Juneyao Air", "SC": "Shandong Airlines", "8L": "Lucky Air", "GS": "Tianjin Airlines", "JD": "Capital Airlines", "FM": "Shanghai Airlines",
    "KN": "China United", "GJ": "Loong Air", "EU": "Chengdu Airlines", "PN": "West Air", "ZE": "Eastar Jet", "RF": "Aero K", "RS": "Air Seoul",
    "JH": "Fuji Dream", "FW": "IBEX", "NQ": "AirJapan", "IJ": "Spring Japan", "AE": "Mandarin Airlines", "B7": "UNI Air", "PX": "Air Niugini",
    "NF": "Air Vanuatu", "SB": "Aircalin", "IE": "Solomon Airlines", "IF": "FlyFiji", "ZL": "Rex", "QN": "Skytrans", "TL": "Airnorth",
    "GZ": "Air Rarotonga", "VT": "Air Tahiti", "PH": "Polynesian Airlines",
]

/// Three-letter codes, as some apps write airlines: "ANA" for NH.
private let threeLetter: [String: String] = {
    let words = """
    AAL AA DAL DL UAL UA SWA WN JBU B6 ASA AS HAL HA NKS NK FFT F9 AAY G4 SCX SY MXY MX VXP XP ACA AC WJA WS POE PD
    TSC TS AMX AM VOI Y4 VIV VB CMP CM AVA AV LAN LA TAM LA GLO G3 AZU AD ARG AR SKU H2 JAT JA BAW BA SHT BA VIR VS
    EZY U2 RYR FR EIN EI EXS LS TOM BY AFR AF TVF TO TRA HV KLM KL DLH LH EWG EW CFG DE SWR LX AUA OS BEL SN IBE IB
    IBS I2 VLG VY AEA UX TAP TP RZO S4 ITY AZ AZA AZ SAS SK NOZ DY NAX DY FIN AY ICE FI FPY OG BTI BT LOT LO CSA OK
    WZZ W6 ROT RO ASL JU CTN OU AEE A3 SEH GQ THY TK PGT PC ELY LY RJA RJ MEA ME UAE EK FDB FZ ETD EY ABY G9 QTR QR
    GFA GF KAC KU SVA SV OMA WY MSR MS RAM AT ETH ET KQA KQ RWD WB SAA SA SFR FA MAU MK AIC AI IGO 6E AXB IX SEJ SG
    AKJ QP ALK UL RNA RA BBC BG PIA PK DRK KB SIA SQ TGW TR MAS MH AXM AK XAX D7 MXD OD THA TG AIQ FD BKP PG NOK DD
    TLM SL HVN VN VJC VJ GIA GA LNI JT CTV QG PAL PR CEB 5J KHV K6 LAO QV CPA CX CRK HX HKE UO AMU NX EVA BR CAL CI
    SJX JX TTW IT CCA CA CES MU CSN CZ CHH HU CXA MF CQH 9C KAL KE AAR OZ JJA 7C JNA LJ TWB TW ABL BX APZ YP ANA NH
    JAL JL APJ MM JJP GK SKY BC TZP ZG ADO HD SFJ 7G JTA NU SNJ 6J MGL OM QFA QF JST JQ VOZ VA ANZ NZ FJI FJ THT TN
    AWE US COA CO NWA NW VRD VX TRS FL AFL SU SBI S7 AUI PS BER AB MON ZB TCX MT GWI 4U BEE BE WOW WW LGL LG VOE V7
    EJU EC EZS DS OCN 4Y EDW WK IBB NT CCM XK FBU BF CRL SS NBT N0 LOG LM WIF WF FLI RC GRL GL SXS XQ KZR KC UZB HY
    AHY J2 TAR TU DAH AH DTA DT LNK 4Z VTI UK JAI 9W GOW G8 BAV QH JSA 3K SLK MI RBA BI HDA KA CSZ ZH CSC 3U DKH HO
    CDG SC CDC GJ ESR ZE ASV RS FDA JH ANG PX ACI SB RXA ZL JZR J9 KNE XY FAD F3 IAW IA IRA IR SKW OO RPA YX EDV 9E
    ENY MQ JIA OH QXE QX CAY KX BWA BW BHS UP CUB CU FLE F8
    """.split(whereSeparator: \.isWhitespace).map(String.init)
    return Dictionary(uniqueKeysWithValues: stride(from: 0, to: words.count, by: 2).map { (words[$0], words[$0 + 1]) })
}()

/// "ANA" for "NH".
public func airlineName(code: String) -> String? { airlineNames[code.uppercased()] ?? moreAirlines[code.uppercased()] }

/// "NH" for "ANA", "NH", "All Nippon" or a name with its code after it.
public func airlineCode(_ text: String) -> String? {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines), up = s.uppercased()
    if up.count == 2, airlineName(code: up) != nil { return up }
    if up.count == 3, s == up, let code = threeLetter[up] { return code }
    // "All Nippon Airways (NH/ANA)"
    if let m = up.firstMatch(of: /\(([A-Z0-9]{2})(?:\/[A-Z]{3})?\)/), airlineName(code: String(m.1)) != nil { return String(m.1) }
    func plain(_ s: String) -> String {
        var t = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        for w in [" airlines", " air lines", " airways", " airline", " international", ", inc.", " inc.", " ltd"] { t = t.replacingOccurrences(of: w, with: "") }
        return t.trimmingCharacters(in: .whitespaces)
    }
    let q = plain(s)
    guard !q.isEmpty else { return nil }
    if let known = longNames[q] { return known }
    return airlineNames.first { plain($0.value) == q }?.key ?? moreAirlines.first { plain($0.value) == q }?.key
}

private let longNames = ["all nippon": "NH", "japan": "JL", "scandinavian": "SK", "klm royal dutch": "KL", "lot polish": "LO", "tap portugal": "TP", "tap": "TP",
                         "swiss": "LX", "virgin": "VS", "ita": "AZ", "alitalia": "AZ", "deutsche lufthansa": "LH", "el al israel": "LY", "middle east": "ME",
                         "saudi arabian": "SV", "garuda": "GA", "malaysia": "MH", "singapore": "SQ", "thai": "TG", "eva": "BR", "china": "CI", "air china": "CA"]

/// For finding "United 837": code and name, longer names first ("Air Canada" before "Air").
let airlinesByName = airlineNames.sorted { ($0.value.count, $0.key) > ($1.value.count, $1.key) }.map { (code: $0.key, name: $0.value) }

/// "NH 7" from "nh7", "NH0007" or "NH 7"; other text comes back trimmed.
public func tidyFlightNumber(_ text: String) -> String {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let m = s.uppercased().wholeMatch(of: /([A-Z]{2}|[A-Z][0-9]|[0-9][A-Z])\s*0*([1-9][0-9]{0,3})/) else { return s }
    return "\(m.1) \(m.2)"
}

/// The airline of a flight number ("NH 7" → "ANA"), if it's a known one.
public func airline(of number: String) -> String? {
    let n = tidyFlightNumber(number)
    guard let space = n.firstIndex(of: " "), n.distance(from: n.startIndex, to: space) == 2 else { return nil }
    let code = String(n[..<space])
    return airlineNames[code] ?? moreAirlines[code]
}
