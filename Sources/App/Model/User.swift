import Foundation

struct User: Codable, Identifiable, Hashable, Sendable {
  var id: UUID

  enum CodingKeys: String, CodingKey {
    case id
  }
}
