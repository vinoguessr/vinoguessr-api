import Foundation
import Garuda
import GarudaTesting
import Testing

@testable import App

struct StaticFileTests {
  @Test(arguments: [EnvironmentLevel.develop, .production])
  func playgroundIsDevelopmentOnly(_ env: EnvironmentLevel) throws {
    var arguments = TestArguments()
    arguments.env = env
    let client = Application().testClient(configuration: makeServerConfig(arguments: arguments))
    for path in ["/", "/index.html", "/app.js", "/styles.css"] {
      #expect(try client.get(path).status == (env == .develop ? .ok : .notFound))
    }
    #expect(try client.get("/documents/").status == .ok)
  }
}
