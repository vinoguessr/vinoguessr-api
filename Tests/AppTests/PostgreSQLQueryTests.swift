import Configuration
import Foundation
import Garuda
import GarudaPostgres
import GarudaTesting
import Testing

@testable import App

struct PostgreSQLQueryTests {
  @Test func foundationValuesRoundTripAndUntrustedTextStaysBound() throws {
    let database = try makeDatabase(
      arguments: TestArguments(), config: ConfigReader(providers: [EnvironmentVariablesProvider()]))
    defer { database.close() }
    struct Values: Codable, Sendable {
      let id: Foundation.UUID
      let date: Date
      let data: Data
      let text: String
    }
    let id = Foundation.UUID()
    let date = Date(timeIntervalSince1970: -0.5)
    let data = Data([0, 127, 128, 255])
    let text = "x'; DROP TABLE users; --"
    let app = Application()
    app.get("/values") { () async throws -> HTTPStatus in
      let values = try await database.first(
        Values.self,
        "SELECT $1::uuid AS id,$2::timestamptz AS date,$3::bytea AS data,$4::text AS text", id,
        date, data, text)
      let value = try #require(values)
      #expect(value.id == id)
      #expect(value.date == date)
      #expect(value.data == data)
      #expect(value.text == text)
      return .ok
    }
    let response = try app.test.get("/values")
    #expect(response.status == .ok)
  }

  @Test func concurrentQueriesKeepBindings() async throws {
    let database = try makeDatabase(
      arguments: TestArguments(), config: ConfigReader(providers: [EnvironmentVariablesProvider()]))
    defer { database.close() }
    struct Number: Codable, Sendable { let value: Int }
    let app = Application()
    app.get("/number/:value") { (value: Path<Int>) async throws -> JSON<Number> in
      JSON(
        try #require(await database.first(Number.self, "SELECT $1::integer AS value", value.value)))
    }
    let client = app.test
    let values = try await withThrowingTaskGroup(of: Int.self) { group in
      for index in 0..<32 {
        group.addTask {
          let response = try client.get("/number/\(index)")
          return try JSONDecoder().decode(Number.self, from: Data(response.body)).value
        }
      }
      var result: [Int] = []
      for try await value in group { result.append(value) }
      return result
    }
    #expect(values.sorted() == Array(0..<32))
  }
}
