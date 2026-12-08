import Configuration
import Crypto
import Foundation
import Garuda
import GarudaPostgres
import GarudaRedis
import Logging
import Metrics
import OTel
import ServiceLifecycle
import Synchronization
import Tracing
import WebAuthn

private let observabilityBootstrapped = Mutex(false)

struct ManagedObservabilityService: Sendable {
  private let group: ServiceGroup
  private let task: Task<Void, any Error>

  init(service: any Service) {
    // ServiceGroup logs raw service errors; the shutdown boundary below logs only their types.
    let logger = Logger(label: "VinoGuessr.ObservabilityLifecycle") { _ in SwiftLogNoOpLogHandler()
    }
    var configuration = ServiceGroupConfiguration(
      services: [
        ServiceGroupConfiguration.ServiceConfiguration(
          service: service, serviceName: "observability")
      ],
      logger: logger)
    // Garuda's 8 s drain plus 1 s grace and 500 ms cancellation fit Cloud Run's 10 s window.
    configuration.maximumGracefulShutdownDuration = .seconds(1)
    // ServiceGroup deliberately terminates the process if the SDK also ignores cancellation.
    configuration.maximumCancellationDuration = .milliseconds(500)
    let group = ServiceGroup(configuration: configuration)
    self.group = group
    self.task = Task { try await group.run() }
  }

  func shutdown() async throws {
    // Direct cancellation skips the SDK's final metrics tick and flush.
    await group.triggerGracefulShutdown()
    try await task.value
  }
}

struct OTPSecretKeyConfigurationError: Error, CustomStringConvertible {
  var description: String { "OTP secret key must be valid Base64" }
}

func buildApplication(
  _ arguments: some AppArguments,
  cloudflareImagesClient: (any CloudflareImagesClientProtocol)? = nil,
  emailService: (any EmailServiceProtocol)? = nil, webAuthn: (any WebAuthnProtocol)? = nil
) async throws -> Application {
  let config = ConfigReader(providers: [EnvironmentVariablesProvider()])
  let database = try makeDatabase(arguments: arguments, config: config)
  let cache = try makeCache(arguments: arguments, config: config)
  let jwtConfiguration = try makeJWTConfiguration(config: config)
  let keys = try makeJWTKeys(
    encodedPrivateKey: config.requiredString(forKey: "eddsa.private.key"),
    configuration: jwtConfiguration
  )
  let auth = try AuthenticationService(
    database: database, cache: cache, jwtKeys: keys, jwtConfiguration: jwtConfiguration,
    webAuthn: webAuthn ?? LiveWebAuthn(manager: try makeWebAuth(config: config)),
    emailService: emailService
      ?? CloudflareEmailService(
        accountID: try config.requiredString(forKey: "cloudflare.account.id"),
        apiToken: try config.requiredString(forKey: "cloudflare.api.token")),
    otpSecretKey: try makeOTPSecretKey(config: config),
    rateLimit: try makeRateLimitConfig(arguments: arguments, config: config))
  let images =
    try cloudflareImagesClient
    ?? CloudflareImagesClient(
      accountID: config.requiredString(forKey: "cloudflare.account.id"),
      apiToken: config.requiredString(forKey: "cloudflare.api.token"))
  let observability: (any Service)? = try observabilityBootstrapped.withLock { bootstrapped in
    guard !bootstrapped else { return nil }
    let service = try OTel.bootstrap(
      configuration: makeOTelConfiguration(arguments: arguments, config: config))
    bootstrapped = true
    return service
  }
  var logger = Logger(label: "VinoGuessr")
  logger.logLevel = arguments.logLevel ?? .info
  let business = BusinessService(
    database: database, cache: cache, cloudflareImagesClient: images, logger: logger)
  let app = try makeApplication(
    authentication: auth, business: business,
    association: try makeAppleAppSiteAssociation(config: config),
    revision: config.string(forKey: "K_REVISION"))
  if let observability {
    app.state { _ in
      ManagedObservabilityService(service: observability)
    } shutdown: { state in
      do { try await state.shutdown() } catch is CancellationError {} catch {
        business.logger.critical(
          "Observability service failed",
          metadata: AppLogMetadata.make(eventName: "observability.failed", error: error))
      }
    }
  }
  app.tracing { _ in SanitizingTracer(base: InstrumentationSystem.tracer) }
  app.onResponse { completed in
    let dimensions = [
      ("http.route", completed.route ?? "unmatched"), ("http.request.method", completed.method),
      ("http.response.status_code", String(completed.status)),
    ]
    Counter(label: "http.server.request.count", dimensions: dimensions).increment()
    Timer(
      label: "http.server.request.duration", dimensions: dimensions, preferredDisplayUnit: .seconds
    ).recordNanoseconds(Int64(completed.microseconds) * 1000)
    business.logger.info(
      "Request completed",
      metadata: [
        "http.route": .string(completed.route ?? "unmatched"),
        "http.request.method": .string(completed.method),
        "http.response.status_code": .string(String(completed.status)),
      ])
  }
  app.onShardStop { _ in
    database.close()
    cache.close()
  }
  return app
}

