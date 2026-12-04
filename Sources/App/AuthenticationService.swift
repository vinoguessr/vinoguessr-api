import Crypto
import Foundation
import Garuda
import GarudaPostgres
import GarudaRedis
import GarudaWire
import WebAuthn

struct EmailMessage: Codable, Sendable {
  var to: String
  var from: String
  var subject: String
  var text: String
}

protocol EmailServiceProtocol: Sendable {
  func send(_ email: EmailMessage) async throws
}

struct CloudflareEmailService: EmailServiceProtocol {
  let accountID: String
  let apiToken: String

  func send(_ email: EmailMessage) async throws {
    var client = Garuda.HTTPClient()
    client.timeout = .seconds(10)
    client.totalTimeout = .seconds(15)
    do {
      let response = try await client.post(
        "https://api.cloudflare.com/client/v4/accounts/\(accountID)/email/sending/send",
        body: try JSONCoder.encode(email), contentType: "application/json",
        headers: [("Authorization", "Bearer \(apiToken)")])
      struct Delivery: Decodable {
        let delivered: [String]
        let queued: [String]
      }
      struct Result: Decodable {
        let success: Bool
        let result: Delivery?
      }
      let result = try JSONCoder.decode(Result.self, from: response.body)
      guard (200..<300).contains(response.status),
        result.success, result.result != nil
      else { throw AppError(status: .badRequest, code: "email_send_failed") }
    } catch {
      throw AppError(status: .badRequest, code: "email_send_failed")
    }
  }
}

struct AuthenticatedUser: RequestExtractor, OpenAPIExtractorDescribing {
  let id: Foundation.UUID
  static func extract(from request: borrowing Request, parameter: inout Int) async throws -> Self {
    guard let user = request[context: AuthenticatedUserKey.self] else {
      throw AppError(status: .unauthorized, code: "unauthorized")
    }
    return Self(id: user)
  }
  static func describe(_ operation: OpenAPIOperation) {
    operation.security(.bearer(format: "JWT")).response(.unauthorized, "Unauthorized")
  }
}

struct AuthenticationClaims: Codable, Sendable {
  var tokenType: String
  var jti: String
  var iss: String
  var aud: [String]
  var iat: Double
  var sub: String
  var exp: Double

  enum CodingKeys: String, CodingKey { case tokenType, jti, iss, aud, iat, sub, exp }
}

extension AuthenticationClaims {
  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    tokenType = try values.decode(String.self, forKey: .tokenType)
    jti = try values.decode(String.self, forKey: .jti)
    iss = try values.decode(String.self, forKey: .iss)
    if let audience = try? values.decode(String.self, forKey: .aud) {
      aud = [audience]
    } else {
      aud = try values.decode([String].self, forKey: .aud)
    }
    iat = try values.decode(Double.self, forKey: .iat)
    sub = try values.decode(String.self, forKey: .sub)
    exp = try values.decode(Double.self, forKey: .exp)
  }
}

typealias AuthenticationTokens = Components.Schemas.UserToken

struct RefreshRequest: Codable, Sendable { var refreshToken: String }
struct EmailQuery: Codable, Sendable { var email: String }
struct EmailTokenRequest: Codable, Sendable {
  var challenge: String
  var email: String
  var otp: String
}
struct VerifyEmailRequest: Codable, Sendable {
  var email: String
  var otp: String
}
struct AttestationResponse: Codable, Sendable {
  var clientDataJSON: String
  var attestationObject: String
  var transports: [String]?
}
struct AssertionResponse: Codable, Sendable {
  var clientDataJSON: String
  var authenticatorData: String
  var signature: String
  var userHandle: String?
}
struct RegistrationRequest: Codable, Sendable {
  var challenge: String
  var id: String
  var rawId: String
  var type: String
  var response: AttestationResponse
}
struct AssertionRequest: Codable, Sendable {
  var challenge: String
  var id: String
  var rawId: String
  var type: String
  var authenticatorAttachment: String?
  var response: AssertionResponse
}

