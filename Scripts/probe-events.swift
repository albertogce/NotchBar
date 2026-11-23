// Sonda: ¿recibe eventos de ratón un NSPanel sin título a nivel .statusBar?
import AppKit

final class V: NSView {
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) { NSLog("probe mouseDown \(event.locationInWindow)") }
    override func mouseDragged(with event: NSEvent) { NSLog("probe mouseDragged") }
    override func mouseUp(with event: NSEvent) { NSLog("probe mouseUp") }
    override func rightMouseDown(with event: NSEvent) { NSLog("probe rightMouseDown") }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        NSLog("probe draggingEntered ops=\(sender.draggingPasteboard.availableType(from: [.fileURL]) != nil)")
        return .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        NSLog("probe performDragOperation \(urls.map { $0.lastPathComponent })")
        return true
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let panel = NSPanel(contentRect: NSRect(x: 504, y: 900, width: 912, height: 308),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
panel.level = .statusBar
panel.isOpaque = false
panel.backgroundColor = .clear
panel.hasShadow = false
panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
panel.acceptsMouseMovedEvents = true
let v = V(frame: NSRect(x: 0, y: 0, width: 912, height: 308))
v.registerForDraggedTypes([.fileURL])
panel.contentView = v
panel.orderFrontRegardless()
NSLog("probe panel en \((panel.screen?.frame ?? .zero)) frame=\(panel.frame)")
Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { _ in NSApp.terminate(nil) }
app.run()
