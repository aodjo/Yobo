import Foundation

enum InstantCalculation: Equatable {
    case number(Decimal)
    case currency(Decimal, String, String)
    case invalid

    /**
     * Recognizes complete, single-line expressions without evaluating arbitrary code.
     *
     * A trailing equals sign is optional. A missing destination uses the saved target. Ordinary questions remain AI input.
     *
     * @param {String} draft - The current editor contents.
     * @param {String} [target=KRW] - The automatic conversion destination.
     * @returns {InstantCalculation?} A complete calculation or nil for other input.
     * @example
     * let conversion = InstantCalculation.parse("1 USD =")
     */
    static func parse(_ draft: String, target: String = "KRW") -> Self? {
        guard draft.utf8.count <= 256 else { return nil }
        var text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.contains(where: \.isNewline) else { return nil }
        if let match = text.uppercased().wholeMatch(of: #/([+-]?(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]+)?)\s*([A-Z]{3}|달러|원|엔|유로)(?:\s*(?:=|TO|IN)\s*([A-Z]{3}|달러|원|엔|유로)?)?/#),
           let amount = Decimal(string: match.1.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")) {
            let aliases = ["달러": "USD", "원": "KRW", "엔": "JPY", "유로": "EUR"]
            let source = aliases[String(match.2)] ?? String(match.2)
            let destination = match.3.map { aliases[String($0)] ?? String($0) } ?? target
            let codes = ExchangeRates.codes
            guard codes.contains(source), codes.contains(destination) else { return nil }
            return .currency(amount, source, destination)
        }
        let equals = text.last == "="
        if equals { text.removeLast() }
        var parser = Arithmetic(input: Array(text))
        do {
            let result = try parser.expression()
            guard parser.next == nil, equals || parser.hasOperation else { return nil }
            return .number(result)
        } catch Arithmetic.Failure.undefined { return .invalid }
        catch { return nil }
    }

    /**
     * Formats a decimal with grouping while preserving very small nonzero values.
     *
     * @param {Decimal} value - The calculated result.
     * @param {Int} [digits=12] - Maximum fractional digits for normal display.
     * @returns {String} A localized numeric value suitable for display and copying.
     * @example
     * let output = InstantCalculation.format(1234.56, digits: 2)
     */
    static func format(_ value: Decimal, digits: Int = 12) -> String {
        let formatted = value.formatted(.number.locale(Locale(identifier: "ko_KR")).precision(.fractionLength(0...digits)))
        if value != 0 && ["0", "-0"].contains(formatted) { return NSDecimalNumber(decimal: value).stringValue }
        return formatted
    }
}

private struct Arithmetic {
    enum Failure: Error { case incomplete, undefined }
    let input: [Character]
    var index = 0
    var hasOperation = false
    var next: Character? {
        mutating get {
            while index < input.count && input[index].isWhitespace { index += 1 }
            return index < input.count ? input[index] : nil
        }
    }

    /**
     * Evaluates binary operations with multiplication and division taking priority.
     *
     * @param {Int} [minimum=1] - Lowest precedence accepted in the current subexpression.
     * @returns {Decimal} The value before a closing parenthesis or lower precedence.
     * @throws {Failure} A token is missing or the result is undefined.
     * @example
     * let result = try parser.expression()
     */
    mutating func expression(_ minimum: Int = 1) throws -> Decimal {
        var value = try operand()
        while let op = next, "+-−*/×÷".contains(op) {
            let precedence = "+-−".contains(op) ? 1 : 2
            guard precedence >= minimum else { break }
            index += 1
            hasOperation = true
            let rhs = try expression(precedence + 1)
            switch op {
            case "+": value += rhs
            case "-", "−": value -= rhs
            case "*", "×": value *= rhs
            default:
                guard rhs != 0 else { throw Failure.undefined }
                value /= rhs
            }
            guard !value.isNaN else { throw Failure.undefined }
        }
        return value
    }

