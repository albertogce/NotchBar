import AppKit

/// Geometría del notch medida en pantalla, cacheada por pantalla con el mismo esquema de claves
/// `cache.screen.*` que la app observada.
struct NotchGeometry: Equatable {
    // Constantes tomadas de la evidencia (SPEC.md §10): ventana de 98 pt, orejas de 40 pt y recorte
    // de 208 pt sobre 1920 pt de ancho. El cromo expandido se midió en H5 sobre
    // `evidence/notchy-expanded.png` (recorte alineado con la ventana): la ventana es de 912×308 pt
    // y el negro dibujado mide 832×247 pt, es decir `settings.panelWidth` (820) + 2·46 y
    // `settings.panelHeight` (250) + 58, con el cuerpo encajado 40 pt por lado y 61 pt por abajo.
    // Los 408 pt que se citaban desde H1 eran una muestra a mitad de la animación, no un estado.
    static let observedWindowHeight: CGFloat = 98
    static let observedEarWidth: CGFloat = 40
    static let observedWidthRatio: CGFloat = 208.0 / 1920.0
    static let expandedSidePadding: CGFloat = 46
    static let expandedBottomPadding: CGFloat = 58
    /// Margen transparente entre la ventana expandida y el cuerpo negro (mitad de la sombra).
    static let expandedBodyInsetX: CGFloat = 40
    static let expandedBodyInsetBottom: CGFloat = 61
    // Isla de aviso (H7), medida sobre Notchy: tope de 640 pt de ancho y cuerpo negro de ~116 pt.
    static let islandSidePadding: CGFloat = 27
    /// Margen transparente real entre el borde de la ventana y el cromo dibujado: 42,5 pt en la isla
    /// de aviso (ventana 514 y cuerpo 429, `evidence/notchy-island-nosub.png`) y 43 pt en la de
    /// batería (ventana 540 y cuerpo 454, `evidence/notchy-lowbatt-island.png`). `islandSidePadding`
    /// es solo la constante con la que se calibró la fórmula de ancho.
    static let islandBodyInset: CGFloat = 42.5
    static let islandMaxWindowWidth: CGFloat = 640
    /// Icono de la app emisora y sus márgenes, medidos en el mismo fotograma.
    static let islandIconSize: CGFloat = 40
    static let islandIconInset: CGFloat = 20
    static let islandTextGap: CGFloat = 16
    /// Las islas sin icono de app llevan un glifo dentro de un anillo: medido en 50 pt de diámetro a
    /// 12,5 pt del borde del cuerpo (`evidence/notchy-lowbatt-island.png`).
    static let islandGlyphSize: CGFloat = 50
    static let islandGlyphInset: CGFloat = 12.5

    /// Altura de la ventana-islota: 180 pt con tres filas de texto y 168 con dos. Las cuatro medidas
    /// de la app observada cuadran (aviso con cuerpo de dos líneas y con subtítulo → 180; aviso corto
    /// y aviso de batería baja → 168).
    static func islandWindowHeight(rows: Int) -> CGFloat { rows >= 3 ? 180 : 168 }
    static func islandBodyHeight(rows: Int) -> CGFloat { rows >= 3 ? 116 : 104 }

    var menuBarInset: CGFloat
    var notchHeight: CGFloat
    var notchWidth: CGFloat
    /// Centro X del recorte físico en coordenadas de pantalla (origen abajo-izquierda). Se mide con
    /// `-[NSScreen _notchFrame]`; si la API privada no está, se toma el centro del marco.
    var notchCenterX: CGFloat
    var earWidth: CGFloat
    var windowHeight: CGFloat
    var frameWidth: CGFloat
    var frameHeight: CGFloat
    var screenIndex: Int
    /// Cuerpo del panel expandido, de las claves isomorfas `settings.panelWidth` y `panelHeight`.
    var panelWidth: CGFloat
    var panelHeight: CGFloat

