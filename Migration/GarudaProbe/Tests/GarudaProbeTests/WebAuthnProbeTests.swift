import CBOR
import Crypto
import Foundation
import Garuda
import GarudaTesting
import Testing
import WebAuthn

private struct SignedAssertion {
  let privateKey = P256.Signing.PrivateKey()
  let credentialID = Array(Foundation.UUID().uuidString.utf8)

  var publicKey: [UInt8] {
    let point = Array(privateKey.publicKey.x963Representation)
    return CBOR.map([
      .unsignedInt(1): .unsignedInt(2), .unsignedInt(3): .negativeInt(6),
      .negativeInt(0): .unsignedInt(1),
      .negativeInt(1): .byteString(Array(point[1..<33])),
      .negativeInt(2): .byteString(Array(point[33..<65])),
    ]).encode()
  }

  func request(
    challenge: [UInt8], rp: String = "localhost",
    origin: String = "http://localhost:8080", tampered: Bool = false
  ) throws -> [UInt8] {
    let client = try JSONSerialization.data(
      withJSONObject: [
        "type": "webauthn.get", "challenge": base64URL(challenge), "origin": origin,
      ], options: .sortedKeys)
    let authenticator = Array(SHA256.hash(data: Data(rp.utf8))) + [UInt8(0x05), 0, 0, 0, 1]
    let message = authenticator + Array(SHA256.hash(data: client))
    var signature = Array(try privateKey.signature(for: message).derRepresentation)
    if tampered { signature[signature.count - 1] ^= 1 }
    return Array(
      try JSONSerialization.data(withJSONObject: [
        "id": base64URL(credentialID), "rawId": base64URL(credentialID), "type": "public-key",
        "response": [
          "clientDataJSON": base64URL(client), "authenticatorData": base64URL(authenticator),
          "signature": base64URL(signature),
        ],
      ]))
  }

  private func base64URL(_ bytes: some Sequence<UInt8>) -> String {
    Data(bytes).base64EncodedString().replacing("+", with: "-").replacing("/", with: "_")
      .replacing("=", with: "")
  }
}

@Test func webAuthnVerifiesSignedAssertionsInsideGarudaTypedHandler() throws {
  let manager = WebAuthnManager(
    configuration: .init(
      relyingPartyID: "localhost", relyingPartyName: "Garuda probe",
      relyingPartyOrigin: "http://localhost:8080"))
  let challenge = manager.beginAuthentication().challenge
  let assertion = SignedAssertion()
  let publicKey = assertion.publicKey
  let app = Application()
  app.post("/authenticate") { (body: Body<AuthenticationCredential>) -> HTTPStatus in
    do {
      let verified = try manager.finishAuthentication(
        credential: body.value, expectedChallenge: challenge, credentialPublicKey: publicKey,
        credentialCurrentSignCount: 0, requireUserVerification: true)
      return verified.newSignCount == 1 ? .ok : .unauthorized
    } catch {
      return .unauthorized
    }
  }
  let client = app.test
  let headers = [("content-type", "application/json")]
  #expect(
    try client.post(
      "/authenticate", body: assertion.request(challenge: challenge), headers: headers
    ).status == .ok)
  let rejected = try [
    assertion.request(challenge: Array(repeating: UInt8(0xff), count: 32)),
    assertion.request(challenge: challenge, rp: "other.invalid"),
    assertion.request(challenge: challenge, origin: "https://other.invalid"),
    assertion.request(challenge: challenge, tampered: true),
  ]
  for body in rejected {
    #expect(try client.post("/authenticate", body: body, headers: headers).status == .unauthorized)
  }
}
