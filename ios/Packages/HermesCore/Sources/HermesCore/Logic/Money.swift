import Foundation

// Mirrors design/src/money.ts (D25). Every current currency comes from the settings schema
// (the trip setting `currency`). Amounts are stored in minor units (costCents), except for
// currencies that have none.

public struct Currency: Hashable, Sendable {
    public var code: String
    public var label: String

    public init(code: String, label: String) {
        self.code = code; self.label = label
    }
}

/// Every currency, popular ones first (CURRENCIES).
public let currencies: [Currency] = (settingsSchema.trip.first { $0.key == "currency" }?.options ?? [])
    .map { Currency(code: jsString($0.value), label: $0.label) }

/// The first 20 codes (POPULAR).
public let popularCurrencies: [String] = currencies.prefix(20).map(\.code)

// ISO 4217 currencies with no minor unit: stored as whole amounts. Never change an entry,
// or stored amounts would be read 100x off.
private let zeroDecimal: Set<String> = ["BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF", "UGX",
                                        "UYI", "VND", "VUV", "XAF", "XOF", "XPF"]

public func noMinor(_ currency: String?) -> Bool {
    guard let currency, !currency.isEmpty else { return false }
    return zeroDecimal.contains(currency)
}

public func toStored(_ amount: Double, _ currency: String) -> Int {
    let v = jsRound(noMinor(currency) ? amount : amount * 100)
    guard v.isFinite, abs(v) < 9e15 else { return 0 }
    return Int(v)
}

public func fromStored(_ cents: Int, _ currency: String?) -> Double {
    noMinor(currency) ? Double(cents) : Double(cents) / 100
}

/// Formatted for people, with the currency's usual decimals ("¥1,500", "$12.34").
/// `locale` stands in for Intl's default locale.
public func fmtMoney(_ cents: Int?, _ currency: String?, locale: Locale = .current) -> String? {
    guard let cents, let currency, !currency.isEmpty else { return nil }
    let amount = fromStored(cents, currency)
    // Intl rejects a code that isn't three letters; the TS then prints "12.34 XX".
    guard currency.utf8.count == 3, currency.unicodeScalars.allSatisfy({ $0.isASCII && $0.properties.isAlphabetic }) else {
        return "\(jsString(.number(amount))) \(currency)"
    }
    return amount.formatted(.currency(code: currency.uppercased()).locale(locale))
}