struct PasskeyBody<Value: Decodable & Sendable>: RequestExtractor, OpenAPIExtractorDescribing {
  let value: Value
  let bytes: Data
  static func extract(from request: borrowing Request, parameter: inout Int) async throws -> Self {
    try decode(Data(request.body))
  }
  static func read(from stream: RequestBody) async throws -> Self {
    if let length = stream.expectedLength, length > 262_144 {
      throw AppError(status: .contentTooLarge, code: "payload_too_large")
    }
    var bytes: [UInt8] = []
    while let chunk = try await stream.read(maxBytes: min(65_536, 262_145 - bytes.count)) {
      guard chunk.count <= 262_144 - bytes.count else {
        throw AppError(status: .contentTooLarge, code: "payload_too_large")
      }
      bytes.append(contentsOf: chunk)
    }
    return try decode(Data(bytes))
  }
  private static func decode(_ bytes: Data) throws -> Self {
    guard bytes.count <= 262_144 else {
      throw AppError(status: .contentTooLarge, code: "payload_too_large")
    }
    do {
      try rejectDuplicatePasskeyJSONProperties(bytes, maximumBytes: 262_144)
      return Self(value: try JSONDecoder().decode(Value.self, from: bytes), bytes: bytes)
    } catch {
      throw AppError(status: .badRequest, code: "invalid_request")
    }
  }
  static func describe(_ operation: OpenAPIOperation) {
    operation.requestBody(Value.self)
    operation.response(.badRequest, "Invalid request", json: Components.Schemas.APIError.self)
      .response(
        .contentTooLarge, "Passkey request exceeds 256 KiB", json: Components.Schemas.APIError.self)
  }
}

struct AuthenticationRateLimit: Sendable {
  var durationSeconds = 60
  var ipAddressMaxCount = 300
  var userTokenMaxCount = 300
  var authenticationEndpointMaxCount = 30
}

struct AuthenticationService: Sendable {
  let database: PostgresPool
  let cache: RedisPool
  let jwtKeys: JWTKeys
  let jwtConfiguration: JWTConfiguration
  let webAuthn: any WebAuthnProtocol
  let emailService: any EmailServiceProtocol
  let otpSecretKey: SymmetricKey
  var rateLimit = AuthenticationRateLimit()

  func installAuthentication(on app: Application) {
    app.use { request, _, next in
      do {
        if let authorization = request.header("authorization"),
          let separator = authorization.firstIndex(of: " "),
          authorization[..<separator].lowercased() == "bearer",
          let claims = try? await jwtKeys.verify(
            String(authorization[authorization.index(after: separator)...]),
            as: AuthenticationClaims.self),
          claims.tokenType == "token", claims.iss == jwtConfiguration.issuer,
          claims.aud.contains(jwtConfiguration.audience), claims.exp > Date().timeIntervalSince1970,
          let userID = Foundation.UUID(uuidString: claims.sub)
        {
          request[context: AuthenticatedUserKey.self] = userID
        }
        let address = request.header("CF-Connecting-IP") ?? request.remoteAddress
        let user = request[context: AuthenticatedUserKey.self]
        try await checkRateLimit(address: address, user: user, path: request.path)
      } catch let error as AppError {
        throw error
      } catch {
        throw AppError(status: .serviceUnavailable, code: "authentication_unavailable")
      }
      try await next()
    }
  }

  private func checkRateLimit(address: String, user: Foundation.UUID?, path: String) async throws {
    guard rateLimit.durationSeconds > 0, rateLimit.ipAddressMaxCount > 0,
      rateLimit.userTokenMaxCount > 0, rateLimit.authenticationEndpointMaxCount > 0
    else { throw AppError(status: .internalServerError, code: "invalid_rate_limit_configuration") }
    let window = Int(Date().timeIntervalSinceReferenceDate) / rateLimit.durationSeconds
    let authPaths: Set<String> = [
      "/user", "/challenge/registration", "/challenge/authentication", "/passkey",
      "/token/passkey", "/token/email", "/token/email/start", "/email/verify",
      "/email/verify/start",
      "/refreshToken", "/revokeToken",
    ]
    let identity = user?.uuidString ?? address
    let maximum = user == nil ? rateLimit.ipAddressMaxCount : rateLimit.userTokenMaxCount
    let script =
      "local n=redis.call('INCR',KEYS[1]); if n==1 then redis.call('EXPIRE',KEYS[1],ARGV[1]) end; return n"
    let ipCount = try await cache.send(
      "EVAL", script, 1, "AccessCount:\(address):\(window)", rateLimit.durationSeconds)
    let all =
      user == nil
      ? ipCount
      : try await cache.send(
        "EVAL", script, 1, "AccessCount:\(identity):\(window)", rateLimit.durationSeconds)
    guard let count = all.integer, count <= maximum else {
      throw AppError(status: .tooManyRequests, code: "rate_limited")
    }
    if authPaths.contains(path) {
      let userPaths: Set<String> = [
        "/challenge/registration", "/passkey", "/email/verify/start", "/email/verify",
      ]
      let endpointIdentity = userPaths.contains(path) ? identity : address
      let endpoint = try await cache.send(
        "EVAL", script, 1, "AccessCount:\(endpointIdentity):\(path):\(window)",
        rateLimit.durationSeconds)
      guard let count = endpoint.integer, count <= rateLimit.authenticationEndpointMaxCount else {
        throw AppError(status: .tooManyRequests, code: "rate_limited")
      }
    }
  }

