import Foundation

/// A minimal JSON tree used for API payloads whose shape differs per device.
public enum JSONValue: Equatable, Sendable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case object([String: JSONValue])
  case array([JSONValue])
  case null

  public init(any value: Any) {
    switch value {
    case let n as NSNumber:
      // NSNumber bridges both Bool and numbers; check the CF type to tell them apart.
      if CFGetTypeID(n) == CFBooleanGetTypeID() {
        self = .bool(n.boolValue)
      } else {
        self = .number(n.doubleValue)
      }
    case let s as String: self = .string(s)
    case let d as [String: Any]: self = .object(d.mapValues { JSONValue(any: $0) })
    case let a as [Any]: self = .array(a.map { JSONValue(any: $0) })
    default: self = .null
    }
  }

  public static func parse(_ data: Data) throws -> JSONValue {
    JSONValue(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
  }

  public var foundationObject: Any {
    switch self {
    case .string(let s): return s
    case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? NSNumber(value: Int64(n)) : NSNumber(value: n)
    case .bool(let b): return NSNumber(value: b)
    case .object(let o): return o.mapValues { $0.foundationObject }
    case .array(let a): return a.map { $0.foundationObject }
    case .null: return NSNull()
    }
  }

  public func data() throws -> Data {
    try JSONSerialization.data(withJSONObject: foundationObject, options: [.sortedKeys])
  }

  public subscript(key: String) -> JSONValue? {
    if case .object(let o) = self { return o[key] }
    return nil
  }

  /// Numeric view; the API sends some numbers as strings ("100") and some flags as 0/1.
  /// Values no device reports (NaN, infinity, absurd sizes) count as missing.
  public var double: Double? {
    func sane(_ n: Double?) -> Double? { n.flatMap { $0.isFinite && abs($0) < 1e12 ? $0 : nil } }
    switch self {
    case .number(let n): return sane(n)
    case .string(let s): return sane(Double(s))
    case .bool(let b): return b ? 1 : 0
    default: return nil
    }
  }

  /// Boolean view that accepts true/false, 0/1 and "0"/"1".
  public var bool: Bool? {
    switch self {
    case .bool(let b): return b
    case .number(let n): return n != 0
    case .string(let s):
      switch s.lowercased() {
      case "true", "1": return true
      case "false", "0": return false
      default: return nil
      }
    default: return nil
    }
  }

  public var string: String? {
    switch self {
    case .string(let s): return s
    // A number too large for Int64 would stop the app.
    case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
    case .bool(let b): return b ? "true" : "false"
    default: return nil
    }
  }
}
