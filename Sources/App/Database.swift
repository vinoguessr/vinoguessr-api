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

  func insert(_ record: User) async throws {
    try await insertUser(record.id)
  }

  func insert(_ record: UserProfileRecord) async throws {
    try await insertUserProfileRecord(
      record.id, record.userID, record.imageID, record.name, record.createdAt)
  }

  func insert(_ record: EventRecord) async throws {
    try await insertEventRecord(record.id, record.organizerUserID, record.createdAt)
  }

  func insert(_ record: EventRevisionRecord) async throws {
    try await insertEventRevisionRecord(
      record.id, record.eventID, record.title, record.body, record.imageID, record.venueName,
      record.venueAddressLine1, record.venueAddressLine2, record.venueLocality,
      record.venueAdministrativeArea, record.venuePostalCode, record.venueCountryCode,
      record.venueLatitude, record.venueLongitude, record.registrationStartsAt,
      record.registrationEndsAt, record.startsAt, record.endsAt, record.answersPublishedAt,
      record.capacity, record.entryFeeMinorAmount, record.entryFeeCurrencyCode,
      record.visibility.rawValue, record.publishedAt, record.canceledAt, record.createdAt)
  }

  func insert(_ record: EventParticipantRecord) async throws {
    try await insertEventParticipantRecord(
      record.id, record.eventID, record.userID, record.status.rawValue, record.createdAt)
  }

  func insert(_ record: EventQuestionRecord) async throws {
    try await insertEventQuestionRecord(
      record.id, record.eventID, record.questionNumber, record.createdAt)
  }

  func insert(_ record: EventQuestionRevisionRecord) async throws {
    try await insertEventQuestionRevisionRecord(
      record.id, record.eventQuestionID, record.imageID, record.note, record.createdAt)
  }

  func insert(_ record: EventRegionScoreRuleRecord) async throws {
    try await insertEventRegionScoreRuleRecord(
      record.eventID, record.wineRegionTypeID, record.points, record.createdAt)
  }

  func insert(_ record: EventQuestionCorrectAnswerRecord) async throws {
    try await insertEventQuestionCorrectAnswerRecord(
      record.id, record.eventQuestionID, record.createdAt)
  }

  func insert(_ record: EventQuestionCorrectAnswerRevisionRecord) async throws {
    try await insertEventQuestionCorrectAnswerRevisionRecord(
      record.id, record.eventQuestionCorrectAnswerID, record.wineRegionID, record.vintage,
      record.alcoholByVolume, record.createdAt)
  }

  func insert(_ record: EventQuestionCorrectAnswerVarietyRecord) async throws {
    try await insertEventQuestionCorrectAnswerVarietyRecord(
      record.eventQuestionCorrectAnswerRevisionID, record.wineVarietyID, record.createdAt)
  }

  func insert(_ record: EventQuestionResponseRecord) async throws {
    try await insertEventQuestionResponseRecord(
      record.id, record.eventQuestionID, record.userID, record.createdAt)
  }

  func insert(_ record: EventQuestionResponseRevisionRecord) async throws {
    try await insertEventQuestionResponseRevisionRecord(
      record.id, record.eventQuestionResponseID, record.wineRegionID, record.vintage,
      record.alcoholByVolume, record.note, record.submittedAt)
  }

  func insert(_ record: EventQuestionResponseVarietyRecord) async throws {
    try await insertEventQuestionResponseVarietyRecord(
      record.eventQuestionResponseRevisionID, record.wineVarietyID, record.createdAt)
  }

}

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
