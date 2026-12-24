import Foundation

// The airports people fly to most, with the time zone each keeps, so a flight can be typed in
// with no connection. Anything else comes from a map search, or is typed with its zone.

public struct Airport: Hashable, Sendable, Identifiable {
    /// "HND"
    public var code: String
    /// "Tokyo"
    public var city: String
    /// "Haneda"; empty when the city has the one airport people mean.
    public var name: String
    public var tz: String
    public var id: String { code }

    /// "Tokyo Haneda (HND)". `shortName` reads the code back out of it.
    public var label: String { "\(name.isEmpty ? city : "\(city) \(name)") (\(code))" }
}

/// By time zone: code, city, and the airport's own name if the city has several.
private let table = """
# America/Los_Angeles
SFO San Francisco;OAK Oakland;SJC San Jose, California;SMF Sacramento;LAX Los Angeles;BUR Burbank;SNA Santa Ana;ONT Ontario, California;LGB Long Beach;SAN San Diego;PSP Palm Springs;SBA Santa Barbara;MRY Monterey;FAT Fresno;SEA Seattle;PDX Portland, Oregon;GEG Spokane;LAS Las Vegas;RNO Reno
# America/Vancouver
YVR Vancouver;YYJ Victoria;YLW Kelowna
# America/Phoenix
PHX Phoenix;TUS Tucson;FLG Flagstaff
# America/Denver
DEN Denver;COS Colorado Springs;ASE Aspen;SLC Salt Lake City;ABQ Albuquerque;SAF Santa Fe;ELP El Paso;JAC Jackson Hole;BZN Bozeman;FCA Kalispell
# America/Boise
BOI Boise
# America/Edmonton
YYC Calgary;YEG Edmonton
# America/Chicago
ORD Chicago|O'Hare;MDW Chicago|Midway;DFW Dallas|Fort Worth;DAL Dallas|Love Field;IAH Houston|Bush;HOU Houston|Hobby;AUS Austin;SAT San Antonio;MSP Minneapolis;MSY New Orleans;BNA Nashville;MEM Memphis;STL St. Louis;MCI Kansas City;MKE Milwaukee;OMA Omaha;OKC Oklahoma City;TUL Tulsa;BHM Birmingham, Alabama;HSV Huntsville;DSM Des Moines;MSN Madison
# America/Winnipeg
YWG Winnipeg
# America/New_York
JFK New York|Kennedy;LGA New York|LaGuardia;EWR Newark;BOS Boston;PHL Philadelphia;PIT Pittsburgh;BWI Baltimore;DCA Washington|Reagan;IAD Washington|Dulles;ATL Atlanta;MIA Miami;FLL Fort Lauderdale;PBI West Palm Beach;MCO Orlando;TPA Tampa;RSW Fort Myers;JAX Jacksonville;SAV Savannah;CHS Charleston;CLT Charlotte;RDU Raleigh;RIC Richmond;ORF Norfolk;CLE Cleveland;CMH Columbus;CVG Cincinnati;BUF Buffalo;ROC Rochester;SYR Syracuse;ALB Albany;BDL Hartford;PVD Providence;PWM Portland, Maine;BTV Burlington;MHT Manchester, New Hampshire;HPN White Plains;EYW Key West
# America/Detroit
DTW Detroit;GRR Grand Rapids
# America/Indiana/Indianapolis
IND Indianapolis
# America/Kentucky/Louisville
SDF Louisville
# America/Toronto
YYZ Toronto|Pearson;YTZ Toronto|Billy Bishop;YOW Ottawa;YUL Montreal;YQB Quebec City
# America/Halifax
YHZ Halifax
# America/St_Johns
YYT St. John's
# America/Anchorage
ANC Anchorage;FAI Fairbanks
# America/Juneau
JNU Juneau
# Pacific/Honolulu
HNL Honolulu;OGG Maui;KOA Kona;LIH Kauai;ITO Hilo
# America/Mexico_City
MEX Mexico City;NLU Mexico City|Felipe Ángeles;GDL Guadalajara;OAX Oaxaca
# America/Monterrey
MTY Monterrey
# America/Merida
MID Mérida
# America/Cancun
CUN Cancún;CZM Cozumel;TQO Tulum
# America/Bahia_Banderas
PVR Puerto Vallarta
# America/Mazatlan
SJD Los Cabos;MZT Mazatlán
# America/Tijuana
TIJ Tijuana
# America/Puerto_Rico
SJU San Juan
# America/St_Thomas
STT St. Thomas;STX St. Croix
# America/Nassau
NAS Nassau
# America/Jamaica
MBJ Montego Bay;KIN Kingston
# America/Santo_Domingo
PUJ Punta Cana;SDQ Santo Domingo
# America/Aruba
AUA Aruba
# America/Curacao
CUR Curaçao
# America/Barbados
BGI Barbados
# America/Lower_Princes
SXM St. Maarten
# America/Grand_Turk
PLS Turks and Caicos
# America/Cayman
GCM Grand Cayman
# America/Havana
HAV Havana
# Atlantic/Bermuda
BDA Bermuda
# America/Costa_Rica
SJO San José, Costa Rica;LIR Liberia, Costa Rica
# America/Guatemala
GUA Guatemala City
# America/El_Salvador
SAL San Salvador
# America/Belize
BZE Belize City
# America/Panama
PTY Panama City
# America/Bogota
BOG Bogotá;MDE Medellín;CTG Cartagena
# America/Guayaquil
UIO Quito;GYE Guayaquil
# America/Lima
LIM Lima;CUZ Cusco
# America/Santiago
SCL Santiago
# America/Argentina/Buenos_Aires
EZE Buenos Aires|Ezeiza;AEP Buenos Aires|Aeroparque
# America/Montevideo
MVD Montevideo
# America/Sao_Paulo
GRU São Paulo|Guarulhos;CGH São Paulo|Congonhas;GIG Rio de Janeiro|Galeão;SDU Rio de Janeiro|Santos Dumont;BSB Brasília;FLN Florianópolis;IGU Foz do Iguaçu
# America/Bahia
SSA Salvador
# America/Recife
REC Recife
# Atlantic/Reykjavik
KEF Reykjavík|Keflavík
# Europe/London
LHR London|Heathrow;LGW London|Gatwick;STN London|Stansted;LTN London|Luton;LCY London|City;MAN Manchester;EDI Edinburgh;GLA Glasgow;BHX Birmingham;BRS Bristol;NCL Newcastle;LPL Liverpool;BFS Belfast;INV Inverness
# Europe/Dublin
DUB Dublin;ORK Cork;SNN Shannon
# Europe/Lisbon
LIS Lisbon;OPO Porto;FAO Faro
# Atlantic/Madeira
FNC Madeira
# Atlantic/Azores
PDL Ponta Delgada
# Europe/Madrid
MAD Madrid;BCN Barcelona;AGP Málaga;SVQ Seville;VLC Valencia;BIO Bilbao;ALC Alicante;PMI Palma de Mallorca;IBZ Ibiza
# Atlantic/Canary
TFS Tenerife|South;LPA Gran Canaria;ACE Lanzarote
# Europe/Paris
CDG Paris|Charles de Gaulle;ORY Paris|Orly;NCE Nice;LYS Lyon;MRS Marseille;TLS Toulouse;BOD Bordeaux;NTE Nantes
# Europe/Brussels
BRU Brussels
# Europe/Amsterdam
AMS Amsterdam;EIN Eindhoven
# Europe/Luxembourg
LUX Luxembourg
# Europe/Berlin
FRA Frankfurt;MUC Munich;BER Berlin;HAM Hamburg;DUS Düsseldorf;CGN Cologne;STR Stuttgart
# Europe/Zurich
ZRH Zurich;GVA Geneva;BSL Basel
# Europe/Vienna
VIE Vienna;SZG Salzburg;INN Innsbruck
# Europe/Rome
FCO Rome|Fiumicino;CIA Rome|Ciampino;MXP Milan|Malpensa;LIN Milan|Linate;BGY Milan|Bergamo;VCE Venice;FLR Florence;PSA Pisa;BLQ Bologna;NAP Naples;BRI Bari;CTA Catania;PMO Palermo;TRN Turin;OLB Olbia;CAG Cagliari
# Europe/Malta
MLA Malta
# Europe/Copenhagen
CPH Copenhagen
# Europe/Oslo
OSL Oslo;BGO Bergen;TOS Tromsø
# Europe/Stockholm
ARN Stockholm|Arlanda;GOT Gothenburg
# Europe/Helsinki
HEL Helsinki;RVN Rovaniemi
# Europe/Tallinn
TLL Tallinn
# Europe/Riga
RIX Riga
# Europe/Vilnius
VNO Vilnius
# Europe/Warsaw
WAW Warsaw;KRK Kraków;GDN Gdańsk
# Europe/Prague
PRG Prague
# Europe/Budapest
BUD Budapest
# Europe/Bratislava
BTS Bratislava
# Europe/Ljubljana
LJU Ljubljana
# Europe/Zagreb
ZAG Zagreb;SPU Split;DBV Dubrovnik
# Europe/Belgrade
BEG Belgrade
# Europe/Podgorica
TGD Podgorica;TIV Tivat
# Europe/Tirane
TIA Tirana
# Europe/Bucharest
OTP Bucharest
# Europe/Sofia
SOF Sofia
# Europe/Athens
ATH Athens;SKG Thessaloniki;HER Heraklion;CHQ Chania;JTR Santorini;JMK Mykonos;RHO Rhodes;CFU Corfu
# Europe/Istanbul
IST Istanbul;SAW Istanbul|Sabiha Gökçen;BJV Bodrum;DLM Dalaman;AYT Antalya;ADB Izmir;ASR Kayseri;NAV Cappadocia
# Asia/Nicosia
LCA Larnaca;PFO Paphos
# Asia/Tbilisi
TBS Tbilisi
# Asia/Yerevan
EVN Yerevan
# Asia/Baku
GYD Baku
# Asia/Jerusalem
TLV Tel Aviv
# Asia/Amman
AMM Amman
# Asia/Beirut
BEY Beirut
# Asia/Riyadh
RUH Riyadh;JED Jeddah
# Asia/Kuwait
KWI Kuwait City
# Asia/Bahrain
BAH Bahrain
# Asia/Qatar
DOH Doha
# Asia/Dubai
DXB Dubai;DWC Dubai|World Central;AUH Abu Dhabi
# Asia/Muscat
MCT Muscat
# Africa/Cairo
CAI Cairo;HRG Hurghada;SSH Sharm El Sheikh;LXR Luxor
# Africa/Casablanca
CMN Casablanca;RAK Marrakech;FEZ Fez
# Africa/Tunis
TUN Tunis
# Africa/Accra
ACC Accra
# Africa/Dakar
DSS Dakar
# Africa/Lagos
LOS Lagos;ABV Abuja
# Africa/Addis_Ababa
ADD Addis Ababa
# Africa/Nairobi
NBO Nairobi;MBA Mombasa
# Africa/Kigali
KGL Kigali
# Africa/Dar_es_Salaam
DAR Dar es Salaam;ZNZ Zanzibar;JRO Kilimanjaro
# Africa/Johannesburg
JNB Johannesburg;CPT Cape Town;DUR Durban
# Africa/Windhoek
WDH Windhoek
# Indian/Mauritius
MRU Mauritius
# Indian/Mahe
SEZ Seychelles
# Indian/Maldives
MLE Malé
# Asia/Kolkata
DEL Delhi;BOM Mumbai;BLR Bengaluru;HYD Hyderabad;MAA Chennai;CCU Kolkata;AMD Ahmedabad;PNQ Pune;COK Kochi;TRV Thiruvananthapuram;GOI Goa|Dabolim;GOX Goa|Mopa;JAI Jaipur;UDR Udaipur;LKO Lucknow;VNS Varanasi;ATQ Amritsar;SXR Srinagar;IXL Leh
# Asia/Colombo
CMB Colombo
# Asia/Kathmandu
KTM Kathmandu;PKR Pokhara
# Asia/Dhaka
DAC Dhaka
# Asia/Karachi
KHI Karachi;LHE Lahore;ISB Islamabad
# Asia/Thimphu
PBH Paro
# Asia/Tashkent
TAS Tashkent
# Asia/Bangkok
BKK Bangkok|Suvarnabhumi;DMK Bangkok|Don Mueang;CNX Chiang Mai;HKT Phuket;KBV Krabi;USM Koh Samui
# Asia/Ho_Chi_Minh
SGN Ho Chi Minh City;HAN Hanoi;DAD Da Nang;PQC Phu Quoc;CXR Nha Trang
# Asia/Phnom_Penh
KTI Phnom Penh;SAI Siem Reap
# Asia/Vientiane
VTE Vientiane;LPQ Luang Prabang
# Asia/Singapore
SIN Singapore
# Asia/Kuala_Lumpur
KUL Kuala Lumpur;PEN Penang;LGK Langkawi
# Asia/Kuching
BKI Kota Kinabalu;KCH Kuching
# Asia/Jakarta
CGK Jakarta;YIA Yogyakarta;SUB Surabaya
# Asia/Makassar
DPS Bali;LOP Lombok;LBJ Labuan Bajo
# Asia/Manila
MNL Manila;CEB Cebu;MPH Boracay;PPS Puerto Princesa;CRK Clark
# Asia/Hong_Kong
HKG Hong Kong
# Asia/Macau
MFM Macau
# Asia/Taipei
TPE Taipei|Taoyuan;TSA Taipei|Songshan;KHH Kaohsiung
# Asia/Shanghai
PEK Beijing|Capital;PKX Beijing|Daxing;PVG Shanghai|Pudong;SHA Shanghai|Hongqiao;CAN Guangzhou;SZX Shenzhen;CTU Chengdu|Shuangliu;TFU Chengdu|Tianfu;XIY Xi'an;HGH Hangzhou;NKG Nanjing;CKG Chongqing;KMG Kunming;XMN Xiamen;SYX Sanya
# Asia/Seoul
ICN Seoul|Incheon;GMP Seoul|Gimpo;PUS Busan;CJU Jeju
# Asia/Tokyo
HND Tokyo|Haneda;NRT Tokyo|Narita;KIX Osaka|Kansai;ITM Osaka|Itami;UKB Kobe;NGO Nagoya;CTS Sapporo;FUK Fukuoka;OKA Okinawa;KOJ Kagoshima;HIJ Hiroshima;KMQ Kanazawa;SDJ Sendai;HKD Hakodate;KMJ Kumamoto;NGS Nagasaki;TAK Takamatsu;MYJ Matsuyama;ISG Ishigaki
# Asia/Ulaanbaatar
UBN Ulaanbaatar
# Asia/Almaty
ALA Almaty
# Pacific/Guam
GUM Guam
# Australia/Sydney
SYD Sydney;CBR Canberra
# Australia/Melbourne
MEL Melbourne;AVV Melbourne|Avalon
# Australia/Brisbane
BNE Brisbane;OOL Gold Coast;CNS Cairns;HTI Hamilton Island
# Australia/Adelaide
ADL Adelaide
# Australia/Darwin
DRW Darwin;AYQ Uluru
# Australia/Perth
PER Perth
# Australia/Hobart
HBA Hobart
# Pacific/Auckland
AKL Auckland;WLG Wellington;CHC Christchurch;ZQN Queenstown
# Pacific/Fiji
NAN Fiji
# Pacific/Tahiti
PPT Tahiti;BOB Bora Bora
"""

