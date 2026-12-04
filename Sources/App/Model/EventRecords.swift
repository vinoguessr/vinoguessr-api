import Foundation
import GarudaPostgres

struct EventRecord: Codable, Identifiable, Hashable, Sendable {
  enum Visibility: String, Codable, Sendable {
    case `public`
    case unlisted
    case `private`
  }

  var id: UUID
  var organizerUserID: UUID
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case organizerUserID = "organizer_user_id"
    case createdAt = "created_at"
  }
}

struct EventRevisionRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var eventID: UUID
  var title: String
  var body: String
  var imageID: UUID?
  var venueName: String
  var venueAddressLine1: String
  var venueAddressLine2: String?
  var venueLocality: String?
  var venueAdministrativeArea: String?
  var venuePostalCode: String?
  var venueCountryCode: String
  var venueLatitude: Double?
  var venueLongitude: Double?
  var registrationStartsAt: Date?
  var registrationEndsAt: Date?
  var startsAt: Date
  var endsAt: Date
  var answersPublishedAt: Date?
  var capacity: Int?
  var entryFeeMinorAmount: Int64?
  var entryFeeCurrencyCode: String?
  var visibility: EventRecord.Visibility
  var publishedAt: Date?
  var canceledAt: Date?
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case eventID = "event_id"
    case title
    case body
    case imageID = "image_id"
    case venueName = "venue_name"
    case venueAddressLine1 = "venue_address_line1"
    case venueAddressLine2 = "venue_address_line2"
    case venueLocality = "venue_locality"
    case venueAdministrativeArea = "venue_administrative_area"
    case venuePostalCode = "venue_postal_code"
    case venueCountryCode = "venue_country_code"
    case venueLatitude = "venue_latitude"
    case venueLongitude = "venue_longitude"
    case registrationStartsAt = "registration_starts_at"
    case registrationEndsAt = "registration_ends_at"
    case startsAt = "starts_at"
    case endsAt = "ends_at"
    case answersPublishedAt = "answers_published_at"
    case capacity
    case entryFeeMinorAmount = "entry_fee_minor_amount"
    case entryFeeCurrencyCode = "entry_fee_currency_code"
    case visibility
    case publishedAt = "published_at"
    case canceledAt = "canceled_at"
    case createdAt = "created_at"
  }
}

struct EventParticipantRecord: Codable, Identifiable, Hashable, Sendable {
  enum Status: String, Codable, Sendable {
    case registered
    case waitlisted
    case canceled
    case attended
  }

  var id: UUID
  var eventID: UUID
  var userID: UUID
  var status: Status
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case eventID = "event_id"
    case userID = "user_id"
    case status
    case createdAt = "created_at"
  }
}

struct EventQuestionRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var eventID: UUID
  var questionNumber: Int
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case eventID = "event_id"
    case questionNumber = "question_number"
    case createdAt = "created_at"
  }
}

struct EventQuestionRevisionRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var eventQuestionID: UUID
  var imageID: UUID?
  var note: String?
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case eventQuestionID = "event_question_id"
    case imageID = "image_id"
    case note
    case createdAt = "created_at"
  }
}

struct EventRegionScoreRuleRecord: Codable, Hashable, Sendable {
  var eventID: UUID
  var wineRegionTypeID: UUID
  var points: Int
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case eventID = "event_id"
    case wineRegionTypeID = "wine_region_type_id"
    case points
    case createdAt = "created_at"
  }
}

struct WineStyleRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var code: String
  var name: String
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case code
    case name
    case createdAt = "created_at"
  }
}

struct WineVarietyRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var name: String
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case name
    case createdAt = "created_at"
  }
}

struct WineVarietyStyleRecord: Codable, Hashable, Sendable {
  var wineVarietyID: UUID
  var wineStyleID: UUID
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case wineVarietyID = "wine_variety_id"
    case wineStyleID = "wine_style_id"
    case createdAt = "created_at"
  }
}

struct WineRegionTypeRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var code: String
  var name: String
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case code
    case name
    case createdAt = "created_at"
  }
}

struct WineRegionRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var parentRegionID: UUID?
  var wineRegionTypeID: UUID
  var name: String
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case parentRegionID = "parent_region_id"
    case wineRegionTypeID = "wine_region_type_id"
    case name
    case createdAt = "created_at"
  }
}

struct EventQuestionCorrectAnswerRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var eventQuestionID: UUID
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case eventQuestionID = "event_question_id"
    case createdAt = "created_at"
  }
}

struct EventQuestionCorrectAnswerRevisionRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var eventQuestionCorrectAnswerID: UUID
  var wineRegionID: UUID?
  var vintage: Int?
  var alcoholByVolume: Double?
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case eventQuestionCorrectAnswerID = "event_question_correct_answer_id"
    case wineRegionID = "wine_region_id"
    case vintage
    case alcoholByVolume = "alcohol_by_volume"
    case createdAt = "created_at"
  }
}

struct EventQuestionCorrectAnswerVarietyRecord: Codable, Hashable, Sendable {
  var eventQuestionCorrectAnswerRevisionID: UUID
  var wineVarietyID: UUID
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case eventQuestionCorrectAnswerRevisionID = "event_question_correct_answer_revision_id"
    case wineVarietyID = "wine_variety_id"
    case createdAt = "created_at"
  }
}

struct EventQuestionResponseRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var eventQuestionID: UUID
  var userID: UUID
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case eventQuestionID = "event_question_id"
    case userID = "user_id"
    case createdAt = "created_at"
  }
}

struct EventQuestionResponseRevisionRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var eventQuestionResponseID: UUID
  var wineRegionID: UUID?
  var vintage: Int?
  var alcoholByVolume: Double?
  var note: String?
  var submittedAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case eventQuestionResponseID = "event_question_response_id"
    case wineRegionID = "wine_region_id"
    case vintage
    case alcoholByVolume = "alcohol_by_volume"
    case note
    case submittedAt = "submitted_at"
  }
}

struct EventQuestionResponseVarietyRecord: Codable, Hashable, Sendable {
  var eventQuestionResponseRevisionID: UUID
  var wineVarietyID: UUID
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case eventQuestionResponseRevisionID = "event_question_response_revision_id"
    case wineVarietyID = "wine_variety_id"
    case createdAt = "created_at"
  }
}

extension EventRecord: DatabaseRecord { static let table = "events" }
extension EventRevisionRecord: DatabaseRecord { static let table = "event_revisions" }
extension EventParticipantRecord: DatabaseRecord { static let table = "event_participants" }
extension EventQuestionRecord: DatabaseRecord { static let table = "event_questions" }
extension EventQuestionRevisionRecord: DatabaseRecord {
  static let table = "event_question_revisions"
}
extension EventRegionScoreRuleRecord: DatabaseRecord {
  static let table = "event_region_score_rules"
}
extension WineStyleRecord: DatabaseRecord { static let table = "wine_styles" }
extension WineVarietyRecord: DatabaseRecord { static let table = "wine_varieties" }
extension WineVarietyStyleRecord: DatabaseRecord { static let table = "wine_variety_styles" }
extension WineRegionTypeRecord: DatabaseRecord { static let table = "wine_region_types" }
extension WineRegionRecord: DatabaseRecord { static let table = "wine_regions" }
extension EventQuestionCorrectAnswerRecord: DatabaseRecord {
  static let table = "event_question_correct_answers"
}
extension EventQuestionCorrectAnswerRevisionRecord: DatabaseRecord {
  static let table = "event_question_correct_answer_revisions"
}
extension EventQuestionCorrectAnswerVarietyRecord: DatabaseRecord {
  static let table = "event_question_correct_answer_revision_varieties"
}
extension EventQuestionResponseRecord: DatabaseRecord {
  static let table = "event_question_responses"
}
extension EventQuestionResponseRevisionRecord: DatabaseRecord {
  static let table = "event_question_response_revisions"
}
extension EventQuestionResponseVarietyRecord: DatabaseRecord {
  static let table = "event_question_response_revision_varieties"
}

extension EventRecord.Visibility: PostgresCellConvertible {
  init(postgresRepresentation value: String) throws {
    guard let parsed = Self(rawValue: value) else {
      throw AppError(status: .internalServerError, code: "invalid_visibility")
    }
    self = parsed
  }
}
extension EventParticipantRecord.Status: PostgresCellConvertible {
  init(postgresRepresentation value: String) throws {
    guard let parsed = Self(rawValue: value) else {
      throw AppError(status: .internalServerError, code: "invalid_status")
    }
    self = parsed
  }
}
