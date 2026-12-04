import Configuration
import Foundation
import Garuda
import GarudaPostgres
import GarudaTesting
import InMemoryTracing
import Testing
import Tracing

@testable import App

private struct SensitiveDatabaseError: Error, CustomStringConvertible {
  var description: String { "duplicate key: synthetic-private@example.invalid" }
}

@Test func realPostgresUniqueViolationDoesNotExportTheConflictingEmail() throws {
  let original = try makeDatabase(
    arguments: TestArguments(), config: ConfigReader(providers: [EnvironmentVariablesProvider()]))
  var configuration = original.configuration
  original.close()
  let memory = InMemoryTracer()
  configuration.tracer = SafeDatabaseTracer(tracer: memory)
  let database = PostgresPool(configuration, maxConnections: 1)
  defer { database.close() }
  let sentinel = "unique-conflict-sentinel@example.invalid"
  let app = Application()
  app.get("/unique-violation") { () async throws -> HTTPStatus in
    try await database.execute("CREATE TEMP TABLE private_email_probe (email text UNIQUE)")
    try await database.execute("INSERT INTO private_email_probe VALUES ($1)", sentinel)
    do {
      try await database.execute("INSERT INTO private_email_probe VALUES ($1)", sentinel)
      Issue.record("Expected a real PostgreSQL unique constraint violation")
    } catch let error as PostgresClientError {
      guard case .postgres(.server(let fields)) = error else { throw error }
      #expect(fields.code == "23505")
      #expect(fields.detail?.contains(sentinel) == true)
    }
    return .noContent
  }
  #expect(try app.test.get("/unique-violation").status == .noContent)
  let finished = memory.finishedSpans
  #expect(finished.contains { !$0.errors.isEmpty })
  #expect(!String(reflecting: finished).contains(sentinel))
}

@Test func telemetryStripsErrorDescriptionsAndSensitiveAttributes() throws {
  let memory = InMemoryTracer()
  let tracer = SanitizingTracer(base: memory)
  let span = tracer.startSpan("SELECT", ofKind: .client)
  span.attributes = [
    "db.system": "postgresql", "db.operation.name": "SELECT",
    "db.query.text": "SELECT 'synthetic-private@example.invalid'",
    "url.path": "/users/synthetic-private@example.invalid",
    "url.query": "token=synthetic-secret", "client.address": "198.51.100.42",
    "http.request.header.authorization": "Bearer synthetic-secret",
  ]
  span.recordError(SensitiveDatabaseError(), attributes: ["exception.message": "synthetic-secret"])
  span.setStatus(.init(code: .error, message: "synthetic-secret"))
  span.addEvent(
    SpanEvent(name: "synthetic-secret", attributes: ["email": "synthetic-private@example.invalid"]))
  span.end()
  let finished = try #require(memory.finishedSpans.first)
  #expect(finished.attributes.get("db.system") == .string("postgresql"))
  #expect(finished.attributes.get("db.query.text") == nil)
  #expect(finished.attributes.get("client.address") == nil)
  #expect(finished.status?.message == nil)
  #expect(finished.errors.count == 1)
  #expect(String(describing: finished.errors[0].error).contains("SensitiveDatabaseError"))
  let exported = String(reflecting: finished)
  #expect(!exported.contains("synthetic-private@example.invalid"))
  #expect(!exported.contains("synthetic-secret"))
  #expect(!exported.contains("198.51.100.42"))
}
