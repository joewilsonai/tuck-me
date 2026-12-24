import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Native AppKit Drag-Out + First-Mouse Click Surface (Zero-Focus-Steal, Works in Chrome/Finder/Slack/LinkedIn/Lens!)

struct NativeClipDragHost<Content: View>: NSViewRepresentable {
    let item: ClipItem
    let onTap: () -> Void
    let onEdit: () -> Void
    let content: Content

    init(item: ClipItem, onTap: @escaping () -> Void, onEdit: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.item = item
        self.onTap = onTap
        self.onEdit = onEdit
        self.content = content()
    }

    func makeNSView(context: Context) -> ClipDragContainerView<Content> {
        ClipDragContainerView(item: item, onTap: onTap, onEdit: onEdit, rootView: content)
    }

    func updateNSView(_ nsView: ClipDragContainerView<Content>, context: Context) {
        nsView.item = item
        nsView.onTap = onTap
        nsView.onEdit = onEdit
        nsView.hostingController.rootView = content
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ClipDragContainerView<Content>, context: Context) -> CGSize? {
        let proposedW = proposal.width ?? 360
        let fitting = nsView.hostingController.sizeThatFits(in: CGSize(width: proposedW, height: 1200))
        return CGSize(width: proposedW, height: max(28, fitting.height))
    }
}

final class ClipDragContainerView<Content: View>: NSView, NSDraggingSource {
    var item: ClipItem
    var onTap: () -> Void
    var onEdit: () -> Void
    let hostingController: NSHostingController<Content>

    private var mouseDownEvent: NSEvent?
    private var mouseDownLocation: NSPoint = .zero
    private var didStartDrag = false

