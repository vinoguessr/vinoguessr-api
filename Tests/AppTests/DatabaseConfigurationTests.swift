import Configuration
import GarudaPostgres
import Testing

@testable import App

struct DatabaseConfigurationTests {
  @Test(arguments: [EnvironmentLevel.develop, .production])
  func databaseTLSMatchesEnvironment(_ environment: EnvironmentLevel) throws {
    var arguments = TestArguments()
    arguments.env = environment
    let database = try makeDatabase(
      arguments: arguments,
      config: ConfigReader(providers: [
        InMemoryProvider(values: [
          "postgres.hostname": "localhost", "postgres.user": "test_user",
          "postgres.password": "test_password", "postgres.db": "test_database",
        ])
      ]))
    #expect(database.configuration.tls == (environment == .production ? .require : .disable))
    database.close()
  }
}
