import Foundation
import CryptoKit
import SwiftUI

// One authenticated, encrypted file per correction. The preceding TSV remains untouched.
actor CorrectionHistory {
    static let shared = CorrectionHistory()

    struct Entry: Codable, Identifiable, Sendable {
        var id = UUID()
        var date = Date()
        let input: String
        let correction: String
        let instructions: String
        let model: String
        let inputTokens: Int
        let outputTokens: Int
    }

    static func encode(_ entry: Entry, key: SymmetricKey) throws -> Data {
        let payload = try JSONEncoder().encode(entry)
        let sealed = try AES.GCM.seal(payload, using: key)
        guard let data = sealed.combined else { throw LocalKeys.Failure.invalidItem }
        return data
    }

    static func decode(_ bytes: Data, key: SymmetricKey) throws -> Entry {
        let sealed = try AES.GCM.SealedBox(combined: bytes)
        let data = try AES.GCM.open(sealed, using: key)
        return try JSONDecoder().decode(Entry.self, from: data)
    }

    private func directory() throws -> URL {
        let manager = FileManager.default
        let base = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent("Luzia/PrivateHistory", isDirectory: true)
        try manager.createDirectory(at: dir, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        return dir
    }

    func save(_ entry: Entry) throws {
        let dir = try directory()
        let stored = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let key = try LocalKeys.historyKey(create: !stored.contains { $0.hasSuffix(".sealed") })
        let data = try Self.encode(entry, key: key)
        let stamp = Int64(entry.date.timeIntervalSince1970 * 1000)
        let destination = dir.appendingPathComponent("\(stamp)-\(entry.id).sealed")
        guard FileManager.default.createFile(atPath: destination.path, contents: data,
                                             attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
    }

    func recent() throws -> [Entry] {
        let dir = try directory()
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasSuffix(".sealed") }.sorted(by: >).prefix(100)
        guard !names.isEmpty else { return [] }
        let key = try LocalKeys.historyKey(create: false)
        return try names.map { name in
            try Self.decode(Data(contentsOf: dir.appendingPathComponent(name)), key: key)
        }
    }
}

struct PrivateHistoryView: View {
    @State private var entries: [CorrectionHistory.Entry] = []
    @State private var problem = false
    @State private var unlocked = false
    @State private var currentRequest: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Local correction history").font(.headline)
            Text("The last 100 corrections are available on this Mac. Earlier TSV files are unchanged.")
                .font(.caption).foregroundStyle(.secondary)
            if unlocked {
                Button("Hide history") { hide() }
                if entries.isEmpty { Text("No new corrections yet.") }
                List(entries) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.date, style: .date).font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: item.input).foregroundStyle(.secondary)
                        Text(verbatim: item.correction)
                    }.textSelection(.enabled).padding(.vertical, 5)
                }
            } else {
                Button("Show saved corrections") {
                    let request = UUID()
                    currentRequest = request
                    Task {
                        do {
                            let recent = try await CorrectionHistory.shared.recent()
                            guard currentRequest == request, NSApp.isActive else { return }
                            entries = recent
                            problem = false
                            unlocked = true
                        } catch { problem = true }
                    }
                }
                if problem { Text("History unavailable. Check this Mac’s Keychain.").foregroundStyle(.red) }
            }
            Spacer()
        }
        .padding()
        .onDisappear { hide() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in hide() }
    }

    private func hide() {
        currentRequest = nil
        entries = []
        unlocked = false
    }
}
