import Foundation
import Garuda
import GarudaTesting
import Testing

@testable import App

struct PasskeyRequestMiddlewareTests {
  private struct Empty: Codable, Sendable {}
  private func application() -> Application {
    let app = Application()
    app.use { _, response, next in
      do { try await next() } catch let error as AppError {
        try response.send(
          status: error.status, json: Components.Schemas.APIError(error: error.code, message: nil))
      }
    }
    app.maxBodySize(262_144) {
      app.post("/passkey") { (_: PasskeyBody<Empty>) -> HTTPStatus in .ok }
    }
    return app
  }
  @Test func rejectsDuplicateDecodedPropertiesAndMalformedJSON() throws {
    let client = application().test
    for json in [#"{"id":"same","id":"same"}"#, #"{"id":"same","\u0069d":"same"}"#, "{"] {
      #expect(
        try client.post("/passkey", body: json, headers: [("content-type", "application/json")])
          .status == .badRequest)
    }
  }
  @Test func preservesBodyAtLimitAndRejectsOversizedChunkedRequests() throws {
    let client = application().test
    let exact = "{}" + String(repeating: " ", count: 262_142)
    #expect(
      try client.post("/passkey", body: exact, headers: [("content-type", "application/json")])
        .status == .ok)
    let raw =
      "POST /passkey HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n40001\r\n"
      + exact + " \r\n0\r\n\r\n"
    #expect(try client.send(raw: Array(raw.utf8)).status == .contentTooLarge)
  }
}