  func issueTokens(userID: Foundation.UUID) throws -> AuthenticationTokens {
    let issued = Date().timeIntervalSince1970
    let accessExpiry = issued + 3_600
    let refreshExpiry = issued + 365 * 24 * 3_600
    func claims(_ type: String, expiry: Double) -> AuthenticationClaims {
      AuthenticationClaims(
        tokenType: type, jti: Foundation.UUID().uuidString, iss: jwtConfiguration.issuer,
        aud: [jwtConfiguration.audience], iat: issued, sub: userID.uuidString, exp: expiry)
    }
    return try AuthenticationTokens(
      userID: userID.uuidString, token: jwtKeys.sign(claims("token", expiry: accessExpiry)),
      tokenExpiredDate: accessExpiry - Date.timeIntervalBetween1970AndReferenceDate,
      refreshToken: jwtKeys.sign(claims("refreshToken", expiry: refreshExpiry)),
      refreshTokenExpiredDate: refreshExpiry - Date.timeIntervalBetween1970AndReferenceDate)
  }

  func createUser() async throws -> AuthenticationTokens {
    try await safe {
      let id = Foundation.UUID()
      try await database.execute("INSERT INTO users (id) VALUES ($1::uuid)", id.uuidString)
      return try issueTokens(userID: id)
    }
  }

  func refresh(_ token: String) async throws -> AuthenticationTokens {
    try await safe {
      let claims = try refreshClaims(token)
      guard let id = Foundation.UUID(uuidString: claims.sub) else {
        throw AppError(status: .unauthorized, code: "unauthorized")
      }
      let remaining = Int(ceil((claims.exp - Date().timeIntervalSince1970) * 1_000))
      guard remaining > 0,
        try await cache.set(
          "revoked_refresh_token:\(claims.jti)", "1", expireMilliseconds: remaining,
          condition: .ifAbsent)
      else { throw AppError(status: .unauthorized, code: "unauthorized") }
      return try issueTokens(userID: id)
    }
  }

  func revoke(_ token: String) async throws {
    try await safe {
      let claims = try refreshClaims(token)
      let remaining = Int(ceil((claims.exp - Date().timeIntervalSince1970) * 1_000))
      guard remaining > 0 else { throw AppError(status: .unauthorized, code: "unauthorized") }
      try await cache.set("revoked_refresh_token:\(claims.jti)", "1", expireMilliseconds: remaining)
    }
  }

  private func refreshClaims(_ token: String) throws -> AuthenticationClaims {
    do {
      let claims = try jwtKeys.verify(token, as: AuthenticationClaims.self)
      guard claims.tokenType == "refreshToken", claims.iss == jwtConfiguration.issuer,
        claims.aud.contains(jwtConfiguration.audience), claims.exp > Date().timeIntervalSince1970,
        Foundation.UUID(uuidString: claims.sub) != nil,
        Foundation.UUID(uuidString: claims.jti) != nil
      else { throw AppError(status: .unauthorized, code: "unauthorized") }
      return claims
    } catch { throw AppError(status: .unauthorized, code: "unauthorized") }
  }

  func challenge(userID: Foundation.UUID?) async throws -> String {
    try await safe {
      let challenge: [UInt8]
      if let id = userID {
        challenge =
          webAuthn.beginRegistration(
            user: .init(
              id: Array(id.uuidString.utf8), name: id.uuidString, displayName: id.uuidString),
            timeout: .seconds(300), attestation: .none, publicKeyCredentialParameters: .supported
          ).challenge
      } else {
        challenge =
          webAuthn.beginAuthentication(
            timeout: .seconds(60), allowCredentials: nil, userVerification: .preferred
          ).challenge
      }
      let record = Challenge(
        challenge: Data(challenge), userID: userID,
        purpose: userID == nil ? .authentication : .registration)
      try await cache.set(
        "challenge:\(Data(challenge).base64EncodedString())", Array(JSONEncoder().encode(record)),
        expireMilliseconds: 600_000)
      return challenge.base64URLEncodedStringValue()
    }
  }

