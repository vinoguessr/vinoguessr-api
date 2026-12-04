import Foundation

private enum Base64URLDecodingError: Error { case invalidEncoding }

extension String {
  func base64URLDecodedBytes() throws -> [UInt8] {
    guard
      utf8.allSatisfy({ byte in
        (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
          || byte == 45 || byte == 95 || byte == 61
      })
    else { throw Base64URLDecodingError.invalidEncoding }
    let standard = replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let padded = standard + String(repeating: "=", count: (4 - standard.utf8.count % 4) % 4)
    guard let bytes = Data(base64Encoded: padded) else {
      throw Base64URLDecodingError.invalidEncoding
    }
    return Array(bytes)
  }
}

extension Collection where Element == UInt8 {
  func base64URLEncodedStringValue() -> String {
    Data(self).base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
}
