import Currency
import Foundation
import Garuda
import GarudaPostgres
import GarudaRedis

private struct EventSnapshot {
  var event: EventRecord
  var revision: EventRevisionRecord
  var regionScoreRules: [EventRegionScoreRuleRecord]
}
private struct EventQuestionSnapshot {
  var question: EventQuestionRecord
  var revision: EventQuestionRevisionRecord
}

extension BusinessService {
  fileprivate func eventRevisionRecord(
    from body: Components.Schemas.CreateEventRequest,
    eventID: UUID
  ) -> EventRevisionRecord? {
    let dates =
      [body.eventPeriod.startsAt, body.eventPeriod.endsAt]
      + [
        body.registrationPeriod?.startsAt, body.registrationPeriod?.endsAt, body.answersPublishedAt,
        body.publishedAt, body.canceledAt,
      ].compactMap { $0 }
    guard
      dates.allSatisfy({
        $0.isFinite && abs($0 + Date.timeIntervalBetween1970AndReferenceDate) < 9_000_000_000_000
      })
    else { return nil }
    let title = body.title.trimmingCharacters(in: .whitespacesAndNewlines)
    let venueName = body.venueName.trimmingCharacters(in: .whitespacesAndNewlines)
    let addressLine1 = body.venueAddress.addressLine1.trimmingCharacters(
      in: .whitespacesAndNewlines)
    let countryCode = body.venueAddress.countryCode.trimmingCharacters(in: .whitespacesAndNewlines)
      .uppercased()
    guard !title.isEmpty, !venueName.isEmpty, !addressLine1.isEmpty, countryCode.count == 2 else {
      return nil
    }
    guard body.eventPeriod.startsAt < body.eventPeriod.endsAt else { return nil }
    if let registrationPeriod = body.registrationPeriod,
      registrationPeriod.startsAt >= registrationPeriod.endsAt
    {
      return nil
    }
    if let capacity = body.capacity, capacity <= 0 { return nil }
    if let entryFee = body.entryFee {
      let currencyCode = entryFee.currencyCode.trimmingCharacters(in: .whitespacesAndNewlines)
        .uppercased()
      guard entryFee.minorAmount >= 0, Currency(rawValue: currencyCode) != nil else {
        return nil
      }
    }
    if let coordinate = body.venueCoordinate,
      coordinate.latitude < -90 || coordinate.latitude > 90
        || coordinate.longitude < -180 || coordinate.longitude > 180
    {
      return nil
    }
    guard let visibility = EventRecord.Visibility(rawValue: body.visibility.rawValue) else {
      return nil
    }
    let (imageID, validImageID) = parseOptionalUUID(body.imageID)
    guard validImageID else { return nil }

    return EventRevisionRecord(
      id: UUID(),
      eventID: eventID,
      title: title,
      body: body.body,
      imageID: imageID,
      venueName: venueName,
      venueAddressLine1: addressLine1,
      venueAddressLine2: trimmedOptional(body.venueAddress.addressLine2),
      venueLocality: trimmedOptional(body.venueAddress.locality),
      venueAdministrativeArea: trimmedOptional(body.venueAddress.administrativeArea),
      venuePostalCode: trimmedOptional(body.venueAddress.postalCode),
      venueCountryCode: countryCode,
      venueLatitude: body.venueCoordinate?.latitude,
      venueLongitude: body.venueCoordinate?.longitude,
      registrationStartsAt: body.registrationPeriod.map {
        Date(timeIntervalSinceReferenceDate: $0.startsAt)
      },
      registrationEndsAt: body.registrationPeriod.map {
        Date(timeIntervalSinceReferenceDate: $0.endsAt)
      },
      startsAt: Date(timeIntervalSinceReferenceDate: body.eventPeriod.startsAt),
      endsAt: Date(timeIntervalSinceReferenceDate: body.eventPeriod.endsAt),
      answersPublishedAt: body.answersPublishedAt.map(Date.init(timeIntervalSinceReferenceDate:)),
      capacity: body.capacity.map(Int.init),
      entryFeeMinorAmount: body.entryFee?.minorAmount,
      entryFeeCurrencyCode: body.entryFee?.currencyCode.trimmingCharacters(
        in: .whitespacesAndNewlines
      ).uppercased(),
      visibility: visibility,
      publishedAt: body.publishedAt.map(Date.init(timeIntervalSinceReferenceDate:)),
      canceledAt: body.canceledAt.map(Date.init(timeIntervalSinceReferenceDate:)),
      createdAt: Date()
    )
  }