  private func consumeChallenge(_ text: String, userID: Foundation.UUID?) async throws -> [UInt8] {
    let bytes = try text.base64URLDecodedBytes()
    let reply = try await cache.send("GETDEL", "challenge:\(Data(bytes).base64EncodedString())")
    guard let value = reply.bytes else {
      throw AppError(status: .badRequest, code: "challenge_verify_failed")
    }
    let challenge = try JSONDecoder().decode(Challenge.self, from: Data(value))
    guard challenge.challenge == Data(bytes), challenge.userID == userID,
      challenge.purpose == (userID == nil ? .authentication : .registration)
    else { throw AppError(status: .badRequest, code: "challenge_verify_failed") }
    return bytes
  }

  func registerPasskey(_ body: PasskeyBody<RegistrationRequest>, userID: Foundation.UUID)
    async throws
  {
    try await safe {
      let request: RegistrationCredential
      do { request = try JSONDecoder().decode(RegistrationCredential.self, from: body.bytes) } catch
      { throw AppError(status: .badRequest, code: "registration_decode_failed") }
      let challenge = try await consumeChallenge(body.value.challenge, userID: userID)
      let credential: Credential
      do {
        credential = try await webAuthn.finishRegistration(
          challenge: challenge, credentialCreationData: request, requireUserVerification: false,
          supportedPublicKeyAlgorithms: .supported, pemRootCertificatesByFormat: [:],
          confirmCredentialIDNotRegisteredYet: { id in
            let exists = try await database.first(
              Int.self, "SELECT 1 FROM passkey_credentials WHERE id=$1", id)
            guard exists == nil else { throw RegistrationFailure.duplicateCredential }
            return true
          })
      } catch RegistrationFailure.duplicateCredential {
        throw AppError(status: .badRequest, code: "credential_already_exists")
      } catch {
        throw AppError(status: .badRequest, code: "registration_validate_failed")
      }
      do {
        try await database.transaction { transaction in
          try await transaction.execute(
            "INSERT INTO passkey_credentials (id,user_id,public_key) VALUES ($1,$2::uuid,$3::bytea)",
            request.id.asString(), userID.uuidString, AuthBytes(value: credential.publicKey))
          try await transaction.execute(
            "INSERT INTO passkey_credential_sign_counts (id,passkey_credential_id,sign_count) VALUES ($1::uuid,$2,$3)",
            Foundation.UUID().uuidString, request.id.asString(), Int64(credential.signCount))
        }
      } catch let error as PostgresClientError {
        if case .postgres(.server(let fields)) = error,
          fields.code == "23505", fields.constraint == "passkey_credentials_pk"
        {
          throw AppError(status: .badRequest, code: "credential_already_exists")
        }
        throw AppError(status: .badRequest, code: "persist_failed")
      } catch { throw AppError(status: .badRequest, code: "persist_failed") }
    }
  }

  func authenticatePasskey(_ body: PasskeyBody<AssertionRequest>) async throws
    -> AuthenticationTokens
  {
    try await safe {
      let request = try JSONDecoder().decode(AuthenticationCredential.self, from: body.bytes)
      let challenge = try await consumeChallenge(body.value.challenge, userID: nil)
      struct Stored: Decodable {
        let userID: String
        let publicKey: [UInt8]
      }
      let id = try await database.transaction { transaction -> Foundation.UUID in
        guard
          let stored = try await transaction.first(
            Stored.self,
            "SELECT user_id::text AS \"userID\",public_key AS \"publicKey\" FROM passkey_credentials WHERE id=$1 FOR UPDATE",
            request.id.asString()), let userID = Foundation.UUID(uuidString: stored.userID),
          PasskeyInputValidation.userHandle(request.response.userHandle, belongsTo: userID)
        else { throw AppError(status: .badRequest, code: "invalid_request") }
        let counter = try await transaction.first(
          Int64.self,
          "SELECT sign_count FROM passkey_credential_sign_counts WHERE passkey_credential_id=$1 ORDER BY sign_count DESC,id DESC LIMIT 1",
          request.id.asString())
        guard let counter, let current = UInt32(exactly: counter) else {
          throw AppError(status: .badRequest, code: "invalid_request")
        }
        let verified = try webAuthn.finishAuthentication(
          credential: request, expectedChallenge: challenge, credentialPublicKey: stored.publicKey,
          credentialCurrentSignCount: current, requireUserVerification: false)
        try await transaction.execute(
          "INSERT INTO passkey_credential_sign_counts (id,passkey_credential_id,sign_count) VALUES ($1::uuid,$2,$3)",
          Foundation.UUID().uuidString, verified.credentialID.asString(),
          Int64(verified.newSignCount))
        return userID
      }
      return try issueTokens(userID: id)
    }
  }