    init(item: ClipItem, onTap: @escaping () -> Void, onEdit: @escaping () -> Void, rootView: Content) {
        self.item = item
        self.onTap = onTap
        self.onEdit = onEdit
        self.hostingController = NSHostingController(rootView: rootView)
        super.init(frame: .zero)

        let v = hostingController.view
        v.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: leadingAnchor),
            v.trailingAnchor.constraint(equalTo: trailingAnchor),
            v.topAnchor.constraint(equalTo: topAnchor),
            v.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    // CRITICAL for .nonactivatingPanel: first click/drag starts immediately without activating Tuck Me!
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Intercept mouse events on the card preview body so short click = Paste and drag >= 5pt = Native NSDraggingSession!
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(convert(point, from: superview)) else { return nil }
        return self
    }

    override var intrinsicContentSize: NSSize {
        hostingController.view.intrinsicContentSize
    }

    override func scrollWheel(with event: NSEvent) {
        // Always pass scroll events straight up to the enclosing NSScrollView for 120Hz silky inertia!
        nextResponder?.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        mouseDownLocation = event.locationInWindow
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let downEv = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - mouseDownLocation.x
        let dy = event.locationInWindow.y - mouseDownLocation.y
        guard hypot(dx, dy) >= 5.0 else { return }

        didStartDrag = true
        beginNativeDrag(with: downEv)
    }

    override func mouseUp(with event: NSEvent) {
        let wasDrag = didStartDrag
        mouseDownEvent = nil
        didStartDrag = false
        if !wasDrag {
            onTap()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = buildContextMenu()
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    // MARK: - True Multi-Representation Native macOS Dragging Session

    private func beginNativeDrag(with event: NSEvent) {
        let dragItems = buildDraggingItems()
        guard !dragItems.isEmpty else { return }

        Task { @MainActor in
            TuckHaptics.tap(.alignment)
            EdgePanelController.shared.handleDragOutBegan()
        }

        let session = beginDraggingSession(with: dragItems, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    private func buildDraggingItems() -> [NSDraggingItem] {
        let previewImg = renderDragPreviewImage()
        let previewSize = previewImg.size
        let dragFrame = NSRect(
            x: max(0, (bounds.width - previewSize.width) / 2),
            y: max(0, (bounds.height - previewSize.height) / 2),
            width: previewSize.width,
            height: previewSize.height
        )

        switch item.kind {
        case .file:
            let existingURLs = item.fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !existingURLs.isEmpty else { return [] }
            return existingURLs.enumerated().map { idx, url in
                let di = NSDraggingItem(pasteboardWriter: url as NSURL)
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = NSSize(width: 56, height: 56)
                let offset = CGFloat(idx) * 6
                di.setDraggingFrame(NSRect(x: 12 + offset, y: 12 + offset, width: 56, height: 56), contents: icon)
                return di
            }

        case .image:
            guard let url = item.imageURL, FileManager.default.fileExists(atPath: url.path) else { return [] }
            // Write BOTH real on-disk file URL (for Chrome/LinkedIn/Slack/Finder/Lens upload drop targets!)
            // AND raw PNG + TIFF bytes (for Notes/Mail/Keynote/Figma/Photoshop paste-drop targets!)
            let pbItem = NSPasteboardItem()
            pbItem.setString(url.absoluteString, forType: .fileURL)
            if let pngData = try? Data(contentsOf: url) {
                pbItem.setData(pngData, forType: .png)
                if let img = NSImage(data: pngData), let tiff = img.tiffRepresentation {
                    pbItem.setData(tiff, forType: .tiff)
                }
            }
            let di = NSDraggingItem(pasteboardWriter: pbItem)
            di.setDraggingFrame(dragFrame, contents: previewImg)
            return [di]

        case .link:
            let raw = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return [] }
            let pbItem = NSPasteboardItem()
            pbItem.setString(raw, forType: .string)
            pbItem.setString(raw, forType: .URL)
            let di = NSDraggingItem(pasteboardWriter: pbItem)
            di.setDraggingFrame(dragFrame, contents: previewImg)
            return [di]

        case .color:
            let hex = item.colorHex ?? item.text ?? ""
            guard !hex.isEmpty else { return [] }
            let pbItem = NSPasteboardItem()
            pbItem.setString(hex, forType: .string)
            if let nsColor = NSColor(hexString: hex),
               let archived = try? NSKeyedArchiver.archivedData(withRootObject: nsColor, requiringSecureCoding: false) {
                pbItem.setData(archived, forType: .color)
            }
            let di = NSDraggingItem(pasteboardWriter: pbItem)
            di.setDraggingFrame(dragFrame, contents: previewImg)
            return [di]

        case .text, .code, .note:
            let raw = item.text ?? ""
            guard !raw.isEmpty else { return [] }
            let pbItem = NSPasteboardItem()
            pbItem.setString(raw, forType: .string)
            if let rtf = item.rtfData, !item.isSecret {
                pbItem.setData(rtf, forType: .rtf)
            }
            let di = NSDraggingItem(pasteboardWriter: pbItem)
            di.setDraggingFrame(dragFrame, contents: previewImg)
            return [di]
        }
    }

    private func renderDragPreviewImage() -> NSImage {
        if item.kind == .image, let url = item.imageURL, let img = NSImage(contentsOf: url) {
            let maxW: CGFloat = 180
            let maxH: CGFloat = 112
            let scale = min(maxW / max(1, img.size.width), maxH / max(1, img.size.height), 1.0)
            let target = NSSize(width: max(56, img.size.width * scale), height: max(42, img.size.height * scale))
            let out = NSImage(size: target)
            out.lockFocus()
            let rect = NSRect(origin: .zero, size: target)
            let path = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
            path.addClip()
            img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.94)
            NSColor.white.withAlphaComponent(0.6).setStroke()
            path.lineWidth = 1.5
            path.stroke()
            out.unlockFocus()
            return out
        }

        // Crisp translucent rounded glass snapshot of the card itself!
        let snapSize = NSSize(width: min(max(140, bounds.width), 280), height: min(max(44, bounds.height), 96))
        let out = NSImage(size: snapSize)
        out.lockFocus()
        let rect = NSRect(origin: .zero, size: snapSize)
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14)
        if item.kind == .color, let hex = item.colorHex, let c = NSColor(hexString: hex) {
            c.withAlphaComponent(0.92).setFill()
        } else {
            NSColor(calibratedWhite: 0.14, alpha: 0.88).setFill()
        }
        path.fill()
        NSColor.white.withAlphaComponent(0.38).setStroke()
        path.lineWidth = 1.2
        path.stroke()

        let text = item.displayPreviewText.replacingOccurrences(of: "\n", with: " ") as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        text.draw(in: rect.insetBy(dx: 12, dy: 12), withAttributes: attrs)
        out.unlockFocus()
        return out
    }

    // MARK: - NSDraggingSource

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .outsideApplication: return [.copy, .link]
        case .withinApplication: return [.copy, .generic]
        @unknown default: return .copy
        }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let succeeded = !operation.isEmpty
        Task { @MainActor in
            EdgePanelController.shared.handleDragOutEnded(succeeded: succeeded)
        }
    }

    // MARK: - Native Right-Click Context Menu

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        let currentItem = self.item

        func add(_ title: String, action: @escaping @MainActor () -> Void) {
            let mi = ClosureMenuItem(title: title, closure: action)
            menu.addItem(mi)
        }

        add("Paste") { PasteController.shared.pasteItem(currentItem) }
        if [.text, .code, .link, .note].contains(currentItem.kind) {
            add("Paste as Plain Text") { PasteController.shared.pasteItem(currentItem, plainTextOnly: true) }
        }
        add("Copy Only") {
            PasteController.shared.copyToPasteboard(currentItem)
            ClipStore.shared.flashStatus("Copied to clipboard")
        }
        menu.addItem(.separator())

        if !currentItem.isSecret {
            add(currentItem.isPinned ? "Unpin" : "Pin to Top") { ClipStore.shared.togglePin(id: currentItem.id) }
            let inQueue = ClipStore.shared.queueIDs.contains(currentItem.id)
            add(inQueue ? "Remove from Queue" : "Add to Deal Queue") { ClipStore.shared.toggleQueue(id: currentItem.id) }
        }
        if currentItem.kind == .image {
            add("Markup / Redact / Crop…") { MarkupWindowController.shared.open(for: currentItem) }
            if let ocr = currentItem.ocrText, !ocr.isEmpty {
                add("Paste Extracted OCR Text") { PasteController.shared.pasteString(ocr, label: "OCR text") }
            }
        }
        if currentItem.kind == .link, let raw = currentItem.text {
            if let clean = SmartTransforms.cleanURL(raw) {
                add("Paste Clean URL (No Trackers)") { PasteController.shared.pasteString(clean, label: "Clean URL") }
            }
            add("Open in Browser") {
                if let u = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) { NSWorkspace.shared.open(u) }
            }
        }
        if currentItem.kind == .code, let raw = currentItem.text, let pretty = SmartTransforms.prettyJSON(raw) {
            add("Paste Pretty JSON") { PasteController.shared.pasteString(pretty, label: "Pretty JSON") }
        }
        if currentItem.kind == .color, let hex = currentItem.colorHex {
            if let rgb = SmartTransforms.rgbString(from: hex) {
                add("Paste \(rgb)") { PasteController.shared.pasteString(rgb, label: rgb) }
            }
            if let hsl = SmartTransforms.hslString(from: hex) {
                add("Paste \(hsl)") { PasteController.shared.pasteString(hsl, label: hsl) }
            }
        }
        if currentItem.kind == .file, let first = currentItem.fileURLs.first {
            add("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([first]) }
        }
        if !currentItem.isSecret && [.text, .note, .code, .link].contains(currentItem.kind) {
            let editCb = self.onEdit
            add("Edit Inline") { editCb() }
        }
        menu.addItem(.separator())
        add("Delete") { ClipStore.shared.delete(id: currentItem.id) }
        return menu
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let closure: @MainActor () -> Void
    init(title: String, closure: @escaping @MainActor () -> Void) {
        self.closure = closure
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() {
        Task { @MainActor in closure() }
    }
}
