public import Foundation
public import GarudaPostgres
import Tracing

typealias UUID = Foundation.UUID

extension Foundation.UUID: @retroactive PostgresBindable, @retroactive PostgresCellConvertible {
  public var postgresValue: PostgresValue { PostgresUUID(uuidString)!.postgresValue }
  public init(postgresRepresentation value: PostgresUUID) throws {
    self = Foundation.UUID(uuidString: value.description)!
  }
}

extension Foundation.Date: @retroactive PostgresBindable, @retroactive PostgresCellConvertible {
  public var postgresValue: PostgresValue {
    PostgresTimestamp(microsecondsSinceEpoch: Int64((timeIntervalSince1970 * 1_000_000).rounded()))
      .postgresValue
  }
  public init(postgresRepresentation value: PostgresTimestamp) throws {
    self.init(timeIntervalSince1970: Double(value.microsecondsSinceEpoch) / 1_000_000)
  }
}

extension Foundation.Data: @retroactive PostgresBindable, @retroactive PostgresCellConvertible {
  public var postgresValue: PostgresValue { .binary(Array(self), type: PostgresType.bytea) }
  public init(postgresRepresentation value: [UInt8]) throws { self.init(value) }
}

enum SQLSession {
  case pool(PostgresPool)
  case transaction(PostgresTransaction)

  func query<T: Decodable>(_ type: T.Type, _ sql: String, _ values: any PostgresBindable...)
    async throws -> [T]
  {
    switch self {
    case .pool(let db):
      switch values.count {
      case 0: return try await db.query(type, sql)
      case 1: return try await db.query(type, sql, values[0])
      case 2: return try await db.query(type, sql, values[0], values[1])
      case 3: return try await db.query(type, sql, values[0], values[1], values[2])
      default: throw AppError(status: .internalServerError, code: "query_parameter_count")
      }
    case .transaction(let db):
      switch values.count {
      case 0: return try await db.query(type, sql)
      case 1: return try await db.query(type, sql, values[0])
      case 2: return try await db.query(type, sql, values[0], values[1])
      case 3: return try await db.query(type, sql, values[0], values[1], values[2])
      default: throw AppError(status: .internalServerError, code: "query_parameter_count")
      }
    }
  }

  @discardableResult
  func execute(_ sql: String, _ values: any PostgresBindable...) async throws -> Int {
    switch self {
    case .pool(let db):
      switch values.count {
      case 0: return try await db.execute(sql)
      case 1: return try await db.execute(sql, values[0])
      case 2: return try await db.execute(sql, values[0], values[1])
      case 3: return try await db.execute(sql, values[0], values[1], values[2])
      default: throw AppError(status: .internalServerError, code: "query_parameter_count")
      }
    case .transaction(let db):
      switch values.count {
      case 0: return try await db.execute(sql)
      case 1: return try await db.execute(sql, values[0])
      case 2: return try await db.execute(sql, values[0], values[1])
      case 3: return try await db.execute(sql, values[0], values[1], values[2])
      default: throw AppError(status: .internalServerError, code: "query_parameter_count")
      }
    }
  }

  func insert<T: DatabaseRecord>(_ record: T) async throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .custom { date, encoder in
      let micros = Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
      let seconds = micros >= 0 ? micros / 1_000_000 : (micros - 999_999) / 1_000_000
      let fraction = micros - seconds * 1_000_000
      let timestamp =
        Date(timeIntervalSince1970: Double(seconds)).ISO8601Format().dropLast()
        + "." + String(repeating: "0", count: 6 - String(fraction).count) + String(fraction) + "Z"
      var container = encoder.singleValueContainer()
      try container.encode(String(timestamp))
    }
    encoder.dataEncodingStrategy = .custom { data, encoder in
      var container = encoder.singleValueContainer()
      try container.encode(
        "\\x"
          + data.map {
            let text = String($0, radix: 16)
            return text.count == 1 ? "0" + text : text
          }.joined())
    }
    let json = String(decoding: try encoder.encode(record), as: UTF8.self)
    guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
    else {
      throw AppError(status: .internalServerError, code: "invalid_record")
    }
    let names = object.keys.sorted()
    guard !names.isEmpty,
      names.allSatisfy({
        $0.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
      })
    else {
      throw AppError(status: .internalServerError, code: "invalid_record_columns")
    }
    let columns = names.map { "\"" + $0 + "\"" }.joined(separator: ",")
    // Explicit columns leave database defaults and generated range columns owned by PostgreSQL.
    try await execute(
      "INSERT INTO \(T.table) (\(columns)) SELECT \(columns) FROM jsonb_populate_record(NULL::\(T.table), $1::jsonb)",
      json)
  }
}

protocol DatabaseRecord: Codable, Sendable { static var table: String { get } }

struct SafeDatabaseTracer: DatabaseTracer {
  var tracer: (any Tracer)? = nil
  func start(_ describe: () -> DatabaseOperation) -> (any DatabaseSpan)? {
    let operation = describe()
    let span = SanitizingTracer(base: tracer ?? InstrumentationSystem.tracer).startSpan(
      operation.name, ofKind: .client)
    span.attributes["db.system.name"] = operation.system
    if let name = operation.operation { span.attributes["db.operation.name"] = name }
    return SafeDatabaseSpan(span: span)
  }
}
private struct SafeDatabaseSpan: DatabaseSpan {
  let span: SanitizingSpan
  func end() { span.end() }
  func fail(_ failure: DatabaseFailure) {
    span.attributes["error.type"] = failure.type
    if let code = failure.statusCode { span.attributes["db.response.status_code"] = code }
    span.recordError(failure.error)
    span.setStatus(.init(code: .error))
    span.end()
  }
}