  func sendLoginEmail(_ text: String) async throws -> String {
    try await safe {
      guard let email = validatedEmail(text) else {
        throw AppError(status: .badRequest, code: "invalid_request")
      }
      guard
        try await database.first(Int.self, "SELECT 1 FROM user_email WHERE email=$1", email) != nil
      else {
        return ""
      }
      let challenge = [UInt8].random(count: 32)
      let password = OTPGenerator().generate(length: 6)
      let record = OTPEmailAuthentication(
        challenge: Data(challenge), email: email,
        hashedPassword: Data(
          HMAC<SHA256>.authenticationCode(for: Data(password.utf8), using: otpSecretKey)))
      let key = "OTPEmailAuthentication:\(Data(challenge).base64EncodedString())"
      try await cache.set(key, Array(JSONEncoder().encode(record)), expireMilliseconds: 60_000)
      try await emailService.send(
        EmailMessage(
          to: email, from: "support@vinoguessr.com", subject: "Confirm your email", text: password))
      return Data(challenge).base64EncodedString()
    }
  }

  func authenticateEmail(_ body: EmailTokenRequest) async throws -> AuthenticationTokens {
    try await safe {
      guard let email = validatedEmail(body.email) else {
        throw AppError(status: .badRequest, code: "invalid_request")
      }
      let challenge: [UInt8]
      if let decoded = Data(base64Encoded: body.challenge) {
        challenge = Array(decoded)
      } else {
        challenge = try body.challenge.base64URLDecodedBytes()
      }
      let reply = try await cache.send(
        "GETDEL", "OTPEmailAuthentication:\(Data(challenge).base64EncodedString())")
      guard let bytes = reply.bytes else {
        throw AppError(status: .badRequest, code: "invalid_request")
      }
      let record = try JSONDecoder().decode(OTPEmailAuthentication.self, from: Data(bytes))
      guard record.email == email, record.challenge == Data(challenge) else {
        throw AppError(status: .badRequest, code: "invalid_request")
      }
      guard
        HMAC<SHA256>.isValidAuthenticationCode(
          record.hashedPassword, authenticating: Data(body.otp.utf8), using: otpSecretKey)
      else {
        throw AppError(status: .unauthorized, code: "unauthorized")
      }
      guard
        let text = try await database.first(
          String.self, "SELECT user_id::text FROM user_email WHERE email=$1", email),
        let id = Foundation.UUID(uuidString: text)
      else { throw AppError(status: .notFound, code: "not_found") }
      return try issueTokens(userID: id)
    }
  }

  func sendVerificationEmail(_ text: String, userID: Foundation.UUID) async throws {
    try await safe {
      guard let email = validatedEmail(text) else {
        throw AppError(status: .badRequest, code: "invalid_request")
      }
      let password = OTPGenerator().generate(length: 6)
      let record = OTPEmailRegistration(
        hashedPassword: Data(
          HMAC<SHA256>.authenticationCode(for: Data(password.utf8), using: otpSecretKey)),
        userID: userID, email: email)
      try await cache.set(
        "OTPEmailRegistration:\(userID.uuidString)", Array(JSONEncoder().encode(record)),
        expireMilliseconds: 60_000)
      try await emailService.send(
        EmailMessage(
          to: email, from: "support@vinoguessr.com", subject: "Confirm your email", text: password))
    }
  }

