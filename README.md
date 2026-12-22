# Luzia Universal Typo Correcter

A private Mac menu-bar client for selected-text corrections. This version needs an enrolled device and the paired private service. Earlier shared credentials and direct provider settings cannot authorize corrections.

## Set up

1. Use a verified Developer ID build. Connect to the intended tailnet. Open Preferences and enter the operator-confirmed Tailscale machine name in the form `machine.tailnet.ts.net`. The app accepts HTTPS on port 10443 only and refuses redirects.
2. Press **Use server**. Give the server operator only the displayed device ID, a SHA-256 digest. Each server gets a separate, randomly generated 256-bit credential in this Mac's non-synchronizing Keychain. The server operator must bind the ID to the correct Tailscale login. Configured means the Mac has its local credential. Successful enrollment requires a verified correction.
3. Grant Accessibility permission to the verified app. Select text in a supported editable field and press **⇧⌘G**. Choose GPT-OSS 20B or 120B. Only the selected text, configured instructions and fixed request settings go to the correction service, which sends the text and instructions to Groq.

Before each correction the Mac sends a HEAD request to the same path without a device credential or text. A missing or unexpected Typo protocol marker cancels the correction. This check catches routing mistakes. Always verify the server name with the operator. TLS, Tailscale access rules and device enrollment remain necessary.

The client checks the current process, window, field, selected range, text, secure-input status and clipboard before pasting. It skips unverifiable and protected fields. Some apps do not expose enough Accessibility information. Normal clipboard operations can be seen by clipboard managers. A short-lived clipboard copy is restored while the service responds. A later user copy takes priority.

## History

New complete corrections are encrypted locally using a separate AES-GCM key held in the device-only Keychain. Preferences → History shows the most recent 100 on request. Older encrypted records are retained in the app's Application Support directory. The original plaintext TSV stays in place and is never appended to or automatically imported. Losing this Mac's history key makes its encrypted records unreadable. If the Keychain is unavailable, the app displays a save failure and never writes plaintext as a fallback.

## Development

Use the Xcode project on macOS. Run `bash Scripts/test-security.sh` for focused tests. The ad hoc test host is for test execution only. It is never installed. Use the [release checklist](SCRIPTS.md) to create a distribution candidate.
