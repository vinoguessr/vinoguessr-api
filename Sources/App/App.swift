public import ArgumentParser
import Configuration
import Garuda
public import Logging

@main
struct AppCommand: AsyncParsableCommand, AppArguments {
  @Option(name: .shortAndLong) var hostname: String = "0.0.0.0"
  @Option(name: .shortAndLong) var port: Int = 8080
  @Option(name: .shortAndLong) var logLevel: Logger.Level?
  @Option(name: .shortAndLong) var env: EnvironmentLevel = .develop
  @Option(name: .long) var threads: Int = 2
  @Option(name: .long) var rateLimitDurationSeconds: Int?
  @Option(name: .long) var rateLimitIPAddressMaxCount: Int?
  @Option(name: .long) var rateLimitUserTokenMaxCount: Int?
  @Option(name: .long) var rateLimitAuthenticationEndpointMaxCount: Int?
  @Flag(name: .long) var openapi = false

  func run() async throws {
    if openapi {
      let app = try makeOfflineApplication()
      print(try generatedOpenAPI(app))
      return
    }
    guard threads > 0, (1...65535).contains(port) else {
      throw ValidationError("threads and port must be positive, and port must be at most 65535")
    }
    let app = try await buildApplication(self)
    app.run(config: makeServerConfig(arguments: self, threads: threads))
  }
}
protocol AppArguments: Sendable {
  var hostname: String { get }
  var port: Int { get }
  var logLevel: Logger.Level? { get }
  var env: EnvironmentLevel { get }
  var rateLimitDurationSeconds: Int? { get }
  var rateLimitIPAddressMaxCount: Int? { get }
  var rateLimitUserTokenMaxCount: Int? { get }
  var rateLimitAuthenticationEndpointMaxCount: Int? { get }
}
extension Logger.Level: @retroactive ExpressibleByArgument {}
enum EnvironmentLevel: String, ExpressibleByArgument, Sendable {
  case develop
  case production
}

func makeServerConfig(arguments: some AppArguments, threads: Int = 2) -> ServerConfig {
  var config = ServerConfig()
  config.host = arguments.hostname
  config.port = arguments.port
  config.shards = 0
  config.threads = threads
  config.gracefulShutdown = .seconds(8)
  config.healthCheckPath = "/health"
  config.staticDirectories = [(prefix: "/documents", directory: "public/documents")]
  if arguments.env == .develop {
    config.staticDirectories.append((prefix: "/", directory: "playground"))
  }
  config.staticIndex = true
  config.logJSON = true
  config.accessLog = false
  return config
}
