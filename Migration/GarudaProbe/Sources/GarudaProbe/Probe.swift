import Garuda

public struct UserClaims: Codable, Sendable {
  public var sub: String
  public var iss: String
  public var aud: String
  public var exp: Int64
  public var tokenType: String

  public init(
    sub: String, iss: String = "vinoguessr-api", aud: String = "vinoguessr-app",
    exp: Int64, tokenType: String = "token"
  ) {
    self.sub = sub
    self.iss = iss
    self.aud = aud
    self.exp = exp
    self.tokenType = tokenType
  }
}

public struct Profile: Codable, Sendable {
  public let userID: String
}

public let probeInfo = OpenAPIInfo(title: "VinoGuessr Garuda feasibility probe", version: "0.1.0")

public func makeVerifier(key: JWTKey) throws -> JWTKeys {
  try JWTKeys(
    [key],
    validation: JWTValidation(
      issuer: "vinoguessr-api", audience: "vinoguessr-app", leewaySeconds: 0,
      requireExpiration: true))
}

public func makeApplication(verifier: JWTKeys? = nil) -> Application {
  let app = Application()
  if let verifier {
    app.jwtVerifier { _ in verifier }
  }
  app.get("/health") { () -> String in "ok" }
    .operationID("getHealth")
  app.get("/me") { (jwt: JWT<UserClaims>) throws -> JSON<Profile> in
    guard jwt.claims.tokenType == "token", UUID(jwt.claims.sub) != nil else {
      throw HTTPError(.unauthorized, "invalid_token")
    }
    return JSON(Profile(userID: jwt.claims.sub))
  }
  .operationID("getMe")
  .response(.unauthorized, "A valid access token is required")
  app.openAPI(probeInfo)
  return app
}