  fileprivate func eventRegionScoreRuleRecords(
    from body: Components.Schemas.CreateEventRequest,
    eventID: UUID
  ) -> [EventRegionScoreRuleRecord]? {
    let rules = body.regionScoreRules ?? []
    let wineRegionTypeIDs = rules.compactMap { UUID(uuidString: $0.wineRegionTypeID) }
    guard wineRegionTypeIDs.count == rules.count,
      Set(wineRegionTypeIDs).count == wineRegionTypeIDs.count
    else {
      return nil
    }
    guard rules.allSatisfy({ $0.points >= 0 }) else { return nil }
    let now = Date()
    return zip(rules, wineRegionTypeIDs).map { rule, wineRegionTypeID in
      EventRegionScoreRuleRecord(
        eventID: eventID,
        wineRegionTypeID: wineRegionTypeID,
        points: Int(rule.points),
        createdAt: now
      )
    }
  }

  fileprivate func canViewEvent(_ event: EventSnapshot, userID: UUID) async throws -> Bool {
    if event.event.organizerUserID == userID {
      return true
    }
    guard event.revision.publishedAt != nil, event.revision.canceledAt == nil else {
      return false
    }
    if event.revision.visibility != .private {
      return true
    }
    return try await activeParticipantExists(eventID: event.event.id, userID: userID)
  }

  fileprivate func canRegisterEvent(
    _ event: EventSnapshot,
    userID: UUID,
    now: Date
  ) -> Bool {
    guard event.revision.canceledAt == nil else {
      return false
    }
    if event.event.organizerUserID == userID {
      return true
    }
    guard event.revision.publishedAt != nil, event.revision.visibility != .private else {
      return false
    }
    if let registrationStartsAt = event.revision.registrationStartsAt, now < registrationStartsAt {
      return false
    }
    if let registrationEndsAt = event.revision.registrationEndsAt, now >= registrationEndsAt {
      return false
    }
    return true
  }

  fileprivate func canSubmitResponse(eventID: UUID, userID: UUID) async throws -> Bool {
    guard let event = try await latestEventSnapshot(eventID: eventID) else {
      return false
    }
    let now = Date()
    guard event.revision.canceledAt == nil,
      now >= event.revision.startsAt,
      now < event.revision.endsAt
    else {
      return false
    }
    if event.event.organizerUserID == userID {
      return true
    }
    guard event.revision.publishedAt != nil else {
      return false
    }
    let hasActiveParticipant = try await activeParticipantExists(eventID: eventID, userID: userID)
    guard event.revision.visibility != .private || hasActiveParticipant else {
      return false
    }
    return hasActiveParticipant
  }

  fileprivate func parseOptionalUUID(_ string: String?) -> (id: UUID?, isValid: Bool) {
    guard let string else { return (nil, true) }
    guard let id = UUID(uuidString: string) else { return (nil, false) }
    return (id, true)
  }

  fileprivate func parseUUIDs(_ strings: [String]) -> [UUID]? {
    let ids = strings.compactMap(UUID.init(uuidString:))
    guard ids.count == strings.count, Set(ids).count == ids.count else {
      return nil
    }
    return ids
  }

  fileprivate func trimmedOptional(_ string: String?) -> String? {
    guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else {
      return nil
    }
    return trimmed
  }

  fileprivate func isValidAlcoholByVolume(_ alcoholByVolume: Double?) -> Bool {
    guard let alcoholByVolume else { return true }
    return alcoholByVolume >= 0 && alcoholByVolume <= 100
  }