  func verifyEmail(_ body: VerifyEmailRequest, userID: Foundation.UUID) async throws {
    try await safe {
      guard let email = validatedEmail(body.email) else {
        throw AppError(status: .badRequest, code: "invalid_request")
      }
      let reply = try await cache.send("GETDEL", "OTPEmailRegistration:\(userID.uuidString)")
      guard let bytes = reply.bytes else {
        throw AppError(status: .badRequest, code: "invalid_request")
      }
      let record = try JSONDecoder().decode(OTPEmailRegistration.self, from: Data(bytes))
      guard record.userID == userID, record.email == email else {
        throw AppError(status: .badRequest, code: "invalid_request")
      }
      guard
        HMAC<SHA256>.isValidAuthenticationCode(
          record.hashedPassword, authenticating: Data(body.otp.utf8), using: otpSecretKey)
      else {
        throw AppError(status: .unauthorized, code: "unauthorized")
      }
      try await database.execute(
        "INSERT INTO user_email (user_id,email) VALUES ($1::uuid,$2) ON CONFLICT (user_id,email) DO NOTHING",
        userID.uuidString, email)
      try await cache.del("user:\(userID.uuidString)")
    }
  }

  private func safe<Value>(_ action: () async throws -> Value) async throws -> Value {
    do { return try await action() } catch let error as AppError { throw error } catch {
      throw AppError(status: .badRequest, code: "invalid_request")
    }
  }
}

private enum RegistrationFailure: Error { case duplicateCredential }

private struct AuthBytes: PostgresBindable {
  let value: [UInt8]
  var postgresValue: PostgresValue { .binary(value, type: PostgresType.bytea) }
}

func registerAuthenticationRoutes(app: Application, service: AuthenticationService) {
  app.describeRoutes { operation in
    if ["/token/email/start", "/token/email", "/refreshToken", "/revokeToken"].contains(
      operation.pattern)
    {
      operation.response(.unauthorized, "Unauthorized", json: Components.Schemas.APIError.self)
    }
  }
  app.post("/user") { () async throws -> JSON<AuthenticationTokens> in
    JSON(try await service.createUser())
  }.operationID("createUser")
  app.post("/refreshToken") {
    (body: Body<RefreshRequest>) async throws -> JSON<AuthenticationTokens> in
    JSON(try await service.refresh(body.value.refreshToken))
  }.operationID("refreshToken")
  app.post("/revokeToken") { (body: Body<RefreshRequest>) async throws -> HTTPStatus in
    try await service.revoke(body.value.refreshToken)
    return .ok
  }.operationID("revokeToken").response(.ok, "Success")
  app.post("/challenge/authentication") { () async throws -> JSON<String> in
    JSON(try await service.challenge(userID: nil))
  }.operationID("createAuthenticationChallenge")
  app.post("/challenge/registration") { (user: AuthenticatedUser) async throws -> JSON<String> in
    JSON(try await service.challenge(userID: user.id))
  }.operationID("createRegistrationChallenge")
  let registration = app.onStreamingBody(.post, "/passkey") { request, response, stream in
    let body = try await PasskeyBody<RegistrationRequest>.read(from: stream)
    guard let userID = request[context: AuthenticatedUserKey.self] else {
      throw AppError(status: .unauthorized, code: "unauthorized")
    }
    try await service.registerPasskey(body, userID: userID)
    response.send(status: .ok)
  }.operationID("addPasskey").response(.ok, "Success")
  PasskeyBody<RegistrationRequest>.describe(registration)
  AuthenticatedUser.describe(registration)
  let authentication = app.onStreamingBody(.post, "/token/passkey") { _, response, stream in
    let body = try await PasskeyBody<AssertionRequest>.read(from: stream)
    try response.send(json: try await service.authenticatePasskey(body))
  }.operationID("createTokenFromPasskey")
    .response(.ok, "Success", json: AuthenticationTokens.self)
  PasskeyBody<AssertionRequest>.describe(authentication)
  app.post("/token/email/start") { (query: Query<EmailQuery>) async throws -> JSON<String> in
    JSON(try await service.sendLoginEmail(query.value.email))
  }.operationID("sendEmailForToken")
  app.post("/token/email") {
    (body: Body<EmailTokenRequest>) async throws -> JSON<AuthenticationTokens> in
    JSON(try await service.authenticateEmail(body.value))
  }.operationID("createTokenFromEmail")
  app.post("/email/verify/start") {
    (user: AuthenticatedUser, query: Query<EmailQuery>) async throws -> HTTPStatus in
    try await service.sendVerificationEmail(query.value.email, userID: user.id)
    return .ok
  }.operationID("sendConfirmEmail").response(.ok, "Success")
  app.post("/email/verify") {
    (user: AuthenticatedUser, body: Body<VerifyEmailRequest>) async throws -> HTTPStatus in
    try await service.verifyEmail(body.value, userID: user.id)
    return .ok
  }.operationID("confirmEmail").response(.ok, "Success")
}
