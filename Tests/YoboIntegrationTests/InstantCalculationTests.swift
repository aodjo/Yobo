import XCTest
@testable import Yobo

final class InstantCalculationTests: XCTestCase {
    /**
     * Checks both power spellings, precedence and partially typed expressions.
     *
     * @returns {Void} XCTest reports ambiguous multiplication or incorrect powers.
     * @example
     * swift test --filter testInlinePowers
     */
    func testInlinePowers() {
        for op in ["^", "**"] {
            XCTAssertEqual(InstantCalculation.parse("3\(op)2"), .number(9))
            XCTAssertEqual(InstantCalculation.parse("2 * 3 \(op) 2 + 1"), .number(19))
            XCTAssertEqual(InstantCalculation.parse("2\(op)-3"), .number(0.125))
            XCTAssertEqual(InstantCalculation.parse("9\(op)0.5"), .number(3))
            XCTAssertEqual(InstantCalculation.parse("0\(op)-1"), .invalid)
            XCTAssertNil(InstantCalculation.parse("3\(op)"))
        }
        XCTAssertEqual(InstantCalculation.parse("2**3^2"), .number(512))
        XCTAssertEqual(InstantCalculation.parse("-3^2"), .number(-9))
        XCTAssertEqual(InstantCalculation.parse("(-3)**2"), .number(9))
        XCTAssertEqual(InstantCalculation.parse("3!^2"), .number(36))
        XCTAssertNil(InstantCalculation.parse("3***2"))
    }

    /**
     * Checks factorial precedence, the empty product and invalid arguments.
     *
     * @returns {Void} XCTest reports incorrect results or loss of precision.
     * @example
     * swift test --filter testFactorial
     */
    func testFactorial() {
        XCTAssertEqual(InstantCalculation.parse("3!"), .number(6))
        XCTAssertEqual(InstantCalculation.parse("0!"), .number(1))
        XCTAssertEqual(InstantCalculation.parse("(2 + 3)! / 4! ="), .number(5))
        XCTAssertEqual(InstantCalculation.parse("-3! + 2 * 4!"), .number(42))
        for invalid in ["(-2)!", "0.5!", "3.2!", "999999999999!"] {
            XCTAssertEqual(InstantCalculation.parse(invalid), .invalid)
        }
        XCTAssertNil(InstantCalculation.parse("3! 설명해줘"))
    }

    /**
     * Checks decimal arithmetic and ensures partial expressions stay editable.
     *
     * @returns {Void} XCTest reports incorrect precedence or accidental matches.
     * @example
     * swift test --filter testInlineArithmetic
     */
    func testInlineArithmetic() {
        XCTAssertEqual(InstantCalculation.parse("1+1"), .number(2))
        XCTAssertEqual(InstantCalculation.parse("1,200 × (10% + 0.2) ="), .number(360))
        XCTAssertEqual(InstantCalculation.parse("-2 + 3 * 4"), .number(10))
        XCTAssertEqual(InstantCalculation.parse("1/0"), .invalid)
        for draft in ["1+", "12", "1+1 설명해줘", "1USD 가격", "1..2+3", "2(3)", "1+2\n3"] {
            XCTAssertNil(InstantCalculation.parse(draft))
        }
    }

    /**
     * Checks euro cross rates, unsupported codes and the reference date.
     *
     * @returns {Void} XCTest reports a reversed conversion or missing quote.
     * @throws {Error} The fixture cannot be parsed.
     * @example
     * swift test --filter testReferenceRates
     */
    func testReferenceRates() throws {
        let xml = "<Cube time='2026-01-01'><Cube currency='USD' rate='1.2'/><Cube currency='KRW' rate='1500'/></Cube>"
        let table = try XCTUnwrap(ExchangeRates(data: Data(xml.utf8)))
        XCTAssertEqual(table.convert(1, from: "USD", to: "KRW"), 1250)
        XCTAssertEqual(table.convert(2, from: "EUR", to: "KRW"), 3000)
        XCTAssertEqual(table.date, "2026-01-01")
        XCTAssertNil(table.convert(1, from: "JPY", to: "USD"))
    }

    /**
     * Checks that settings update a live hint and survive a relaunch.
     *
     * @returns {Void} XCTest reports draft mutation or incorrect target selection.
     * @example
     * swift test --filter testAutomaticCurrencyTarget
     */
    @MainActor func testAutomaticCurrencyTarget() {
        let suite = "dev.aodjo.Yobo.currency.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.aiDraft = "1USD"
        XCTAssertEqual(model.calculation, .currency(1, "USD", "KRW"))
        model.targetCurrency = "JPY"
        XCTAssertEqual(model.calculation, .currency(1, "USD", "JPY"))
        XCTAssertEqual(model.aiDraft, "1USD")
        let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { restored.shutdown() }
        XCTAssertEqual(restored.calculation, model.calculation)
        restored.aiDraft = "1 usd ="
        XCTAssertEqual(restored.calculation, .currency(1, "USD", "JPY"))
        restored.aiDraft = "1달러 = EUR"
        XCTAssertEqual(restored.calculation, .currency(1, "USD", "EUR"))
        XCTAssertFalse(restored.isAskingAI)
    }
}
