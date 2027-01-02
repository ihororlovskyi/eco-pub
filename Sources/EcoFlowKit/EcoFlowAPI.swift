import Foundation

/// What the UI needs from EcoFlow; the real client and the demo both implement it.
public protocol EcoFlowAPI: Sendable {
  func devices() async throws -> [DeviceListItem]
  func allQuotas(sn: String) async throws -> [String: JSONValue]
  /// The serial number of the main device in the STREAM system `sn` belongs to.
  func mainSerial(sn: String) async throws -> String
  func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws
  /// Sets the AC charging limit of a DELTA 2.
  func setChargeLimit(sn: String, watts: Int) async throws
  /// What the devices sent on their own lately, by serial number. It never waits for them.
  func reports(of serials: [String]) async -> [String: [String: JSONValue]]
  /// Ends every connection. The next reading opens a new one.
  func stop() async
}

extension EcoFlowAPI {
  public func reports(of serials: [String]) async -> [String: [String: JSONValue]] { [:] }
  public func stop() async {}

  /// Device list plus one `quota/all` per online device and the main device of every online
  /// STREAM battery. Cancelling the task stops it before the next call and throws.
  public func snapshots() async throws -> [DeviceSnapshot] {
    let list = try await devices()
    let reports = await reports(of: list.map(\.sn).filter(DeviceKind.isStreamBattery(sn:)))
    var result: [DeviceSnapshot] = []
    var systems: [String: StreamSystem] = [:]
    for device in list {
      try Task.checkCancellation()
      var quotas: [String: JSONValue] = [:]
      var readFailed = false, isUnsupported = false
      if device.online {
        do {
          quotas = try await allQuotas(sn: device.sn)
        } catch EcoFlowError.api(code: EcoFlowError.deviceNotAllowed, _) {
          isUnsupported = true
        } catch {
          readFailed = true
        }
      }
      // Without an answer there is no relay state, so there is nothing to show or switch.
      var snapshot = QuotaParser.snapshot(device: device, quotas: quotas, reports: device.online ? reports[device.sn] ?? [:] : [:])
      snapshot.readFailed = readFailed
      snapshot.isUnsupported = isUnsupported
      if !quotas.isEmpty { systems[device.sn] = QuotaParser.system(sn: device.sn, quotas: quotas) }
      result.append(snapshot)
    }
    for index in result.indices {
      let device = result[index]
      // The system has a charge also while the outlets of this battery cannot be read.
      guard device.online, device.kind.isStreamBattery, !device.isUnsupported else { continue }
      try Task.checkCancellation()
      do {
        result[index].system = systems[try await mainSerial(sn: device.sn)]
        result[index].batteryPercent = result[index].system?.batteryPercent
      } catch EcoFlowError.api(code: EcoFlowError.deviceNotAllowed, _) {
        result[index].isUnsupported = true
      } catch {
        // Only the main device knows the charge, so it stays unknown.
      }
    }
    // A cancelled last call must not pass for a complete answer.
    try Task.checkCancellation()
    return result.sorted { order($0) < order($1) }
  }

  private func order(_ s: DeviceSnapshot) -> String {
    let rank: Int
    switch s.kind {
    case .streamWithTwoOutlets, .streamWithOneOutlet: rank = 0
    case .streamOther, .streamMicroinverter: rank = 1
    case .powerStation: rank = 2
    case .smartPlug: rank = 3
    case .other: rank = 4
    }
    return "\(rank)-\(s.name.lowercased())"
  }
}

public protocol HTTPTransport: Sendable {
  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
  /// The shared session would write requests with the access key into a cache file.
  static let session = URLSession(configuration: .ephemeral)

  public init() {}

  public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await Self.session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw EcoFlowError.malformedResponse }
    return (data, http)
  }
}

/// Client of the EcoFlow IoT Open API (developer platform keys).
public struct OpenAPIClient: EcoFlowAPI {
  public let credentials: Credentials
  let transport: HTTPTransport
  let clock: @Sendable () -> (nonce: String, timestamp: String)
  let feed: DeviceFeed?

  public init(
    credentials: Credentials,
    feed: DeviceFeed? = nil,
    transport: HTTPTransport = URLSessionTransport(),
    clock: @escaping @Sendable () -> (nonce: String, timestamp: String) = OpenAPIClient.liveClock
  ) {
    self.credentials = credentials
    self.feed = feed
    self.transport = transport
    self.clock = clock
  }

  public static let liveClock: @Sendable () -> (nonce: String, timestamp: String) = {
    (String(Int.random(in: 100_000...999_999)), String(Int64(Date().timeIntervalSince1970 * 1000)))
  }

