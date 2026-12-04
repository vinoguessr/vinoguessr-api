import Crypto
import Foundation
import Garuda
import GarudaPostgres
import GarudaRedis
import GarudaTesting
import Synchronization
import Testing
import WebAuthn

@testable import App

private actor CapturedEmail: EmailServiceProtocol {
  private var messages: [EmailMessage] = []
  func send(_ message: EmailMessage) async throws { messages.append(message) }
  func latest() -> EmailMessage? { messages.last }
}

private func authenticationService(
  email: any EmailServiceProtocol = CapturedEmail(), keys: JWTKeys? = nil
) throws -> AuthenticationService {
  let env = ProcessInfo.processInfo.environment
  var database = PostgresConfiguration(
    host: env["POSTGRES_HOSTNAME"] ?? "127.0.0.1",
    port: UInt16(env["POSTGRES_PORT"] ?? (env["POSTGRES_HOSTNAME"] == nil ? "55432" : "5432"))
      ?? 55432,
    user: env["POSTGRES_USER"] ?? "garuda_probe",
    password: env["POSTGRES_PASSWORD"] ?? "probe_test_only",
    database: env["POSTGRES_DB"] ?? "garuda_probe")
  database.tls = .disable
  var cache = RedisConfiguration(
    host: env["VALKEY_HOSTNAME"] ?? "127.0.0.1",
    port: UInt16(env["VALKEY_PORT"] ?? (env["VALKEY_HOSTNAME"] == nil ? "56379" : "6379")) ?? 56379)
  cache.tls = .disable
  let jwtKeys =
    try keys
    ?? JWTKeys(
      [JWTKey.generate(.EdDSA)],
      validation: JWTValidation(
        issuer: "vinoguessr-api", audience: "vinoguessr-app", leewaySeconds: 0,
        requireExpiration: true))
  return AuthenticationService(
    database: PostgresPool(database), cache: RedisPool(cache), jwtKeys: jwtKeys,
    jwtConfiguration: JWTConfiguration(issuer: "vinoguessr-api", audience: "vinoguessr-app"),
    webAuthn: LiveWebAuthn(
      manager: WebAuthnManager(
        configuration: .init(
          relyingPartyID: "localhost", relyingPartyName: "Synthetic tests",
          relyingPartyOrigin: "http://localhost:8080"))),
    emailService: email, otpSecretKey: SymmetricKey(size: .bits256))
}

private func authApplication(_ service: AuthenticationService) -> Application {
  let app = Application()
  service.installAuthentication(on: app)
  registerAuthenticationRoutes(app: app, service: service)
  return app
}

private func isolatedAddress() -> String {
  let hex = Foundation.UUID().uuidString.replacingOccurrences(of: "-", with: "")
  return "2001:db8:"
    + stride(from: 0, to: 24, by: 4).map { offset in
      let start = hex.index(hex.startIndex, offsetBy: offset)
      return String(hex[start..<hex.index(start, offsetBy: 4)])
    }.joined(separator: ":")
}

@Test func accessAndRefreshTokensHaveSeparatePurposesAndStrictClaims() throws {
  let service = try authenticationService()
  let tokens = try service.issueTokens(userID: Foundation.UUID())
  let access = try service.jwtKeys.verify(tokens.token, as: AuthenticationClaims.self)
  let refresh = try service.jwtKeys.verify(tokens.refreshToken, as: AuthenticationClaims.self)
  #expect(access.tokenType == "token")
  #expect(refresh.tokenType == "refreshToken")
  #expect(access.sub == refresh.sub)
  #expect(access.jti != refresh.jti)
  #expect(access.exp - access.iat == 3_600)
  #expect(refresh.exp - refresh.iat == 365 * 24 * 3_600)
  #expect(
    abs(tokens.tokenExpiredDate - (access.exp - Date.timeIntervalBetween1970AndReferenceDate))
      < 0.001)
}

@Test func concurrentRefreshAcrossIndependentApplicationsHasOneWinner() async throws {
  let service = try authenticationService()
  let other = try authenticationService(keys: service.jwtKeys)
  let tokens = try service.issueTokens(userID: Foundation.UUID())
  let first = authApplication(service).test
  let second = authApplication(other).test
  let address = isolatedAddress()
  let statuses = try await withThrowingTaskGroup(of: Int.self) { group in
    for client in [first, second] {
      group.addTask {
        try client.post(
          "/refreshToken", json: RefreshRequest(refreshToken: tokens.refreshToken),
          headers: [("CF-Connecting-IP", address)]
        ).status.code
      }
    }
    var results: [Int] = []
    for try await status in group { results.append(status) }
    return results.sorted()
  }
  #expect(statuses == [200, 401])
  #expect(
    try first.post(
      "/refreshToken", json: RefreshRequest(refreshToken: tokens.token),
      headers: [("CF-Connecting-IP", address)]
    ).status == .unauthorized)
}