  fileprivate func isValidVintage(_ vintage: Int32?) -> Bool {
    guard let vintage else { return true }
    return vintage > 0
  }
}
extension Components.Schemas.Event {
  fileprivate init(_ snapshot: EventSnapshot, imageURL: String?) {
    let event = snapshot.event
    let revision = snapshot.revision
    let venueAddress = Components.Schemas.PostalAddress(
      addressLine1: revision.venueAddressLine1,
      addressLine2: revision.venueAddressLine2,
      locality: revision.venueLocality,
      administrativeArea: revision.venueAdministrativeArea,
      postalCode: revision.venuePostalCode,
      countryCode: revision.venueCountryCode
    )
    let venueCoordinate: Components.Schemas.GeoCoordinate? = revision.venueLatitude.flatMap {
      latitude in
      revision.venueLongitude.map { longitude in
        Components.Schemas.GeoCoordinate(latitude: latitude, longitude: longitude)
      }
    }
    let registrationPeriod: Components.Schemas.DateTimePeriod? = revision.registrationStartsAt
      .flatMap { startsAt in
        revision.registrationEndsAt.map { endsAt in
          Components.Schemas.DateTimePeriod(
            startsAt: startsAt.timeIntervalSinceReferenceDate,
            endsAt: endsAt.timeIntervalSinceReferenceDate
          )
        }
      }
    let eventPeriod = Components.Schemas.DateTimePeriod(
      startsAt: revision.startsAt.timeIntervalSinceReferenceDate,
      endsAt: revision.endsAt.timeIntervalSinceReferenceDate
    )
    let entryFee: Components.Schemas.Money? = revision.entryFeeMinorAmount.flatMap { amount in
      revision.entryFeeCurrencyCode.map { currencyCode in
        Components.Schemas.Money(minorAmount: amount, currencyCode: currencyCode)
      }
    }
    let visibility = Components.Schemas.EventVisibility(rawValue: revision.visibility.rawValue)!

    self.init(
      id: event.id.uuidString,
      organizerUserID: event.organizerUserID.uuidString,
      title: revision.title,
      body: revision.body,
      imageID: revision.imageID?.uuidString,
      imageURL: imageURL,
      venueName: revision.venueName,
      venueAddress: venueAddress,
      venueCoordinate: venueCoordinate,
      registrationPeriod: registrationPeriod,
      eventPeriod: eventPeriod,
      answersPublishedAt: revision.answersPublishedAt?.timeIntervalSinceReferenceDate,
      capacity: revision.capacity.map(Int32.init),
      entryFee: entryFee,
      visibility: visibility,
      publishedAt: revision.publishedAt?.timeIntervalSinceReferenceDate,
      canceledAt: revision.canceledAt?.timeIntervalSinceReferenceDate,
      regionScoreRules: snapshot.regionScoreRules.map(
        Components.Schemas.EventRegionScoreRule.init
      ),
      createdAt: event.createdAt.timeIntervalSinceReferenceDate
    )
  }
}

extension Components.Schemas.EventRegionScoreRule {
  fileprivate init(_ rule: EventRegionScoreRuleRecord) {
    self.init(
      wineRegionTypeID: rule.wineRegionTypeID.uuidString,
      points: Int32(rule.points),
      createdAt: rule.createdAt.timeIntervalSinceReferenceDate
    )
  }
}

extension Components.Schemas.EventParticipant {
  init(_ participant: EventParticipantRecord) {
    self.init(
      id: participant.id.uuidString,
      eventID: participant.eventID.uuidString,
      userID: participant.userID.uuidString,
      status: Components.Schemas.EventParticipantStatus(rawValue: participant.status.rawValue)!,
      createdAt: participant.createdAt.timeIntervalSinceReferenceDate
    )
  }
}

extension Components.Schemas.EventQuestion {
  fileprivate init(_ snapshot: EventQuestionSnapshot, imageURL: String?) {
    let question = snapshot.question
    let revision = snapshot.revision
    self.init(
      id: question.id.uuidString,
      eventID: question.eventID.uuidString,
      questionNumber: Int32(question.questionNumber),
      imageID: revision.imageID?.uuidString,
      imageURL: imageURL,
      note: revision.note,
      createdAt: question.createdAt.timeIntervalSinceReferenceDate
    )
  }
}

extension Components.Schemas.EventQuestionCorrectAnswer {
  init(
    answer: EventQuestionCorrectAnswerRecord,
    revision: EventQuestionCorrectAnswerRevisionRecord,
    wineVarietyIDs: [UUID]
  ) {
    self.init(
      id: answer.id.uuidString,
      eventQuestionID: answer.eventQuestionID.uuidString,
      wineRegionID: revision.wineRegionID?.uuidString,
      vintage: revision.vintage.map(Int32.init),
      alcoholByVolume: revision.alcoholByVolume,
      wineVarietyIDs: wineVarietyIDs.map(\.uuidString),
      createdAt: answer.createdAt.timeIntervalSinceReferenceDate
    )
  }
}

