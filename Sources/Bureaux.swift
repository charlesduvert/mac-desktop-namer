import AppKit
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Langue : français si le système est en français, anglais sinon

let isFrench = Locale.preferredLanguages.first?.hasPrefix("fr") ?? false
func tr(_ fr: String, _ en: String) -> String { isFrench ? fr : en }

// MARK: - Lecture des bureaux (fonctions système non documentées de macOS)

struct Desk {
    let key: String        // identifiant stable, sert à mémoriser le nom
    let number: Int        // numéro du bureau, tous écrans confondus
    let display: String
    let position: Int      // position sur son écran, plein écran compris
    let isActive: Bool
    var name: String {
        let names = UserDefaults.standard.dictionary(forKey: "noms") as? [String: String]
        return names?[key] ?? tr("Bureau", "Desktop") + " \(number)"
    }
}

struct Snapshot {
    var desks: [Desk] = []
    var activeDisplay = ""
    var activePosition = 0
    var active: Desk? { desks.first { $0.isActive } }
}

enum Sky {
    typealias ConnFn = @convention(c) () -> Int32
    typealias ArrayFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    typealias StringFn = @convention(c) (Int32) -> Unmanaged<CFString>?
    typealias KeyFn = @convention(c) (Int32, UnsafeMutablePointer<UInt16>?, UnsafeMutablePointer<UInt16>?, UnsafeMutablePointer<UInt64>?) -> Int32
    typealias IsFn = @convention(c) (Int32) -> Bool
    typealias SetFn = @convention(c) (Int32, Bool) -> Int32

    static func fn<T>(_ name: String, _ type: T.Type) -> T? {
        let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        guard let p = dlsym(lib, "SLS" + name) ?? dlsym(lib, "CGS" + name) else { return nil }
        return unsafeBitCast(p, to: type)
    }

    static func snapshot() -> Snapshot {
        var snap = Snapshot()
        guard let conn = fn("MainConnectionID", ConnFn.self)?(),
              let displays = fn("CopyManagedDisplaySpaces", ArrayFn.self)?(conn)?.takeRetainedValue() as? [[String: Any]]
        else { return snap }
        let menuBar = fn("CopyActiveMenuBarDisplayIdentifier", StringFn.self)?(conn)?.takeRetainedValue() as String?
        let ids = displays.map { $0["Display Identifier"] as? String ?? "" }
        snap.activeDisplay = ids.first { $0 == menuBar } ?? ids.first ?? ""

        var number = 0
        for (i, d) in displays.enumerated() {
            let current = ((d["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber)?.int64Value ?? -1
            for (pos, s) in (d["Spaces"] as? [[String: Any]] ?? []).enumerated() {
                let sid = (s["ManagedSpaceID"] as? NSNumber)?.int64Value ?? -2
                let active = ids[i] == snap.activeDisplay && sid == current
                if active { snap.activePosition = pos }
                guard (s["type"] as? NSNumber)?.intValue == 0 else { continue } // ignore le plein écran
                number += 1
                let uuid = s["uuid"] as? String ?? ""
                let key = uuid.isEmpty ? "premier@" + ids[i] : uuid
                snap.desks.append(Desk(key: key, number: number, display: ids[i], position: pos, isActive: active))
            }
        }
        return snap
    }

    /// Simule un raccourci clavier système (en l'activant brièvement si besoin).
    static func press(hotKey: Int32, times: Int = 1) -> Bool {
        guard let value = fn("GetSymbolicHotKeyValue", KeyFn.self),
              let isOn = fn("IsSymbolicHotKeyEnabled", IsFn.self),
              let set = fn("SetSymbolicHotKeyEnabled", SetFn.self) else { return false }
        var char: UInt16 = 0, code: UInt16 = 0xFFFF, flags: UInt64 = 0
        guard value(hotKey, &char, &code, &flags) == 0, code != 0xFFFF else { return false }
        let wasOn = isOn(hotKey)
        if !wasOn { _ = set(hotKey, true) }
        for i in 0..<times {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1 + Double(i) * 0.3) {
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                    e?.flags = CGEventFlags(rawValue: flags)
                    e?.post(tap: .cghidEventTap)
                }
            }
        }
        if !wasOn {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6 + Double(times) * 0.3) { _ = set(hotKey, false) }
        }
        return true
    }

