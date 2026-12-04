import Foundation
import Garuda
import GarudaProbe
import GarudaTesting
import Testing

private let userID = "019b0000-0000-7000-8000-000000000001"

@Test func openAPICanBeGeneratedWithoutServicesOrKeys() throws {
  let app = makeApplication()
  #expect(app.documentProblems(probeInfo).isEmpty)
  let document = try JSONSerialization.jsonObject(with: Data(app.openAPIJSON(probeInfo).utf8))
  let root = try #require(document as? [String: Any])
  let paths = try #require(root["paths"] as? [String: [String: [String: Any]]])
  #expect(paths["/health"]?["get"]?["operationId"] as? String == "getHealth")
  let me = try #require(paths["/me"]?["get"])
  #expect(me["operationId"] as? String == "getMe")
  #expect((me["security"] as? [[String: Any]])?.isEmpty == false)
  #expect((me["responses"] as? [String: Any])?["401"] != nil)
}

@Test func edDSAAccessTokenAuthenticatesThroughHTTP() throws {
  let verifier = try makeVerifier(key: JWTKey.generate(.EdDSA))
  let app = makeApplication(verifier: verifier)
  let claims = UserClaims(sub: userID, exp: Int64(Date().timeIntervalSince1970) + 300)
  let token = try verifier.sign(claims)
  let response = try app.test.get("/me", headers: [("authorization", "Bearer \(token)")])
  #expect(response.status == .ok)
  #expect(response.text.contains(userID))
  #expect(try app.test.get("/me").status == .unauthorized)
}

@Test func rejectsWrongClaimsAndKeys() throws {
  let key = try JWTKey.generate(.EdDSA)
  let verifier = try makeVerifier(key: key)
  let app = makeApplication(verifier: verifier)
  let now = Int64(Date().timeIntervalSince1970)
  let invalid = [
    UserClaims(sub: userID, iss: "other", exp: now + 300),
    UserClaims(sub: userID, aud: "other", exp: now + 300),
    UserClaims(sub: userID, exp: now - 300),
    UserClaims(sub: userID, exp: now + 300, tokenType: "refreshToken"),
    UserClaims(sub: "invalid", exp: now + 300),
  ]
  for claims in invalid {
    let token = try verifier.sign(claims)
    #expect(
      try app.test.get("/me", headers: [("authorization", "Bearer \(token)")]).status
        == .unauthorized)
  }
  let other = try makeVerifier(key: JWTKey.generate(.EdDSA))
  let token = try other.sign(UserClaims(sub: userID, exp: now + 300))
  #expect(
    try app.test.get("/me", headers: [("authorization", "Bearer \(token)")]).status == .unauthorized
  )
}
