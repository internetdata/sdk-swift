import Foundation

@testable import InternetData

/// An answer read off the public properties its wire names spell, found by name alone.
///
/// `wire` re-encodes an answer from the properties a mapper fills, so a mapper and an encoder
/// spelled alike for two swapped members read back as served. Here `first_seen` is the property
/// `firstSeen` wherever it sits, and nothing else in this suite names a member.
enum TypedRead {
    /// Each member of `served`, at any depth, whose property does not hold it as served, by wire path.
    static func misread(_ value: Any, served: [String: JSONValue], path: String = "") -> [String] {
        var wrong: [String] = []
        for (name, want) in served.sorted(by: { $0.key < $1.key }) {
            let there = path.isEmpty ? name : "\(path).\(name)"
            guard let held = property(of: value, named: name) else {
                wrong.append("\(there): no property \(propertyName(name)) holds it")
                continue
            }
            switch want.normalized {
            case .object(let members):
                wrong += misread(held, served: members, path: there)
            case .array(let items) where items.contains(where: { $0.isObject }):
                let elements = Mirror(reflecting: held).children.map(\.value)
                for (index, item) in items.enumerated() {
                    guard case .object(let members) = item, elements.indices.contains(index) else {
                        wrong.append("\(there)[\(index)]: not an object read")
                        continue
                    }
                    wrong += misread(elements[index], served: members, path: "\(there)[\(index)]")
                }
            case let wanted:
                if json(held) != wanted {
                    wrong.append("\(there): \(propertyName(name)) holds \(held), served \(want)")
                }
            }
        }
        return wrong
    }

    /// The Swift property a wire name is spelled as: `first_seen` is `firstSeen`.
    static func propertyName(_ wire: String) -> String {
        let parts = wire.split(separator: "_")
        return String(parts[0]) + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    /// What the property the wire name spells holds, looked up by name among the value's own members,
    /// an optional unwrapped; nil when it has none or holds nil. `hosted_domains` is read through
    /// its public accessor, which holds nothing of its own.
    static func property(of value: Any, named wire: String) -> Any? {
        let held: Any?
        if let result = value as? LookupResult, wire == "hosted_domains" {
            held = result.hostedDomains
        } else {
            held = Mirror(reflecting: value).children.first { $0.label == propertyName(wire) }?.value
        }
        guard let held, Mirror(reflecting: held).displayStyle == .optional else {
            return held
        }
        return Mirror(reflecting: held).children.first?.value
    }

    /// A scalar or a list of scalars as the JSON it was served as; nil for any other value.
    static func json(_ value: Any) -> JSONValue? {
        switch value {
        case let value as Bool: .bool(value)
        case let value as Int: .int(value)
        case let value as Double: JSONValue.double(value).normalized
        case let value as String: .string(value)
        case let value as [String]: .array(value.map { .string($0) })
        default: nil
        }
    }
}

extension JSONValue {
    fileprivate var isObject: Bool {
        if case .object = self {
            return true
        }
        return false
    }
}
