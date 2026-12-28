import Foundation

/// A CSL JSON object. A missing or empty value counts as absent, and one of the wrong kind makes
/// the record unreadable.
struct CSLRecord {
    private let values: [String: Any]

    init(_ value: Any) throws(RegistryError) {
        guard let values = value as? [String: Any] else { throw .unreadable }
        self.values = values
    }

    init(json: Data) throws(RegistryError) {
        guard let value = try? JSONSerialization.jsonObject(with: json) else { throw .unreadable }
        try self.init(value)
    }

    /// The value, unless it is null, empty, zero or false.
    subscript(name: String) -> Any? {
        guard let value = values[name], !(value is NSNull) else { return nil }
        switch value {
        case let text as String: return text.isEmpty ? nil : value
        case let number as NSNumber: return number == 0 ? nil : value
        case let list as [Any]: return list.isEmpty ? nil : value
        case let object as [String: Any]: return object.isEmpty ? nil : value
        default: return value
        }
    }

    /// The value as it stands, empty or not.
    func raw(_ name: String) -> Any? { values[name] }

    /// Text that must be a string if present at all.
    func text(_ name: String) throws(RegistryError) -> String {
        guard let value = self[name] else { return "" }
        guard let text = value as? String else { throw .unreadable }
        return text
    }

    /// A string, number or truth value written out; nil if absent.
    func scalar(_ name: String) throws(RegistryError) -> String? {
        guard let value = self[name] else { return nil }
        return try Self.written(value)
    }

    /// The first item where the registry may give a list, as for titles. A null in the list
    /// is no item.
    func first(_ name: String) -> Any? {
        guard let value = self[name] else { return nil }
        if let list = value as? [Any] { return list.first { !($0 is NSNull) } }
        return value
    }

    func list(_ name: String) throws(RegistryError) -> [CSLRecord] {
        guard let value = self[name] else { return [] }
        guard let list = value as? [Any] else { throw .unreadable }
        var records: [CSLRecord] = []
        for item in list { records.append(try CSLRecord(item)) }
        return records
    }

    /// The year, month and day under `name`, as far as they are given.
    func dateParts(_ name: String) throws(RegistryError) -> [Int] {
        guard let value = self[name] else { return [] }
        guard let parts = try CSLRecord(value)["date-parts"] else { return [] }
        guard let list = parts as? [Any], let head = list.first else { throw .unreadable }
        if head is NSNull { return [] }
        guard let numbers = head as? [Any] else { throw .unreadable }
        var date: [Int] = []
        for part in numbers where !(part is NSNull) {
            if let number = part as? NSNumber {
                date.append(number.intValue)
            } else if let text = part as? String, let number = Int(text.trimmingCharacters(in: .whitespaces)) {
                date.append(number)
            } else {
                throw .unreadable
            }
        }
        return date
    }

    static func written(_ value: Any) throws(RegistryError) -> String {
        if let text = value as? String { return text }
        guard let number = value as? NSNumber else { throw .unreadable }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "True" : "False" }
        return CFNumberIsFloatType(number) ? "\(number.doubleValue)" : "\(number.int64Value)"
    }
}