  public func devices() async throws -> [DeviceListItem] {
    let data = try await call(method: "GET", path: "/iot-open/sign/device/list", query: [:])
    guard case .array(let items)? = data else { throw EcoFlowError.malformedResponse }
    return items.compactMap { item in
      guard let sn = item["sn"]?.string else { return nil }
      let product = item["productName"]?.string
      return DeviceListItem(
        sn: sn,
        name: Self.name(item["deviceName"]?.string, product: product, sn: sn),
        online: item["online"]?.bool ?? false,
        productName: product
      )
    }
  }

  /// A device never renamed has no name or its serial number: show it as the EcoFlow app does,
  /// with the model and the last four characters.
  static func name(_ name: String?, product: String?, sn: String) -> String {
    if let name, !name.isEmpty, name != sn { return name }
    let model = product.flatMap { $0.isEmpty ? nil : $0 } ?? "Device"
    return "\(model)-\(sn.suffix(4))"
  }

  public func allQuotas(sn: String) async throws -> [String: JSONValue] {
    let data = try await call(method: "GET", path: "/iot-open/sign/device/quota/all", query: ["sn": .string(sn)])
    guard case .object(let quotas)? = data else { throw EcoFlowError.malformedResponse }
    return quotas
  }

  public func mainSerial(sn: String) async throws -> String {
    let data = try await call(method: "GET", path: "/iot-open/sign/device/system/main/sn", query: ["sn": .string(sn)])
    guard let main = data?["sn"]?.string else { throw EcoFlowError.malformedResponse }
    return main
  }

  public func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws {
    let body = try CommandBuilder.setOutlet(sn: sn, kind: kind, outlet: outlet, on: on)
    _ = try await call(method: "PUT", path: "/iot-open/sign/device/quota", body: body)
  }

  public func setChargeLimit(sn: String, watts: Int) async throws {
    let body = try CommandBuilder.setChargeLimit(sn: sn, watts: watts)
    _ = try await call(method: "PUT", path: "/iot-open/sign/device/quota", body: body)
  }

  public func reports(of serials: [String]) async -> [String: [String: JSONValue]] {
    await feed?.reports(of: serials, login: certification) ?? [:]
  }

  public func stop() async { await feed?.stop() }

  /// The address and the password of the MQTT server for this account.
  @Sendable func certification() async throws -> DeviceFeed.Login {
    let data = try await call(method: "GET", path: "/iot-open/sign/certification")
    guard let host = data?["url"]?.string, let port = data?["port"]?.double.flatMap(UInt16.init(exactly:)),
          let account = data?["certificateAccount"]?.string, let password = data?["certificatePassword"]?.string
    else { throw EcoFlowError.malformedResponse }
    return DeviceFeed.Login(host: host, port: port, account: account, password: password)
  }

  /// Builds the signed request; public so tests can check it without a network.
  public func makeRequest(method: String, path: String, query: [String: JSONValue] = [:], body: [String: JSONValue]? = nil) throws -> URLRequest {
    let (nonce, timestamp) = clock()
    let signed = body ?? query
    let sign = Signer.sign(params: signed, accessKey: credentials.accessKey, secretKey: credentials.secretKey, nonce: nonce, timestamp: timestamp)

    var components = URLComponents()
    components.scheme = "https"
    components.host = credentials.region.host
    components.path = path
    if !query.isEmpty {
      components.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]?.string) }
    }
    guard let url = components.url else { throw EcoFlowError.malformedResponse }

    var request = URLRequest(url: url, timeoutInterval: 15)
    request.httpMethod = method
    request.setValue(credentials.accessKey, forHTTPHeaderField: "accessKey")
    request.setValue(nonce, forHTTPHeaderField: "nonce")
    request.setValue(timestamp, forHTTPHeaderField: "timestamp")
    request.setValue(sign, forHTTPHeaderField: "sign")
    if let body {
      request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONValue.object(body).data()
    }
    return request
  }

  private func call(method: String, path: String, query: [String: JSONValue] = [:], body: [String: JSONValue]? = nil) async throws -> JSONValue? {
    let request = try makeRequest(method: method, path: path, query: query, body: body)
    let (data, response) = try await transport.send(request)
    guard (200..<300).contains(response.statusCode) else { throw EcoFlowError.http(response.statusCode) }
    return try Self.unwrap(data)
  }

  /// Checks the `{code, message, data}` envelope and returns `data`.
  public static func unwrap(_ data: Data) throws -> JSONValue? {
    let json = try JSONValue.parse(data)
    let code = json["code"]?.string ?? ""
    guard code == "0" else {
      throw EcoFlowError.api(code: code, message: json["message"]?.string ?? "")
    }
    return json["data"]
  }
}