    /// Radio del canto inferior del recorte: la API pública no lo expone, así que se deriva de la
    /// altura del notch (declarado [INF] en SPEC.md §9).
    var cornerRadius: CGFloat { notchHeight * 0.27 }
    /// Radio inferior de la píldora en reposo, ajustado al perfil medido de Notchy
    /// (`notchy-collapsed.png`, SPEC.md §10): 416 px de ancho hasta la fila 43 y 384 px en la 72.
    /// Con `cornerRadius` (10 pt) quedaban 4 pt de negro fuera del bisel en cada esquina inferior.
    var notchBottomRadius: CGFloat { notchHeight * 0.44 }
    /// Hombro superior (chaflán de 45°): el borde de pantalla es 4 pt más ancho por lado que la
    /// píldora a media altura. Medido en Notchy: 430 px de ancho en la fila 0 → 416 px en la 7.
    var notchShoulder: CGFloat { notchHeight * 0.1067 }
    /// Fondo de la píldora en reposo. Medido fila a fila: Notchy oscurece hasta la fila 74
    /// (y=37,0..37,25 pt); con `notchHeight` exacta colgábamos un hilo de negro sobre la línea de la
    /// barra y con 0,5 pt menos nos quedábamos una fila antes.
    var notchRestDepth: CGFloat { notchHeight - 0.25 }
    /// Filete cóncavo entre la oreja y el recorte en reposo.
    var earRadius: CGFloat { min(8, earWidth / 2) }
    /// Hombro cóncavo entre el recorte y el panel expandido.
    var shoulderRadius: CGFloat { 16 }
    /// Radio inferior del panel expandido.
    var chromeRadius: CGFloat { 24 }
    /// Altura dibujada del panel en estado `peek`: franja corta bajo la barra.
    var peekHeight: CGFloat { menuBarInset + 34 }

    /// Ancho de ventana que pide una isla: texto + icono + márgenes, con el tope observado.
    ///
    /// Calibrado sobre cuatro medidas de la app observada (`evidence/island-notification-live.txt`):
    /// cuerpo de 186 pt → 382 de ventana y cuerpo de 332 pt → 514, o sea 196 y 182 pt de cromo por
    /// encima del texto. Los márgenes geométricos suman 150, así que se añaden 40 pt de holgura y se
    /// anota el ±7 pt de dispersión que queda.
    static func islandWindowWidth(forTextWidth textWidth: CGFloat) -> CGFloat {
        let needed = textWidth + islandIconInset + islandIconSize + islandTextGap + islandIconInset
            + islandSidePadding * 2 + islandChromeSlack
        return min(islandMaxWindowWidth, max(islandMinWindowWidth, ceil(needed)))
    }

    /// Holgura de cromo que falta por explicar en la fórmula de arriba.
    static let islandChromeSlack: CGFloat = 40
    /// Ancho mínimo de la ventana-islota: con un aviso de tres caracteres la app observada ocupa 344 pt.
    static let islandMinWindowWidth: CGFloat = 344

    /// Ancho útil del texto dentro de la isla ya en su tope.
    static var islandTextLimit: CGFloat {
        islandMaxWindowWidth - islandSidePadding * 2 - islandIconInset - islandIconSize
            - islandTextGap - islandIconInset - islandChromeSlack
    }

    // HUD de nivel (H10), medido sobre la app observada con un cambio de volumen provocado:
    // ventana 380×142 pt y cuerpo negro de 300 pt de ancho que acaba en la fila 81. El margen del
    // cuerpo es el mismo del panel (40 por lado, 61 abajo): 380 − 80 = 300 y 142 − 61 = 81, las dos
    // cifras medidas. La cola de salida de 504×168 que enseña la observada se suprimió en la
    // tercera ronda de H12: en el uso vivo se leía como si la barra se ampliara y se difuminara.
    //
    // H11 midió el HUD de Bloq Mayús en la observada: ventana 408×98 y cuerpo en banda de 327×37,5
    // bajo el bisel físico. La tercera ronda de H12 bajó los estados debajo del recorte (queja de
    // campo: quedaban detrás del notch sin verse): la ventana mantiene 408 de ancho y cuelga
    // `hudStateBodyHang` por debajo de la banda de la barra.
    static let hudWindowHeight: CGFloat = 142
    static let hudBodyInsetX: CGFloat = 40
    static let hudBodyInsetBottom: CGFloat = 61
    static let hudWindowWidth: CGFloat = 380
    static let hudCapsWindowWidth: CGFloat = 408
    /// Cuánto cuelga el cromo de un HUD de estado (Bloq Mayús, tecla) bajo la banda de la barra:
    /// una fila de 13 pt con su aire, donde el bisel ya no tapa nada.
    static let hudStateBodyHang: CGFloat = 34
    /// Cuánto dura el nivel antes de retirarse, medido a 20 Hz en la app observada (1,59 s). Los
    /// 0,46–0,56 s de cola de salida medidos allí cayeron con la tercera ronda de H12.
    static let hudVisibleTime: TimeInterval = 1.6

