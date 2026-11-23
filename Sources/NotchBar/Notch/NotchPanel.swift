import AppKit

/// Ventana del notch: sin título, anclada arriba, centrada al eje X, en el mismo nivel que la barra
/// de estados (capa 25 según la observación).
final class NotchPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 288, height: NotchGeometry.observedWindowHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        title = ""
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        animationBehavior = .none
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lienzo del notch. La ventana toca el recorte físico, así que AppKit le propaga
/// `safeAreaInsets.top` (37,5 pt) y `NSHostingView` retira el contenido esa distancia: sin anular
/// los insets, la píldora se dibuja un cuerpo más abajo del propio notch.
///
/// Recibe los arrastres de archivos (obligación del estante: «arrastra cualquier archivo a la
/// píldora»). La entrada por arrastre sí llega por el mecanismo de sesiones de `NSDragging`, que no
/// depende de `mouseDown:` — y ese `mouseDown:` nunca se entrega en este panel, como midió
/// `Scripts/probe-events.swift` (§9.bis).
final class NotchCanvasView: NSView {
    var onFilesEntered: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    override var isFlipped: Bool { true }
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard files(from: sender) != nil else { return [] }
        onFilesEntered?()
        return .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { files(from: sender) != nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = files(from: sender) else { return false }
        onFilesDropped?(urls)
        return true
    }

    private func files(from sender: NSDraggingInfo) -> [URL]? {
        let urls = (sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        return urls.isEmpty ? nil : urls
    }
}
