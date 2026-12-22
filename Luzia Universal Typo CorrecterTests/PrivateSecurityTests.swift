import AppKit
import CryptoKit
import Foundation
import XCTest
@testable import Luzia_Universal_Typo_Correcter

final class PrivateSecurityTests: XCTestCase {
    func test_onlyTailnetNames() throws {
        XCTAssertTrue(try PrivateServer.validHost(" Node.Example.ts.net ") == "node.example.ts.net")
        for value in ["", "node", "node.example.ts.net.evil", "node..ts.net", "x.y.ts.net.",
                      "https://x.y.ts.net", "x.y.ts.net:443", "x.y.ts.net/path",
                      "x@a.b.ts.net", "x.a.ts.net?query", "-x.a.ts.net", "x_1.a.ts.net"] {
            XCTAssertThrowsError(try PrivateServer.validHost(value)) { XCTAssertTrue($0 is PrivateServer.Failure) }
        }
    }

    func test_privateContract() throws {
        let token = String(repeating: "a", count: 64)
        func make(_ model: String, _ text: String) throws -> URLRequest {
            try PrivateServer.request(host: "node.example.ts.net", token: token, model: model,
                                      prompt: "Correct the spelling.", text: text)
        }
        for model in PrivateServer.models {
            let req = try make(model, "helo")
            XCTAssertTrue(req.url?.absoluteString == "https://node.example.ts.net:8443/v1/responses")
            XCTAssertTrue(req.httpMethod == "POST")
            XCTAssertTrue(req.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
            XCTAssertTrue(req.value(forHTTPHeaderField: "X-Luzia-Secret") == nil)
            let data = try XCTUnwrap(req.httpBody)
            let raw = try JSONSerialization.jsonObject(with: data)
            let body = try XCTUnwrap(raw as? [String: Any])
            XCTAssertTrue(Set(body.keys) == Set(["input", "instructions", "model", "max_output_tokens", "text"]))
            XCTAssertTrue(body["input"] as? String == "helo")
            XCTAssertTrue(body["model"] as? String == model)
            XCTAssertTrue(body["max_output_tokens"] as? Int == 4000)
            XCTAssertTrue(!String(decoding: data, as: UTF8.self).contains(token))
        }
        XCTAssertThrowsError(try make("other", "helo")) { XCTAssertTrue($0 is PrivateServer.Failure) }
        XCTAssertThrowsError(try make(PrivateServer.models[0], String(repeating: "a", count: 8001))) { XCTAssertTrue($0 is PrivateServer.Failure) }
    }

    func test_authenticatedHistory() throws {
        let key = SymmetricKey(size: .bits256)
        let entry = CorrectionHistory.Entry(input: "A private typo sample",
            correction: "A private sample", instructions: "Fix it", model: PrivateServer.models[0],
            inputTokens: 10, outputTokens: 3)
        let bytes = try CorrectionHistory.encode(entry, key: key)
        XCTAssertTrue(bytes.range(of: Data(entry.input.utf8)) == nil)
        let recovered = try CorrectionHistory.decode(bytes, key: key)
        XCTAssertTrue(recovered.input == entry.input)
        XCTAssertTrue(recovered.correction == entry.correction)
        XCTAssertTrue(recovered.id == entry.id)
        XCTAssertThrowsError(try CorrectionHistory.decode(bytes, key: SymmetricKey(size: .bits256)))
        var changed = bytes
        changed[changed.startIndex] ^= 1
        XCTAssertThrowsError(try CorrectionHistory.decode(changed, key: key))
    }

    func test_protectedAndUnidentifiedFields() {
        func allows(_ role: String?, _ subrole: String?, secure: Bool = false, protected: Bool = false) -> Bool {
            CorrectionTarget.allowed(role: role, subrole: subrole, secureInput: secure, protected: protected)
        }
        XCTAssertTrue(allows("AXTextArea", nil))
        XCTAssertTrue(!allows(nil, nil))
        XCTAssertTrue(!allows("AXTextField", "AXSecureTextField"))
        XCTAssertTrue(!allows("AXPasswordField", nil))
        XCTAssertTrue(!allows("AXTextArea", nil, secure: true))
        XCTAssertTrue(!allows("AXTextArea", nil, protected: true))
    }

    func test_neverRetargetPaste() {
        func matches(pid: pid_t = 10, window: Bool = true, field: Bool = true,
                     position: Int = 3, text: String = "test") -> Bool {
            CorrectionTarget.sameSelection(pid: 10, windowMatches: window, fieldMatches: field,
                range: CFRange(location: 3, length: 4), text: "test", nextPID: pid,
                nextRange: CFRange(location: position, length: 4), nextText: text)
        }
        XCTAssertTrue(matches())
        XCTAssertTrue(!matches(pid: 11))
        XCTAssertTrue(!matches(window: false))
        XCTAssertTrue(!matches(field: false))
        XCTAssertTrue(!matches(position: 4))
        XCTAssertTrue(!matches(text: "next"))
    }

    @MainActor func test_respectOtherClipboardWrites() async throws {
        let board = MemoryPasteboard()
        board.copy("original")
        let manager = ClipboardManager(pasteboard: board)
        let first = try manager.snapshot()
        board.copy("helo")
        try await manager.confirmCopy(after: first, text: "helo")
        XCTAssertEqual(board.string(forType: .string), "original")
        try manager.replaceWithCorrection("hello")
        XCTAssertEqual(board.string(forType: .string), "hello")
        board.copy("new user copy")
        manager.restoreIfOwned()
        XCTAssertEqual(board.string(forType: .string), "new user copy")
    }

    @MainActor func test_copyDuringNetworkCallCancelsReplacement() async throws {
        let board = MemoryPasteboard()
        board.copy("original")
        let manager = ClipboardManager(pasteboard: board)
        let first = try manager.snapshot()
        board.copy("helo")
        try await manager.confirmCopy(after: first, text: "helo")
        board.copy("user change")
        XCTAssertThrowsError(try manager.replaceWithCorrection("hello"))
        manager.restoreIfOwned()
        XCTAssertEqual(board.string(forType: .string), "user change")
    }

    @MainActor func test_wrongSelectionNotUsedOrRestored() async throws {
        let board = MemoryPasteboard()
        board.copy("original")
        let manager = ClipboardManager(pasteboard: board)
        let first = try manager.snapshot()
        board.copy("different selection")
        do {
            try await manager.confirmCopy(after: first, text: "expected value")
            XCTFail("A different selection must cancel the copy")
        } catch ClipboardError.changed {}
        manager.restoreIfOwned()
        XCTAssertEqual(board.string(forType: .string), "different selection")
    }

    @MainActor func test_restoreOurOwnCorrection() async throws {
        let board = MemoryPasteboard()
        board.copy("original")
        let manager = ClipboardManager(pasteboard: board)
        let first = try manager.snapshot()
        board.copy("helo")
        try await manager.confirmCopy(after: first, text: "helo")
        try manager.replaceWithCorrection("Hello")
        XCTAssertEqual(board.string(forType: .string), "Hello")
        manager.restoreIfOwned()
        XCTAssertEqual(board.string(forType: .string), "original")
    }

    @MainActor func test_privateAppKitPasteboard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        guard board.setString("first", forType: .string) else {
            if ProcessInfo.processInfo.environment["CI"] == "true" {
                return XCTFail("The hosted test needs an AppKit pasteboard session")
            }
            throw XCTSkip("No pasteboard session available in this environment")
        }
        let manager = ClipboardManager(pasteboard: board)
        let first = try manager.snapshot()
        board.clearContents()
        XCTAssertTrue(board.setString("helo", forType: .string))
        try await manager.confirmCopy(after: first, text: "helo")
        XCTAssertEqual(board.string(forType: .string), "first")
        try manager.replaceWithCorrection("hello")
        XCTAssertEqual(board.string(forType: .string), "hello")
        manager.restoreIfOwned()
        XCTAssertEqual(board.string(forType: .string), "first")
    }
}

@MainActor private final class MemoryPasteboard: CorrectionPasteboard {
    var pasteboardItems: [NSPasteboardItem]? = []
    private(set) var changeCount = 0

    func clearContents() -> Int {
        changeCount += 1
        pasteboardItems = []
        return changeCount
    }

    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        guard let items = objects as? [NSPasteboardItem] else { return false }
        pasteboardItems = items
        return true
    }

    func copy(_ string: String) {
        _ = clearContents()
        let item = NSPasteboardItem()
        item.setString(string, forType: .string)
        pasteboardItems = [item]
    }

    func data(forType type: NSPasteboard.PasteboardType) -> Data? {
        pasteboardItems?.first?.data(forType: type)
    }

    func string(forType type: NSPasteboard.PasteboardType) -> String? {
        pasteboardItems?.first?.string(forType: type)
    }
}