    /// Altos del cromo del HUD: los niveles conservan la ventana medida (142 con cuerpo de 81);
    /// los estados cuelgan una fila bajo el recorte, que es donde el usuario los lee.
    func hudHeights(for kind: NotchContent.HUDCard.Kind) -> (window: CGFloat, body: CGFloat) {
        switch kind {
        case .volume, .brightness, .keyboardBacklight:
            return (Self.hudWindowHeight, Self.hudWindowHeight - Self.hudBodyInsetBottom)
        case .capsLock, .keystroke:
            let body = menuBarInset + Self.hudStateBodyHang
            return (body, body)
        }
    }

    var hasPhysicalNotch: Bool { notchHeight > 0 }
    var collapsedWidth: CGFloat { notchWidth + earWidth * 2 }
    /// Ancho de la ventana con el panel abierto: el cuerpo dibujado más su margen de sombra.
    var expandedWindowWidth: CGFloat { panelWidth + Self.expandedSidePadding * 2 }
    var expandedWindowHeight: CGFloat { panelHeight + Self.expandedBottomPadding }
    /// Cuerpo negro del panel: la ventana menos su margen transparente.
    var expandedBodyWidth: CGFloat { expandedWindowWidth - Self.expandedBodyInsetX * 2 }
    var expandedBodyHeight: CGFloat { expandedWindowHeight - Self.expandedBodyInsetBottom }
    /// Altura de ventana de un fotograma en curso: el muelle solo interpola el ancho, así que la
    /// altura sigue al progreso de ese ancho entre el reposo y el cromo.
    func windowHeight(forWidth width: CGFloat) -> CGFloat {
        let span = expandedWindowWidth - collapsedWidth
        guard span > 0 else { return windowHeight }
        let progress = min(1, max(0, (width - collapsedWidth) / span))
        return windowHeight + (expandedWindowHeight - windowHeight) * progress
    }

    var cacheKey: String {
        "\(screenIndex)-\(Int(frameWidth.rounded()))x\(Int(frameHeight.rounded()))"
    }

    static func measure(for screen: NSScreen, index: Int, prefs: Preferences) -> NotchGeometry {
        let frame = screen.frame
        let inset = frame.height - screen.visibleFrame.height
        let measured = notchFrame(of: screen)
        let notchHeight = measured?.height ?? screen.safeAreaInsets.top
        let notchWidth = measured?.width ?? frame.width * Self.observedWidthRatio
        let center = measured.map { $0.midX } ?? frame.midX
        let key = cacheKey(index: index, frame: frame)
        return NotchGeometry(
            menuBarInset: inset,
            notchHeight: notchHeight,
            notchWidth: prefs.cachedNotchWidth(forKey: key) ?? notchWidth,
            notchCenterX: center,
            earWidth: Self.observedEarWidth,
            windowHeight: Self.observedWindowHeight,
            frameWidth: frame.width,
            frameHeight: frame.height,
            screenIndex: index,
            panelWidth: CGFloat(prefs.panelWidth),
            panelHeight: CGFloat(prefs.panelHeight)
        )
    }

    /// Marco del recorte físico. Es una SPI de AppKit (`-[NSScreen _notchFrame]`) que resuelve en
    /// `(856, 1205,5, 208 × 37,5)` en un panel Liquid Retina a 1920×1243: ancho, alto y posición
    /// reales, sin derivarlos de ninguna fracción.
    private static func notchFrame(of screen: NSScreen) -> NSRect? {
        let selector = NSSelectorFromString("_notchFrame")
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSRect
        guard let method = class_getInstanceMethod(type(of: screen), selector) else { return nil }
        let get = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let rect = get(screen, selector)
        return rect.width > 0 ? rect : nil
    }

    private static func cacheKey(index: Int, frame: NSRect) -> String {
        "\(index)-\(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))"
    }
}
