import Configuration
import Crypto
import Foundation
import Garuda
import GarudaPostgres
import GarudaRedis
import GarudaTesting
import InMemoryTracing
import Logging
import Testing

@testable import App

private func createTestUser(_ client: TestClient) throws -> Components.Schemas.UserToken {
  let result = try client.post("/user", headers: [("CF-Connecting-IP", UUID().uuidString)])
  #expect(result.status == .ok)
  return try JSONDecoder().decode(Components.Schemas.UserToken.self, from: Data(result.body))
}
private func authenticatedHeaders(_ user: Components.Schemas.UserToken) -> [(String, String)] {
  [("authorization", "Bearer \(user.token)"), ("CF-Connecting-IP", user.userID)]
}
private func eventBody(capacity: Int32? = nil) -> Components.Schemas.CreateEventRequest {
  let now = Date().timeIntervalSinceReferenceDate
  return .init(
    title: "Synthetic tasting", body: "Integration test", venueName: "Test venue",
    venueAddress: .init(addressLine1: "Test address", countryCode: "JP"),
    eventPeriod: .init(startsAt: now - 600, endsAt: now + 600), capacity: capacity,
    visibility: .public, publishedAt: now)
}
private func postTestEvent(
  _ client: TestClient, user: Components.Schemas.UserToken,
  body: Components.Schemas.CreateEventRequest = eventBody()
) throws -> Components.Schemas.Event {
  let response = try client.post("/events", json: body, headers: authenticatedHeaders(user))
  #expect(response.status == .ok)
  return try JSONDecoder().decode(Components.Schemas.Event.self, from: Data(response.body))
}

