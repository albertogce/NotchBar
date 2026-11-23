import AppKit

/// Un botón de la cabecera del panel. El chip de batería es más ancho porque lleva el porcentaje
/// dentro; los demás son cuadrados de 30 pt, como midió el volcado AX.
enum NotchHeaderButton: Equatable {
    case battery
    /// Aguja: abre el flyout de medidas (CPU, temperatura, GPU, memoria, volúmenes y red).
    case stats
    /// Listado: abre el flyout de procesos activos con su conmutador CPU/Energía.
    case processes
    case pin

    var width: CGFloat { self == .battery ? 65 : 30 }
    /// Hueco con el vecino de la derecha: 11 pt medidos tras el chip, 10 pt entre los cuadrados.
    var leadingGap: CGFloat { self == .battery ? 11 : 10 }
}

/// Rectángulos del panel expandido, en coordenadas de la ventana con origen arriba-izquierda (las
/// mismas del `Canvas`). Todos los números salen de `evidence/notchy-expanded.png`, recortada justo
/// sobre la ventana medida de 912×308 pt: cuerpo negro de 832×247 encajado 40 pt por lado y 61 pt por
/// abajo, píldora de pestañas entre y=42,5 y y=72,5 y un tapiz de tres tarjetas de 260×158 pt que va
/// de x=56 a x=855,5. Se comparten entre el dibujo y la pulsación para que el clic caiga donde está
/// el icono que se ve.
struct NotchPanelLayout {
    let body: CGRect
    let tabPill: CGRect
    let tabs: [(tab: NotchTab, rect: CGRect)]
    let cards: [CGRect]
    /// Botones de la cabecera, en el orden medido de izquierda a derecha. La app observada publica
    /// ocho; aquí solo están los que la réplica sabe accionar (chip de batería 65×30, aguja de
    /// estadísticas 30×30, listado de procesos 30×30 y «Pin abierto» 30×30, leídos en
    /// `stats-flyout-ax-728.txt`).
    let header: [(id: NotchHeaderButton, rect: CGRect)]

    /// Alto de una fila de tarjetas: el espacio que queda bajo la barra de pestañas hasta el borde
    /// inferior del cuerpo, menos los 10 pt de aire medidos.
    static let cardTop: CGFloat = 82
    static let cardInset: CGFloat = 16
    static let cardGap: CGFloat = 10.5
    static let pillHeight: CGFloat = 30
    static let pillTop: CGFloat = 42.5
    static let tabCell: CGFloat = 34
    /// Fila de botones de la cabecera: y=44 y 30 pt de alto, medidos en los dos anchos de panel.
    static let headerTop: CGFloat = 44

    init(size: CGSize, geometry g: NotchGeometry, tab: NotchTab, cards: Int,
         header buttons: [NotchHeaderButton] = [], tabs: [NotchTab] = NotchTab.allCases) {
        let bodyWidth = min(g.expandedBodyWidth, size.width)
        let body = CGRect(x: (size.width - bodyWidth) / 2, y: 0,
                          width: bodyWidth, height: min(g.expandedBodyHeight, size.height))
        self.body = body

        // El grupo derecho termina a 16 pt del borde del cuerpo (medido: el último botón acaba en
        // body.maxX − 16 en los paneles de 912 y de 728), así que se montan de derecha a izquierda.
        var edge = body.maxX - Self.cardInset
        self.header = buttons.reversed().map { button in
            let rect = CGRect(x: edge - button.width, y: Self.headerTop,
                              width: button.width, height: Self.pillHeight)
            edge = rect.minX - button.leadingGap
            return (button, rect)
        }.reversed()

        let cells = tabs.map { entry -> CGRect in
            let label = entry == tab ? Self.textWidth(entry.title, size: 12, weight: .semibold) : 0
            return CGRect(x: 0, y: 0, width: Self.tabCell + (label > 0 ? label + 10 : 0),
                          height: Self.pillHeight)
        }
        let pillWidth = cells.reduce(0) { $0 + $1.width } + 8
        let pill = CGRect(x: body.minX + Self.cardInset - 4, y: Self.pillTop,
                          width: pillWidth, height: Self.pillHeight)
        self.tabPill = pill
        var x = pill.minX + 4
        self.tabs = zip(tabs, cells).map { tab, cell in
            defer { x += cell.width }
            return (tab, CGRect(x: x, y: pill.minY, width: cell.width, height: pill.height))
        }

        // Mosaico de tres columnas; si caben más de tres tarjetas se apilan en filas, cada vez más
        // bajas, como hace la app observada al ajustar el panel a su contenido.
        let count = max(1, min(6, cards))
        let columns = min(3, count)
        let rows = (count + columns - 1) / columns
        let usable = body.width - Self.cardInset * 2 - Self.cardGap * CGFloat(columns - 1)
        let width = usable / CGFloat(columns)
        let height = max(0, (body.height - Self.cardTop - Self.cardInset
                             - Self.cardGap * CGFloat(rows - 1)) / CGFloat(rows))
        self.cards = (0..<count).map { index in
            let column = index % columns
            let row = index / columns
            return CGRect(x: body.minX + Self.cardInset + CGFloat(column) * (width + Self.cardGap),
                          y: Self.cardTop + CGFloat(row) * (height + Self.cardGap),
                          width: width, height: height)
        }
    }

