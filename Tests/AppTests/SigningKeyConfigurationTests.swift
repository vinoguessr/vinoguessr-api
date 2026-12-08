import Crypto
import Foundation
import Testing

@testable import App

struct SigningKeyConfigurationTests {
  @Test(arguments: [UInt8(255), UInt8(251)])
  func supportedEncodingsPreserveTheExistingSigningKey(_ byte: UInt8) throws {
    let seed = Data(repeating: byte, count: 32)
    let existing = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
    let standard = seed.base64EncodedString()
    let url = seed.base64URLEncodedStringValue()
    let now = Date().timeIntervalSince1970
    for encoded in [standard, url, url + "="] {
      let keys = try makeJWTKeys(
        encodedPrivateKey: encoded,
        configuration: .init(issuer: "vinoguessr-api", audience: "vinoguessr-app"))
      let token = try keys.sign(
        AuthenticationClaims(
          tokenType: "token", jti: UUID().uuidString, iss: "vinoguessr-api",
          aud: ["vinoguessr-app"], iat: now, sub: UUID().uuidString, exp: now + 300))
      let parts = token.split(separator: ".").map(String.init)
      #expect(
        existing.publicKey.isValidSignature(
          try parts[2].base64URLDecodedBytes(), for: Data((parts[0] + "." + parts[1]).utf8)))
    }
  }

  @Test func malformedEncodingAndWrongLengthAreRejectedWithoutDisclosingTheKey() throws {
    let valid = Data(repeating: 255, count: 32).base64EncodedString()
    let invalid =
      ["*invalid*", " " + valid, valid + "\n"]
      + [31, 33, 64].map { Data(repeating: 255, count: $0).base64URLEncodedStringValue() }
    for encoded in invalid {
      do {
        _ = try makeJWTKeys(
          encodedPrivateKey: encoded,
          configuration: .init(issuer: "vinoguessr-api", audience: "vinoguessr-app"))
        Issue.record("Invalid signing key was accepted")
      } catch let error as AppError {
        #expect(error.code == "invalid_signing_key")
        #expect(error.message == nil)
      }
    }
  }
}