@Suite(.serialized)
struct BusinessIntegrationTests {
  @Test func eventAuthorizationAnswerVisibilityAndCancellationUseTrustedSessions() async throws {
    let app = try await buildApplication(
      TestArguments(rateLimitIPAddressMaxCount: 1000, rateLimitUserTokenMaxCount: 1000))
    let client: TestClient = app.test
    let owner = try createTestUser(client)
    let participant = try createTestUser(client)
    let stranger = try createTestUser(client)
    let event = try postTestEvent(client, user: owner)
    let otherEvent = try postTestEvent(client, user: owner)
    let request = Components.Schemas.CreateEventQuestionRequest(questionNumber: 1)
    let created = try client.post(
      "/events/\(event.id)/questions", json: request, headers: authenticatedHeaders(owner))
    #expect(created.status == .ok)
    let question = try JSONDecoder().decode(
      Components.Schemas.EventQuestion.self, from: Data(created.body))
    #expect(
      try client.post(
        "/events/\(event.id)/questions", json: request, headers: authenticatedHeaders(stranger)
      ).status == .notFound)
    let answer = Components.Schemas.CreateEventQuestionCorrectAnswerRequest(wineVarietyIDs: [])
    let correct = "/events/\(event.id)/questions/\(question.id)/correct_answer"
    #expect(
      try client.post(correct, json: answer, headers: authenticatedHeaders(owner)).status == .ok)
    #expect(try client.get(correct, headers: authenticatedHeaders(participant)).status == .notFound)
    let response = Components.Schemas.CreateEventQuestionResponseRequest(
      note: "synthetic", wineVarietyIDs: [])
    let responses = "/events/\(event.id)/questions/\(question.id)/responses"
    #expect(
      try client.post(responses, json: response, headers: authenticatedHeaders(participant)).status
        == .notFound)
    #expect(
      try client.post(
        "/events/\(event.id)/participants", headers: authenticatedHeaders(participant)
      ).status == .ok)
    #expect(
      try client.post(responses, json: response, headers: authenticatedHeaders(participant)).status
        == .ok)
    #expect(
      try client.get(responses + "/me", headers: authenticatedHeaders(participant)).status == .ok)
    #expect(
      try client.get(responses + "/me", headers: authenticatedHeaders(stranger)).status == .notFound
    )
    #expect(
      try client.get(responses, headers: authenticatedHeaders(participant)).status == .notFound)
    #expect(
      try client.get(
        "/events/\(otherEvent.id)/questions/\(question.id)/correct_answer",
        headers: authenticatedHeaders(owner)
      ).status == .notFound)
    #expect(
      try client.post(
        "/events/\(otherEvent.id)/questions/\(question.id)/responses", json: response,
        headers: authenticatedHeaders(owner)
      ).status == .notFound)
    #expect(
      try client.put(
        "/events/\(event.id)/participants/me",
        json: Components.Schemas.UpdateEventParticipantRequest(status: .canceled),
        headers: authenticatedHeaders(participant)
      ).status == .ok)
    #expect(
      try client.put(responses + "/me", json: response, headers: authenticatedHeaders(participant))
        .status == .notFound)
    var published = eventBody()
    published.answersPublishedAt = Date().timeIntervalSinceReferenceDate - 1
    #expect(
      try client.put("/events/\(event.id)", json: published, headers: authenticatedHeaders(owner))
        .status == .ok)
    #expect(try client.get(correct, headers: authenticatedHeaders(stranger)).status == .ok)
  }

  @Test func concurrentRegistrationsRespectCapacityAndWaitlistedUsersCannotAnswer() async throws {
    let app = try await buildApplication(
      TestArguments(rateLimitIPAddressMaxCount: 1000, rateLimitUserTokenMaxCount: 1000))
    let client: TestClient = app.test
    let owner = try createTestUser(client)
    let users = try (0..<8).map { _ in try createTestUser(client) }
    let event = try postTestEvent(client, user: owner, body: eventBody(capacity: 1))
    let participants = try await withThrowingTaskGroup(of: Components.Schemas.EventParticipant.self)
    { group in
      for user in users {
        group.addTask {
          let response = try client.post(
            "/events/\(event.id)/participants", headers: authenticatedHeaders(user))
          #expect(response.status == .ok)
          return try JSONDecoder().decode(
            Components.Schemas.EventParticipant.self, from: Data(response.body))
        }
      }
      var values: [Components.Schemas.EventParticipant] = []
      for try await value in group { values.append(value) }
      return values
    }
    #expect(participants.filter { $0.status == .registered }.count == 1)
    #expect(participants.filter { $0.status == .waitlisted }.count == 7)
    let questionResponse = try client.post(
      "/events/\(event.id)/questions",
      json: Components.Schemas.CreateEventQuestionRequest(questionNumber: 1),
      headers: authenticatedHeaders(owner))
    let question = try JSONDecoder().decode(
      Components.Schemas.EventQuestion.self, from: Data(questionResponse.body))
    let waitlisted = try #require(
      users.first { user in
        participants.contains { $0.userID == user.userID && $0.status == .waitlisted }
      })
    #expect(
      try client.post(
        "/events/\(event.id)/questions/\(question.id)/responses",
        json: Components.Schemas.CreateEventQuestionResponseRequest(wineVarietyIDs: []),
        headers: authenticatedHeaders(waitlisted)
      ).status == .notFound)
  }

  @Test func userLookupPreservesCommaSeparatedIDs() async throws {
    let app = try await buildApplication(TestArguments())
    let client: TestClient = app.test
    let first = try createTestUser(client)
    let second = try createTestUser(client)
    let response = try client.get(
      "/users?ids=\(first.userID),\(second.userID)",
      headers: [("CF-Connecting-IP", UUID().uuidString)])
    #expect(response.status == .ok)
    let users = try JSONDecoder().decode([Components.Schemas.User].self, from: Data(response.body))
    #expect(Set(users.map(\.id)) == Set([first.userID, second.userID]))
    let document =
      try JSONSerialization.jsonObject(with: Data(generatedOpenAPI(app).utf8)) as? [String: Any]
    let paths = document?["paths"] as? [String: [String: [String: Any]]]
    let parameters = paths?["/users"]?["get"]?["parameters"] as? [[String: Any]]
    #expect(parameters?.first?["explode"] as? Bool == false)
  }

  @Test func userLookupBatchesMissesAndPreservesOrderAndDuplicates() throws {
    let config = ConfigReader(providers: [EnvironmentVariablesProvider()])
    let original = try makeDatabase(arguments: TestArguments(), config: config)
    var configuration = original.configuration
    original.close()
    let memory = InMemoryTracer()
    configuration.tracer = SafeDatabaseTracer(tracer: memory)
    let database = PostgresPool(configuration, maxConnections: 1)
    let cache = try makeCache(arguments: TestArguments(), config: config)
    defer {
      database.close()
      cache.close()
    }
    let service = BusinessService(
      database: database, cache: cache,
      cloudflareImagesClient: CloudflareImagesClient(accountID: "", apiToken: ""),
      logger: Logger(label: "user-lookup-test"))
    let app = Application()
    app.get("/users-batch") { () async throws -> HTTPStatus in
      let cached = User(id: UUID())
      let missing = User(id: UUID())
      let malformed = User(id: UUID())
      let nonexistent = UUID()
      for user in [cached, missing, malformed] {
        try await SQLSession.pool(database).insert(user)
      }
      try await cache.set(
        "user:\(cached.id.uuidString)", Array(JSONEncoder().encode(cached)),
        expireMilliseconds: 600_000)
      try await cache.set(
        "user:\(malformed.id.uuidString)", "{invalid", expireMilliseconds: 600_000)
      let before = memory.finishedSpans.count
      let result = try await service.users(ids: [
        missing.id.uuidString, cached.id.uuidString, missing.id.uuidString.lowercased(),
        malformed.id.uuidString, nonexistent.uuidString,
      ])
      #expect(
        result.map(\.id) == [
          missing.id.uuidString, cached.id.uuidString, missing.id.uuidString,
          malformed.id.uuidString,
        ])
      #expect(memory.finishedSpans.count == before + 1)
      let afterFetch = memory.finishedSpans.count
      let cachedResult = try await service.users(ids: [
        missing.id.uuidString, cached.id.uuidString, missing.id.uuidString,
      ])
      #expect(
        cachedResult.map(\.id) == [
          missing.id.uuidString, cached.id.uuidString, missing.id.uuidString,
        ])
      #expect(memory.finishedSpans.count == afterFetch)
      #expect(try await service.users(ids: []).isEmpty)
      #expect(memory.finishedSpans.count == afterFetch)
      return .ok
    }
    #expect(try app.test.get("/users-batch").status == .ok)
  }

  @Test func typedRecordInsertPreservesNegativeEpochAndRollsBackPartialWrites() throws {
    let database = try makeDatabase(
      arguments: TestArguments(), config: ConfigReader(providers: [EnvironmentVariablesProvider()]))
    defer { database.close() }
    let id = UUID()
    let profileID = UUID()
    let date = Date(timeIntervalSince1970: -0.123456)
    let app = Application()
    app.get("/record") { () async throws -> HTTPStatus in
      let user = User(id: id)
      try await SQLSession.pool(database).insert(user)
      let profile = UserProfileRecord(
        id: profileID, userID: id, imageID: nil, name: "Synthetic", createdAt: date)
      try await SQLSession.pool(database).insert(profile)
      let saved = try #require(
        await database.first(
          UserProfileRecord.self, "SELECT * FROM user_profiles WHERE id=$1", profileID))
      #expect(abs(saved.createdAt.timeIntervalSince1970 - date.timeIntervalSince1970) < 0.000002)
      let rollbackID = UUID()
      enum Rollback: Error { case expected }
      do {
        try await database.transaction { tx in
          try await SQLSession.transaction(tx).insert(User(id: rollbackID))
          throw Rollback.expected
        }
      } catch Rollback.expected {}
      #expect(
        try await database.first(User.self, "SELECT * FROM users WHERE id=$1", rollbackID) == nil)
      return .ok
    }
    #expect(try app.test.get("/record").status == .ok)
  }

  @Test func existingEd25519RawKeyRemainsInteroperable() throws {
    let privateKey = Curve25519.Signing.PrivateKey()
    let keys = try makeJWTKeys(
      rawPrivateKey: privateKey.rawRepresentation,
      configuration: .init(issuer: "vinoguessr-api", audience: "vinoguessr-app"))
    let now = Date().timeIntervalSince1970
    let token = try keys.sign(
      AuthenticationClaims(
        tokenType: "token", jti: UUID().uuidString, iss: "vinoguessr-api", aud: ["vinoguessr-app"],
        iat: now, sub: UUID().uuidString, exp: now + 300))
    let parts = token.split(separator: ".").map(String.init)
    #expect(
      privateKey.publicKey.isValidSignature(
        try parts[2].base64URLDecodedBytes(), for: Data((parts[0] + "." + parts[1]).utf8)))
  }
}
