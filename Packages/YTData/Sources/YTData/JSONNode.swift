import Foundation

struct JSONNode {
    private let value: Any?

    init(_ value: Any?) {
        self.value = value
    }

    subscript(_ key: String) -> JSONNode {
        JSONNode((value as? [String: Any])?[key])
    }

    var exists: Bool { value != nil && !(value is NSNull) }
    var rawValue: Any? { value }
    var string: String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
    var integer: Int? { value as? Int ?? string.flatMap(Int.init) }
    var bool: Bool? { value as? Bool }
    var array: [JSONNode] { (value as? [Any] ?? []).map(JSONNode.init) }

    var text: String? {
        if let plain = string ?? self["simpleText"].string ?? self["content"].string {
            return plain
        }
        let runs = self["runs"].array.compactMap { $0["text"].string }.joined()
        return runs.isEmpty ? nil : runs
    }
}