extension Components.Schemas.EventQuestionResponse {
  init(
    response: EventQuestionResponseRecord,
    revision: EventQuestionResponseRevisionRecord,
    wineVarietyIDs: [UUID]
  ) {
    self.init(
      id: response.id.uuidString,
      eventQuestionID: response.eventQuestionID.uuidString,
      userID: response.userID.uuidString,
      wineRegionID: revision.wineRegionID?.uuidString,
      vintage: revision.vintage.map(Int32.init),
      alcoholByVolume: revision.alcoholByVolume,
      note: revision.note,
      wineVarietyIDs: wineVarietyIDs.map(\.uuidString),
      submittedAt: response.createdAt.timeIntervalSinceReferenceDate
    )
  }
}

extension Components.Schemas.WineStyle {
  init(_ style: WineStyleRecord) {
    self.init(id: style.id.uuidString, code: style.code, name: style.name)
  }
}

extension Components.Schemas.WineVariety {
  init(_ variety: WineVarietyRecord, wineStyleIDs: [UUID]) {
    self.init(
      id: variety.id.uuidString,
      name: variety.name,
      wineStyleIDs: wineStyleIDs.map(\.uuidString)
    )
  }
}

extension Components.Schemas.WineRegionType {
  init(_ type: WineRegionTypeRecord) {
    self.init(id: type.id.uuidString, code: type.code, name: type.name)
  }
}

extension Components.Schemas.WineRegion {
  init(_ region: WineRegionRecord) {
    self.init(
      id: region.id.uuidString,
      parentRegionID: region.parentRegionID?.uuidString,
      wineRegionTypeID: region.wineRegionTypeID.uuidString,
      name: region.name
    )
  }
}

extension BusinessService {
  fileprivate func latestEventSnapshot(eventID: UUID, session: SQLSession? = nil) async throws
    -> EventSnapshot?
  {
    let db = session ?? .pool(database)
    guard
      let event = try await db.query(EventRecord.self, "SELECT * FROM events WHERE id=$1", eventID)
        .first,
      let revision = try await db.query(
        EventRevisionRecord.self,
        "SELECT * FROM event_revisions WHERE event_id=$1 ORDER BY created_at DESC,id DESC LIMIT 1",
        eventID
      ).first
    else { return nil }
    let rules = try await db.query(
      EventRegionScoreRuleRecord.self,
      "SELECT * FROM event_region_score_rules WHERE event_id=$1 ORDER BY wine_region_type_id",
      eventID)
    return EventSnapshot(event: event, revision: revision, regionScoreRules: rules)
  }

  fileprivate func visibleEvent(eventID: UUID, userID: UUID) async throws -> EventSnapshot {
    guard let event = try await latestEventSnapshot(eventID: eventID),
      try await canViewEvent(event, userID: userID)
    else { throw AppError(status: .notFound, code: "not_found") }
    return event
  }

  fileprivate func activeParticipantExists(eventID: UUID, userID: UUID) async throws -> Bool {
    try await database.first(
      EventParticipantRecord.self,
      "SELECT * FROM event_participants WHERE event_id=$1 AND user_id=$2 AND status IN ('registered','attended') LIMIT 1",
      eventID, userID) != nil
  }

  fileprivate func ownedImageExists(imageID: UUID, userID: UUID) async throws -> Bool {
    try await database.first(
      ImageRecord.self, "SELECT * FROM images WHERE id=$1 AND user_id=$2", imageID, userID) != nil
  }

  fileprivate func requireOrganizer(eventID: UUID, userID: UUID) async throws -> EventSnapshot {
    guard let event = try await latestEventSnapshot(eventID: eventID),
      event.event.organizerUserID == userID
    else { throw AppError(status: .notFound, code: "not_found") }
    return event
  }

  fileprivate func eventQuestion(questionID: UUID, eventID: UUID) async throws
    -> EventQuestionRecord?
  {
    try await database.first(
      EventQuestionRecord.self, "SELECT * FROM event_questions WHERE id=$1 AND event_id=$2",
      questionID, eventID)
  }

