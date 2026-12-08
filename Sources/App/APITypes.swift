import Foundation
import Garuda

enum Components {
  enum Schemas {
    struct APIError: Codable, Sendable {
      var `error`: String
      var `message`: String?
    }
    struct UserToken: Codable, Sendable {
      var `userID`: String
      var `token`: String
      var `tokenExpiredDate`: Double
      var `refreshToken`: String
      var `refreshTokenExpiredDate`: Double
    }
    struct User: Codable, Sendable {
      var `id`: String
      var `email`: String?
    }
    struct UserProfile: Codable, Sendable {
      var `userID`: String
      var `name`: String
      var `imageURL`: String?
      var `createdAt`: Double
    }
    struct Me: Codable, Sendable {
      var `userID`: String
      var `userProfile`: MeUserProfile?
      var `emails`: [Email]

      enum CodingKeys: String, CodingKey { case userID, userProfile, emails }
      func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(userID, forKey: .userID)
        try container.encode(userProfile, forKey: .userProfile)
        try container.encode(emails, forKey: .emails)
      }
    }
    struct MeUserProfile: Codable, Sendable {
      var `name`: String
      var `imageURL`: String?
      var `createdAt`: Double
    }
    struct Email: Codable, Sendable {
      var `email`: String
      var `createdAt`: Double
    }
    struct CreateUserProfileRequest: Codable, Sendable {
      var `name`: String
      var `imageID`: String?
    }
    struct CreateImageUploadURLResponse: Codable, Sendable {
      var `imageID`: String
      var `uploadURL`: String
    }
    struct CreateImageRequest: Codable, Sendable {
      var `imageID`: String
    }
    struct Image: Codable, Sendable {
      var `id`: String
      var `imageID`: String
      var `createdAt`: Double
    }
    struct Event: Codable, Sendable {
      var `id`: String
      var `organizerUserID`: String
      var `title`: String
      var `body`: String
      var `imageID`: String?
      var `imageURL`: String?
      var `venueName`: String
      var `venueAddress`: PostalAddress
      var `venueCoordinate`: GeoCoordinate?
      var `registrationPeriod`: DateTimePeriod?
      var `eventPeriod`: DateTimePeriod
      var `answersPublishedAt`: Double?
      var `capacity`: Int32?
      var `entryFee`: Money?
      var `visibility`: EventVisibility
      var `publishedAt`: Double?
      var `canceledAt`: Double?
      var `regionScoreRules`: [EventRegionScoreRule]
      var `createdAt`: Double
    }
    struct CreateEventRequest: Codable, Sendable {
      var `title`: String
      var `body`: String
      var `imageID`: String?
      var `venueName`: String
      var `venueAddress`: PostalAddress
      var `venueCoordinate`: GeoCoordinate?
      var `registrationPeriod`: DateTimePeriod?
      var `eventPeriod`: DateTimePeriod
      var `answersPublishedAt`: Double?
      var `capacity`: Int32?
      var `entryFee`: Money?
      var `visibility`: EventVisibility
      var `publishedAt`: Double?
      var `canceledAt`: Double?
      var `regionScoreRules`: [CreateEventRegionScoreRuleRequest]?
    }
    struct EventRegionScoreRule: Codable, Sendable {
      var `wineRegionTypeID`: String
      var `points`: Int32
      var `createdAt`: Double
    }
    struct CreateEventRegionScoreRuleRequest: Codable, Sendable {
      var `wineRegionTypeID`: String
      var `points`: Int32
    }
    struct DateTimePeriod: Codable, Sendable {
      var `startsAt`: Double
      var `endsAt`: Double
    }
    struct PostalAddress: Codable, Sendable {
      var `addressLine1`: String
      var `addressLine2`: String?
      var `locality`: String?
      var `administrativeArea`: String?
      var `postalCode`: String?
      var `countryCode`: String
    }
    struct GeoCoordinate: Codable, Sendable {
      var `latitude`: Double
      var `longitude`: Double
    }
    struct Money: Codable, Sendable {
      var `minorAmount`: Int64
      var `currencyCode`: String
    }
    enum EventVisibility: String, Codable, Sendable, CaseIterable {
      case `public`
      case `unlisted`
      case `private`
    }
    struct EventParticipant: Codable, Sendable {
      var `id`: String
      var `eventID`: String
      var `userID`: String
      var `status`: EventParticipantStatus
      var `createdAt`: Double
    }
    enum EventParticipantStatus: String, Codable, Sendable, CaseIterable {
      case `registered`
      case `waitlisted`
      case `canceled`
      case `attended`
    }
    struct UpdateEventParticipantRequest: Codable, Sendable {
      var `status`: EventParticipantStatus
    }
    struct EventQuestion: Codable, Sendable {
      var `id`: String
      var `eventID`: String
      var `questionNumber`: Int32
      var `imageID`: String?
      var `imageURL`: String?
      var `note`: String?
      var `createdAt`: Double
    }
    struct CreateEventQuestionRequest: Codable, Sendable {
      var `questionNumber`: Int32
      var `imageID`: String?
      var `note`: String?
    }
    struct CreateEventQuestionCorrectAnswerRequest: Codable, Sendable {
      var `wineRegionID`: String?
      var `vintage`: Int32?
      var `alcoholByVolume`: Double?
      var `wineVarietyIDs`: [String]
    }
    struct EventQuestionCorrectAnswer: Codable, Sendable {
      var `id`: String
      var `eventQuestionID`: String
      var `wineRegionID`: String?
      var `vintage`: Int32?
      var `alcoholByVolume`: Double?
      var `wineVarietyIDs`: [String]
      var `createdAt`: Double
    }
    struct CreateEventQuestionResponseRequest: Codable, Sendable {
      var `wineRegionID`: String?
      var `vintage`: Int32?
      var `alcoholByVolume`: Double?
      var `note`: String?
      var `wineVarietyIDs`: [String]
    }
    struct EventQuestionResponse: Codable, Sendable {
      var `id`: String
      var `eventQuestionID`: String
      var `userID`: String
      var `wineRegionID`: String?
      var `vintage`: Int32?
      var `alcoholByVolume`: Double?
      var `note`: String?
      var `wineVarietyIDs`: [String]
      var `submittedAt`: Double
    }
    struct WineStyle: Codable, Sendable {
      var `id`: String
      var `code`: String
      var `name`: String
    }
    struct WineVariety: Codable, Sendable {
      var `id`: String
      var `name`: String
      var `wineStyleIDs`: [String]
    }
    struct WineRegionType: Codable, Sendable {
      var `id`: String
      var `code`: String
      var `name`: String
    }
    struct WineRegion: Codable, Sendable {
      var `id`: String
      var `parentRegionID`: String?
      var `wineRegionTypeID`: String
      var `name`: String
    }
    struct AppleAppSiteAssociation: Codable, Sendable {
      var `webcredentials`: WebCredentials?
      var `appclips`: AppClips?
      var `applinks`: AppLinks?
    }
    struct WebCredentials: Codable, Sendable {
      var `apps`: [String]?
    }
    struct AppClips: Codable, Sendable {
      var `apps`: [String]?
    }
    struct AppLinks: Codable, Sendable {
      var `details`: [AppLinkDetail]?
    }
    struct AppLinkDetail: Codable, Sendable {
      var `appIDs`: [String]?
      var `components`: [String]?
    }
    struct AddPasskey: Codable, Sendable {
      var `challenge`: String
      var `id`: String
      var `rawId`: String
      var `type`: String
      var `response`: AuthenticatorAttestation
    }
    struct AuthenticatorAttestation: Codable, Sendable {
      var `clientDataJSON`: String
      var `attestationObject`: String
    }
    struct AuthenticatorAssertion: Codable, Sendable {
      var `clientDataJSON`: String
      var `authenticatorData`: String
      var `signature`: String
      var `userHandle`: String
      var `attestationObject`: String?
    }
    struct CreatePasskeyTokenRequest: Codable, Sendable {
      var `challenge`: String
      var `id`: String
      var `rawId`: String
      var `type`: String
      var `authenticatorAttachment`: String?
      var `response`: AuthenticatorAssertion
    }
    struct CreateEmailTokenRequest: Codable, Sendable {
      var `challenge`: String
      var `email`: String
      var `otp`: String
    }
    struct ConfirmEmailRequest: Codable, Sendable {
      var `email`: String
      var `otp`: String
    }
  }
}
