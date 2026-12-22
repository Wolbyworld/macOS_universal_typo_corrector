import SwiftUI
import AppKit
import Sparkle
import UserNotifications
import Accessibility
import Combine

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSWindowDelegate, NSPopoverDelegate {
    var statusItem: NSStatusItem!
    var popover: NSPopover!
    var hotKey: HotKey?
    var prefWindowController: NSWindowController?

    private var statusItemMenu: NSMenu?  // Store menu to restore after popover
    private var clipboardManager = ClipboardManager()
    private var sparkleUpdater: SparkleUpdater?
    private var startupManager = StartupManager()
    private var isProcessing = false
    public lazy var appState = AppState()
    private var cancellables = Set<AnyCancellable>()
    private var lastSimulatedPasteAt: Date?
    private var hasAccessibilityPermissions = false  // Cache permission state
    private var accessibilityPermissionTimer: Timer?
    private var hasShownAccessibilityPermissionNotification = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        // Ensure app behaves as agent (LSUIElement now properly set in build settings)
        NSApp.setActivationPolicy(.accessory)

        // Request notification permissions
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        setupMenuBarItem()

        // Initialize Sparkle
        sparkleUpdater = SparkleUpdater()

        updateAccessibilityPermissionState(prompt: true)
        if !hasAccessibilityPermissions {
            notifyAccessibilityPermissionRequired()
        }
        setupHotKey()
        startAccessibilityPermissionMonitor()

        // Add menu items to enable preferences access
        setupMenu()

        // Reconcile startup state on launch
        startupManager.reconcileStartupState()

        // Setup startup behavior observer
        setupStartupObserver()

        // Hide any main windows for agent app behavior
        hideMainWindows()
    }

    func applicationWillTerminate(_ notification: Notification) {
        accessibilityPermissionTimer?.invalidate()
        accessibilityPermissionTimer = nil
    }

    private func setupMenu() {
        let menu = NSMenu()

        // Model selection section
        let currentModelItem = NSMenuItem(title: "Current Model: \(appState.selectedModel)", action: nil, keyEquivalent: "")
        currentModelItem.isEnabled = false
        menu.addItem(currentModelItem)

        for model in appState.availableModels {
            let item = NSMenuItem(title: model, action: #selector(selectModel(_:)), keyEquivalent: "")
            item.representedObject = model
            item.state = appState.selectedModel == model ? .on : .off
            item.indentationLevel = 1
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Preferences...", action: #selector(openPreferences), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Check for Updates...", action: #selector(checkForUpdates), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
        statusItemMenu = menu  // Store menu for later restoration
    }

    @objc private func selectModel(_ sender: NSMenuItem) {
        guard let model = sender.representedObject as? String else { return }
        appState.selectedModel = model
        setupMenu() // Refresh menu to update checkmarks
    }

    @objc public func openPreferences() {
        // Reuse existing window if available
        if let existingWindow = prefWindowController?.window {
            // CRITICAL: Change to .regular to enable Edit menu (Cut/Copy/Paste)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)

            existingWindow.makeKeyAndOrderFront(nil)
            return
        }

        // Create new preferences window with delegate to restore .accessory on close
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        window.center()
        window.title = "Preferences"
        window.contentViewController = NSHostingController(
            rootView: PreferencesView().environmentObject(appState)
        )

        // Set delegate to handle window close (restore .accessory policy)
        window.delegate = self

        prefWindowController = NSWindowController(window: window)

        // CRITICAL: Change activation policy to .regular to enable Edit menu
        // This allows standard Cut/Copy/Paste operations in text fields
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        prefWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func checkForUpdates() {
        sparkleUpdater?.checkForUpdates()
    }

    private func setupMenuBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "textformat.abc.dottedunderline", accessibilityDescription: "Luzia Typo Correcter")
            button.action = #selector(togglePopover)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover = NSPopover()
        popover.contentSize = NSSize(width: 300, height: 300)
        popover.behavior = .transient
        popover.delegate = self  // Set delegate to handle popover close
        popover.contentViewController = NSHostingController(rootView: PopoverView().environmentObject(appState))
    }

    @objc private func togglePopover(sender: AnyObject?) {
        // If right click, show the menu instead of the popover
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            statusItem.menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: statusItem.button)
            return
        }

        if let button = statusItem.button {
            if popover.isShown {
                popover.performClose(nil)
            } else {
                statusItem.menu = nil // Clear the menu when showing popover
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            }
        }
    }

    private func setupHotKey() {
        guard hotKey == nil else { return }
        guard HotKeyRegistrationPolicy.shouldRegisterCmdShiftG(accessibilityTrusted: hasAccessibilityPermissions) else {
            return
        }

        // Default shortcut: ⇧⌘G
        hotKey = HotKey(key: .g, modifiers: [.shift, .command])
        hotKey?.keyDownHandler = { [weak self] in
            self?.handleHotKeyPressed()
        }
    }

    private func tearDownHotKey() {
        guard hotKey != nil else { return }
        hotKey = nil
    }

    private func startAccessibilityPermissionMonitor() {
        guard accessibilityPermissionTimer == nil else { return }

        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateAccessibilityPermissionState(prompt: false)
            }
        }
        accessibilityPermissionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @discardableResult
    private func updateAccessibilityPermissionState(prompt: Bool) -> Bool {
        let isTrusted: Bool

        if prompt {
            let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            isTrusted = AXIsProcessTrustedWithOptions(options)
        } else {
            isTrusted = AXIsProcessTrusted()
        }

        guard isTrusted != hasAccessibilityPermissions else {
            if isTrusted {
                setupHotKey()
            }
            return isTrusted
        }

        hasAccessibilityPermissions = isTrusted

        if isTrusted {
            hasShownAccessibilityPermissionNotification = false
            print("Accessibility permissions: GRANTED")
            setupHotKey()
        } else {
            print("Accessibility permissions: MISSING")
            tearDownHotKey()
            notifyAccessibilityPermissionRequired()
        }

        return isTrusted
    }

    private func handleHotKeyPressed() {
        guard !isProcessing else {
            print("Already processing a correction, ignoring hotkey")
            return
        }
        guard updateAccessibilityPermissionState(prompt: false) else {
            print("Accessibility permissions missing, disabling hotkey until permission is granted")
            tearDownHotKey()
            notifyAccessibilityPermissionRequired()
            openAccessibilityPreferences()
            return
        }
        guard !shouldPassThroughHotKeyWithoutInterception() else {
            print("Finder or file dialog has focus, passing through hotkey")
            passthroughHotKey()
            return
        }
        guard !isExcludedApp() else {
            print("Current app is excluded, passing through hotkey")
            passthroughHotKey()
            return
        }
        guard let target = CorrectionTarget.current() else {
            passthroughHotKey()
            return
        }
        guard target.text.unicodeScalars.count <= 8000, appState.systemPrompt.unicodeScalars.count <= 4000 else {
            showNotification("Selection too long", PrivateServer.Failure.tooLong.localizedDescription)
            return
        }
        guard !appState.enrollmentID.isEmpty else {
            openPreferences()
            return
        }

        isProcessing = true
        animateStatusItem(true)
        LoadingHUDManager.shared.show()
        Task { @MainActor in
            defer {
                clipboardManager.restoreIfOwned()
                resetState()
            }
            do {
                let initial = try clipboardManager.snapshot()
                guard target.isCurrent() else { throw ClipboardError.changed }
                if try !performAccessibilityAction(kAXPressAction, forMenuItem: "Copy", inMenu: "Edit",
                                               target: target, generation: initial) {
                    guard target.isCurrent(), NSPasteboard.general.changeCount == initial
                    else { throw ClipboardError.changed }
                    simulateCopyKeypress(pid: target.pid)
                }
                try await clipboardManager.confirmCopy(after: initial, text: target.text)
                guard target.isCurrent(), clipboardManager.ownsContents,
                      !isExcludedApp() else { throw ClipboardError.changed }

                let model = appState.selectedModel
                let prompt = appState.systemPrompt
                let result = try await PrivateServer.correct(host: appState.serverHost, model: model,
                                                             prompt: prompt, text: target.text)
                do {
                    try await CorrectionHistory.shared.save(.init(input: target.text,
                        correction: result.output_text, instructions: prompt, model: model,
                        inputTokens: result.usage.input_tokens, outputTokens: result.usage.output_tokens))
                } catch {
                    showNotification("History unavailable", "Could not save this correction securely.")
                }
                guard target.isCurrent(), clipboardManager.ownsContents,
                      !isExcludedApp() else { throw ClipboardError.changed }
                let long = result.output_text.count > 120
                let before = long ? appState.prePasteDelayLong : appState.prePasteDelayShort
                try await Task.sleep(for: .milliseconds(max(0, min(before, 2000))))
                guard target.isCurrent(), clipboardManager.ownsContents,
                      !isExcludedApp() else { throw ClipboardError.changed }

                try clipboardManager.replaceWithCorrection(result.output_text)
                guard target.isCurrent(), clipboardManager.ownsContents,
                      !isExcludedApp() else { throw ClipboardError.changed }
                if try !performAccessibilityAction(kAXPressAction, forMenuItem: "Paste", inMenu: "Edit",
                                              target: target, generation: NSPasteboard.general.changeCount) {
                    guard target.isCurrent(), clipboardManager.ownsContents,
                          !isExcludedApp() else { throw ClipboardError.changed }
                    let now = Date()
                    if let last = lastSimulatedPasteAt, now.timeIntervalSince(last) < 1 {
                        throw ClipboardError.changed
                    }
                    simulatePasteKeypress(pid: target.pid)
                    lastSimulatedPasteAt = now
                }
                let after = long ? appState.postPasteDelayLong : appState.postPasteDelayShort
                try await Task.sleep(for: .milliseconds(max(0, min(after, 3000))))
            } catch ClipboardError.unavailable {
                showNotification("Correction cancelled", "Could not safely copy or paste the selection.")
            } catch is ClipboardError {
                showNotification("Correction cancelled", "The selection, active field or clipboard changed.")
            } catch let error as PrivateServer.Failure {
                showNotification("Correction unavailable", error.localizedDescription)
            } catch {
                showNotification("Correction unavailable", "Check your private connection and Keychain.")
            }
        }
    }

    private func resetState() {
        isProcessing = false
        animateStatusItem(false)
        LoadingHUDManager.shared.hide()
    }

    private func animateStatusItem(_ isProcessing: Bool) {
        DispatchQueue.main.async {
            if isProcessing {
                // Replace with spinning indicator
                if let button = self.statusItem.button {
                    button.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Processing")
                }
            } else {
                // Restore original system icon
                if let button = self.statusItem.button {
                    button.image = NSImage(systemSymbolName: "textformat.abc.dottedunderline", accessibilityDescription: "Luzia Typo Correcter")
                }
            }
        }
    }

    private func performAccessibilityAction(_ action: String, forMenuItem menuItemName: String, inMenu menuName: String, target: CorrectionTarget, generation: Int) throws -> Bool {
        // Check cached permission state first (no prompt)
        if !hasAccessibilityPermissions {
            // Double-check without prompting in case user granted permissions
            hasAccessibilityPermissions = AXIsProcessTrusted()

            if !hasAccessibilityPermissions {
                print("AX Error: Process not trusted. Permissions not granted.")
                return false
            } else {
                print("AX: Permissions detected as granted (cache updated)")
            }
        }

        guard let frontmostApp = NSWorkspace.shared.frontmostApplication, frontmostApp.processIdentifier == target.pid else {
            print("AX Error: Could not get frontmost application.")
            return false
        }
        let appElement = AXUIElementCreateApplication(frontmostApp.processIdentifier)

        // Get the menu bar
        var menuBar: AnyObject?
        guard AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBar) == .success,
              let menuBarElement = menuBar as! AXUIElement? else { // Fixed downcast
            print("AX Error: Could not get menu bar.")
            return false
        }

        // Get menu bar items (File, Edit, View, etc.)
        var menuBarItemsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBarElement, kAXChildrenAttribute as CFString, &menuBarItemsRef) == .success,
              let items = menuBarItemsRef as? [AXUIElement] else {
            print("AX Error: Could not get menu bar items.")
            return false
        }

        // Find the specified top-level menu (e.g., "Edit")
        var targetMenuElement: AXUIElement?
        for item in items {
            var title: AnyObject?
            if AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &title) == .success,
               (title as? String) == menuName {
                targetMenuElement = item
                break
            }
        }
        guard let foundMenu = targetMenuElement else {
            print("AX Error: Could not find menu named '\(menuName)'.")
            return false
        }

        // Get the children of the target menu (the menu items)
        var menuItemsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(foundMenu, kAXChildrenAttribute as CFString, &menuItemsRef) == .success,
              let actualMenuItems = menuItemsRef as? [AXUIElement] else {
            print("AX Error: Could not get menu items for menu '\(menuName)'.")
            return false
        }

        // Find the specific menu item (e.g., "Copy")
        var targetMenuItemElement: AXUIElement?
        for menuItem in actualMenuItems {
            var title: AnyObject?
            if AXUIElementCopyAttributeValue(menuItem, kAXTitleAttribute as CFString, &title) == .success,
               (title as? String) == menuItemName {
                targetMenuItemElement = menuItem
                break
            }
        }
        guard let foundMenuItem = targetMenuItemElement else {
            print("AX Error: Could not find menu item named '\(menuItemName)' in menu '\(menuName)'.")
            return false
        }

        // Perform the specified action (e.g., kAXPressAction)
        guard target.isCurrent(), NSPasteboard.general.changeCount == generation,
              !isExcludedApp() else { return false }
        let performError = AXUIElementPerformAction(foundMenuItem, action as CFString)
        if performError == .success {
            print("AX Success: Performed '\(action)' on menu item '\(menuName) > \(menuItemName)'")
            return true
        } else {
            // An Accessibility timeout can arrive after the command was delivered.
            // Retrying would risk a second paste.
            throw ClipboardError.unavailable
        }
    }

    private func simulateCopyKeypress(pid: pid_t) {
        print("--> Simulating CGEvent Copy Keypress")
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode: CGKeyCode = 0x08 // 'C'
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)!
        keyDown.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)!
        keyUp.flags = .maskCommand
        keyDown.postToPid(pid)
        usleep(50000) // 50ms
        keyUp.postToPid(pid)
    }

    private func simulatePasteKeypress(pid: pid_t) {
        print("--> Simulating CGEvent Paste Keypress")
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode: CGKeyCode = 0x09 // 'V'
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)!
        keyDown.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)!
        keyUp.flags = .maskCommand
        keyDown.postToPid(pid)
        usleep(50000) // 50ms
        keyUp.postToPid(pid)
    }

    /// Pass the hotkey keystroke through to the frontmost app by temporarily
    /// unregistering the Carbon handler, posting the CGEvent, then re-registering.
    private func passthroughHotKey() {
        // Tear down the Carbon handler so the posted event isn't caught by us
        hotKey = nil

        // Post ⇧⌘G via CGEvent
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode: CGKeyCode = 0x05 // 'G'
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)!
        keyDown.flags = [.maskCommand, .maskShift]
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)!
        keyUp.flags = [.maskCommand, .maskShift]
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)

        // Re-register after a brief delay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.setupHotKey()
        }
    }

    private func shouldPassThroughHotKeyWithoutInterception() -> Bool {
        let context = HotKeyFocusContextReader.current()
        let shouldPassThrough = HotKeyPassThroughPolicy.shouldPassThroughCmdShiftG(in: context)

        if shouldPassThrough {
            print("Finder/file picker context active, leaving ⇧⌘G to the system")
        }

        return shouldPassThrough
    }

    private func isExcludedApp() -> Bool {
        if let frontmostApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            return appState.isAppExcluded(frontmostApp)
        }
        return false
    }

    private func showNotification(_ title: String, _ message: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)

    }

    private func notifyAccessibilityPermissionRequired() {
        guard !hasShownAccessibilityPermissionNotification else { return }
        hasShownAccessibilityPermissionNotification = true
        showNotification("Permissions Required", "Please grant Accessibility permissions in System Settings > Privacy & Security > Accessibility")
    }

    @objc public func openAccessibilityPreferences() {
        // Open System Settings to Accessibility > Privacy
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func hideMainWindows() {
        // For agent applications, hide any main windows that might appear
        DispatchQueue.main.async {
            for window in NSApp.windows {
                if window.title.isEmpty || window.contentViewController is NSHostingController<EmptyView> {
                    window.orderOut(nil)
                    window.setIsVisible(false)
                }
            }
        }
    }

    // MARK: - Startup Management

    private func setupStartupObserver() {
        print("AppDelegate: Setting up startup behavior observer")

        // Track previous value to only react to actual changes (not initial load)
        var previousValue = appState.openOnStartup

        appState.$openOnStartup
            .sink { [weak self] isEnabled in
                // Only handle if value actually changed (user toggled, not initial load)
                if isEnabled != previousValue {
                    print("AppDelegate: Startup preference change detected: \(previousValue) -> \(isEnabled)")
                    previousValue = isEnabled
                    self?.handleStartupPreferenceChange(isEnabled)
                } else {
                    print("AppDelegate: Startup observer triggered with same value (\(isEnabled)), ignoring")
                }
            }
            .store(in: &cancellables)
    }

    private func handleStartupPreferenceChange(_ isEnabled: Bool) {
        print("AppDelegate: Startup preference changed to: \(isEnabled)")

        Task { @MainActor in
            do {
                if isEnabled {
                    try startupManager.enableStartup()
                    showNotification("Startup Enabled", "Luzia will now launch automatically when you log in.")
                } else {
                    try startupManager.disableStartup()
                    showNotification("Startup Disabled", "Luzia will no longer launch automatically.")
                }
            } catch {
                print("AppDelegate Error: Failed to change startup setting - \(error.localizedDescription)")

                // Revert the UI state since the operation failed
                appState.openOnStartup = !isEnabled

                // Show user-friendly error
                showNotification("Startup Setting Failed", error.localizedDescription)
            }
        }
         }

    // MARK: - NSPopoverDelegate

    func popoverDidClose(_ notification: Notification) {
        // Restore menu when popover closes
        print("AppDelegate: Popover closed, restoring menu")
        statusItem.menu = statusItemMenu
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        // When preferences window closes, restore .accessory policy to hide from Dock
        if notification.object as? NSWindow === prefWindowController?.window {
            NSApp.setActivationPolicy(.accessory)
            print("Preferences closed - restored .accessory activation policy")
        }
    }
}