  fileprivate func makeEvent(_ snapshot: EventSnapshot) async -> Components.Schemas.Event {
    Components.Schemas.Event(
      snapshot, imageURL: await resolveImageURL(imageID: snapshot.revision.imageID))
  }

  fileprivate func makeEventQuestion(_ snapshot: EventQuestionSnapshot) async
    -> Components.Schemas.EventQuestion
  {
    Components.Schemas.EventQuestion(
      snapshot, imageURL: await resolveImageURL(imageID: snapshot.revision.imageID))
  }

  func listEvents(userID: UUID, organizer: UUID? = nil, participant: UUID? = nil) async throws
    -> [Components.Schemas.Event]
  {
    let events: [EventRecord]
    if let organizer {
      events = try await database.query(
        EventRecord.self, "SELECT * FROM events WHERE organizer_user_id=$1", organizer)
    } else if let participant {
      events = try await database.query(
        EventRecord.self,
        "SELECT e.* FROM events e JOIN event_participants p ON e.id=p.event_id WHERE p.user_id=$1 AND p.status IN ('registered','waitlisted','attended')",
        participant)
    } else {
      events = try await database.query(EventRecord.self, "SELECT * FROM events")
    }
    guard !events.isEmpty else { return [] }
    let ids = String(decoding: try JSONCoder.encode(events.map { $0.id.uuidString }), as: UTF8.self)
    let revisions = try await database.query(
      EventRevisionRecord.self,
      "SELECT DISTINCT ON (event_id) * FROM event_revisions WHERE event_id IN (SELECT value::uuid FROM jsonb_array_elements_text($1::jsonb)) ORDER BY event_id,created_at DESC,id DESC",
      ids)
    let rules = try await database.query(
      EventRegionScoreRuleRecord.self,
      "SELECT * FROM event_region_score_rules WHERE event_id IN (SELECT value::uuid FROM jsonb_array_elements_text($1::jsonb)) ORDER BY event_id,wine_region_type_id",
      ids)
    let latest = Dictionary(uniqueKeysWithValues: revisions.map { ($0.eventID, $0) })
    let groupedRules = Dictionary(grouping: rules, by: \.eventID)
    var snapshots: [EventSnapshot] = []
    for event in events {
      guard let revision = latest[event.id] else { continue }
      let snapshot = EventSnapshot(
        event: event, revision: revision, regionScoreRules: groupedRules[event.id, default: []])
      let ownList = organizer == userID || participant == userID
      let publicEvent =
        snapshot.revision.visibility == .public && snapshot.revision.publishedAt != nil
        && snapshot.revision.canceledAt == nil
      let ownEvent = organizer == nil && participant == nil && event.organizerUserID == userID
      if ownList || ownEvent || publicEvent { snapshots.append(snapshot) }
    }
    snapshots.sort {
      ($0.revision.startsAt, $0.event.id.uuidString) > (
        $1.revision.startsAt, $1.event.id.uuidString
      )
    }
    var results: [Components.Schemas.Event] = []
    for snapshot in snapshots { results.append(await makeEvent(snapshot)) }
    return results
  }

  func readEvent(eventID: UUID, userID: UUID) async throws -> Components.Schemas.Event {
    await makeEvent(try await visibleEvent(eventID: eventID, userID: userID))
  }

  func saveEvent(
    _ body: Components.Schemas.CreateEventRequest, eventID existingID: UUID? = nil, userID: UUID
  ) async throws -> Components.Schemas.Event {
    let event: EventRecord
    if let existingID {
      event = try await requireOrganizer(eventID: existingID, userID: userID).event
    } else {
      event = EventRecord(id: UUID(), organizerUserID: userID, createdAt: Date())
    }
    guard let revision = eventRevisionRecord(from: body, eventID: event.id),
      let rules = eventRegionScoreRuleRecords(from: body, eventID: event.id)
    else { throw AppError(status: .badRequest, code: "bad_request") }
    if let imageID = revision.imageID, try await !ownedImageExists(imageID: imageID, userID: userID)
    {
      throw AppError(status: .badRequest, code: "bad_request")
    }
    try await database.transaction { tx in
      let db = SQLSession.transaction(tx)
      if existingID == nil { try await db.insert(event) }
      try await db.insert(revision)
      try await db.execute("DELETE FROM event_region_score_rules WHERE event_id=$1", event.id)
      for rule in rules { try await db.insert(rule) }
    }
    return await makeEvent(EventSnapshot(event: event, revision: revision, regionScoreRules: rules))
  }