public let airports: [Airport] = {
    var out: [Airport] = []
    var tz = ""
    for line in table.split(separator: "\n") {
        if line.hasPrefix("# ") { tz = String(line.dropFirst(2)); continue }
        for entry in line.split(separator: ";") {
            let parts = entry.dropFirst(4).split(separator: "|").map(String.init)
            out.append(Airport(code: String(entry.prefix(3)), city: parts[0], name: parts.count > 1 ? parts[1] : "", tz: tz))
        }
    }
    return out
}()

private let byCode = Dictionary(airports.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })

public func airport(code: String) -> Airport? { byCode[code.uppercased()] }

private func fold(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        .replacingOccurrences(of: "’", with: "'")
}

/// Airports for what's been typed so far: a code, a city or an airport's own name. Best first.
public func findAirports(_ text: String, limit: Int = 5) -> [Airport] {
    let q = fold(text.trimmingCharacters(in: .whitespacesAndNewlines))
    guard q.count >= 2 else { return [] }
    func rank(_ a: Airport) -> Int? {
        if fold(a.code) == q { return 0 }
        let city = fold(a.city), name = fold(a.name)
        if city.hasPrefix(q) || !name.isEmpty && name.hasPrefix(q) { return 1 }
        // "new york jfk", "london heathrow", "paris cdg"
        let words = "\(city) \(name) \(fold(a.code))".split(whereSeparator: { " ,|".contains($0) })
        let typed = q.split(whereSeparator: { " ,()".contains($0) }).filter { $0 != "airport" && $0 != "international" }
        guard !typed.isEmpty, typed.allSatisfy({ t in words.contains { $0.hasPrefix(t) } }) else { return nil }
        return 2
    }
    return airports.enumerated()
        .compactMap { i, a in rank(a).map { (rank: $0, i: i, a: a) } }
        .sorted { ($0.rank, $0.i) < ($1.rank, $1.i) }
        .prefix(limit).map(\.a)
}