func makeApplication(
  authentication: AuthenticationService, business: BusinessService,
  association: AppleAppSiteAssociation, revision: String? = nil
) throws -> Application {
  let app = Application()
  installRevisionHeader(on: app, revision: revision)
  app.use { _, response, next in
    do { try await next() } catch let error as AppError {
      try response.send(
        status: error.status,
        json: Components.Schemas.APIError(error: error.code, message: error.message))
    } catch let error as any ResponseError {
      try response.send(
        status: error.status,
        json: Components.Schemas.APIError(
          error: error.status == .contentTooLarge ? "payload_too_large" : "invalid_request",
          message: nil))
    } catch {
      try response.send(
        status: .badRequest, json: Components.Schemas.APIError(error: "bad_request", message: nil))
    }
  }
  authentication.installAuthentication(on: app)
  registerAuthenticationRoutes(app: app, service: authentication)
  registerBusinessRoutes(on: app, service: business, association: association)
  app.describeRoutes { operation in
    operation.response(.badRequest, "Bad request", json: Components.Schemas.APIError.self)
      .response(.notFound, "Not found", json: Components.Schemas.APIError.self)
      .response(.tooManyRequests, "Rate limit exceeded", json: Components.Schemas.APIError.self)
  }
  let document = Array(try generatedOpenAPI(app).utf8)
  app.get("/documents/openapi.json") { () in Bytes(document, contentType: "application/json") }
    .hidden()
  app.swaggerUI(path: "/documents", openAPIPath: "/documents/openapi.json")
  return app
}

let apiInfo = OpenAPIInfo(title: "VinoGuessr API", version: "1.0.0")

func makeOfflineApplication() throws -> Application {
  var pg = PostgresConfiguration(host: "127.0.0.1", user: "offline", password: "")
  pg.tls = .disable
  var redis = RedisConfiguration(host: "127.0.0.1")
  redis.tls = .disable
  let database = PostgresPool(pg)
  let cache = RedisPool(redis)
  let configuration = JWTConfiguration(issuer: "vinoguessr-api", audience: "vinoguessr-app")
  let auth = AuthenticationService(
    database: database, cache: cache, jwtKeys: try JWTKeys([JWTKey.generate(.EdDSA)]),
    jwtConfiguration: configuration,
    webAuthn: LiveWebAuthn(
      manager: WebAuthnManager(
        configuration: .init(
          relyingPartyID: "localhost", relyingPartyName: "Offline schema",
          relyingPartyOrigin: "http://localhost:8080"))),
    emailService: CloudflareEmailService(accountID: "", apiToken: ""),
    otpSecretKey: SymmetricKey(size: .bits256))
  let business = BusinessService(
    database: database, cache: cache,
    cloudflareImagesClient: CloudflareImagesClient(accountID: "", apiToken: ""),
    logger: Logger(label: "OpenAPI"))
  return try makeApplication(
    authentication: auth, business: business,
    association: .init(
      webcredentials: .init(apps: []), appclips: .init(apps: []), applinks: .init(details: [])))
}

func makeRateLimitConfig(arguments: some AppArguments, config: ConfigReader) throws
  -> AuthenticationRateLimit
{
  let result = AuthenticationRateLimit(
    durationSeconds: arguments.rateLimitDurationSeconds ?? config.int(
      forKey: "ratelimit.duration.seconds") ?? 60,
    ipAddressMaxCount: arguments.rateLimitIPAddressMaxCount ?? config.int(
      forKey: "ratelimit.ip.address.max.count") ?? 300,
    userTokenMaxCount: arguments.rateLimitUserTokenMaxCount ?? config.int(
      forKey: "ratelimit.user.token.max.count") ?? 300,
    authenticationEndpointMaxCount: arguments.rateLimitAuthenticationEndpointMaxCount ?? config.int(
      forKey: "ratelimit.authentication.endpoint.max.count") ?? 30)
  guard result.durationSeconds > 0, result.ipAddressMaxCount > 0, result.userTokenMaxCount > 0,
    result.authenticationEndpointMaxCount > 0
  else { throw AppError(status: .internalServerError, code: "invalid_rate_limit_configuration") }
  return result
}