    func tab(at point: CGPoint) -> NotchTab? {
        guard tabPill.insetBy(dx: -6, dy: -6).contains(point) else { return nil }
        return tabs.first { $0.rect.contains(point) }?.tab
    }

    // MARK: - Filas de lista dentro de una tarjeta

    /// Las tarjetas con listado pintan el encabezado y luego las filas: mismo desplazamiento aquí que
    /// en el dibujo, para que el pulso caiga sobre la línea que se ve.
    static let listRowTop: CGFloat = 46
    static let listRowHeight: CGFloat = 17
    /// Zona de la derecha de cada fila: el glifo (`mark`, fijar / sumar) y, a su izquierda, el segundo
    /// glifo (`mark2`, quitar / restar).
    static let markZone: CGFloat = 20
    /// Texto que cabe en una fila: las tres columnas se reparten el cuerpo medido de 832 pt, menos
    /// 12+12 pt de margen interno, el glifo de 20 pt y 8 pt de aire.
    static let listTextWidth: CGFloat = (832 - cardInset * 2 - cardGap * 2) / 3 - 24 - markZone - 8

    func rows(in card: CGRect, count: Int) -> [CGRect] {
        // Con más filas de las que caben en el paso medido (5) la rejilla se aprieta para que la
        // última no se salga del recorte de la tarjeta: el alto de tarjeta es fijo.
        let pitch = count > 5
            ? min(Self.listRowHeight, (card.height - Self.listRowTop - 8) / CGFloat(count))
            : Self.listRowHeight
        return (0..<count).map { index in
            CGRect(x: card.minX + 12,
                   y: card.minY + Self.listRowTop + CGFloat(index) * pitch,
                   width: card.width - 24, height: pitch)
        }
    }

    /// `(índice de tarjeta, índice de fila, ¿cae en el glifo de la derecha?, ¿cae en el segundo
    /// glifo?)`. `lineCounts` es el número de filas dibujadas en cada tarjeta, en el mismo orden que
    /// `cards`.
    func rowHit(at point: CGPoint, lineCounts: [Int]) -> (card: Int, row: Int, mark: Bool, mark2: Bool)? {
        for (cardIndex, count) in lineCounts.enumerated() where cardIndex < cards.count {
            guard count > 0 else { continue }
            for (rowIndex, row) in rows(in: cards[cardIndex], count: count).enumerated() {
                guard row.contains(point) else { continue }
                let mark = point.x > row.maxX - Self.markZone
                let mark2 = !mark && point.x > row.maxX - Self.markZone * 2
                return (cardIndex, rowIndex, mark, mark2)
            }
        }
        return nil
    }

    // MARK: - Celdas dentro de una tarjeta (miniaturas del estante, conmutadores de ajustes)

    static let cellTop: CGFloat = 46
    static let cellGap: CGFloat = 8
    /// Miniatura del estante: apaisada, con la ✕ de quitar en su esquina superior derecha.
    static let thumbCellSize = CGSize(width: 104, height: 62)
    static let thumbDeleteZone: CGFloat = 16
    /// Conmutador de la rejilla de pestañas: chapa ancha con título y glifo de estado.
    static let toggleCellSize = CGSize(width: 150, height: 24)

    static func cellSize(for style: NotchContent.CellStyle) -> CGSize {
        style == .thumbs ? thumbCellSize : toggleCellSize
    }

