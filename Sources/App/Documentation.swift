import Foundation
import Garuda

struct UserIDs: RequestExtractor, OpenAPIExtractorDescribing {
  let ids: [String]
  private struct QueryValue: Decodable { let ids: String }
  static func extract(from request: borrowing Request, parameter: inout Int) async throws -> UserIDs
  {
    let value = try await Query<QueryValue>.extract(from: request, parameter: &parameter).value
    return UserIDs(
      ids: value.ids.split(separator: ",", omittingEmptySubsequences: false).map(String.init))
  }
  static func describe(_ operation: OpenAPIOperation) {
    operation.parameter(
      "ids", in: .query, required: true, description: "Comma-separated user UUIDs",
      schema: ["type": "array", "items": ["type": "string", "format": "uuid"]])
  }
}

func generatedOpenAPI(_ app: Application) throws -> String {
  let problems = app.documentProblems(apiInfo)
  guard problems.isEmpty else { throw DocumentationError(problems: problems) }
  guard
    var document = try JSONSerialization.jsonObject(with: Data(app.openAPIJSON(apiInfo).utf8))
      as? [String: Any],
    var paths = document["paths"] as? [String: Any], var users = paths["/users"] as? [String: Any],
    var get = users["get"] as? [String: Any],
    var parameters = get["parameters"] as? [[String: Any]],
    var components = document["components"] as? [String: Any],
    var schemas = components["schemas"] as? [String: Any]
  else {
    throw DocumentationError(problems: ["Generated document is missing API contract structures"])
  }
  applySchemaMetadata(to: &schemas)
  components["schemas"] = schemas
  document["components"] = components
  for index in parameters.indices where parameters[index]["name"] as? String == "ids" {
    // Garuda 2.2 exposes parameter schemas, but not serialization style metadata.
    parameters[index]["style"] = "form"
    parameters[index]["explode"] = false
  }
  for (path, raw) in paths {
    guard var methods = raw as? [String: Any] else { continue }
    for (method, operation) in methods {
      guard var value = operation as? [String: Any],
        var params = value["parameters"] as? [[String: Any]]
      else { continue }
      for index in params.indices {
        let name = params[index]["name"] as? String
        if (params[index]["in"] as? String == "path"
          && ["event_id", "question_id", "user_id"].contains(name ?? "")) || name == "email"
        {
          var schema = params[index]["schema"] as? [String: Any] ?? [:]
          schema["format"] = name == "email" ? "email" : "uuid"
          params[index]["schema"] = schema
        }
      }
      value["parameters"] = params
      methods[method] = value
    }
    paths[path] = methods
  }
  get["parameters"] = parameters
  users["get"] = get
  paths["/users"] = users
  document["paths"] = paths
  return String(
    decoding: try JSONSerialization.data(
      withJSONObject: document, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]),
    as: UTF8.self)
}
struct DocumentationError: Error { let problems: [String] }

func installRevisionHeader(on app: Application, revision: String?) {
  guard let revision else { return }
  app.use { _, response, next in
    response.onSend { outgoing in
      outgoing.setHeader("x-vinoguessr-revision", revision)
    }
    try await next()
  }
}
