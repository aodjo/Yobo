import AppKit
import SwiftUI

struct CalculationTip: View {
    let calculation: InstantCalculation
    let showsEquals: Bool
    @State private var table: ExchangeRates?
    @State private var failed = false
    @State private var copied: String?

    private var result: String? {
        switch calculation {
        case .number(let value): return InstantCalculation.format(value)
        case .currency(let amount, let source, let target):
            if source == target { return InstantCalculation.format(amount) + " " + target }
            guard let value = table?.convert(amount, from: source, to: target) else { return nil }
            return InstantCalculation.format(value, digits: 2) + " " + target
        case .invalid: return nil
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if let result {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result, forType: .string)
                    copied = result
                } label: {
                    HStack(spacing: 5) {
                        if showsEquals { Text("=").foregroundStyle(Palette.secondary) }
                        Text(result).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                        if copied == result { Image(systemName: "checkmark").font(.system(size: 11)) }
                    }
                }
                .buttonStyle(.plain).foregroundStyle(Palette.accent)
                .help("결과 복사").accessibilityIdentifier("calculation.result")
                if case let .currency(_, source, target) = calculation, source != target, let table {
                    Text("ECB · " + table.date).font(.system(size: 10)).foregroundStyle(Palette.secondary)
                }
            } else {
                Text(calculation == .invalid ? "계산할 수 없음" : failed || table != nil ? "환율을 가져올 수 없음" : "환율 확인 중…")
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
        }
        .font(.system(size: 16, weight: .medium))
        .lineLimit(1)
        .frame(maxWidth: 270, minHeight: 28, alignment: .leading)
        .layoutPriority(1)
        .task(id: calculation) {
            copied = nil
            failed = false
            guard case let .currency(_, source, target) = calculation, source != target else { return }
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let rates = await ExchangeRateStore.shared.latest()
            guard !Task.isCancelled else { return }
            table = rates
            failed = rates == nil
        }
    }
}
