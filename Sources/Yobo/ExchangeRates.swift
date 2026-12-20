import Foundation

struct ExchangeRates: Sendable {
    static let codes = "KRW USD EUR JPY CNY GBP AUD BRL CAD CHF CZK DKK HKD HUF IDR ILS INR ISK MXN MYR NOK NZD PHP PLN RON SEK SGD THB TRY ZAR".split(separator: " ").map(String.init) /** Currencies quoted against EUR in the ECB daily feed. */
    let date: String
    private let rates: [String: Decimal]

    /**
     * Reads one dated ECB reference table without resolving external entities.
     *
     * @param {Data} data - Daily euro reference rates as XML.
     * @returns {ExchangeRates?} A validated table or nil for an incomplete feed.
     * @example
     * let table = ExchangeRates(data: response)
     */
    init?(data: Data) {
        guard let xml = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let day = try? xml.nodes(forXPath: "//*[@time]").first as? XMLElement,
              let date = day.attribute(forName: "time")?.stringValue,
              date.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}/#) != nil else { return nil }
        var values: [String: Decimal] = ["EUR": 1]
        for case let entry as XMLElement in day.children ?? [] {
            guard let code = entry.attribute(forName: "currency")?.stringValue,
                  let text = entry.attribute(forName: "rate")?.stringValue,
                  let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { continue }
            values[code] = value
        }
        guard values.count > 1 else { return nil }
        self.date = date
        self.rates = values
    }

    /**
     * Converts between two currencies using their shared euro base.
     *
     * @param {Decimal} amount - Original monetary amount.
     * @param {String} source - Source ISO currency code.
     * @param {String} target - Target ISO currency code.
     * @returns {Decimal?} The unrounded result or nil for missing rates or overflow.
     * @example
     * let won = table.convert(1, from: "USD", to: "KRW")
     */
    func convert(_ amount: Decimal, from source: String, to target: String) -> Decimal? {
        guard let base = rates[source], let quote = rates[target] else { return nil }
        let result = amount * quote / base
        return result.isNaN ? nil : result
    }
}

actor ExchangeRateStore {
    static let shared = ExchangeRateStore()
    private var cache: (table: ExchangeRates, fetched: Date)?
    private var pending: Task<ExchangeRates?, Never>?

    /**
     * Shares a single daily-feed request across edits and caches it for one hour.
     *
     * Only the public rate table is requested. Offline lookups retain the previous
     * dated table for this session. No editor text is included in the request.
     *
     * @async
     * @returns {ExchangeRates?} The freshest available table or nil when unavailable.
     * @example
     * let rates = await ExchangeRateStore.shared.latest()
     */
    func latest() async -> ExchangeRates? {
        if let cache, Date().timeIntervalSince(cache.fetched) < 3600 { return cache.table }
        if let pending { return await pending.value ?? cache?.table }
        let request = Task<ExchangeRates?, Never> {
            let url = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!
            guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8)),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return ExchangeRates(data: data)
        }
        pending = request
        if let rates = await request.value { cache = (rates, Date()) }
        pending = nil
        return cache?.table
    }
}
