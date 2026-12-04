import Foundation
import Garuda

protocol CloudflareImagesClientProtocol: Sendable {
  func createDirectUploadURL(userID: UUID) async throws -> CloudflareDirectUpload
  func verifyUploadedImage(id: String, userID: UUID) async throws
  func imageURL(id: String, userID: UUID) async throws -> URL
}
struct CloudflareDirectUpload: Sendable, Hashable {
  var id: String
  var uploadURL: URL
}

struct CloudflareImagesClient: CloudflareImagesClientProtocol {
  let accountID: String
  let apiToken: String

  private struct Envelope<T: Decodable>: Decodable {
    let success: Bool
    let result: T?
  }
  private struct Upload: Decodable {
    let id: String
    let uploadURL: String
  }
  private struct Image: Decodable {
    let id: String
    let meta: [String: String]?
    let requireSignedURLs: Bool
    let variants: [String]
    let draft: Bool?
  }

  private var baseURL: String {
    "https://api.cloudflare.com/client/v4/accounts/\(accountID)/images"
  }
  private var headers: [(String, String)] { [("authorization", "Bearer \(apiToken)")] }

  func createDirectUploadURL(userID: UUID) async throws -> CloudflareDirectUpload {
    let boundary = "vinoguessr-\(UUID().uuidString)"
    let metadata = String(
      decoding: try JSONCoder.encode(["userID": userID.uuidString]), as: UTF8.self)
    let body =
      "--\(boundary)\r\nContent-Disposition: form-data; name=\"metadata\"\r\n\r\n\(metadata)\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"requireSignedURLs\"\r\n\r\nfalse\r\n--\(boundary)--\r\n"
    var client = Garuda.HTTPClient()
    client.timeout = .seconds(10)
    client.totalTimeout = .seconds(15)
    do {
      let response = try await client.post(
        baseURL + "/v2/direct_upload", body: Array(body.utf8),
        contentType: "multipart/form-data; boundary=\(boundary)", headers: headers)
      let decoded = try JSONCoder.decode(Envelope<Upload>.self, from: response.body)
      guard (200..<300).contains(response.status), decoded.success, let upload = decoded.result,
        let url = URL(string: upload.uploadURL), url.scheme == "https"
      else { throw AppError(status: .badRequest, code: "image_upload_failed") }
      return .init(id: upload.id, uploadURL: url)
    } catch { throw AppError(status: .badRequest, code: "image_upload_failed") }
  }

  private func uploadedImage(id: String, userID: UUID) async throws -> Image {
    guard
      let escaped = id.addingPercentEncoding(
        withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_")))
    else { throw AppError(status: .badRequest, code: "image_invalid") }
    var client = Garuda.HTTPClient()
    client.timeout = .seconds(10)
    client.totalTimeout = .seconds(15)
    do {
      let response = try await client.get(baseURL + "/v1/" + escaped, headers: headers)
      let decoded = try JSONCoder.decode(Envelope<Image>.self, from: response.body)
      guard (200..<300).contains(response.status), decoded.success, let image = decoded.result,
        image.id == id, image.meta?["userID"] == userID.uuidString, !image.requireSignedURLs,
        image.draft != true
      else { throw AppError(status: .badRequest, code: "image_invalid") }
      return image
    } catch { throw AppError(status: .badRequest, code: "image_invalid") }
  }
  func verifyUploadedImage(id: String, userID: UUID) async throws {
    _ = try await uploadedImage(id: id, userID: userID)
  }
  func imageURL(id: String, userID: UUID) async throws -> URL {
    let image = try await uploadedImage(id: id, userID: userID)
    guard let value = image.variants.first, let url = URL(string: value), url.scheme == "https"
    else { throw AppError(status: .badRequest, code: "image_url_missing") }
    return url
  }
}