    /**
     * Reads a signed operand with optional postfix operations and exponentiation.
     *
     * Postfix operators bind before powers, which bind before the leading sign.
     * Recursing on the exponent evaluates chained powers from right to left.
     *
     * @returns {Decimal} The operand after postfix operations and its leading sign.
     * @throws {Failure} The operand is incomplete or its operation is undefined.
     * @example
     * let fraction = try parser.operand()
     */
    mutating func operand() throws -> Decimal {
        let negative = next == "-" || next == "−"
        if negative || next == "+" { index += 1 }
        var value: Decimal
        if next == "(" {
            index += 1
            value = try expression()
            guard next == ")" else { throw Failure.incomplete }
            index += 1
        } else {
            guard next != nil else { throw Failure.incomplete }
            let start = index
            while index < input.count && "0123456789.,".contains(input[index]) { index += 1 }
            let token = String(input[start..<index])
            guard token.wholeMatch(of: #/(?:(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]+)?|\.[0-9]+)/#) != nil,
                  let number = Decimal(string: token.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")) else { throw Failure.incomplete }
            value = number
        }
        if next == "!" {
            index += 1
            hasOperation = true
            value = try factorial(value)
        }
        if next == "%" { index += 1; hasOperation = true; value /= 100 }
        let op = next
        let doubleStar = op == "*" && index + 1 < input.count && input[index + 1] == "*"
        if op == "^" || doubleStar {
            index += doubleStar ? 2 : 1
            hasOperation = true
            let exponent = try operand()
            value = try power(value, exponent)
        }
        return negative ? -value : value
    }

    /**
     * Raises a decimal to a signed power using repeated squaring for integers.
     *
     * Fractional exponents use real floating-point math. Reject non-real results
     * and values outside the decimal range before displaying a hint.
     *
     * @param {Decimal} base - The operand before the power operator.
     * @param {Decimal} exponent - The evaluated right-hand operand.
     * @returns {Decimal} The computed power, including one for a zero exponent.
     * @throws {Failure} The result is undefined or outside the supported range.
     * @example
     * let nine = try power(3, 2)
     */
    private func power(_ base: Decimal, _ exponent: Decimal) throws -> Decimal {
        if exponent == 0 { return 1 }
        if base == 0 {
            guard exponent > 0 else { throw Failure.undefined }
            return 0
        }
        let number = NSDecimalNumber(decimal: exponent)
        var count = number.intValue.magnitude
        if Decimal(count) != abs(exponent) {
            let result = Foundation.pow(NSDecimalNumber(decimal: base).doubleValue, number.doubleValue)
            guard result.isFinite, result != 0,
                  let decimal = Decimal(string: String(result), locale: Locale(identifier: "en_US_POSIX")),
                  !decimal.isNaN, decimal != 0 else { throw Failure.undefined }
            return decimal
        }
        var factor = exponent < 0 ? 1 / base : base
        var result: Decimal = 1
        while count > 0 {
            if count % 2 == 1 { result *= factor }
            count /= 2
            if count > 0 { factor *= factor }
            guard !result.isNaN, !factor.isNaN, result != 0, factor != 0 else { throw Failure.undefined }
        }
        return result
    }

    /**
     * Computes an exact factorial within the decimal calculator's precision.
     *
     * The empty product is one. Multiplication stops at the first precision
     * loss, so large arguments cannot cause unbounded work or rounded answers.
     *
     * @param {Decimal} value - A nonnegative integer.
     * @returns {Decimal} The exact factorial.
     * @throws {Failure} The argument is invalid or the result cannot be represented.
     * @example
     * let six = try factorial(3)
     */
    private func factorial(_ value: Decimal) throws -> Decimal {
        guard value >= 0 else { throw Failure.undefined }
        var product: Decimal = 1
        var factor: Decimal = 0
        while factor < value {
            factor += 1
            guard factor <= value else { throw Failure.undefined }
            var result = Decimal()
            guard NSDecimalMultiply(&result, &product, &factor, .plain) == .noError else { throw Failure.undefined }
            product = result
        }
        return product
    }
}
