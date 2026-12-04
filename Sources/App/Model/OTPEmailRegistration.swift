import Foundation

struct OTPEmailRegistration: Codable, Hashable {
  var hashedPassword: Data
  var userID: UUID
  var email: String
}