  func registerParticipant(eventID: UUID, userID: UUID) async throws
    -> Components.Schemas.EventParticipant
  {
    let participant = try await database.transaction { tx in
      let db = SQLSession.transaction(tx)
      try await db.execute("SELECT id FROM events WHERE id=$1 FOR UPDATE", eventID)
      guard let event = try await latestEventSnapshot(eventID: eventID, session: db),
        canRegisterEvent(event, userID: userID, now: Date())
      else { throw AppError(status: .notFound, code: "not_found") }
      if let existing = try await db.query(
        EventParticipantRecord.self,
        "SELECT * FROM event_participants WHERE event_id=$1 AND user_id=$2", eventID, userID
      ).first {
        guard existing.status != .canceled else {
          throw AppError(status: .badRequest, code: "bad_request")
        }
        return existing
      }
      struct Count: Decodable { let count: Int }
      let count = try await db.query(
        Count.self,
        "SELECT count(*) AS count FROM event_participants WHERE event_id=$1 AND status IN ('registered','attended')",
        eventID
      ).first!.count
      let status: EventParticipantRecord.Status =
        event.revision.capacity.map { count < $0 ? .registered : .waitlisted } ?? .registered
      let record = EventParticipantRecord(
        id: UUID(), eventID: eventID, userID: userID, status: status, createdAt: Date())
      try await db.insert(record)
      return record
    }
    return .init(participant)
  }

  func participants(eventID: UUID, userID: UUID) async throws -> [Components.Schemas
    .EventParticipant]
  {
    _ = try await requireOrganizer(eventID: eventID, userID: userID)
    return try await database.query(
      EventParticipantRecord.self,
      "SELECT * FROM event_participants WHERE event_id=$1 ORDER BY created_at,id", eventID
    ).map(Components.Schemas.EventParticipant.init)
  }

  func cancelParticipation(
    eventID: UUID, userID: UUID, body: Components.Schemas.UpdateEventParticipantRequest
  ) async throws -> Components.Schemas.EventParticipant {
    guard body.status == .canceled else { throw AppError(status: .badRequest, code: "bad_request") }
    return try await database.transaction { tx in
      let db = SQLSession.transaction(tx)
      try await db.execute("SELECT id FROM events WHERE id=$1 FOR UPDATE", eventID)
      guard
        var participant = try await db.query(
          EventParticipantRecord.self,
          "SELECT * FROM event_participants WHERE event_id=$1 AND user_id=$2", eventID, userID
        ).first
      else { throw AppError(status: .notFound, code: "not_found") }
      try await db.execute(
        "UPDATE event_participants SET status='canceled' WHERE id=$1", participant.id)
      participant.status = .canceled
      return .init(participant)
    }
  }

  func questions(eventID: UUID, userID: UUID) async throws -> [Components.Schemas.EventQuestion] {
    _ = try await visibleEvent(eventID: eventID, userID: userID)
    let records = try await database.query(
      EventQuestionRecord.self,
      "SELECT * FROM event_questions WHERE event_id=$1 ORDER BY question_number,id", eventID)
    let revisions = try await database.query(
      EventQuestionRevisionRecord.self,
      "SELECT DISTINCT ON (r.event_question_id) r.* FROM event_question_revisions r JOIN event_questions q ON q.id=r.event_question_id WHERE q.event_id=$1 ORDER BY r.event_question_id,r.created_at DESC,r.id DESC",
      eventID)
    let latest = Dictionary(uniqueKeysWithValues: revisions.map { ($0.eventQuestionID, $0) })
    var results: [Components.Schemas.EventQuestion] = []
    for question in records {
      if let revision = latest[question.id] {
        results.append(await makeEventQuestion(.init(question: question, revision: revision)))
      }
    }
    return results
  }

