import Foundation
import Garuda
import GarudaTesting

@testable import App

typealias UUID = Foundation.UUID

enum TestHeader: Hashable {
  case authorization, cfConnectingIP, contentType
  var name: String {
    switch self {
    case .authorization: "authorization"
    case .cfConnectingIP: "CF-Connecting-IP"
    case .contentType: "content-type"
    }
  }
}
struct ByteBuffer: Sendable {
  let data: Data
  init(data: Data) { self.data = data }
  init(string: String) { data = Data(string.utf8) }
  init(repeating byte: UInt8, count: Int) { data = Data(repeating: byte, count: count) }
}
struct RouterTestResponse {
  let status: HTTPStatus
  let body: Data
}
struct RouterTestClient {
  let underlying: TestClient
  func execute(
    uri: String, method: HTTPMethod, headers: [TestHeader: String] = [:], body: ByteBuffer? = nil
  ) async throws -> RouterTestResponse {
    var fields = headers.map { ($0.key.name, $0.value) }
    if body != nil, !fields.contains(where: { $0.0 == "content-type" }) {
      fields.append(("content-type", "application/json"))
    }
    let response = try underlying.request(
      String(describing: method).uppercased(), uri, headers: fields,
      body: Array(body?.data ?? Data()))
    return .init(status: response.status, body: Data(response.body))
  }
  func execute<T>(
    uri: String, method: HTTPMethod, headers: [TestHeader: String] = [:], body: ByteBuffer? = nil,
    _ transform: (RouterTestResponse) async throws -> T
  ) async throws -> T {
    try await transform(execute(uri: uri, method: method, headers: headers, body: body))
  }
}
enum RouterTestMode { case router }
extension Application {
  func test(_ mode: RouterTestMode, _ body: (RouterTestClient) async throws -> Void) async throws {
    try await body(.init(underlying: self.test))
  }
}
