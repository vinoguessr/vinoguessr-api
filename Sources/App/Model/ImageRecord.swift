import Foundation

struct ImageRecord: Codable, Identifiable, Hashable, Sendable {
  var id: UUID
  var userID: UUID
  var cloudflareImageID: String
  var createdAt: Date

  enum CodingKeys: String, CodingKey {
    case id
    case userID = "user_id"
    case cloudflareImageID = "cloudflare_image_id"
    case createdAt = "created_at"
  }
}

extension ImageRecord: DatabaseRecord { static let table = "images" }