    static func jump(to desk: Desk) {
        guard AXIsProcessTrusted() else {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            return
        }
        if desk.isActive { return }
        // 118 = "Passer au bureau 1", 119 = bureau 2, etc.
        if desk.number <= 16, press(hotKey: Int32(117 + desk.number)) { return }
        // Sinon : flèches gauche (79) / droite (81), sur le même écran seulement.
        let snap = snapshot()
        let delta = desk.position - snap.activePosition
        if desk.display == snap.activeDisplay, delta != 0, press(hotKey: delta > 0 ? 81 : 79, times: abs(delta)) { return }
        NSSound.beep()
    }
}

// MARK: - Fenêtres

@MainActor
func makePanel(_ panel: NSPanel) -> NSVisualEffectView {
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .statusBar
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    let v = NSVisualEffectView()
    v.material = .hudWindow
    v.state = .active
    v.wantsLayer = true
    v.layer?.cornerRadius = 14
    v.layer?.masksToBounds = true
    panel.contentView = v
    return v
}

@MainActor
func activeScreenFrame() -> NSRect {
    (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
}

/// Nom affiché brièvement quand on change de bureau.
@MainActor
final class Hud {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let label = NSTextField(labelWithString: "")
    private var turn = 0

    init() {
        let v = makePanel(panel)
        panel.ignoresMouseEvents = true
        label.font = .systemFont(ofSize: 30, weight: .semibold)
        label.alignment = .center
        v.addSubview(label)
    }

    func show(_ text: String) {
        label.stringValue = text
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 64, height: label.frame.height + 36)
        let f = activeScreenFrame()
        panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2, width: size.width, height: size.height), display: true)
        label.setFrameOrigin(NSPoint(x: 32, y: 18))
        panel.orderFrontRegardless()
        turn += 1
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self = self, self.turn == mine else { return }
            self.panel.orderOut(nil)
        }
    }
}

final class KeyPanel: NSPanel {
    var onRename: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "r" {
            onRename?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Sélecteur : on tape quelques lettres, Entrée, on y est.
@MainActor
final class Switcher: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let field = NSTextField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private var all: [Desk] = []
    private var shown: [Desk] = []
    var onRename: ((Desk) -> Void)?

    override init() {
        super.init()
        let v = makePanel(panel)
        panel.delegate = self
        panel.onRename = { [weak self] in
            guard let self = self, let d = self.selected else { return }
            self.close()
            self.onRename?(d)
        }
        field.placeholderString = tr("Aller au bureau…", "Go to desktop…")
        field.font = .systemFont(ofSize: 22)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("nom"))
        column.width = 360
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 32
        table.backgroundColor = .clear
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        v.addSubview(field)
        v.addSubview(scroll)
    }

    private var selected: Desk? { shown.indices.contains(table.selectedRow) ? shown[table.selectedRow] : nil }

    func toggle() {
        if panel.isVisible { close(); return }
        all = Sky.snapshot().desks
        field.stringValue = ""
        let h = 72 + CGFloat(min(max(all.count, 1), 10)) * 36
        let f = activeScreenFrame()
        panel.setFrame(NSRect(x: f.midX - 200, y: f.midY - h / 2 + 80, width: 400, height: h), display: true)
        field.frame = NSRect(x: 18, y: h - 46, width: 364, height: 30)
        scroll.frame = NSRect(x: 8, y: 8, width: 384, height: h - 62)
        filter()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func close() { panel.orderOut(nil) }
    func windowDidResignKey(_ notification: Notification) { close() }
    func controlTextDidChange(_ obj: Notification) { filter() }

    private func filter() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        shown = q.isEmpty ? all : all.filter { $0.name.localizedStandardContains(q) || String($0.number) == q }
        table.reloadData()
        select(0)
    }

    private func select(_ row: Int) {
        guard !shown.isEmpty else { return }
        let r = min(max(row, 0), shown.count - 1)
        table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false)
        table.scrollRowToVisible(r)
    }

    private func go() {
        guard let d = selected else { return }
        close()
        Sky.jump(to: d)
    }

    @objc private func clicked() { go() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): select(table.selectedRow + 1)
        case #selector(NSResponder.moveUp(_:)): select(table.selectedRow - 1)
        case #selector(NSResponder.insertNewline(_:)): go()
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let d = shown[row]
        let label = NSTextField(labelWithString: "\(d.number)   \(d.name)" + (d.isActive ? tr("   (actuel)", "   (current)") : ""))
        label.font = .systemFont(ofSize: 16)
        label.lineBreakMode = .byTruncatingTail
        return label
    }
}