  func saveQuestion(
    eventID: UUID, questionID: UUID? = nil, userID: UUID,
    body: Components.Schemas.CreateEventQuestionRequest
  ) async throws -> Components.Schemas.EventQuestion {
    _ = try await requireOrganizer(eventID: eventID, userID: userID)
    let (imageID, valid) = parseOptionalUUID(body.imageID)
    guard valid, body.questionNumber > 0 else {
      throw AppError(status: .badRequest, code: "bad_request")
    }
    if let imageID, try await !ownedImageExists(imageID: imageID, userID: userID) {
      throw AppError(status: .badRequest, code: "bad_request")
    }
    let question: EventQuestionRecord
    if let questionID {
      guard let current = try await eventQuestion(questionID: questionID, eventID: eventID) else {
        throw AppError(status: .notFound, code: "not_found")
      }
      guard current.questionNumber == Int(body.questionNumber) else {
        throw AppError(status: .badRequest, code: "bad_request")
      }
      question = current
    } else {
      question = .init(
        id: UUID(), eventID: eventID, questionNumber: Int(body.questionNumber), createdAt: Date())
    }
    let revision = EventQuestionRevisionRecord(
      id: UUID(), eventQuestionID: question.id, imageID: imageID, note: body.note, createdAt: Date()
    )
    try await database.transaction { tx in
      let db = SQLSession.transaction(tx)
      if questionID == nil { try await db.insert(question) }
      try await db.insert(revision)
    }
    return await makeEventQuestion(.init(question: question, revision: revision))
  }

  func saveCorrectAnswer(
    eventID: UUID, questionID: UUID, userID: UUID,
    body: Components.Schemas.CreateEventQuestionCorrectAnswerRequest, update: Bool
  ) async throws -> Components.Schemas.EventQuestionCorrectAnswer {
    _ = try await requireOrganizer(eventID: eventID, userID: userID)
    guard try await eventQuestion(questionID: questionID, eventID: eventID) != nil else {
      throw AppError(status: .notFound, code: "not_found")
    }
    let (regionID, valid) = parseOptionalUUID(body.wineRegionID)
    guard valid, let varieties = parseUUIDs(body.wineVarietyIDs), isValidVintage(body.vintage),
      isValidAlcoholByVolume(body.alcoholByVolume)
    else { throw AppError(status: .badRequest, code: "bad_request") }
    return try await database.transaction { tx in
      let db = SQLSession.transaction(tx)
      try await db.execute("SELECT id FROM event_questions WHERE id=$1 FOR UPDATE", questionID)
      let existing = try await db.query(
        EventQuestionCorrectAnswerRecord.self,
        "SELECT * FROM event_question_correct_answers WHERE event_question_id=$1", questionID
      ).first
      guard (existing != nil) == update else {
        throw AppError(
          status: update ? .notFound : .badRequest, code: update ? "not_found" : "bad_request")
      }
      let answer =
        existing
        ?? EventQuestionCorrectAnswerRecord(
          id: UUID(), eventQuestionID: questionID, createdAt: Date())
      if existing == nil { try await db.insert(answer) }
      let revision = EventQuestionCorrectAnswerRevisionRecord(
        id: UUID(), eventQuestionCorrectAnswerID: answer.id, wineRegionID: regionID,
        vintage: body.vintage.map(Int.init), alcoholByVolume: body.alcoholByVolume,
        createdAt: Date())
      try await db.insert(revision)
      for variety in varieties {
        try await db.insert(
          EventQuestionCorrectAnswerVarietyRecord(
            eventQuestionCorrectAnswerRevisionID: revision.id, wineVarietyID: variety,
            createdAt: Date()))
      }
      return .init(answer: answer, revision: revision, wineVarietyIDs: varieties)
    }
  }

  func correctAnswer(eventID: UUID, questionID: UUID, userID: UUID) async throws
    -> Components.Schemas.EventQuestionCorrectAnswer
  {
    let event = try await visibleEvent(eventID: eventID, userID: userID)
    if event.event.organizerUserID != userID {
      guard let published = event.revision.answersPublishedAt, Date() >= published else {
        throw AppError(status: .notFound, code: "not_found")
      }
    }
    guard try await eventQuestion(questionID: questionID, eventID: eventID) != nil,
      let answer = try await database.first(
        EventQuestionCorrectAnswerRecord.self,
        "SELECT * FROM event_question_correct_answers WHERE event_question_id=$1", questionID),
      let revision = try await database.first(
        EventQuestionCorrectAnswerRevisionRecord.self,
        "SELECT * FROM event_question_correct_answer_revisions WHERE event_question_correct_answer_id=$1 ORDER BY created_at DESC,id DESC LIMIT 1",
        answer.id)
    else { throw AppError(status: .notFound, code: "not_found") }
    let links = try await database.query(
      EventQuestionCorrectAnswerVarietyRecord.self,
      "SELECT * FROM event_question_correct_answer_revision_varieties WHERE event_question_correct_answer_revision_id=$1 ORDER BY wine_variety_id",
      revision.id)
    return .init(answer: answer, revision: revision, wineVarietyIDs: links.map(\.wineVarietyID))
  }

