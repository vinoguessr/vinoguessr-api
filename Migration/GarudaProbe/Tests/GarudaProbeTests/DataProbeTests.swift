import Foundation
import GarudaPostgres
import GarudaRedis
import GarudaTesting
import Testing

private struct ProbeRow: Decodable {
  let id: Garuda.UUID
  let instant: Timestamp
  let bytes: [UInt8]
}

private struct BoundBytes: PostgresBindable {
  let bytes: [UInt8]
  var postgresValue: PostgresValue { .binary(bytes, type: PostgresType.bytea) }
}

private enum RollbackProbe: Error { case requested }

@Test(.enabled(if: ProcessInfo.processInfo.environment["GARUDA_PROBE_INTEGRATION"] == "1"))
func postgresRoundTripAndRollbackThroughHTTP() throws {
  let environment = ProcessInfo.processInfo.environment
  var configuration = PostgresConfiguration(
    host: environment["GARUDA_PROBE_POSTGRES_HOST"] ?? "127.0.0.1", port: 55432,
    user: "garuda_probe", password: "probe_test_only",
    database: "garuda_probe")
  if environment["GARUDA_PROBE_POSTGRES_HOST"] != nil { configuration.port = 5432 }
  configuration.tls = .disable
  let app = Application()
  app.state { [configuration] _ in PostgresPool(configuration, maxConnections: 1) }
  app.get("/database") { (database: State<PostgresPool>) async throws -> HTTPStatus in
    let pool = database.value
    let parsedID = Garuda.UUID("019b0000-0000-7000-8000-000000000001")
    let id = try #require(parsedID)
    let instant = Timestamp(microsecondsSinceEpoch: 1_796_342_400_123_456)
    let bytes: [UInt8] = [0, 1, 39, 92, 128, 255]
    let row = try #require(
      try await pool.first(
        ProbeRow.self,
        "SELECT $1::uuid AS id, $2::timestamptz AS instant, $3::bytea AS bytes",
        id, instant, BoundBytes(bytes: bytes)))
    #expect(row.id == id)
    #expect(row.instant == instant)
    #expect(row.bytes == bytes)

    // A session-local table cannot change the business schema.
    try await pool.execute("CREATE TEMP TABLE garuda_probe_transactions (value integer NOT NULL)")
    try await pool.transaction { transaction in
      _ = try await transaction.execute("INSERT INTO garuda_probe_transactions VALUES ($1)", 7)
    }
    do {
      try await pool.transaction { transaction in
        try await transaction.execute("INSERT INTO garuda_probe_transactions VALUES ($1)", 9)
        throw RollbackProbe.requested
      }
      Issue.record("The explicit rollback probe unexpectedly committed")
    } catch RollbackProbe.requested {}
    let values = try await pool.query(Int.self, "SELECT value FROM garuda_probe_transactions")
    #expect(values == [7])
    return .noContent
  }
  #expect(try app.test.get("/database").status == .noContent)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GARUDA_PROBE_INTEGRATION"] == "1"))
func valkeySingleUseAndRefreshClaimAcrossPoolsThroughHTTP() throws {
  let environment = ProcessInfo.processInfo.environment
  var configuration = RedisConfiguration(
    host: environment["GARUDA_PROBE_VALKEY_HOST"] ?? "127.0.0.1", port: 56379)
  if environment["GARUDA_PROBE_VALKEY_HOST"] != nil { configuration.port = 6379 }
  configuration.tls = .disable
  let app = Application()
  app.state { [configuration] _ in RedisPool(configuration, maxConnections: 2) }
  app.get("/cache") { [configuration] (redis: State<RedisPool>) async throws -> HTTPStatus in
    let other = RedisPool(configuration, maxConnections: 2)
    defer { other.close() }
    let suffix = Foundation.UUID().uuidString
    let challengeKey = "garuda-probe:challenge:\(suffix)"
    let refreshKey = "garuda-probe:refresh:\(suffix)"
    try await redis.value.set(challengeKey, "synthetic-challenge", expireMilliseconds: 30_000)
    async let first = redis.value.send("GETDEL", challengeKey)
    async let second = other.send("GETDEL", challengeKey)
    let results = try await [first, second]
    #expect(results.filter { $0.string == "synthetic-challenge" }.count == 1)
    #expect(results.filter(\.isNull).count == 1)

    async let firstClaim = redis.value.set(
      refreshKey, "consumed", expireMilliseconds: 30_000, condition: .ifAbsent)
    async let secondClaim = other.set(
      refreshKey, "consumed", expireMilliseconds: 30_000, condition: .ifAbsent)
    let claims = try await [firstClaim, secondClaim]
    #expect(claims.filter { $0 }.count == 1)
    let remaining = try #require(try await redis.value.pttl(refreshKey))
    #expect(remaining > 0 && remaining <= 30_000)
    try await redis.value.del(refreshKey)
    return .noContent
  }
  #expect(try app.test.get("/cache").status == .noContent)
}