    /// Rectángulos de las celdas de una tarjeta, en el orden de `cells`. `columns` 0 = tantas como
    /// quepan. Las que se salen por el pie de la tarjeta se descartan (aquí no se desplaza).
    func cells(in card: CGRect, count: Int, columns: Int,
               style: NotchContent.CellStyle) -> [CGRect] {
        guard count > 0 else { return [] }
        let size = Self.cellSize(for: style)
        let available = card.width - 24
        let auto = max(1, Int((available + Self.cellGap) / (size.width + Self.cellGap)))
        let cols = columns > 0 ? min(columns, count) : min(auto, count)
        let columnWidth = (available - Self.cellGap * CGFloat(cols - 1)) / CGFloat(cols)
        let width = min(size.width, columnWidth)
        var rects: [CGRect] = []
        for index in 0..<count {
            let row = index / cols
            let y = card.minY + Self.cellTop + CGFloat(row) * (size.height + Self.cellGap)
            guard y + size.height <= card.maxY - 8 else { break }
            let column = index % cols
            let x = card.minX + 12 + CGFloat(column) * (columnWidth + Self.cellGap)
            rects.append(CGRect(x: x, y: y, width: width, height: size.height))
        }
        return rects
    }

    /// `(índice de tarjeta, índice de celda, ¿cae en la esquina de quitar?)`. `specs` describe las
    /// celdas dibujadas en cada tarjeta, en el mismo orden que `cards`.
    func cellHit(at point: CGPoint,
                 specs: [(count: Int, columns: Int, style: NotchContent.CellStyle)]
    ) -> (card: Int, cell: Int, delete: Bool)? {
        for (cardIndex, spec) in specs.enumerated() where cardIndex < cards.count {
            guard spec.count > 0 else { continue }
            let rects = cells(in: cards[cardIndex], count: spec.count, columns: spec.columns,
                              style: spec.style)
            for (cellIndex, rect) in rects.enumerated() {
                guard rect.contains(point) else { continue }
                let zone = CGRect(x: rect.maxX - Self.thumbDeleteZone, y: rect.minY,
                                  width: Self.thumbDeleteZone, height: Self.thumbDeleteZone)
                return (cardIndex, cellIndex, spec.style == .thumbs && zone.contains(point))
            }
        }
        return nil
    }

