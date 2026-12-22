import SwiftUI

struct PopoverView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "textformat.abc.dottedunderline")
                    .font(.title)

                Text("Luzia Typo Correcter")
                    .font(.headline)

                Spacer()
            }
            .padding(.bottom, 5)

            Divider()

            // Quick status section
            Group {
                HStack {
                    Text("Private server")
                        .bold()

                    Text(appState.enrollmentID.isEmpty ? "Not Set" : "Configured")
                        .foregroundColor(appState.enrollmentID.isEmpty ? .red : .green)

                    if appState.enrollmentID.isEmpty {
                        Button("Set") {
                            (NSApp.delegate as? AppDelegate)?.openPreferences()
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    }
                }

                HStack {
                    Text("Model:")
                        .bold()

                    Text(appState.selectedModel)
                }

                HStack {
                    Text("Shortcut:")
                        .bold()

                    Text("⇧⌘G")
                }
            }

            Divider()

            // Action buttons
            VStack(spacing: 12) {
                Button("Open Preferences...") {
                    (NSApp.delegate as? AppDelegate)?.openPreferences()
                }
                .frame(maxWidth: .infinity)

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .frame(width: 250)
    }
}
