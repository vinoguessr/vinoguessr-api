import Foundation
import Garuda

func registerBusinessRoutes(
  on app: Application, service: BusinessService, association: AppleAppSiteAssociation
) {
  app.get("/health") { () -> HTTPStatus in .ok }.operationID("getHealth").response(.ok, "Healthy")
  app.get("/.well-known/apple-app-site-association") { () in JSON(association) }.operationID(
    "getAppleAppSiteAssociation")
  app.get("/users") { (query: UserIDs) async throws in JSON(try await service.users(ids: query.ids))
  }.operationID("getUsers")
  app.get("/me") { (user: AuthenticatedUser) async throws in
    JSON(try await service.me(userID: user.id))
  }.operationID("getMe")
  app.post("/me") {
    (user: AuthenticatedUser, body: Body<Components.Schemas.CreateUserProfileRequest>) async throws
    in JSON(try await service.createProfile(userID: user.id, body: body.value))
  }.operationID("createUserProfile")
  app.get("/user_profile/:user_id") {
    (user: AuthenticatedUser, id: Path<String>) async throws -> JSON<Components.Schemas.UserProfile>
    in
    guard let profile = try await service.profile(userID: parseID(id.value)) else {
      throw AppError(status: .notFound, code: "not_found")
    }
    return JSON(profile)
  }.operationID("getUserProfile")
  app.post("/images/upload_url") { (user: AuthenticatedUser) async throws in
    JSON(try await service.createImageUpload(userID: user.id))
  }.operationID("createImageUploadURL")
  app.post("/images") {
    (user: AuthenticatedUser, body: Body<Components.Schemas.CreateImageRequest>) async throws in
    JSON(try await service.createImage(userID: user.id, body: body.value))
  }.operationID("createImage")
  app.get("/events") { (user: AuthenticatedUser) async throws in
    JSON(try await service.listEvents(userID: user.id))
  }.operationID("getEvents")
  app.get("/users/:user_id/organized_events") {
    (user: AuthenticatedUser, id: Path<String>) async throws in
    JSON(try await service.listEvents(userID: user.id, organizer: parseID(id.value)))
  }.operationID("getUserOrganizedEvents")
  app.get("/users/:user_id/participating_events") {
    (user: AuthenticatedUser, id: Path<String>) async throws in
    JSON(try await service.listEvents(userID: user.id, participant: parseID(id.value)))
  }.operationID("getUserParticipatingEvents")
  app.post("/events") {
    (user: AuthenticatedUser, body: Body<Components.Schemas.CreateEventRequest>) async throws in
    JSON(try await service.saveEvent(body.value, userID: user.id))
  }.operationID("createEvent")
  app.get("/events/:event_id") { (user: AuthenticatedUser, id: Path<String>) async throws in
    JSON(try await service.readEvent(eventID: parseID(id.value), userID: user.id))
  }.operationID("getEvent")
  app.put("/events/:event_id") {
    (user: AuthenticatedUser, id: Path<String>, body: Body<Components.Schemas.CreateEventRequest>)
      async throws in
    JSON(try await service.saveEvent(body.value, eventID: parseID(id.value), userID: user.id))
  }.operationID("updateEvent")
  app.post("/events/:event_id/participants") {
    (user: AuthenticatedUser, id: Path<String>) async throws in
    JSON(try await service.registerParticipant(eventID: parseID(id.value), userID: user.id))
  }.operationID("registerEventParticipant")
  app.get("/events/:event_id/participants") {
    (user: AuthenticatedUser, id: Path<String>) async throws in
    JSON(try await service.participants(eventID: parseID(id.value), userID: user.id))
  }.operationID("getEventParticipants")
  app.put("/events/:event_id/participants/me") {
    (
      user: AuthenticatedUser, id: Path<String>,
      body: Body<Components.Schemas.UpdateEventParticipantRequest>
    ) async throws in
    JSON(
      try await service.cancelParticipation(
        eventID: parseID(id.value), userID: user.id, body: body.value))
  }.operationID("updateMyEventParticipant")
  app.get("/events/:event_id/questions") {
    (user: AuthenticatedUser, id: Path<String>) async throws in
    JSON(try await service.questions(eventID: parseID(id.value), userID: user.id))
  }.operationID("getEventQuestions")
  app.post("/events/:event_id/questions") {
    (
      user: AuthenticatedUser, id: Path<String>,
      body: Body<Components.Schemas.CreateEventQuestionRequest>
    ) async throws in
    JSON(
      try await service.saveQuestion(eventID: parseID(id.value), userID: user.id, body: body.value))
  }.operationID("createEventQuestion")
  app.put("/events/:event_id/questions/:question_id") {
    (
      user: AuthenticatedUser, event: Path<String>, question: Path<String>,
      body: Body<Components.Schemas.CreateEventQuestionRequest>
    ) async throws in
    JSON(
      try await service.saveQuestion(
        eventID: parseID(event.value), questionID: parseID(question.value), userID: user.id,
        body: body.value))
  }.operationID("updateEventQuestion")
  app.get("/events/:event_id/questions/:question_id/correct_answer") {
    (user: AuthenticatedUser, event: Path<String>, question: Path<String>) async throws in
    JSON(
      try await service.correctAnswer(
        eventID: parseID(event.value), questionID: parseID(question.value), userID: user.id))
  }.operationID("getEventQuestionCorrectAnswer")
  app.post("/events/:event_id/questions/:question_id/correct_answer") {
    (
      user: AuthenticatedUser, event: Path<String>, question: Path<String>,
      body: Body<Components.Schemas.CreateEventQuestionCorrectAnswerRequest>
    ) async throws in
    JSON(
      try await service.saveCorrectAnswer(
        eventID: parseID(event.value), questionID: parseID(question.value), userID: user.id,
        body: body.value, update: false))
  }.operationID("createEventQuestionCorrectAnswer")
  app.put("/events/:event_id/questions/:question_id/correct_answer") {
    (
      user: AuthenticatedUser, event: Path<String>, question: Path<String>,
      body: Body<Components.Schemas.CreateEventQuestionCorrectAnswerRequest>
    ) async throws in
    JSON(
      try await service.saveCorrectAnswer(
        eventID: parseID(event.value), questionID: parseID(question.value), userID: user.id,
        body: body.value, update: true))
  }.operationID("updateEventQuestionCorrectAnswer")
  app.get("/events/:event_id/questions/:question_id/responses") {
    (user: AuthenticatedUser, event: Path<String>, question: Path<String>) async throws in
    JSON(
      try await service.responses(
        eventID: parseID(event.value), questionID: parseID(question.value), userID: user.id,
        onlyMine: false))
  }.operationID("getEventQuestionResponses")
  app.get("/events/:event_id/questions/:question_id/responses/me") {
    (user: AuthenticatedUser, event: Path<String>, question: Path<String>) async throws -> JSON<
      Components.Schemas.EventQuestionResponse
    > in
    guard
      let response = try await service.responses(
        eventID: parseID(event.value), questionID: parseID(question.value), userID: user.id,
        onlyMine: true
      ).first
    else { throw AppError(status: .notFound, code: "not_found") }
    return JSON(response)
  }.operationID("getMyEventQuestionResponse")
  app.post("/events/:event_id/questions/:question_id/responses") {
    (
      user: AuthenticatedUser, event: Path<String>, question: Path<String>,
      body: Body<Components.Schemas.CreateEventQuestionResponseRequest>
    ) async throws in
    JSON(
      try await service.saveResponse(
        eventID: parseID(event.value), questionID: parseID(question.value), userID: user.id,
        body: body.value, update: false))
  }.operationID("createEventQuestionResponse")
  app.put("/events/:event_id/questions/:question_id/responses/me") {
    (
      user: AuthenticatedUser, event: Path<String>, question: Path<String>,
      body: Body<Components.Schemas.CreateEventQuestionResponseRequest>
    ) async throws in
    JSON(
      try await service.saveResponse(
        eventID: parseID(event.value), questionID: parseID(question.value), userID: user.id,
        body: body.value, update: true))
  }.operationID("updateMyEventQuestionResponse")
  app.get("/wine/styles") { (_: AuthenticatedUser) async throws in
    JSON(try await service.wineStyles())
  }.operationID("getWineStyles")
  app.get("/wine/varieties") { (_: AuthenticatedUser) async throws in
    JSON(try await service.wineVarieties())
  }.operationID("getWineVarieties")
  app.get("/wine/region_types") { (_: AuthenticatedUser) async throws in
    JSON(try await service.wineRegionTypes())
  }.operationID("getWineRegionTypes")
  app.get("/wine/regions") { (_: AuthenticatedUser) async throws in
    JSON(try await service.wineRegions())
  }.operationID("getWineRegions")
}

func parseID(_ value: String) throws -> UUID {
  guard let id = UUID(uuidString: value) else {
    throw AppError(status: .badRequest, code: "bad_request")
  }
  return id
}
