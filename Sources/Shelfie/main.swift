// Shelfie — a Yoink-style drag & drop shelf for macOS.
// Start dragging a file anywhere and the shelf appears at the right edge of
// the screen. Drop files on it, move around at your own pace, then drag them
// out wherever they belong. Shelf items are references to the original files
// (nothing is copied), and they survive restarts.

import AppKit
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Store

/// One drop on the shelf. Dropping several files at once makes a stack that
/// moves as one unit; dropping a single file makes a single item.
struct ShelfEntry: Codable, Equatable {
    var id = UUID()
    var paths: [String]
    var urls: [URL] { paths.map { URL(fileURLWithPath: $0) } }
}

final class ShelfStore {
    static let shared = ShelfStore()
    private let key = "shelfEntries"
    private(set) var entries: [ShelfEntry] = []
    var onChange: (() -> Void)?

    var allURLs: [URL] { entries.flatMap { $0.urls } }
    var fileCount: Int { entries.reduce(0) { $0 + $1.paths.count } }

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([ShelfEntry].self, from: data) {
            entries = saved
        } else if let old = defaults.stringArray(forKey: "shelfItems") {
            // Migrate from version 1, which kept a flat list of files.
            entries = old.map { ShelfEntry(paths: [$0]) }
        }
        dropMissing()
    }

    /// Adds one drop as one entry (a stack when it holds several files).
    func add(_ urls: [URL]) {
        let existing = Set(entries.flatMap { $0.paths })
        var seen = Set<String>()
        let paths = urls.map { $0.standardizedFileURL.path }
            .filter { !existing.contains($0) && seen.insert($0).inserted }
        guard !paths.isEmpty else { return }
        entries.append(ShelfEntry(paths: paths))
        save()
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    /// Breaks a stack into separate single items, in place.
    func split(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].paths.count > 1 else { return }
        let singles = entries[index].paths.map { ShelfEntry(paths: [$0]) }
        entries.replaceSubrange(index...index, with: singles)
        save()
    }

    func clear() {
        entries.removeAll()
        save()
    }

    /// Drops files that were moved or deleted outside the shelf.
    func prune() {
        if dropMissing() { save() }
    }

    @discardableResult
    private func dropMissing() -> Bool {
        let before = entries
        entries = entries.compactMap { entry in
            var entry = entry
            entry.paths = entry.paths.filter { FileManager.default.fileExists(atPath: $0) }
            return entry.paths.isEmpty ? nil : entry
        }
        return entries != before
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
        onChange?()
    }
}

// MARK: - Helpers

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

func fileIcon(_ url: URL, size: CGFloat) -> NSImage {
    let image = NSWorkspace.shared.icon(forFile: url.path)
    image.size = NSSize(width: size, height: size)
    return image
}

/// A single file's icon, or up to three icons fanned out for a stack.
func entryIcon(_ urls: [URL], size: CGFloat) -> NSImage {
    guard urls.count > 1 else { return fileIcon(urls[0], size: size) }
    let count = min(urls.count, 3)
    let side = size * 0.8
    let step = (size - side) / CGFloat(count - 1)
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    for i in 0..<count {
        // Draw the back card first: up and to the right, then step down-left.
        let offset = CGFloat(count - 1 - i) * step
        NSWorkspace.shared.icon(forFile: urls[count - 1 - i].path)
            .draw(in: NSRect(x: offset, y: offset, width: side, height: side))
    }
    image.unlockFocus()
    return image
}

/// Round badge with the number of files in a stack.
final class BadgeView: NSView {
    var count = 0 { didSet { needsDisplay = true; isHidden = count < 2 } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        let text = "\(count)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: count > 99 ? 8 : 10, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                  withAttributes: attributes)
    }
}

// MARK: - One entry on the shelf: a file or a stack (drag source)

final class EntryView: NSView, NSDraggingSource {
    let entry: ShelfEntry
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let badge = BadgeView()
    private var mouseDownEvent: NSEvent?
    private var hovering = false { didSet { needsDisplay = true } }

    static let width: CGFloat = 96
    static let height: CGFloat = 80

    private var urls: [URL] { entry.urls }
    private var isStack: Bool { entry.paths.count > 1 }

