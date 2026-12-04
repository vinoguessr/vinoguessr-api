import Foundation

struct UserEmail: Codable, Hashable, Sendable {
  var userID: UUID
  var email: String
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case userID = "user_id"
    case email
    case createdAt = "created_at"
  }
}

extension UserEmail: DatabaseRecord { static let table = "user_email" }