  func saveResponse(
    eventID: UUID, questionID: UUID, userID: UUID,
    body: Components.Schemas.CreateEventQuestionResponseRequest, update: Bool
  ) async throws -> Components.Schemas.EventQuestionResponse {
    guard try await eventQuestion(questionID: questionID, eventID: eventID) != nil,
      try await canSubmitResponse(eventID: eventID, userID: userID)
    else { throw AppError(status: .notFound, code: "not_found") }
    let (regionID, valid) = parseOptionalUUID(body.wineRegionID)
    guard valid, let varieties = parseUUIDs(body.wineVarietyIDs), isValidVintage(body.vintage),
      isValidAlcoholByVolume(body.alcoholByVolume)
    else { throw AppError(status: .badRequest, code: "bad_request") }
    return try await database.transaction { tx in
      let db = SQLSession.transaction(tx)
      try await db.execute("SELECT id FROM event_questions WHERE id=$1 FOR UPDATE", questionID)
      let existing = try await db.query(
        EventQuestionResponseRecord.self,
        "SELECT * FROM event_question_responses WHERE event_question_id=$1 AND user_id=$2",
        questionID, userID
      ).first
      guard (existing != nil) == update else {
        throw AppError(
          status: update ? .notFound : .badRequest, code: update ? "not_found" : "bad_request")
      }
      let response =
        existing
        ?? EventQuestionResponseRecord(
          id: UUID(), eventQuestionID: questionID, userID: userID, createdAt: Date())
      if existing == nil { try await db.insert(response) }
      let revision = EventQuestionResponseRevisionRecord(
        id: UUID(), eventQuestionResponseID: response.id, wineRegionID: regionID,
        vintage: body.vintage.map(Int.init), alcoholByVolume: body.alcoholByVolume, note: body.note,
        submittedAt: Date())
      try await db.insert(revision)
      for variety in varieties {
        try await db.insert(
          EventQuestionResponseVarietyRecord(
            eventQuestionResponseRevisionID: revision.id, wineVarietyID: variety, createdAt: Date())
        )
      }
      return .init(response: response, revision: revision, wineVarietyIDs: varieties)
    }
  }

  func responses(eventID: UUID, questionID: UUID, userID: UUID, onlyMine: Bool) async throws
    -> [Components.Schemas.EventQuestionResponse]
  {
    guard try await eventQuestion(questionID: questionID, eventID: eventID) != nil else {
      throw AppError(status: .notFound, code: "not_found")
    }
    let records: [EventQuestionResponseRecord]
    if onlyMine {
      records = try await database.query(
        EventQuestionResponseRecord.self,
        "SELECT * FROM event_question_responses WHERE event_question_id=$1 AND user_id=$2 ORDER BY created_at,id",
        questionID, userID)
    } else {
      _ = try await requireOrganizer(eventID: eventID, userID: userID)
      records = try await database.query(
        EventQuestionResponseRecord.self,
        "SELECT * FROM event_question_responses WHERE event_question_id=$1 ORDER BY created_at,id",
        questionID)
    }
    var results: [Components.Schemas.EventQuestionResponse] = []
    for response in records {
      guard
        let revision = try await database.first(
          EventQuestionResponseRevisionRecord.self,
          "SELECT * FROM event_question_response_revisions WHERE event_question_response_id=$1 ORDER BY submitted_at DESC,id DESC LIMIT 1",
          response.id)
      else { continue }
      let links = try await database.query(
        EventQuestionResponseVarietyRecord.self,
        "SELECT * FROM event_question_response_revision_varieties WHERE event_question_response_revision_id=$1 ORDER BY wine_variety_id",
        revision.id)
      results.append(
        .init(response: response, revision: revision, wineVarietyIDs: links.map(\.wineVarietyID)))
    }
    return results
  }
}
