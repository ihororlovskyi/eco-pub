import Foundation

/// What the UI needs from EcoFlow; the real client and the demo both implement it.
public protocol EcoFlowAPI: Sendable {
  func devices() async throws -> [DeviceListItem]
  func allQuotas(sn: String) async throws -> [String: JSONValue]
  func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws
}

extension EcoFlowAPI {
  /// Device list plus one `quota/all` per online device. Cancelling the task stops it
  /// before the next call.
  public func snapshots() async throws -> [DeviceSnapshot] {
    let list = try await devices()
    var result: [DeviceSnapshot] = []
    for device in list {
      try Task.checkCancellation()
      let quotas = device.online ? try? await allQuotas(sn: device.sn) : [:]
      var snapshot = QuotaParser.snapshot(device: device, quotas: quotas ?? [:])
      // An unread relay has no state, so there is nothing to show or switch.
      if quotas == nil {
        snapshot.readFailed = true
        snapshot.outlets = []
      }
      result.append(snapshot)
    }
    return result.sorted { order($0) < order($1) }
  }

  private func order(_ s: DeviceSnapshot) -> String {
    let rank: Int
    switch s.kind {
    case .streamWithTwoOutlets, .streamWithOneOutlet: rank = 0
    case .streamOther: rank = 1
    case .smartPlug: rank = 2
    case .other: rank = 3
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

  public init(
    credentials: Credentials,
    transport: HTTPTransport = URLSessionTransport(),
    clock: @escaping @Sendable () -> (nonce: String, timestamp: String) = OpenAPIClient.liveClock
  ) {
    self.credentials = credentials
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
      return DeviceListItem(
        sn: sn,
        name: item["deviceName"]?.string ?? sn,
        online: item["online"]?.bool ?? false,
        productName: item["productName"]?.string
      )
    }
  }

  public func allQuotas(sn: String) async throws -> [String: JSONValue] {
    let data = try await call(method: "GET", path: "/iot-open/sign/device/quota/all", query: ["sn": .string(sn)])
    guard case .object(let quotas)? = data else { throw EcoFlowError.malformedResponse }
    return quotas
  }

  public func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws {
    let body = try CommandBuilder.setOutlet(sn: sn, kind: kind, outlet: outlet, on: on)
    _ = try await call(method: "PUT", path: "/iot-open/sign/device/quota", body: body)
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
