import Foundation
import AppKit

@MainActor protocol CorrectionPasteboard: AnyObject {
    var pasteboardItems: [NSPasteboardItem]? { get }
    var changeCount: Int { get }
    func clearContents() -> Int
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool
    func string(forType type: NSPasteboard.PasteboardType) -> String?
    func data(forType type: NSPasteboard.PasteboardType) -> Data?
}

extension NSPasteboard: CorrectionPasteboard {}

@MainActor final class ClipboardManager {
    private let pasteboard: any CorrectionPasteboard
    private var saved: [NSPasteboardItem]?
    private var ownedGeneration: Int?
    private var copiedRTF: Data?
    private var waitingForResponse = false

    init(pasteboard: any CorrectionPasteboard = NSPasteboard.general) { self.pasteboard = pasteboard }

    static func mayRestore(owned: Int?, actual: Int) -> Bool { owned == actual }
    var ownsContents: Bool { Self.mayRestore(owned: ownedGeneration, actual: pasteboard.changeCount) }

    func snapshot() throws -> Int {
        let initial = pasteboard.changeCount
        let copies = try (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), copy.setData(data, forType: type)
                else { throw ClipboardError.unavailable }
            }
            return copy
        }
        guard pasteboard.changeCount == initial else { throw ClipboardError.changed }
        saved = copies
        ownedGeneration = nil
        return initial
    }

    func confirmCopy(after initial: Int, text: String) async throws {
        let until = ContinuousClock.now + .milliseconds(1500)
        while pasteboard.changeCount == initial && ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(20))
        }
        let count = pasteboard.changeCount
        guard count != initial, let actual = pasteboard.string(forType: .string),
              actual.utf8.elementsEqual(text.utf8),
              count == pasteboard.changeCount else { throw ClipboardError.changed }
        ownedGeneration = count
        copiedRTF = pasteboard.data(forType: .rtf)
        guard ownsContents, let saved else { throw ClipboardError.changed }
        // Do not leave selected text on the system clipboard during the network call.
        ownedGeneration = pasteboard.clearContents()
        if !saved.isEmpty {
            guard pasteboard.writeObjects(saved) else { throw ClipboardError.unavailable }
        }
        ownedGeneration = pasteboard.changeCount
        self.saved = nil
        waitingForResponse = true
    }

    func restoreIfOwned() {
        defer {
            saved = nil
            ownedGeneration = nil
            copiedRTF = nil
            waitingForResponse = false
        }
        guard let saved, ownsContents else { return }
        _ = pasteboard.clearContents()
        if !saved.isEmpty { _ = pasteboard.writeObjects(saved) }
    }

    private func getRichText() -> NSAttributedString? {
        guard let data = copiedRTF else { return nil }
        return try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                       documentAttributes: nil)
    }

    func replaceWithCorrection(_ text: String) throws {
        guard ownsContents else { throw ClipboardError.changed }
        if waitingForResponse {
            let expected = ownedGeneration
            let generation = try snapshot()
            guard generation == expected else { throw ClipboardError.changed }
            ownedGeneration = generation
            waitingForResponse = false
        }
        let item = NSPasteboardItem()
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        guard item.setString(text, forType: .string) else { throw ClipboardError.unavailable }
        if !UserDefaults.standard.bool(forKey: "plainTextOnly") {
            addFormatting(text, to: item)
        }
        // Reading rich content can take time. Never erase a copy made in the meantime.
        guard ownsContents else { throw ClipboardError.changed }
        ownedGeneration = pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw ClipboardError.unavailable }
        ownedGeneration = pasteboard.changeCount
    }

    private func addFormatting(_ text: String, to item: NSPasteboardItem) {
        let escaped = text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
        item.setData(Data("<html><body>\(escaped)</body></html>".utf8), forType: .html)
        if let originalRichText = getRichText(), !text.isEmpty, originalRichText.length > 0 {
            let attributedString = NSMutableAttributedString(string: text)
            let originalRange = NSRange(location: 0, length: originalRichText.length)

            originalRichText.enumerateAttributes(in: originalRange, options: []) { attributes, attrRange, _ in
                let newTextLength = attributedString.length
                let newRange = NSRange(
                    location: min(attrRange.location, newTextLength),
                    length: min(attrRange.length, max(0, newTextLength - attrRange.location))
                )
                if newRange.location < newTextLength && newRange.length > 0 {
                    attributedString.addAttributes(attributes, range: newRange)
                }
            }

            do {
                let rtfOptions: [NSAttributedString.DocumentAttributeKey: Any] = [
                    .documentType: NSAttributedString.DocumentType.rtf
                ]
                let rtfData = try attributedString.data(
                    from: NSRange(location: 0, length: attributedString.length),
                    documentAttributes: rtfOptions)
                item.setData(rtfData, forType: .rtf)
            } catch { /* The plain text and HTML representations are still available. */ }
        }
    }
}

enum ClipboardError: Error { case unavailable, changed }
