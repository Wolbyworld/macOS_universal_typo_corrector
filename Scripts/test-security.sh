#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
name="Luzia Universal Typo Correcter"
plutil -lint Config/Info.plist "$name/Luzia_Universal_Typo_Correcter.entitlements"
bash -n release.sh
bash Scripts/test-release-preflight.sh
xcrun swiftc -typecheck Scripts/VerifyUpdate.swift
xcodebuild -project "$name.xcodeproj" -scheme "$name" -destination 'platform=macOS' \
    -configuration Debug -onlyUsePackageVersionsFromResolvedFile \
    -only-testing:"${name}Tests" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual \
    DEVELOPMENT_TEAM='' test
