import AppKit
import Carbon
import ServiceManagement

struct InputSource: Equatable {
    let source: TISInputSource
    let id: String
    let name: String
    let type: String
    let enabled: Bool

    var isSelectableKeyboardSource: Bool {
        enabled && (
            type == (kTISTypeKeyboardLayout as String) ||
            type == (kTISTypeKeyboardInputMode as String) ||
            type == (kTISTypeKeyboardInputMethodModeEnabled as String)
        )
    }

    static func == (lhs: InputSource, rhs: InputSource) -> Bool {
        lhs.id == rhs.id
    }
}

enum InputSourceAPI {
    static func propertyString(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else {
            return nil
        }

        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    static func propertyBool(_ source: TISInputSource, _ key: CFString) -> Bool {
        guard let raw = TISGetInputSourceProperty(source, key) else {
            return false
        }

        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
    }

    static func allSources() -> [InputSource] {
        guard let unmanaged = TISCreateInputSourceList(nil, false) else {
            return []
        }

        let items = unmanaged.takeRetainedValue() as NSArray
        return items.map { item in
            let source = item as! TISInputSource
            return InputSource(
                source: source,
                id: propertyString(source, kTISPropertyInputSourceID) ?? "",
                name: propertyString(source, kTISPropertyLocalizedName) ?? "",
                type: propertyString(source, kTISPropertyInputSourceType) ?? "",
                enabled: propertyBool(source, kTISPropertyInputSourceIsEnabled)
            )
        }
    }

    static func selectableSources() -> [InputSource] {
        allSources()
            .filter(\.isSelectableKeyboardSource)
            .sorted { lhs, rhs in
                lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    static func currentSource() -> InputSource? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return nil
        }

        return InputSource(
            source: source,
            id: propertyString(source, kTISPropertyInputSourceID) ?? "",
            name: propertyString(source, kTISPropertyLocalizedName) ?? "",
            type: propertyString(source, kTISPropertyInputSourceType) ?? "",
            enabled: propertyBool(source, kTISPropertyInputSourceIsEnabled)
        )
    }

    static func select(_ source: InputSource) -> OSStatus {
        TISSelectInputSource(source.source)
    }
}

@MainActor
final class Settings {
    static let shared = Settings()

    private let defaults = UserDefaults.standard
    private let lockedSourceIDKey = "lockedSourceID"
    private let lockEnabledKey = "lockEnabled"
    private let menuBarIconVisibleKey = "menuBarIconVisible"

    var lockedSourceID: String? {
        get {
            defaults.string(forKey: lockedSourceIDKey)
        }
        set {
            defaults.set(newValue, forKey: lockedSourceIDKey)
        }
    }

    var lockEnabled: Bool {
        get {
            defaults.object(forKey: lockEnabledKey) as? Bool ?? false
        }
        set {
            defaults.set(newValue, forKey: lockEnabledKey)
        }
    }

    var menuBarIconVisible: Bool {
        get {
            defaults.object(forKey: menuBarIconVisibleKey) as? Bool ?? true
        }
        set {
            defaults.set(newValue, forKey: menuBarIconVisibleKey)
        }
    }
}

@MainActor
final class InputLockController: NSObject {
    var onStateChange: (() -> Void)?

    private let settings: Settings
    private var isSwitching = false

    init(settings: Settings = .shared) {
        self.settings = settings
        super.init()

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(inputSourceDidChange(_:)),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil
        )
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    var lockedSource: InputSource? {
        guard let id = settings.lockedSourceID else {
            return nil
        }

        return InputSourceAPI.selectableSources().first { $0.id == id }
    }

    func setLockedSource(_ source: InputSource) {
        settings.lockedSourceID = source.id
        settings.lockEnabled = true
        enforce(reason: "selection")
        onStateChange?()
    }

    func setLockEnabled(_ enabled: Bool) {
        settings.lockEnabled = enabled
        if enabled {
            enforce(reason: "enabled")
        }
        onStateChange?()
    }

    @objc private func inputSourceDidChange(_ notification: Notification) {
        enforce(reason: "notification")
        onStateChange?()
    }