func makeJWTConfiguration(config: ConfigReader) throws -> JWTConfiguration {
  try .init(
    issuer: config.requiredString(forKey: "jwt.issuer"),
    audience: config.requiredString(forKey: "jwt.audience"))
}

func makeDatabase(arguments: some AppArguments, config: ConfigReader, logger: Logger? = nil) throws
  -> PostgresPool
{
  let c = config.scoped(to: "postgres")
  guard let port = UInt16(exactly: c.int(forKey: "port") ?? 5432), port > 0 else {
    throw AppError(status: .internalServerError, code: "invalid_database_port")
  }
  var configuration = try PostgresConfiguration(
    host: c.requiredString(forKey: "hostname"), port: port, user: c.requiredString(forKey: "user"),
    password: c.requiredString(forKey: "password"), database: c.requiredString(forKey: "db"))
  configuration.tls = arguments.env == .production ? .require : .disable
  configuration.tracer = SafeDatabaseTracer()
  let maximum = config.int(forKey: "postgres.max.connections") ?? 8
  guard maximum > 0 else {
    throw AppError(status: .internalServerError, code: "invalid_database_pool_size")
  }
  return PostgresPool(configuration, maxConnections: maximum)
}
func makeCache(arguments: some AppArguments, config: ConfigReader) throws -> RedisPool {
  guard let port = UInt16(exactly: config.int(forKey: "valkey.port") ?? 6379), port > 0 else {
    throw AppError(status: .internalServerError, code: "invalid_cache_port")
  }
  var configuration = try RedisConfiguration(
    host: config.requiredString(forKey: "valkey.hostname"), port: port)
  configuration.tls = arguments.env == .production ? .require : .disable
  configuration.tracer = SafeDatabaseTracer()
  if arguments.env == .production {
    configuration.username = try config.requiredString(forKey: "valkey.username")
    configuration.password = try config.requiredString(forKey: "valkey.password")
  }
  let maximum = config.int(forKey: "valkey.max.connections") ?? 8
  guard maximum > 0 else {
    throw AppError(status: .internalServerError, code: "invalid_cache_pool_size")
  }
  return RedisPool(configuration, maxConnections: maximum)
}
func makeWebAuth(config: ConfigReader) throws -> WebAuthnManager {
  let c = config.scoped(to: "relying.party")
  return try .init(
    configuration: .init(
      relyingPartyID: c.requiredString(forKey: "id"),
      relyingPartyName: c.requiredString(forKey: "name"),
      relyingPartyOrigin: c.requiredString(forKey: "origin")))
}
func makeAppleAppSiteAssociation(config: ConfigReader) throws -> AppleAppSiteAssociation {
  try .init(
    webcredentials: .init(apps: [config.requiredString(forKey: "apple.app.id")]),
    appclips: .init(apps: []), applinks: .init(details: []))
}
func makeOTPSecretKey(config: ConfigReader) throws -> SymmetricKey {
  guard let data = Data(base64Encoded: try config.requiredString(forKey: "otp.secret.key")) else {
    throw OTPSecretKeyConfigurationError()
  }
  return SymmetricKey(data: data)
}

func makeJWTKeys(encodedPrivateKey: String, configuration: JWTConfiguration) throws -> JWTKeys {
  let bytes: Data
  if let standard = Data(base64Encoded: encodedPrivateKey) {
    bytes = standard
  } else {
    do {
      bytes = Data(try encodedPrivateKey.base64URLDecodedBytes())
    } catch {
      throw AppError(status: .internalServerError, code: "invalid_signing_key")
    }
  }
  return try makeJWTKeys(rawPrivateKey: bytes, configuration: configuration)
}

func makeJWTKeys(rawPrivateKey: Data, configuration: JWTConfiguration) throws -> JWTKeys {
  guard rawPrivateKey.count == 32 else {
    throw AppError(status: .internalServerError, code: "invalid_signing_key")
  }
  // Garuda imports private Ed25519 keys as PEM; RFC 8410 section 10.3 defines this PKCS#8 wrapper.
  let prefix: [UInt8] = [
    0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20,
  ]
  let encoded = Data(prefix + rawPrivateKey).base64EncodedString()
  let pem = "-----BEGIN PRIVATE KEY-----\n" + encoded + "\n-----END PRIVATE KEY-----\n"
  return try JWTKeys(
    [JWTKey.pem(pem, algorithm: .EdDSA)],
    validation: JWTValidation(
      issuer: configuration.issuer, audience: configuration.audience, leewaySeconds: 0,
      requireExpiration: true))
}