// MARK: - Application

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var shared: AppDelegate!
    private var item: NSStatusItem!
    private var hud: Hud!
    private var switcher: Switcher!
    private var currentKey: String?
    private var previousKey: String?
    private var hotKeys: [EventHotKeyRef?] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        hud = Hud()
        switcher = Switcher()
        switcher.onRename = { [weak self] d in self?.rename(d) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        registerHotKeys()
        currentKey = Sky.snapshot().active?.key
        refreshTitle()
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    @objc private func spaceChanged() {
        let snap = Sky.snapshot()
        refreshTitle()
        guard let d = snap.active, d.key != currentKey else { return }
        previousKey = currentKey
        currentKey = d.key
        hud.show(d.name)
    }

    private func refreshTitle() {
        let snap = Sky.snapshot()
        let t = snap.active?.name ?? (snap.desks.isEmpty ? tr("Bureaux ?", "Desktops?") : tr("Plein écran", "Full screen"))
        item.button?.title = t.count > 24 ? String(t.prefix(23)) + "…" : t
    }

    // Menu
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshTitle()
        menu.removeAllItems()
        let renames = NSMenu()
        for d in Sky.snapshot().desks {
            let m = add(menu, "\(d.number)   \(d.name)", #selector(goTo(_:)), d.key)
            m.state = d.isActive ? .on : .off
            add(renames, "\(d.number)   \(d.name)", #selector(renameItem(_:)), d.key)
        }
        menu.addItem(.separator())
        add(menu, tr("Renommer ce bureau…", "Rename this desktop…") + "   ⌃⌥R", #selector(renameCurrent))
        let sub = add(menu, tr("Renommer un bureau", "Rename a desktop"), nil)
        sub.submenu = renames
        add(menu, tr("Sélecteur rapide", "Quick switcher") + "   ⌃⌥B", #selector(openSwitcher))
        add(menu, tr("Bureau précédent", "Previous desktop") + "   ⌃⌥P", #selector(goPrevious))
        menu.addItem(.separator())
        let login = add(menu, tr("Ouvrir à la connexion", "Open at login"), #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        add(menu, tr("Quitter", "Quit"), #selector(quit))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String? = nil) -> NSMenuItem {
        let m = NSMenuItem(title: title, action: action, keyEquivalent: "")
        m.target = self
        m.representedObject = key
        menu.addItem(m)
        return m
    }

    private func desk(_ key: String?) -> Desk? { Sky.snapshot().desks.first { $0.key == key } }

    @objc private func goTo(_ s: NSMenuItem) { if let d = desk(s.representedObject as? String) { Sky.jump(to: d) } }
    @objc private func renameItem(_ s: NSMenuItem) { if let d = desk(s.representedObject as? String) { rename(d) } }
    @objc private func renameCurrent() { if let d = Sky.snapshot().active { rename(d) } }
    @objc private func openSwitcher() { switcher.toggle() }
    @objc private func goPrevious() { if let d = desk(previousKey) { Sky.jump(to: d) } }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    private func rename(_ d: Desk) {
        let a = NSAlert()
        a.messageText = tr("Nom du bureau", "Name of desktop") + " \(d.number)"
        a.informativeText = tr("Laisse vide pour revenir au nom par défaut.", "Leave empty to restore the default name.")
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: tr("Annuler", "Cancel"))
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        f.stringValue = d.name
        a.accessoryView = f
        a.window.initialFirstResponder = f
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let n = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var names = UserDefaults.standard.dictionary(forKey: "noms") as? [String: String] ?? [:]
        names[d.key] = n.isEmpty ? nil : n
        UserDefaults.standard.set(names, forKey: "noms")
        refreshTitle()
    }

    // Raccourcis globaux : ⌃⌥B sélecteur, ⌃⌥P précédent, ⌃⌥R renommer
    private func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = id.id
            DispatchQueue.main.async { AppDelegate.shared.hotKey(n) }
            return noErr
        }, 1, &spec, nil, nil)
        for (i, code) in [kVK_ANSI_B, kVK_ANSI_P, kVK_ANSI_R].enumerated() {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey),
                                EventHotKeyID(signature: 0x42555258, id: UInt32(i + 1)),
                                GetApplicationEventTarget(), 0, &ref)
            hotKeys.append(ref)
        }
    }

    func hotKey(_ n: UInt32) {
        switch n {
        case 1: openSwitcher()
        case 2: goPrevious()
        default: renameCurrent()
        }
    }
}

// Point d'entrée explicite sur le MainActor (requis par Swift < 5.9 hors main.swift).
@main
enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        AppDelegate.shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
