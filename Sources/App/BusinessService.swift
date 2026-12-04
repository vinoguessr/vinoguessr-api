import Foundation
import Garuda
import GarudaPostgres
import GarudaRedis
import Logging

struct BusinessService: Sendable {
  let database: PostgresPool
  let cache: RedisPool
  let cloudflareImagesClient: any CloudflareImagesClientProtocol
  let logger: Logger

  private func cached<T: Decodable>(_ type: T.Type, key: String) async -> T? {
    do {
      let reply = try await cache.send("GETEX", key, "EX", 600)
      guard let bytes = reply.bytes else { return nil }
      return try JSONDecoder().decode(type, from: Data(bytes))
    } catch {
      logger.warning(
        "Cache read failed",
        metadata: AppLogMetadata.make(eventName: "cache.read_failed", error: error))
      return nil
    }
  }

  private func store<T: Encodable>(_ value: T, key: String) async {
    do {
      try await cache.set(key, Array(JSONEncoder().encode(value)), expireMilliseconds: 600_000)
    } catch {
      logger.warning(
        "Cache write failed",
        metadata: AppLogMetadata.make(eventName: "cache.write_failed", error: error))
    }
  }

  func users(ids: [String]) async throws -> [Components.Schemas.User] {
    let parsed = ids.compactMap(UUID.init(uuidString:))
    guard parsed.count == ids.count else {
      throw AppError(status: .badRequest, code: "bad_request")
    }
    var records: [User] = []
    for id in Set(parsed) {
      let key = "user:\(id.uuidString)"
      if let record = await cached(User.self, key: key) {
        records.append(record)
        continue
      }
      if let record = try await database.first(User.self, "SELECT * FROM users WHERE id=$1", id) {
        records.append(record)
        await store(record, key: key)
      }
    }
    return records.map { .init(id: $0.id.uuidString) }
  }

  func me(userID: UUID) async throws -> Components.Schemas.Me {
    let emails = try await database.query(
      UserEmail.self, "SELECT * FROM user_email WHERE user_id=$1 ORDER BY created_at,email", userID)
    let profile = try await profile(userID: userID)
    return .init(
      userID: userID.uuidString,
      userProfile: profile.map {
        .init(name: $0.name, imageURL: $0.imageURL, createdAt: $0.createdAt)
      },
      emails: emails.map {
        .init(email: $0.email, createdAt: $0.createdAt.timeIntervalSinceReferenceDate)
      })
  }

  func profile(userID: UUID) async throws -> Components.Schemas.UserProfile? {
    let key = "user_profile:latest:\(userID.uuidString)"
    let record: UserProfileRecord
    if let cached = await cached(UserProfileRecord.self, key: key) {
      record = cached
    } else {
      guard
        let saved = try await database.first(
          UserProfileRecord.self,
          "SELECT * FROM user_profiles WHERE user_id=$1 ORDER BY created_at DESC,id DESC LIMIT 1",
          userID)
      else { return nil }
      record = saved
      await store(record, key: key)
    }
    return .init(
      userID: record.userID.uuidString, name: record.name,
      imageURL: await resolveImageURL(imageID: record.imageID),
      createdAt: record.createdAt.timeIntervalSinceReferenceDate)
  }

