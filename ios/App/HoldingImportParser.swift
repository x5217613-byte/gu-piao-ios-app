import Foundation

enum HoldingImportParser {
    static func parse(_ text: String, market: StockMarket) throws -> [HoldingAdjustmentRow] {
        guard text.utf8.count <= 1_048_576 else { throw StateError.invalid }
        let clean = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var result: [HoldingAdjustmentRow] = []
        var seen = Set<String>()
        for line in clean.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let fields = line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if result.isEmpty && (fields == ["code", "shares", "cost"] || fields == ["代码", "股数", "成本"]) { continue }
            guard fields.count == 3,
                  StockCodeParser.isValid(code: fields[0], market: market),
                  !fields[1].isEmpty, fields[1].allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let shares = Int(fields[1]), shares > 0,
                  let cost = Double(fields[2]), cost.isFinite, cost > 0,
                  seen.insert(fields[0]).inserted else { throw StateError.invalid }
            result.append(HoldingAdjustmentRow(position: Position(code: fields[0], name: fields[0], shares: shares, cost: cost, market: market)))
        }
        guard !result.isEmpty else { throw StateError.invalid }
        return result
    }

    static func canPreview(_ rows: [HoldingAdjustmentRow], market: StockMarket?, cashChoice: String, cash: String) -> Bool {
        guard let market, !rows.isEmpty, Set(rows.map { $0.position.id }).count == rows.count,
              rows.allSatisfy({ row in
                  row.reviewed && row.position.market == market &&
                  StockCodeParser.isValid(code: row.position.code, market: market) &&
                  row.position.shares > 0 && row.position.cost.isFinite && row.position.cost > 0 &&
                  ["merge", "replace", "skip"].contains(row.action)
              }) else { return false }
        if cashChoice == "keep" { return true }
        guard cashChoice == "set", !cash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let balance = Double(cash), balance.isFinite, balance >= 0 else { return false }
        return true
    }
}
