# Release and verification

Use a clean dedicated checkout on the assigned Mac with Xcode, an existing Apple Developer team, Developer ID signing assets, a notarytool Keychain profile and the existing Sparkle EdDSA signing key. Never check in credentials, private endpoints, histories or signed products. Confirm that the update feed and distribution channel are approved for this build.

## Build

Run the tests first. The test script runs synthetic release checks and the macOS unit tests. It does not call a live provider or use the general pasteboard for fixtures.

```sh
bash Scripts/test-security.sh
```

On the assigned signing Mac, set `DEVELOPMENT_TEAM` to the existing team ID and `NOTARY_PROFILE` to the existing notarytool Keychain profile name. Run `bash release.sh --preflight` to check access without building or submitting an archive. This requires a clean checkout and network access.

1. Check for a valid Developer ID Application identity for the specified team.
2. Resolve the pinned Sparkle package in a private build directory. Its `generate_keys -p` command only looks up the existing public key. The key must match `SUPublicEDKey` in `Config/Info.plist`.
3. Authenticate to Apple with `notarytool history`. The script discards the returned history and diagnostics.

If a check fails, stop. Check the assigned Mac, its Keychain session and the approved account records. Keep the original keys on that Mac. A successful check confirms access only.

Run `bash release.sh` only after approval for Apple submission. It repeats these checks, exports a Developer ID application, checks its runtime, team, sandbox, entitlements and feed, submits it for notarization, staples and assesses the result, then checks its Sparkle signature against the bundled public key. A successful run prints the verified ZIP path in a unique build directory. Treat artifacts left behind by any failed run as unusable.

Legacy installer, enterprise, quick-deploy and disk image scripts now point at the same staging process. No script here stops, replaces or launches an installed application, updates the appcast, uploads a release to GitHub or changes signing keys. Approve distribution separately. Existing builds without working update metadata need a manual first replacement. Preserve the previous application and its history, verify the new bundle and its access to device-only Keychain items first.

## Preflight before release

- Use synthetic text and a controlled test endpoint. A missing, redirected or incompatible route must stop after HEAD. Confirm no POST, no device credential, and no change to the selected text. Confirm a matching private route on port 10443 receives HEAD then POST.
- Confirm one enrolled Mac can complete a synthetic correction and read that encrypted entry after relaunch. Verify that the old TSV timestamp stays unchanged. Confirm a revoked installation loses access.
- Test a normal text field, rich text, plain text mode, Finder, a file dialog, an excluded app and a secure field. Change the window, active field or selection during another request. Confirm no text goes to an unintended field. Copy a new item during a request and confirm it survives.
- Test a network interruption and a truncated provider response. Confirm the original selection remains intact. Check that no credentials, selected text, prompts or results appear in diagnostics.
- Check Accessibility permission behavior again with the signed installation. Verify Sparkle recognizes the feed and validates the exact staged ZIP before publishing a separately approved release. Keep the public key stable.