    init(entry: ShelfEntry) {
        self.entry = entry
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = entry.paths.joined(separator: "\n")

        iconView.image = entryIcon(urls, size: 52)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = isStack ? "\(entry.paths.count) files" : urls[0].lastPathComponent
        label.font = .systemFont(ofSize: 10, weight: .medium)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        badge.count = entry.paths.count
        badge.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(label)
        addSubview(badge)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            heightAnchor.constraint(equalToConstant: Self.height),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 52),
            iconView.heightAnchor.constraint(equalToConstant: 52),
            label.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 3),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            badge.widthAnchor.constraint(equalToConstant: 20),
            badge.heightAnchor.constraint(equalToConstant: 20),
            badge.centerXAnchor.constraint(equalTo: iconView.trailingAnchor, constant: -2),
            badge.centerYAnchor.constraint(equalTo: iconView.topAnchor, constant: 4),
        ])

        let m = NSMenu()
        m.addItem(withTitle: isStack ? "Open All" : "Open", action: #selector(openItems), keyEquivalent: "").target = self
        m.addItem(withTitle: "Show in Finder", action: #selector(revealItems), keyEquivalent: "").target = self
        m.addItem(withTitle: isStack ? "Copy Paths" : "Copy Path", action: #selector(copyPaths), keyEquivalent: "").target = self
        if isStack {
            m.addItem(withTitle: "Split into Separate Files", action: #selector(splitStack), keyEquivalent: "").target = self
        }
        m.addItem(.separator())
        m.addItem(withTitle: "Remove from Shelf", action: #selector(removeEntry), keyEquivalent: "").target = self
        menu = m

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // The whole tile reacts to the mouse, not the image or label inside it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovering else { return }
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 8, yRadius: 8).fill()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            // A single file opens; a stack is shown in Finder.
            if isStack { revealItems() } else { NSWorkspace.shared.open(urls[0]) }
            return
        }
        mouseDownEvent = event
    }

    override func mouseUp(with event: NSEvent) { mouseDownEvent = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 3 else { return }
        mouseDownEvent = nil

        // Every file in the entry goes out in one drag.
        let base = NSRect(x: (bounds.width - 52) / 2, y: bounds.height - 56, width: 52, height: 52)
        let items: [NSDraggingItem] = urls.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(min(index, 4)) * 3
            item.setDraggingFrame(base.offsetBy(dx: offset, dy: -offset), contents: fileIcon(url, size: 52))
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .stack
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .link, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        // Dropped somewhere that accepted it: take it off the shelf, like Yoink.
        guard operation != [] else { return }
        let id = entry.id
        DispatchQueue.main.async { ShelfStore.shared.remove(id) }
    }

    @objc private func openItems() { urls.forEach { NSWorkspace.shared.open($0) } }
    @objc private func revealItems() { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    @objc private func copyPaths() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.paths.joined(separator: "\n"), forType: .string)
    }
    @objc private func splitStack() {
        let id = entry.id
        DispatchQueue.main.async { ShelfStore.shared.split(id) }
    }
    @objc private func removeEntry() {
        let id = entry.id
        DispatchQueue.main.async { ShelfStore.shared.remove(id) }
    }
}

// MARK: - Header: item count, "drag all", clear button

final class HeaderView: NSView, NSDraggingSource {
    private let label = NSTextField(labelWithString: "")
    private let clearButton: NSButton
    private var mouseDownEvent: NSEvent?

    override init(frame: NSRect) {
        let image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear shelf")
            ?? NSImage()
        clearButton = NSButton(image: image, target: nil, action: nil)
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "Drag from here to move everything at once"

        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        clearButton.isBordered = false
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.target = self
        clearButton.action = #selector(clearAll)
        clearButton.toolTip = "Clear shelf"
        clearButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(label)
        addSubview(clearButton)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: clearButton.leadingAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update(count: Int) {
        label.stringValue = count == 0 ? "Shelfie" : (count == 1 ? "1 item" : "\(count) items")
        clearButton.isHidden = count == 0
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let hit = hit, hit === clearButton || hit.isDescendant(of: clearButton) { return hit }
        return frame.contains(point) ? self : nil
    }

    @objc private func clearAll() { ShelfStore.shared.clear() }

    override func mouseDown(with event: NSEvent) { mouseDownEvent = event }
    override func mouseUp(with event: NSEvent) { mouseDownEvent = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 3 else { return }
        mouseDownEvent = nil

        let urls = ShelfStore.shared.allURLs
        guard !urls.isEmpty else { return }
        let items: [NSDraggingItem] = urls.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(min(index, 6)) * 4
            item.setDraggingFrame(NSRect(x: 10 + offset, y: 0, width: 32, height: 32),
                                  contents: fileIcon(url, size: 32))
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .stack
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .link, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        guard operation != [] else { return }
        DispatchQueue.main.async { ShelfStore.shared.clear() }
    }
}

// MARK: - The shelf itself (drop target)

final class ShelfView: NSVisualEffectView {
    private let header = HeaderView(frame: .zero)
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let stack = NSStackView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "Drop files\nhere")
    private var dragOver = false {
        didSet { layer?.borderWidth = dragOver ? 2 : 0 }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 112, height: 200))
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        registerForDraggedTypes([.fileURL])

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        scroll.documentView = document
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12, weight: .medium)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 2
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(header)
        addSubview(scroll)
        addSubview(emptyLabel)

        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),

            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),

            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func reload() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let store = ShelfStore.shared
        for entry in store.entries { stack.addArrangedSubview(EntryView(entry: entry)) }
        emptyLabel.isHidden = !store.entries.isEmpty
        header.update(count: store.fileCount)
    }

    var preferredHeight: CGFloat {
        let count = ShelfStore.shared.entries.count
        let content = CGFloat(count) * (EntryView.height + 4)
        return max(170, 4 + 28 + content + 10)
    }

    // Drops coming from the shelf itself are ignored.
    private func accepts(_ info: NSDraggingInfo) -> Bool {
        if info.draggingSource is EntryView || info.draggingSource is HeaderView { return false }
        return info.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
                                                     options: [.urlReadingFileURLsOnly: true])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard accepts(sender) else { return [] }
        dragOver = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts(sender) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dragOver = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { dragOver = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragOver = false
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        ShelfStore.shared.add(urls)
        return true
    }
}