/// The airport a name means, if it can only mean one: "Tokyo Haneda (HND)", "HND", "Haneda Airport".
public func airport(named text: String) -> Airport? {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let m = s.firstMatch(of: /\(([A-Z]{3})\)/) { return byCode[String(m.1)] }
    if s.count == 3, let a = byCode[s.uppercased()] { return a }
    let q = fold(shortName(s))
    guard !q.isEmpty else { return nil }
    let hits = airports.filter { a in
        let name = fold(a.name), city = fold(a.city)
        return name == q || !name.isEmpty && "\(city) \(name)" == q || name.isEmpty && city == q
    }
    return hits.count == 1 ? hits[0] : nil
}

/// The town to show for a map's address: "Tokyo" for a hotel in Minato, "London" for one in Hackney.
/// `city` is the map's own ("Hackney, London"), `region` the state or prefecture.
public func town(city: String, region: String) -> String {
    // These regions are one city, and the map gives its wards.
    let cities = ["Tokyo": "Tokyo", "Bangkok": "Bangkok", "Ha Noi": "Hanoi", "Hanoi": "Hanoi", "Ho Chi Minh": "Ho Chi Minh City",
                  "Ho Chi Minh City": "Ho Chi Minh City", "Shanghai": "Shanghai", "Beijing": "Beijing", "Seoul": "Seoul", "Busan": "Busan",
                  "Delhi": "Delhi", "Dubai": "Dubai", "Singapore": "Singapore", "Kuala Lumpur": "Kuala Lumpur", "Jakarta": "Jakarta"]
    if let whole = cities[region] { return whole }
    if city.hasPrefix("Kabupaten") { return region }
    let parts = city.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return parts.first { $0 == region } ?? parts.first { p in airports.contains { $0.city == p } } ?? parts.first ?? region
}

// MARK: - Airlines

private let airlineNames: [String: String] = [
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
    return airlineNames[String(n[..<space])]
}
