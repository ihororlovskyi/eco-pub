import CryptoKit
import Foundation

/// Request signing of the EcoFlow IoT Open API (HMAC-SHA256 over sorted, flattened params).
public enum Signer {
  /// Flattens params the way the API documents: objects as `a.b`, arrays as `a[0]`,
  /// then sorts the pairs by key (ASCII) and joins them with `&`.
  public static func canonicalQuery(_ params: [String: JSONValue]) -> String {
    var pairs: [(String, String)] = []
    for (key, value) in params { flatten(prefix: key, value: value, into: &pairs) }
    return pairs
      .sorted { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }
      .map { "\($0.0)=\($0.1)" }
      .joined(separator: "&")
  }

  /// The string that is signed: canonical params, then accessKey, nonce, timestamp.
  public static func stringToSign(params: [String: JSONValue], accessKey: String, nonce: String, timestamp: String) -> String {
    let tail = "accessKey=\(accessKey)&nonce=\(nonce)&timestamp=\(timestamp)"
    let query = canonicalQuery(params)
    return query.isEmpty ? tail : query + "&" + tail
  }

  public static func sign(params: [String: JSONValue], accessKey: String, secretKey: String, nonce: String, timestamp: String) -> String {
    let message = stringToSign(params: params, accessKey: accessKey, nonce: nonce, timestamp: timestamp)
    let key = SymmetricKey(data: Data(secretKey.utf8))
    let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
    return mac.map { String(format: "%02x", $0) }.joined()
  }

  private static func flatten(prefix: String, value: JSONValue, into pairs: inout [(String, String)]) {
    switch value {
    case .object(let o):
      for (k, v) in o { flatten(prefix: "\(prefix).\(k)", value: v, into: &pairs) }
    case .array(let a):
      for (i, v) in a.enumerated() { flatten(prefix: "\(prefix)[\(i)]", value: v, into: &pairs) }
    case .null:
      break
    default:
      pairs.append((prefix, value.string ?? ""))
    }
  }
}
