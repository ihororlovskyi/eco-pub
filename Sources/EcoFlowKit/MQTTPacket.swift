import Foundation

/// The part of MQTT 3.1.1 a listener needs: log in, subscribe with QoS 0, read messages, ping.
enum MQTTPacket: Equatable {
  case connectAnswer(code: UInt8)
  case message(topic: String, payload: Data)
  case other

  static let ping = Data([0xC0, 0])
  static let disconnect = Data([0xE0, 0])

  static func connect(clientID: String, user: String, password: String, keepAlive: UInt16) -> Data {
    // Protocol level 4, then the flags: user name, password, clean session.
    let head = string("MQTT") + Data([4, 0b1100_0010]) + number(keepAlive)
    return packet(0x10, head + string(clientID) + string(user) + string(password))
  }

  static func subscribe(to topics: [String]) -> Data {
    packet(0x82, topics.reduce(number(1)) { $0 + string($1) + Data([0]) })
  }

  private static func packet(_ type: UInt8, _ body: Data) -> Data {
    var length = body.count, head = Data([type])
    repeat {
      let digit = UInt8(length % 128)
      length /= 128
      head.append(length > 0 ? digit | 0x80 : digit)
    } while length > 0
    return head + body
  }

  private static func number(_ value: UInt16) -> Data { Data([UInt8(value >> 8), UInt8(value & 0xFF)]) }

  private static func string(_ text: String) -> Data {
    let bytes = Data(text.utf8.prefix(Int(UInt16.max)))
    return number(UInt16(bytes.count)) + bytes
  }
}

/// Cuts the bytes of a connection into packets.
struct MQTTReader {
  struct Malformed: Error {}
  /// A report of a device has a few kilobytes.
  static let limit = 1 << 20

  private var buffer: [UInt8] = []

  mutating func add(_ data: Data) { buffer += data }

  /// The next complete packet, or nil until more bytes arrive.
  mutating func next() throws -> MQTTPacket? {
    var length = 0, index = 1
    while true {
      guard index < buffer.count else { return nil }
      guard index <= 4 else { throw Malformed() }
      length |= Int(buffer[index] & 0x7F) << (7 * (index - 1))
      index += 1
      if buffer[index - 1] & 0x80 == 0 { break }
    }
    guard length <= Self.limit else { throw Malformed() }
    guard buffer.count >= index + length else { return nil }
    let type = buffer[0], body = Array(buffer[index..<(index + length)])
    buffer.removeFirst(index + length)
    switch type >> 4 {
    case 2:
      guard body.count == 2 else { throw Malformed() }
      return .connectAnswer(code: body[1])
    case 3:
      guard body.count >= 2 else { throw Malformed() }
      // A message with a QoS above 0 has a packet number after the topic.
      let end = 2 + Int(body[0]) << 8 + Int(body[1]), start = end + (type & 0b110 == 0 ? 0 : 2)
      guard body.count >= start else { throw Malformed() }
      return .message(topic: String(decoding: body[2..<end], as: UTF8.self), payload: Data(body[start...]))
    default:
      return .other
    }
  }
}