@Test func legacyScalarAudienceTokensContinueToAuthenticateAndRefresh() throws {
  struct LegacyClaims: Encodable {
    let tokenType: String
    let jti: String
    let iss = "vinoguessr-api"
    let aud = "vinoguessr-app"
    let iat: Double
    let sub: String
    let exp: Double
  }
  let service = try authenticationService()
  let id = Foundation.UUID().uuidString
  let now = Date().timeIntervalSince1970
  let access = try service.jwtKeys.sign(
    LegacyClaims(
      tokenType: "token", jti: Foundation.UUID().uuidString, iat: now, sub: id, exp: now + 300))
  let refresh = try service.jwtKeys.sign(
    LegacyClaims(
      tokenType: "refreshToken", jti: Foundation.UUID().uuidString, iat: now, sub: id,
      exp: now + 300))
  let client = authApplication(service).test
  #expect(
    try client.post(
      "/challenge/registration",
      headers: [
        ("CF-Connecting-IP", isolatedAddress()), ("Authorization", "Bearer \(access)"),
      ]
    ).status == .ok)
  #expect(
    try client.post(
      "/refreshToken", json: RefreshRequest(refreshToken: refresh),
      headers: [("CF-Connecting-IP", isolatedAddress())]
    ).status == .ok)
}

@Test func publicChallengeRateLimitCannotBeResetByChangingAccessToken() throws {
  var service = try authenticationService()
  service.rateLimit.authenticationEndpointMaxCount = 1
  let first = try service.issueTokens(userID: Foundation.UUID())
  let second = try service.issueTokens(userID: Foundation.UUID())
  let client = authApplication(service).test
  let address = isolatedAddress()
  #expect(
    try client.post(
      "/challenge/authentication",
      headers: [
        ("CF-Connecting-IP", address), ("Authorization", "Bearer \(first.token)"),
      ]
    ).status == .ok)
  #expect(
    try client.post(
      "/challenge/authentication",
      headers: [
        ("CF-Connecting-IP", address), ("Authorization", "Bearer \(second.token)"),
      ]
    ).status == .tooManyRequests)
}

@Test func bearerSchemeIsCaseInsensitiveAndRefreshTokensCannotAuthorize() throws {
  let service = try authenticationService()
  let tokens = try service.issueTokens(userID: Foundation.UUID())
  let client = authApplication(service).test
  for scheme in ["Bearer", "bearer", "BEARER"] {
    #expect(
      try client.post(
        "/challenge/registration",
        headers: [
          ("CF-Connecting-IP", isolatedAddress()), ("Authorization", "\(scheme) \(tokens.token)"),
        ]
      ).status == .ok)
  }
  #expect(
    try client.post(
      "/challenge/registration",
      headers: [
        ("CF-Connecting-IP", isolatedAddress()), ("Authorization", "Bearer \(tokens.refreshToken)"),
      ]
    ).status == .unauthorized)
}

@Test func passkeyBodyRejectsDuplicatePropertiesAndOversizeBeforeDecoding() throws {
  let service = try authenticationService()
  let client = authApplication(service).test
  let duplicate = #"{"challenge":"a","\u0063hallenge":"b"}"#
  #expect(
    try client.post(
      "/token/passkey", body: duplicate,
      headers: [("CF-Connecting-IP", isolatedAddress()), ("Content-Type", "application/json")]
    ).status == .badRequest)
  let oversized = String(repeating: "x", count: 262_145)
  #expect(
    try client.post(
      "/token/passkey", body: oversized,
      headers: [("CF-Connecting-IP", isolatedAddress()), ("Content-Type", "application/json")]
    ).status == .contentTooLarge)
  let raw =
    "POST /token/passkey HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\nCF-Connecting-IP: \(isolatedAddress())\r\n\r\n40001\r\n"
    + String(repeating: " ", count: 262_145) + "\r\n0\r\n\r\n"
  let response = try client.send(raw: Array(raw.utf8))
  #expect(response.status == .contentTooLarge)
  #expect(try response.json(Components.Schemas.APIError.self).error == "payload_too_large")
}

@Test func emailLoginAcceptsStandardBase64AndConsumesOTPOnce() throws {
  let service = try authenticationService()
  let userID = Foundation.UUID()
  let email = "\(userID.uuidString.lowercased())@example.invalid"
  let challenge: [UInt8] = [251, 255, 255, 254]
  let encoded = Data(challenge).base64EncodedString()
  #expect(encoded.contains("+") || encoded.contains("/"))
  #expect(encoded.hasSuffix("="))
  let record = OTPEmailAuthentication(
    challenge: Data(challenge), email: email,
    hashedPassword: Data(
      HMAC<SHA256>.authenticationCode(
        for: Data("ABC123".utf8), using: service.otpSecretKey)))
  let app = authApplication(service)
  app.get("/fixture") { () async throws -> HTTPStatus in
    try await service.database.execute(
      "INSERT INTO users (id) VALUES ($1::uuid)", userID.uuidString)
    try await service.database.execute(
      "INSERT INTO user_email (user_id,email) VALUES ($1::uuid,$2)", userID.uuidString, email)
    try await service.cache.set(
      "OTPEmailAuthentication:\(encoded)", Array(JSONEncoder().encode(record)),
      expireMilliseconds: 60_000)
    return .ok
  }
  let client = app.test
  #expect(
    try client.get("/fixture", headers: [("CF-Connecting-IP", isolatedAddress())]).status == .ok)
  let body = EmailTokenRequest(challenge: encoded, email: email, otp: "ABC123")
  #expect(
    try client.post(
      "/token/email", json: body,
      headers: [("CF-Connecting-IP", isolatedAddress())]
    ).status == .ok)
  #expect(
    try client.post(
      "/token/email", json: body,
      headers: [("CF-Connecting-IP", isolatedAddress())]
    ).status == .badRequest)
}
