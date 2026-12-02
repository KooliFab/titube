import Core
import Foundation

enum TakeoutCSV {
    enum ImportError: LocalizedError {
        case invalidEncoding
        case malformedCSV
        case noSubscriptionColumns

        var errorDescription: String? {
            switch self {
            case .invalidEncoding: String(localized: "The subscriptions file must be UTF-8 encoded.")
            case .malformedCSV: String(localized: "The subscriptions file contains an invalid CSV row.")
            case .noSubscriptionColumns: String(localized: "This file does not match a Google Takeout subscriptions export.")
            }
        }
    }

    static func channels(in data: Data) throws -> [ChannelSummary] {
        guard var text = String(data: data, encoding: .utf8) else { throw ImportError.invalidEncoding }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let rows = try parse(text).filter { $0.contains(where: { !$0.isEmpty }) }
        guard let first = rows.first, first.count >= 3 else { throw ImportError.noSubscriptionColumns }
        let firstField = first[0].trimmingCharacters(in: .whitespaces)
        let hasHeader = !YouTubeID.isValidChannel(firstField)
        if hasHeader {
            let normalized = firstField.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            guard normalized.contains("channel") || normalized.contains("chaine") else {
                throw ImportError.noSubscriptionColumns
            }
        }
        return rows.dropFirst(hasHeader ? 1 : 0).compactMap { row in
            guard row.count >= 3 else { return nil }
            let id = row[0].trimmingCharacters(in: .whitespaces)
            guard YouTubeID.isValidChannel(id) else { return nil }
            return ChannelSummary(id: id, name: row[2].trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func parse(_ text: String) throws -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var fields = text.makeIterator()
        var character = fields.next()
        var quoted = false
        var afterQuote = false

        while let value = character {
            character = fields.next()
            if quoted {
                if value == "\"" {
                    if character == "\"" {
                        field.append(value)
                        character = fields.next()
                    } else {
                        quoted = false
                        afterQuote = true
                    }
                } else {
                    field.append(value)
                }
                continue
            }

            switch value {
            case "\"" where field.isEmpty && !afterQuote:
                quoted = true
            case ",":
                row.append(field)
                field = ""
                afterQuote = false
            case "\r\n", "\n", "\r":
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                afterQuote = false
            default:
                guard value != "\"", !afterQuote else { throw ImportError.malformedCSV }
                field.append(value)
            }
        }

        guard !quoted else { throw ImportError.malformedCSV }
        if !row.isEmpty || !field.isEmpty || afterQuote {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}
