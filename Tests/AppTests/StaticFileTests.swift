import Foundation
import Garuda
import GarudaTesting
import Testing

@testable import App

struct StaticFileTests {
  @Test func routedResponsesIdentifyTheServingRevisionBeforeTrafficPromotion() throws {
    let app = Application()
    installRevisionHeader(on: app, revision: "synthetic-candidate-001")
    app.get("/me") { () -> HTTPStatus in .unauthorized }
    app.get("/users") { () -> HTTPStatus in .ok }
    app.post("/challenge/authentication") { () -> HTTPStatus in .ok }
    let client = app.testClient(configuration: makeServerConfig(arguments: TestArguments()))
    for (method, path, status) in [
      ("GET", "/me", HTTPStatus.unauthorized), ("GET", "/users", .ok),
      ("POST", "/challenge/authentication", .ok),
    ] {
      let response = try client.request(
        method, path, headers: [("x-vinoguessr-revision", "client-spoof")])
      #expect(response.status == status)
      #expect(response.header("x-vinoguessr-revision") == "synthetic-candidate-001")
    }
  }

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