    static func textWidth(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)])
            .size().width
    }

    /// Etiqueta recortada con elipsis hasta `width` pt: el `Canvas` no trunca textos.
    static func truncated(_ text: String, size: CGFloat, weight: NSFont.Weight, width: CGFloat) -> String {
        guard width > 8, textWidth(text, size: size, weight: weight) > width else { return text }
        var result = text
        while result.count > 1, textWidth(result + "…", size: size, weight: weight) > width {
            result.removeLast()
        }
        return result + "…"
    }

    // MARK: - Flyout de estadísticas (H8)

    /// Todo lo que sigue sale de `evidence/system-stats-flyout.txt`, medido sobre los paneles de
    /// 912×308 y 728×338: columna de 232 pt de ancho cuyo borde derecho queda 3 pt antes del botón que
    /// la llama. El techo medido píxel a píxel está en y=90 y el pie a 15 pt del borde inferior del
    /// cuerpo, así que el alto es `cuerpo − 105`; con el panel de 308 da 142 pt y con el de 338, 172.
    ///
    /// La app observada recortaba lo que no cabía y su rueda no desplazaba. Aquí, en cambio, el listado
    /// de procesos y los volúmenes montados (4 en esta máquina) no caben en una columna de 142 pt, así
    /// que el flyout **crece por columnas** de 232 pt en lugar de esconder filas: el botón tiene que
    /// enseñar lo que promete. Con una sola columna se conserva el rectángulo medido. [MED-H15]
    static let statsColumnWidth: CGFloat = 232
    static let statsColumnGap: CGFloat = 12
    static let statsCardTop: CGFloat = 90
    static let statsCardBottomGap: CGFloat = 15
    static let statsCorner: CGFloat = 8
    static let statsPadding: CGFloat = 9
    /// La primera fila baja 11 pt desde el techo de la tarjeta, no 9 (el área de scroll medida empieza
    /// en y=101 sobre la tarjeta que nace en y=90).
    static let statsFirstRowDrop: CGFloat = 11
    static let statsRowPitch: CGFloat = 23.1
    static let statsRowHeight: CGFloat = 14
    /// La fila de un volumen lleva debajo su subtítulo («171 GB libre de 245 GB») y eso empuja 15 pt
    /// la siguiente (medido: 194 → 232 en lugar de 194 → 217).
    static let statsDetailExtra: CGFloat = 15
    static let statsBarWidth: CGFloat = 40
    static let statsBarHeight: CGFloat = 3.5
    /// La barrita termina 65 pt antes del borde derecho de la tarjeta (medido en las dos capturas).
    static let statsBarRightGap: CGFloat = 65
    /// Altura que ocupa en la columna la franja «Más activos» + el conmutador CPU|Energía.
    static let statsHeaderBlock: CGFloat = 31
    static let statsSegmentHeight: CGFloat = 20
    /// Glifo de la fila: 12 pt que empiezan a 12,5 del borde izquierdo de la tarjeta (medido sobre la
    /// captura de 912, fila de CPU: el dibujo ocupa de 392,5 a 404,5 con la tarjeta naciendo en 380).
    static let statsGlyphInset: CGFloat = 12.5
    static let statsGlyphSize: CGFloat = 12
    /// La etiqueta no arranca pegada al glifo: lo hace a 34,5 pt del borde de la tarjeta, y el valor
    /// termina a 17 del derecho. El subtítulo de volumen alinea con la etiqueta.
    static let statsLabelInset: CGFloat = 34.5
    static let statsValueInset: CGFloat = 17

    struct StatsPlacement {
        struct Item {
            var row: StatRow
            /// Franja de la fila: etiqueta a la izquierda, valor a la derecha, barrita en el medio.
            var rect: CGRect
            /// Dibujo de la SF Symbol de la fila, a la izquierda de la etiqueta.
            var glyph: CGRect?
            var detail: CGRect?
            var bar: CGRect?
        }
        var card: CGRect
        /// Área de contenido: la tarjeta menos sus 9 pt de relleno. Es la zona que mantiene el flyout
        /// abierto bajo el puntero (medido: dentro sigue, fuera se cierra).
        var content: CGRect
        /// Filas dibujadas, ya repartidas en columnas: las medidas en el flyout de la aguja y los
        /// procesos en el del listado.
        var items: [Item]
        /// Cabecera y conmutador del flyout de procesos; `headingText` vacío en el de medidas.
        var heading: CGRect
        var headingText: String
        var segments: [(value: String, title: String, rect: CGRect)]
    }

    /// Reparte `rows` en columnas de `statsColumnWidth` dentro de un alto `height`: cada fila que no
    /// cabe bajo el pie de la tarjeta abre una columna nueva.
    ///
    /// Los subtítulos de volumen solo se conservan cuando todo entra en una columna; si no se
    /// sacrifican (el valor de la fila ya dice los GB libres) y el reparto queda en columnas parejas
    /// en lugar de tres escalonadas.
    private static func flyoutRows(rows: [StatRow], height: CGFloat, headerBlock: CGFloat)
        -> [(column: Int, y: CGFloat, detail: Bool)] {
        func pass(_ withSubtitles: Bool) -> [(column: Int, y: CGFloat, detail: Bool)] {
            var out: [(column: Int, y: CGFloat, detail: Bool)] = []
            var column = 0
            var y = Self.statsFirstRowDrop + headerBlock
            for row in rows {
                let detail = withSubtitles && row.detail != nil
                let extra = detail ? Self.statsDetailExtra : 0
                if y + Self.statsRowHeight + extra > height - Self.statsPadding {
                    column += 1
                    y = Self.statsFirstRowDrop
                }
                out.append((column, y, detail))
                y += Self.statsRowPitch + extra
            }
            return out
        }
        let full = pass(true)
        return (full.last?.column ?? 0) == 0 ? full : pass(false)
    }

    /// Colocación del flyout que llama `button`: las medidas bajo la aguja; bajo el botón de listado,
    /// los procesos con su cabecera y su conmutador CPU|Energía.
    func flyoutPlacement(for button: NotchHeaderButton, meters: [StatRow], processes: [StatRow],
                         ranking: String) -> StatsPlacement? {
        let isProcesses = button == .processes
        let rows = isProcesses ? processes : meters
        guard let gauge = header.first(where: { $0.id == button })?.rect, !rows.isEmpty else {
            return nil
        }
        let height = max(0, body.maxY - Self.statsCardBottomGap - Self.statsCardTop)
        let laid = Self.flyoutRows(rows: rows, height: height,
                                   headerBlock: isProcesses ? Self.statsHeaderBlock : 0)
        let columns = (laid.last?.column ?? 0) + 1
        let width = CGFloat(columns) * Self.statsColumnWidth
            + CGFloat(max(0, columns - 1)) * Self.statsColumnGap
        // El borde derecho medido (3 pt antes del botón que llama) se mantiene: la tarjeta crece hacia
        // la izquierda y se detiene en el margen del cuerpo.
        let right = gauge.maxX - 3
        let card = CGRect(x: max(body.minX + Self.cardInset, right - width), y: Self.statsCardTop,
                          width: width, height: height)
        let content = card.insetBy(dx: Self.statsPadding, dy: Self.statsPadding)
        func column(_ index: Int) -> CGRect {
            CGRect(x: card.minX + CGFloat(index) * (Self.statsColumnWidth + Self.statsColumnGap),
                   y: card.minY, width: Self.statsColumnWidth, height: card.height)
        }
        func item(_ row: StatRow, in sub: CGRect, y: CGFloat, detail: Bool) -> StatsPlacement.Item {
            let labelX = sub.minX + Self.statsLabelInset
            let rect = CGRect(x: labelX, y: y, width: sub.maxX - Self.statsValueInset - labelX,
                              height: Self.statsRowHeight)
            // La etiqueta se recorta hasta donde empieza la barrita (o el valor si no la hay): los
            // nombres de proceso son largos y sin esto se solapan con el porcentaje.
            var shown = row
            let barLeft = sub.maxX - Self.statsBarRightGap - Self.statsBarWidth
            let valueWidth = Self.textWidth(row.value, size: 11, weight: .regular)
            let limit = (row.fraction == nil ? rect.maxX - valueWidth : barLeft) - labelX - 8
            shown.label = Self.truncated(row.label, size: 11, weight: .semibold, width: limit)
            let glyph = CGRect(x: sub.minX + Self.statsGlyphInset,
                               y: rect.midY - Self.statsGlyphSize / 2,
                               width: Self.statsGlyphSize, height: Self.statsGlyphSize)
            let detailRect = detail && row.detail != nil
                ? CGRect(x: labelX, y: y + 16, width: rect.width, height: 13) : nil
            let barRect: CGRect? = row.fraction == nil ? nil : CGRect(
                x: barLeft,
                y: rect.midY - Self.statsBarHeight / 2,
                width: Self.statsBarWidth, height: Self.statsBarHeight)
            return .init(row: shown, rect: rect, glyph: glyph, detail: detailRect, bar: barRect)
        }
        let items = zip(rows, laid).map { row, place in
            item(row, in: column(place.column), y: card.minY + place.y, detail: place.detail)
        }
        var heading = CGRect.zero
        var segments: [(value: String, title: String, rect: CGRect)] = []
        if isProcesses {
            let first = column(0)
            heading = CGRect(x: first.minX + Self.statsLabelInset,
                             y: card.minY + Self.statsFirstRowDrop,
                             width: 94, height: Self.statsRowHeight)
            // El segmentado va dextralignado al borde de su columna, con 7 pt entre opciones.
            let options: [(value: String, title: String)] = [("cpu", "CPU"), ("energy", "Energía")]
            var edge = first.maxX - Self.statsPadding
            for option in options.reversed() {
                let optionWidth = Self.textWidth(option.title, size: 11, weight: .medium) + 12
                let rect = CGRect(x: edge - optionWidth, y: heading.minY - 3, width: optionWidth,
                                  height: Self.statsSegmentHeight)
                segments.insert((option.value, option.title, rect), at: 0)
                edge = rect.minX - 7
            }
        }
        return StatsPlacement(card: card, content: content, items: items, heading: heading,
                              headingText: isProcesses
                                  ? (ranking == "energy" ? "Más energía" : "Más activos") : "",
                              segments: segments)
    }

    /// Qué opción del segmentado cae bajo un punto de la ventana (coordenadas del lienzo).
    static func statsSegment(at point: CGPoint, in placement: StatsPlacement) -> String? {
        guard placement.content.contains(point) else { return nil }
        return placement.segments.first { $0.rect.contains(point) }?.value
    }
}

