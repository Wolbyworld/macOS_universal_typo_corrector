import Foundation
import Security

// Read the signed application's entitlements, including DER-only signatures.
// codesign's default display format is intended for people, not plist readers.
enum InspectionFailure: Error { case missingApp, missingEntitlements }

guard CommandLine.arguments.count == 2 else { throw InspectionFailure.missingApp }
let location = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
var reference: SecStaticCode?
guard SecStaticCodeCreateWithPath(location, [], &reference) == errSecSuccess,
      let code = reference else { throw InspectionFailure.missingApp }
var metadata: CFDictionary?
let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
guard SecCodeCopySigningInformation(code, flags, &metadata) == errSecSuccess,
      let attributes = metadata,
      let entitlements = (attributes as NSDictionary)[kSecCodeInfoEntitlementsDict] as? [String: Any],
      !entitlements.isEmpty else { throw InspectionFailure.missingEntitlements }
let output = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
FileHandle.standardOutput.write(output)