    func enforce(reason: String) {
        guard settings.lockEnabled, !isSwitching else {
            return
        }

        guard let target = lockedSource else {
            settings.lockEnabled = false
            return
        }

        guard let current = InputSourceAPI.currentSource(), current.id != target.id else {
            return
        }

        isSwitching = true
        _ = InputSourceAPI.select(target)
        isSwitching = false
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let controller = InputLockController()
    private let settings = Settings.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        controller.onStateChange = { [weak self] in
            self?.rebuildMenu()
        }

        setMenuBarIconVisible(settings.menuBarIconVisible)
        controller.enforce(reason: "startup")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        setMenuBarIconVisible(true)
        return false
    }

    private func setMenuBarIconVisible(_ visible: Bool) {
        settings.menuBarIconVisible = visible

        if visible {
            if statusItem == nil {
                statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            }

            if let button = statusItem?.button {
                button.image = NSImage(systemSymbolName: "keyboard.badge.eye", accessibilityDescription: "Input Source Lock")
                button.image?.isTemplate = true
                button.title = " Input Lock"
            }

            rebuildMenu()
        } else {
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
            }
            statusItem = nil
        }
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        let current = InputSourceAPI.currentSource()
        let locked = controller.lockedSource

        let header = NSMenuItem(title: "Input Source Lock", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let currentTitle = "Current: \(current?.name ?? "Unknown")"
        let currentItem = NSMenuItem(title: currentTitle, action: nil, keyEquivalent: "")
        currentItem.isEnabled = false
        menu.addItem(currentItem)

        let lockedTitle = "Locked: \(locked?.name ?? "None")"
        let lockedItem = NSMenuItem(title: lockedTitle, action: nil, keyEquivalent: "")
        lockedItem.isEnabled = false
        menu.addItem(lockedItem)

        menu.addItem(.separator())

        let enableItem = NSMenuItem(
            title: "Lock Selected Input Source",
            action: #selector(toggleLock(_:)),
            keyEquivalent: ""
        )
        enableItem.target = self
        enableItem.state = settings.lockEnabled ? .on : .off
        enableItem.isEnabled = locked != nil
        menu.addItem(enableItem)

        let sourceMenu = NSMenu()
        for source in InputSourceAPI.selectableSources() {
            let item = NSMenuItem(title: source.name, action: #selector(selectInputSource(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = source.id
            item.toolTip = source.id
            item.state = source.id == settings.lockedSourceID ? .on : .off
            sourceMenu.addItem(item)
        }

        let sourceItem = NSMenuItem(title: "Choose Input Source", action: nil, keyEquivalent: "")
        menu.addItem(sourceItem)
        menu.setSubmenu(sourceMenu, for: sourceItem)

        menu.addItem(.separator())

        let launchItem = NSMenuItem(
            title: loginItemEnabled ? "Disable Launch at Login" : "Enable Launch at Login",
            action: #selector(toggleLaunchAtLogin(_:)),
            keyEquivalent: ""
        )
        launchItem.target = self
        menu.addItem(launchItem)

        let menuBarItem = NSMenuItem(
            title: "Hide Menu Bar Icon",
            action: #selector(hideMenuBarIcon(_:)),
            keyEquivalent: ""
        )
        menuBarItem.target = self
        menu.addItem(menuBarItem)

        let refreshItem = NSMenuItem(title: "Refresh", action: #selector(refresh(_:)), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit(_:)), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    private var loginItemEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }

        return false
    }

    @objc private func toggleLock(_ sender: NSMenuItem) {
        controller.setLockEnabled(!settings.lockEnabled)
    }

    @objc private func selectInputSource(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let source = InputSourceAPI.selectableSources().first(where: { $0.id == id }) else {
            return
        }

        controller.setLockedSource(source)
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                showAlert(title: "Launch at Login Failed", message: error.localizedDescription)
            }
        }

        rebuildMenu()
    }

    @objc private func refresh(_ sender: NSMenuItem) {
        controller.enforce(reason: "refresh")
        rebuildMenu()
    }

    @objc private func hideMenuBarIcon(_ sender: NSMenuItem) {
        setMenuBarIconVisible(false)
    }

    @objc private func quit(_ sender: NSMenuItem) {
        NSApp.terminate(nil)
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