// MARK: - Floating window

final class ShelfPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 112, height: 200),
                   styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above normal and full-screen windows, on every desktop and full-screen space.
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
}

// MARK: - Global hotkey (Option+Command+Y) via Carbon, no permissions needed

final class HotKey {
    static var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        HotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            DispatchQueue.main.async { HotKey.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x5348_4C46), id: 1) // "SHLF"
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = ShelfStore.shared
    private let panel = ShelfPanel()
    private let shelfView = ShelfView()
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var monitors: [Any] = []

    private var dragChangeCount = NSPasteboard(name: .drag).changeCount
    private var showingForDrag = false   // shelf popped up because a drag started
    private var pinnedOpen = false       // shelf opened on purpose (hotkey / menu)
    private let loginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.contentView = shelfView
        store.onChange = { [weak self] in self?.storeChanged() }
        store.prune()
        shelfView.reload()
        setUpStatusItem()

        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_Y), modifiers: UInt32(cmdKey | optionKey)) { [weak self] in
            self?.toggleShelf()
        }

        // Watch drags in other apps: when a file drag starts, pop the shelf up.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self] _ in
            self?.globalMouseDragged()
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in
            self?.globalMouseUp()
        }) { monitors.append(m) }

        // Switching desktops or into a full-screen app: bring the shelf back on top.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.spaceChanged() }

        if !store.entries.isEmpty { showShelf() }
    }

    // MARK: Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "tray.and.arrow.down",
                                           accessibilityDescription: "Shelfie")
        let menu = NSMenu()
        menu.delegate = self
        let toggle = NSMenuItem(title: "Show / Hide Shelf", action: #selector(toggleShelf), keyEquivalent: "y")
        toggle.keyEquivalentModifierMask = [.command, .option]
        toggle.target = self
        menu.addItem(toggle)
        let clear = NSMenuItem(title: "Clear Shelf", action: #selector(clearShelf), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        menu.addItem(.separator())
        loginItem.action = #selector(toggleLogin)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Shelfie", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func clearShelf() { store.clear() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change the login setting"
            alert.informativeText = "\(error.localizedDescription)\n\nYou can also add Shelfie in System Settings → General → Login Items."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    // MARK: Showing and hiding

    @objc func toggleShelf() {
        if panel.isVisible && panel.alphaValue > 0.5 {
            pinnedOpen = false
            hideShelf()
        } else {
            pinnedOpen = true
            store.prune()
            showShelf()
        }
    }

    private func showShelf() {
        reposition()
        if !panel.isVisible || panel.alphaValue < 1 {
            if !panel.isVisible { panel.alphaValue = 0 }
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                panel.animator().alphaValue = 1
            }
        }
    }

    private func hideShelf() {
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self, self.panel.alphaValue < 0.01 else { return }
            self.panel.orderOut(nil)
        })
    }

    /// Right edge of the screen the mouse is on, vertically centered.
    private func reposition() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width: CGFloat = 112
        let height = min(shelfView.preferredHeight, visible.height * 0.8)
        let frame = NSRect(x: visible.maxX - width - 10,
                           y: visible.midY - height / 2,
                           width: width, height: height)
        panel.setFrame(frame, display: true)
    }

    private func spaceChanged() {
        guard panel.isVisible, panel.alphaValue > 0.5 else { return }
        panel.orderFrontRegardless()
    }

    private func storeChanged() {
        shelfView.reload()
        if panel.isVisible { reposition() }
        if store.entries.isEmpty { hideSoonIfIdle() }
    }

    private func hideSoonIfIdle() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, self.store.entries.isEmpty,
                  !self.showingForDrag, !self.pinnedOpen else { return }
            self.hideShelf()
        }
    }

    // MARK: Drag detection

    private func globalMouseDragged() {
        let pasteboard = NSPasteboard(name: .drag)
        guard pasteboard.changeCount != dragChangeCount else { return }
        dragChangeCount = pasteboard.changeCount
        guard pasteboard.canReadObject(forClasses: [NSURL.self],
                                       options: [.urlReadingFileURLsOnly: true]) else { return }
        showingForDrag = true
        showShelf()
        watchForDragEnd()
    }

    /// Mouse-up events aren't always delivered during a drag session, so also
    /// poll the button state until the drag is over.
    private var dragEndTimer: Timer?
    private func watchForDragEnd() {
        dragEndTimer?.invalidate()
        dragEndTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            timer.invalidate()
            self?.globalMouseUp()
        }
    }

    private func globalMouseUp() {
        guard showingForDrag else { return }
        showingForDrag = false
        hideSoonIfIdle()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
