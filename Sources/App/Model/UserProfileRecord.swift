import Foundation

struct UserProfileRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var userID: UUID
  var imageID: UUID?
  var name: String
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case userID = "user_id"
    case imageID = "image_id"
    case name
    case createdAt = "created_at"
  }
}

extension UserProfileRecord: DatabaseRecord { static let table = "user_profiles" }
