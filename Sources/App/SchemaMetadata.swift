import Foundation

struct PropertyMetadata: Sendable {
  var format: String? = nil
  var minimum: Int? = nil
  var maximum: Int? = nil
  var minLength: Int? = nil
  var maxLength: Int? = nil
  var uniqueItems: Bool? = nil
  var itemFormat: String? = nil
  var nullable: Bool = false
}

let schemaMetadata: [String: [String: PropertyMetadata]] = [
  "UserToken": [
    "userID": .init(format: "uuid"),
    "tokenExpiredDate": .init(format: "double"),
    "refreshTokenExpiredDate": .init(format: "double"),
  ],
  "User": [
    "id": .init(format: "uuid"),
    "email": .init(format: "email"),
  ],
  "UserProfile": [
    "userID": .init(format: "uuid"),
    "imageURL": .init(format: "uri", nullable: true),
    "createdAt": .init(format: "double"),
  ],
  "Me": [
    "userID": .init(format: "uuid")
  ],
  "MeUserProfile": [
    "imageURL": .init(format: "uri", nullable: true),
    "createdAt": .init(format: "double"),
  ],
  "Email": [
    "email": .init(format: "email"),
    "createdAt": .init(format: "double"),
  ],
  "CreateUserProfileRequest": [
    "name": .init(minLength: 1, maxLength: 100),
    "imageID": .init(format: "uuid"),
  ],
  "Image": [
    "id": .init(format: "uuid"),
    "createdAt": .init(format: "double"),
  ],
  "Event": [
    "id": .init(format: "uuid"),
    "organizerUserID": .init(format: "uuid"),
    "imageID": .init(format: "uuid"),
    "imageURL": .init(format: "uri"),
    "answersPublishedAt": .init(format: "double"),
    "capacity": .init(format: "int32"),
    "publishedAt": .init(format: "double"),
    "canceledAt": .init(format: "double"),
    "createdAt": .init(format: "double"),
  ],
  "CreateEventRequest": [
    "imageID": .init(format: "uuid"),
    "answersPublishedAt": .init(format: "double", nullable: true),
    "capacity": .init(format: "int32"),
    "publishedAt": .init(format: "double", nullable: true),
    "canceledAt": .init(format: "double", nullable: true),
  ],
  "EventRegionScoreRule": [
    "wineRegionTypeID": .init(format: "uuid"),
    "points": .init(format: "int32", minimum: 0),
    "createdAt": .init(format: "double"),
  ],
  "CreateEventRegionScoreRuleRequest": [
    "wineRegionTypeID": .init(format: "uuid"),
    "points": .init(format: "int32", minimum: 0),
  ],
  "DateTimePeriod": [
    "startsAt": .init(format: "double"),
    "endsAt": .init(format: "double"),
  ],
  "GeoCoordinate": [
    "latitude": .init(format: "double"),
    "longitude": .init(format: "double"),
  ],
  "Money": [
    "minorAmount": .init(format: "int64")
  ],
  "EventParticipant": [
    "id": .init(format: "uuid"),
    "eventID": .init(format: "uuid"),
    "userID": .init(format: "uuid"),
    "createdAt": .init(format: "double"),
  ],
  "EventQuestion": [
    "id": .init(format: "uuid"),
    "eventID": .init(format: "uuid"),
    "questionNumber": .init(format: "int32"),
    "imageID": .init(format: "uuid"),
    "imageURL": .init(format: "uri"),
    "createdAt": .init(format: "double"),
  ],
  "CreateEventQuestionRequest": [
    "questionNumber": .init(format: "int32"),
    "imageID": .init(format: "uuid"),
  ],
  "CreateEventQuestionCorrectAnswerRequest": [
    "wineRegionID": .init(format: "uuid"),
    "vintage": .init(format: "int32", minimum: 1),
    "alcoholByVolume": .init(format: "double", minimum: 0, maximum: 100),
    "wineVarietyIDs": .init(uniqueItems: true, itemFormat: "uuid"),
  ],
  "EventQuestionCorrectAnswer": [
    "id": .init(format: "uuid"),
    "eventQuestionID": .init(format: "uuid"),
    "wineRegionID": .init(format: "uuid"),
    "vintage": .init(format: "int32", minimum: 1),
    "alcoholByVolume": .init(format: "double", minimum: 0, maximum: 100),
    "wineVarietyIDs": .init(uniqueItems: true, itemFormat: "uuid"),
    "createdAt": .init(format: "double"),
  ],
  "CreateEventQuestionResponseRequest": [
    "wineRegionID": .init(format: "uuid"),
    "vintage": .init(format: "int32", minimum: 1),
    "alcoholByVolume": .init(format: "double", minimum: 0, maximum: 100),
    "wineVarietyIDs": .init(uniqueItems: true, itemFormat: "uuid"),
  ],
  "EventQuestionResponse": [
    "id": .init(format: "uuid"),
    "eventQuestionID": .init(format: "uuid"),
    "userID": .init(format: "uuid"),
    "wineRegionID": .init(format: "uuid"),
    "vintage": .init(format: "int32", minimum: 1),
    "alcoholByVolume": .init(format: "double", minimum: 0, maximum: 100),
    "wineVarietyIDs": .init(uniqueItems: true, itemFormat: "uuid"),
    "submittedAt": .init(format: "double"),
  ],
  "WineStyle": [
    "id": .init(format: "uuid")
  ],
  "WineVariety": [
    "id": .init(format: "uuid"),
    "wineStyleIDs": .init(itemFormat: "uuid"),
  ],
  "WineRegionType": [
    "id": .init(format: "uuid")
  ],
  "WineRegion": [
    "id": .init(format: "uuid"),
    "parentRegionID": .init(format: "uuid"),
    "wineRegionTypeID": .init(format: "uuid"),
  ],
  "CreateEmailTokenRequest": [
    "email": .init(format: "email")
  ],
  "ConfirmEmailRequest": [
    "email": .init(format: "email")
  ],
]

func applySchemaMetadata(to components: inout [String: Any]) {
  let aliases = [
    "EmailTokenRequest": "CreateEmailTokenRequest", "VerifyEmailRequest": "ConfirmEmailRequest",
  ]
  for (name, raw) in components {
    guard var schema = raw as? [String: Any],
      var properties = schema["properties"] as? [String: [String: Any]]
    else { continue }
    for (property, metadata) in schemaMetadata[aliases[name] ?? name, default: [:]] {
      guard var value = properties[property] else { continue }
      if let format = metadata.format { value["format"] = format }
      if let minimum = metadata.minimum { value["minimum"] = minimum }
      if let maximum = metadata.maximum { value["maximum"] = maximum }
      if let minLength = metadata.minLength { value["minLength"] = minLength }
      if let maxLength = metadata.maxLength { value["maxLength"] = maxLength }
      if let uniqueItems = metadata.uniqueItems { value["uniqueItems"] = uniqueItems }
      if let format = metadata.itemFormat {
        var items = value["items"] as? [String: Any] ?? [:]
        items["format"] = format
        value["items"] = items
      }
      if metadata.nullable {
        if let type = value["type"] as? String {
          value["type"] = [type, "null"]
        } else if value["$ref"] != nil {
          value = ["anyOf": [value, ["type": "null"]]]
        }
      }
      properties[property] = value
    }
    schema["properties"] = properties
    if name == "Me" {
      schema["required"] = ["userID", "userProfile", "emails"]
      properties["userProfile"] = [
        "anyOf": [["$ref": "#/components/schemas/MeUserProfile"], ["type": "null"]]
      ]
      schema["properties"] = properties
    }
    components[name] = schema
  }
}
