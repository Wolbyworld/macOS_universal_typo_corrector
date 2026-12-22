import CryptoKit
import Foundation

// Verify the exact stapled archive with the public key embedded in the app.
enum VerificationError: Error { case missingSignature, invalidSignature }
guard CommandLine.arguments.count == 4,
      let publicKey = Data(base64Encoded: CommandLine.arguments[1]) else {
    throw VerificationError.invalidSignature
}
let file = URL(fileURLWithPath: CommandLine.arguments[2])
let enclosure = try String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8)
let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
guard let prefix = enclosure.range(of: "sparkle:edSignature=\""),
      let end = enclosure[prefix.upperBound...].firstIndex(of: "\""),
      let signature = Data(base64Encoded: String(enclosure[prefix.upperBound..<end])),
      enclosure.contains("length=\"\(bytes.count)\"") else {
    throw VerificationError.missingSignature
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
guard key.isValidSignature(signature, for: bytes) else {
    throw VerificationError.invalidSignature
}