  func createProfile(userID: UUID, body: Components.Schemas.CreateUserProfileRequest) async throws
    -> Components.Schemas.UserProfile
  {
    let name = body.name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...100).contains(name.count) else {
      throw AppError(status: .badRequest, code: "bad_request")
    }
    var imageID: UUID?
    if let requested = body.imageID {
      guard let parsed = UUID(uuidString: requested),
        let image = try await imageRecord(imageID: parsed), image.userID == userID
      else { throw AppError(status: .badRequest, code: "bad_request") }
      imageID = parsed
    }
    let record = UserProfileRecord(
      id: UUID(), userID: userID, imageID: imageID, name: name, createdAt: Date())
    try await SQLSession.pool(database).insert(record)
    await store(record, key: "user_profile:latest:\(userID.uuidString)")
    return .init(
      userID: userID.uuidString, name: name, imageURL: await resolveImageURL(imageID: imageID),
      createdAt: record.createdAt.timeIntervalSinceReferenceDate)
  }

  func createImageUpload(userID: UUID) async throws
    -> Components.Schemas.CreateImageUploadURLResponse
  {
    let upload = try await cloudflareImagesClient.createDirectUploadURL(userID: userID)
    return .init(imageID: upload.id, uploadURL: upload.uploadURL.absoluteString)
  }

  func createImage(userID: UUID, body: Components.Schemas.CreateImageRequest) async throws
    -> Components.Schemas.Image
  {
    if let image = try await database.first(
      ImageRecord.self, "SELECT * FROM images WHERE cloudflare_image_id=$1", body.imageID)
    {
      guard image.userID == userID else { throw AppError(status: .badRequest, code: "bad_request") }
      return .init(
        id: image.id.uuidString, imageID: image.cloudflareImageID,
        createdAt: image.createdAt.timeIntervalSinceReferenceDate)
    }
    try await cloudflareImagesClient.verifyUploadedImage(id: body.imageID, userID: userID)
    let id = UUID()
    let createdAt = Date()
    _ = try await database.execute(
      "INSERT INTO images (id,user_id,cloudflare_image_id,created_at) VALUES($1,$2,$3,$4) ON CONFLICT (cloudflare_image_id) DO NOTHING",
      id, userID, body.imageID, createdAt)
    guard
      let image = try await database.first(
        ImageRecord.self, "SELECT * FROM images WHERE cloudflare_image_id=$1", body.imageID),
      image.userID == userID
    else { throw AppError(status: .badRequest, code: "bad_request") }
    return .init(
      id: image.id.uuidString, imageID: image.cloudflareImageID,
      createdAt: image.createdAt.timeIntervalSinceReferenceDate)
  }

  func imageRecord(imageID: UUID) async throws -> ImageRecord? {
    let key = "image:\(imageID.uuidString)"
    if let image = await cached(ImageRecord.self, key: key) { return image }
    let image = try await database.first(
      ImageRecord.self, "SELECT * FROM images WHERE id=$1", imageID)
    if let image { await store(image, key: key) }
    return image
  }

  func resolveImageURL(imageID: UUID?) async -> String? {
    guard let imageID else { return nil }
    do {
      guard let image = try await imageRecord(imageID: imageID) else { return nil }
      let key = "image_url:\(image.userID.uuidString):\(image.cloudflareImageID)"
      if let url = await cached(String.self, key: key) { return url }
      let url = try await cloudflareImagesClient.imageURL(
        id: image.cloudflareImageID, userID: image.userID
      ).absoluteString
      await store(url, key: key)
      return url
    } catch {
      logger.warning(
        "Image URL unavailable",
        metadata: AppLogMetadata.make(eventName: "image.url_failed", error: error))
      return nil
    }
  }

  func wineStyles() async throws -> [Components.Schemas.WineStyle] {
    try await database.query(WineStyleRecord.self, "SELECT * FROM wine_styles ORDER BY name").map(
      Components.Schemas.WineStyle.init)
  }
  func wineRegionTypes() async throws -> [Components.Schemas.WineRegionType] {
    try await database.query(
      WineRegionTypeRecord.self, "SELECT * FROM wine_region_types ORDER BY name"
    ).map(Components.Schemas.WineRegionType.init)
  }
  func wineRegions() async throws -> [Components.Schemas.WineRegion] {
    try await database.query(WineRegionRecord.self, "SELECT * FROM wine_regions ORDER BY name").map(
      Components.Schemas.WineRegion.init)
  }
  func wineVarieties() async throws -> [Components.Schemas.WineVariety] {
    let varieties = try await database.query(
      WineVarietyRecord.self, "SELECT * FROM wine_varieties ORDER BY name")
    let links = try await database.query(
      WineVarietyStyleRecord.self, "SELECT * FROM wine_variety_styles")
    let groups = Dictionary(grouping: links, by: \.wineVarietyID)
    return varieties.map {
      .init(
        $0,
        wineStyleIDs: groups[$0.id, default: []].map(\.wineStyleID).sorted {
          $0.uuidString < $1.uuidString
        })
    }
  }
}
