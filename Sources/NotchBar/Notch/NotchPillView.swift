import SwiftUI

/// Dibuja la píldora: máscara de una sola trayectoria (recorte, orejas con filete cóncavo y panel
/// con hombros) más el contenido. Todo se pinta en `Canvas`, sin controles SwiftUI expuestos, para
/// conservar el perfil de Accessibilidad observado (un único `AXGroup`, obligación O3).
struct NotchPillView: View {
    let geometry: NotchGeometry
    let state: NotchState
    let content: NotchContent
    var tab: NotchTab = .home
    /// Pestañas que van en la barra: el controlador las filtra por `settings.tab.*`, que es lo que
    /// mantiene las siete celdas medidas aunque `NotchTab` tenga más casos.
    var barTabs: [NotchTab] = NotchTab.allCases
    /// Botones de la cabecera del panel: los decide el controlador según sus preferencias, porque el
    /// rectángulo de la aguja es el ancla del flyout de estadísticas.
    var header: [NotchHeaderButton] = []
    var isPinned = false
    /// Icono de la app emisora para el cromo de isla (H7). No forma parte del contenido: es un recurso
    /// del sistema y quedaría fuera de la igualdad de `NotchContent`.
    var islandIcon: NSImage? = nil
    /// `settings.reverseHUDColors`: invierte el HUD de nivel (fondo claro, tinta oscura).
    var reverseHUD = false

    var body: some View {
        Canvas { context, size in
            switch state {
            case .collapsed:
                let compact = content.compact
                let width = max(geometry.notchWidth, min(content.restingWidth ?? 0, size.width))
                // Sin línea que leer, la silueta es el recorte físico exacto; con línea, cuelga una
                // franja bajo el notch porque dentro del recorte nada se ve (lo tapa el bisel).
                let hang: CGFloat = (compact?.isEmpty ?? true) ? 0 : Self.restHang
                context.fill(Self.restingShape(in: size, geometry: geometry, pillWidth: width, hang: hang),
                             with: .color(.black))
                if let compact {
                    context.draw(Text(compact)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9)),
                        at: CGPoint(x: size.width / 2, y: geometry.notchHeight + hang / 2))
                }
            case .peek:
                let box = CGSize(width: size.width, height: geometry.peekHeight)
                context.fill(Self.chromeShape(in: box, geometry: geometry), with: .color(.black))
                drawRows(in: context, box: box, limit: 1)
            case .island:
                let layout = NotchIslandLayout(size: size, geometry: geometry, card: content.island)
                context.fill(Self.panelShape(body: layout.body, radius: layout.corner),
                             with: .color(.black))
                drawIsland(context, layout)
            case .hud:
                guard let hud = content.hud else { break }
                let bodyWidth = size.width - NotchGeometry.hudBodyInsetX * 2
                let body = CGRect(x: (size.width - bodyWidth) / 2, y: 0,
                                  width: bodyWidth,
                                  height: hud.bodyHeight)
                // H11: en la banda medida (327 pt de cuerpo) la fila superior mide 334 pt, es decir
                // un vuelo de 3,5 por lado, no los 8,5 del panel.
                context.fill(Self.panelShape(body: body, flare: 3.5, radius: 20),
                             with: .color(reverseHUD ? .white : .black))
                drawHUD(context, hud, body: body)
            case .expanded:
                let layout = NotchPanelLayout(size: size, geometry: geometry, tab: tab,
                                              cards: content.cards.count, header: header,
                                              tabs: barTabs)
                context.fill(Self.panelShape(body: layout.body), with: .color(.black))
                drawTabBar(context, layout)
                drawHeader(context, layout)
                drawCards(context, layout)
                // El flyout flota sobre el mosaico: es lo último que se pinta.
                drawFlyout(context, layout)
                drawNotice(context, layout)
            }
        }
    }

    // MARK: - Cromo de isla

    /// Isla de aviso: icono de la app a la izquierda, título en negrita y el cuerpo envuelto a dos
    /// líneas, con la segunda línea en gris. Geometría y tipografía medidas sobre la app observada
    /// (`evidence/island-notification-live.txt`); el texto se une «subtítulo — cuerpo» igual que allí.
    private func drawIsland(_ context: GraphicsContext, _ layout: NotchIslandLayout) {
        guard let card = content.island else { return }
        if let icon = islandIcon {
            context.draw(Image(nsImage: icon), in: layout.icon)
        } else if let card = content.island {
            // Isla sin icono de app: anillo tintado con su glifo dentro. Medido en la isla de batería
            // baja: anillo `rgb(183,50,43)` de 2 pt sobre un disco del mismo color al 24 %.
            let tint = card.kind.tint
            context.fill(Path(ellipseIn: layout.icon), with: .color(Color(nsColor: tint).opacity(0.24)))
            context.stroke(Path(ellipseIn: layout.icon.insetBy(dx: 1.5, dy: 1.5)),
                           with: .color(Color(nsColor: tint)), lineWidth: 2)
            if let glyph = Self.tinted(card.kind.symbol, pointSize: 19, color: tint) {
                context.draw(Image(nsImage: glyph),
                             at: CGPoint(x: layout.icon.midX, y: layout.icon.midY))
            }
        }
        context.draw(Text(card.title)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white.opacity(0.95)),
            at: CGPoint(x: layout.text.minX, y: layout.titleY), anchor: .leading)
        drawWrapped(context, card.body, origin: CGPoint(x: layout.text.minX, y: layout.bodyY),
                    width: layout.text.width, size: 13, opacity: 0.6, maxLines: 2)
        if card.kind == .incomingCall {
            for index in 0..<5 {
                let bar = CGRect(x: layout.text.minX + CGFloat(index) * 7,
                                 y: layout.waveY - layout.waveHeights[index],
                                 width: 3, height: layout.waveHeights[index] * 2)
                context.fill(Path(roundedRect: bar, cornerRadius: 1.5),
                             with: .color(.white.opacity(0.5)))
            }
        }
        // Pulsadores de la isla de permiso: chapa clara la afirmativa, gris el resto.
        for entry in layout.actionRects {
            let affirmative = entry.action.outcome != "deny"
            context.fill(Path(roundedRect: entry.rect, cornerRadius: 6),
                         with: .color(affirmative ? Color.white.opacity(0.88)
                                                  : Color.white.opacity(0.16)))
            context.draw(Text(entry.action.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(affirmative ? Color.black : Color.white.opacity(0.9)),
                at: CGPoint(x: entry.rect.midX, y: entry.rect.midY))
        }
    }

    // MARK: - HUD de nivel (H10)

    /// Contenido bajo el recorte: glifo a la izquierda, nombre y nivel, y la barra de nivel al pie.
    /// En los estados (Bloq Mayús, tecla) el cuerpo cuelga bajo el bisel, así que la fila siempre
    /// queda visible desde el primer cuadro.
    private func drawHUD(_ context: GraphicsContext, _ hud: NotchContent.HUDCard, body: CGRect) {
        let ink: Color = reverseHUD ? .black : .white
        let top = geometry.menuBarInset + 8
        let contentY = top + 12
        let inset: CGFloat = 18
        if let glyph = Self.tintedRelative(hud.kind.symbol, pointSize: 18, color: reverseHUD ? .black : .white) {
            context.draw(Image(nsImage: glyph),
                         at: CGPoint(x: body.minX + inset + 9, y: contentY))
        }
        context.draw(Text(hud.title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(ink.opacity(0.95)),
            at: CGPoint(x: body.minX + inset + 30, y: contentY), anchor: .leading)
        if let readout = hud.readout {
            context.draw(Text(readout)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(ink.opacity(0.85)),
                at: CGPoint(x: body.maxX - inset, y: contentY), anchor: .trailing)
        }
        if let fraction = hud.fraction {
            let bar = CGRect(x: body.minX + inset, y: top + 24, width: body.width - inset * 2, height: 4)
            context.fill(Path(roundedRect: bar, cornerRadius: 2),
                         with: .color(ink.opacity(0.22)))
            let filled = CGRect(x: bar.minX, y: bar.minY,
                                width: bar.width * min(1, max(0, fraction)), height: bar.height)
            if filled.width > 0 {
                context.fill(Path(roundedRect: filled, cornerRadius: 2),
                             with: .color(ink.opacity(0.92)))
            }
        }
    }

    // MARK: - Panel expandido

    private func drawTabBar(_ context: GraphicsContext, _ layout: NotchPanelLayout) {
        context.fill(Path(roundedRect: layout.tabPill, cornerRadius: layout.tabPill.height / 2),
                     with: .color(.white.opacity(0.08)))
        for entry in layout.tabs {
            let selected = entry.tab == tab
            if selected {
                context.fill(Path(roundedRect: entry.rect.insetBy(dx: 1, dy: 1),
                                  cornerRadius: entry.rect.height / 2),
                             with: .color(.white.opacity(0.12)))
            }
            let tint = selected ? 0.95 : 0.55
            let iconRect = CGRect(x: entry.rect.minX + 9, y: entry.rect.midY - 6, width: 12, height: 12)
            if let icon = Self.tinted(entry.tab.symbol, pointSize: 12, opacity: tint) {
                context.draw(Image(nsImage: icon), at: CGPoint(x: iconRect.midX, y: iconRect.midY))
            } else {
                context.draw(Text(verbatim: "•").font(.system(size: 12))
                    .foregroundStyle(.white.opacity(tint)),
                    at: CGPoint(x: iconRect.midX, y: iconRect.midY))
            }
            if selected {
                context.draw(Text(entry.tab.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95)),
                    at: CGPoint(x: iconRect.maxX + 5, y: entry.rect.midY), anchor: .leading)
            }
        }
    }

    // MARK: - Cabecera del panel

    /// Botones de la cabecera (H8): sin fondo propio — medido, el cromo bajo ellos es negro puro y lo
    /// único visible es el glifo y, en el chip, el porcentaje.
    private func drawHeader(_ context: GraphicsContext, _ layout: NotchPanelLayout) {
        for entry in layout.header {
            switch entry.id {
            case .battery:
                guard let chip = content.batteryChip else { continue }
                let icon = CGRect(x: entry.rect.minX + 2, y: entry.rect.midY - 6, width: 22, height: 12)
                if let image = Self.tinted(chip.symbol, pointSize: 12, opacity: 0.9) {
                    context.draw(Image(nsImage: image), in: icon)
                }
                context.draw(Text("\(chip.percent) %")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9)),
                    at: CGPoint(x: entry.rect.maxX - 2, y: entry.rect.midY), anchor: .trailing)
            case .stats, .processes:
                // El glifo no cambia entre un CPU del 14 % y uno del 60 % (medido dos veces en la app
                // observada): se usa siempre el mismo. Lo que sí cambia es el estado del botón, que se
                // pinta en color de acento mientras su tarjeta esté abierta.
                let glyph = entry.id == .stats ? "gauge.with.dots.needle.33percent"
                    : "list.bullet.rectangle"
                if content.stats?.flyout == entry.id {
                    context.fill(Path(roundedRect: entry.rect.insetBy(dx: 1, dy: 1), cornerRadius: 6),
                                 with: .color(Color(nsColor: .controlAccentColor)))
                    if let image = Self.tintedRelative(glyph, pointSize: entry.id == .stats ? 18 : 15,
                                                       color: .white) {
                        context.draw(Image(nsImage: image), in: entry.rect)
                    }
                } else if let image = Self.tinted(glyph, pointSize: entry.id == .stats ? 20 : 17,
                                                  opacity: 0.9) {
                    context.draw(Image(nsImage: image), in: entry.rect.insetBy(dx: 1, dy: 1))
                }
            case .pin:
                // Fijado se pinta con color de acento sobre pastilla, no solo con `pin.fill`: medido,
                // el glifo a 13 pt sobre negro casi no se distingue del estado suelto.
                if isPinned {
                    context.fill(Path(roundedRect: entry.rect.insetBy(dx: 1, dy: 1), cornerRadius: 6),
                                 with: .color(Color(nsColor: .controlAccentColor)))
                    if let image = Self.tintedRelative("pin.fill", pointSize: 13, color: .white) {
                        context.draw(Image(nsImage: image), in: entry.rect)
                    }
                } else if let image = Self.tinted("pin", pointSize: 13, opacity: 0.75) {
                    context.draw(Image(nsImage: image), in: entry.rect)
                }
            }
        }
    }

    // MARK: - Flyout de estadísticas (H8)

    private func drawFlyout(_ context: GraphicsContext, _ layout: NotchPanelLayout) {
        guard let stats = content.stats,
              let placement = layout.flyoutPlacement(for: stats.flyout, meters: stats.meters,
                                                     processes: stats.processes,
                                                     ranking: stats.ranking)
        else { return }
        let card = Path(roundedRect: placement.card, cornerRadius: NotchPanelLayout.statsCorner)
        context.fill(card, with: .color(Self.statsCardColor))
        // Recorte por si una fila se sale del canto redondeado; el contenido ya no se corta porque la
        // tarjeta crece por columnas (ver `NotchPanelLayout.flyoutPlacement`).
        var clipped = context
        clipped.clip(to: card)
        for item in placement.items { drawStatRow(clipped, item, armedKill: stats.armedKill) }
        if !placement.headingText.isEmpty {
            clipped.draw(Text(placement.headingText)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85)),
                at: CGPoint(x: placement.heading.minX, y: placement.heading.midY), anchor: .leading)
        }
        for segment in placement.segments {
            let selected = segment.value == stats.ranking
            if selected {
                clipped.fill(Path(roundedRect: segment.rect, cornerRadius: segment.rect.height / 2),
                             with: .color(.white.opacity(0.14)))
            }
            clipped.draw(Text(segment.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(selected ? 0.95 : 0.55)),
                at: CGPoint(x: segment.rect.midX, y: segment.rect.midY))
        }
    }

    private func drawStatRow(_ context: GraphicsContext, _ item: NotchPanelLayout.StatsPlacement.Item,
                             armedKill: pid_t? = nil) {
        let row = item.rect
        // Medido sobre la captura de 912: la etiqueta es lo más brillante de la fila (pasa el umbral
        // 0,8) y el valor queda por debajo de 0,6 — al revés de como se dibujaba aquí.
        if let glyph = item.glyph, let icon = Self.tinted(item.row.symbol, pointSize: 10, opacity: 0.75) {
            context.draw(Image(nsImage: icon), at: CGPoint(x: glyph.midX, y: glyph.midY))
        }
        context.draw(Text(item.row.label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.92)),
            at: CGPoint(x: row.minX, y: row.midY), anchor: .leading)
        if let bar = item.bar {
            context.fill(Path(roundedRect: bar, cornerRadius: bar.height / 2),
                         with: .color(Self.statsTrackColor))
            let fraction = min(1, max(0, item.row.fraction ?? 0))
            let filled = CGRect(x: bar.minX, y: bar.minY, width: bar.width * fraction, height: bar.height)
            if fraction > 0 {
                context.fill(Path(roundedRect: filled, cornerRadius: bar.height / 2),
                             with: .color(Self.barColor(fraction)))
            }
        }
        if item.row.pid != nil && item.row.pid == armedKill {
            context.draw(Text("✕ cerrar")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Self.killRed),
                at: CGPoint(x: row.maxX, y: row.midY), anchor: .trailing)
        } else {
            context.draw(Text(item.row.value)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55)),
                at: CGPoint(x: row.maxX, y: row.midY), anchor: .trailing)
        }
        if let detail = item.detail, let text = item.row.detail {
            context.draw(Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45)),
                at: CGPoint(x: detail.minX, y: detail.midY), anchor: .leading)
        }
    }

    /// Colores medidos sobre `stats-flyout-912-live.png` y `stats-flyout-728.png`, fila a fila.
    static let statsCardColor = Color(.sRGB, red: 25 / 255, green: 25 / 255, blue: 26 / 255)
    static let statsTrackColor = Color(.sRGB, white: 53 / 255)
    /// Rojo del aviso de cierre en la fila armada: el mismo rojo medido para la barra de CPU al 90 %.
    static let killRed = Color(.sRGB, red: 223 / 255, green: 61 / 255, blue: 51 / 255)
    static func barColor(_ fraction: Double) -> Color {
        if fraction >= 0.9 { return Color(.sRGB, red: 223 / 255, green: 61 / 255, blue: 51 / 255) }
        if fraction >= 0.6 { return Color(.sRGB, red: 225 / 255, green: 139 / 255, blue: 14 / 255) }
        return Color(.sRGB, red: 43 / 255, green: 184 / 255, blue: 77 / 255)
    }

    private func drawCards(_ context: GraphicsContext, _ layout: NotchPanelLayout) {
        for (index, card) in content.cards.enumerated() {
            let rect = layout.cards[min(index, layout.cards.count - 1)]
            context.fill(Path(roundedRect: rect, cornerRadius: 16), with: .color(.white.opacity(0.05)))
            let inset: CGFloat = 14
            var y = rect.minY + inset + 6
            if let icon = Self.tinted(card.symbol, pointSize: 11, opacity: 0.9) {
                context.draw(Image(nsImage: icon),
                             at: CGPoint(x: rect.minX + inset + 5, y: y), anchor: .center)
            }
            context.draw(Text(card.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92)),
                at: CGPoint(x: rect.minX + inset + 14, y: y), anchor: .leading)

            if let gauge = card.gauge {
                drawBatteryGauge(context, gauge: gauge, rect: rect)
                continue
            }
            if !card.cells.isEmpty {
                if let count = card.primary {
                    context.draw(Text(count)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6)),
                        at: CGPoint(x: rect.maxX - inset, y: y), anchor: .trailing)
                }
                drawCells(context, card: card, rect: rect, layout: layout)
                continue
            }
            if !card.lines.isEmpty {
                if let count = card.primary {
                    context.draw(Text(count)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6)),
                        at: CGPoint(x: rect.maxX - inset, y: y), anchor: .trailing)
                }
                drawList(context, card: card, rect: rect, layout: layout)
                continue
            }
            y += 26
            if let primary = card.primary {
                context.draw(Text(primary)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95)),
                    at: CGPoint(x: rect.minX + inset, y: y), anchor: .leading)
                y += 22
            }
            if let secondary = card.secondary {
                drawWrapped(context, secondary,
                            origin: CGPoint(x: rect.minX + inset, y: min(y, rect.maxY - inset - 28)),
                            width: rect.width - inset * 2, size: 11, opacity: 0.55)
            }
        }
    }

    /// Vista de la pestaña Batería (séptima ronda): cápsula grande con el porcentaje dentro y el
    /// rayo si carga, y a la derecha cuatro mosaicos de métricas con rótulo fino, valor grueso y
    /// pie discreto. Todo dibujado con las primitivas del `Canvas`, sin texto en filas.
    private func drawBatteryGauge(_ context: GraphicsContext, gauge: NotchContent.BatteryGauge,
                                  rect: CGRect) {
        let inset: CGFloat = 18
        let top = rect.minY + 40
        let height: CGFloat = 76
        let tint: Color = gauge.isCharging ? .green : (gauge.percent <= 20 ? .orange : .white)

        // Cápsula: contorno, pico derecho y relleno proporcional al porcentaje.
        let capsule = CGRect(x: rect.minX + inset, y: top, width: 150, height: height)
        context.stroke(Path(roundedRect: capsule, cornerRadius: 16),
                       with: .color(.white.opacity(0.35)), lineWidth: 2)
        context.fill(Path(roundedRect: CGRect(x: capsule.maxX + 3, y: capsule.midY - 8,
                                              width: 5, height: 16), cornerRadius: 2.5),
                     with: .color(.white.opacity(0.35)))
        let inner = capsule.insetBy(dx: 5, dy: 5)
        let fillWidth = max(10, inner.width * CGFloat(gauge.percent) / 100)
        context.fill(Path(roundedRect: CGRect(x: inner.minX, y: inner.minY, width: fillWidth,
                                              height: inner.height), cornerRadius: 11),
                     with: .color(tint.opacity(gauge.isCharging ? 0.45 : 0.3)))

        // Porcentaje centrado; el rayo va pegado a la izquierda del número si está cargando.
        let readout = "\(gauge.percent) %"
        let numberWidth = NotchPanelLayout.textWidth(readout, size: 28, weight: .bold)
        let boltWidth: CGFloat = gauge.isCharging ? 18 : 0
        let textX = capsule.midX - (numberWidth + boltWidth) / 2 + boltWidth
        if gauge.isCharging, let bolt = Self.tinted("bolt.fill", pointSize: 14, color: .systemGreen) {
            context.draw(Image(nsImage: bolt),
                         at: CGPoint(x: textX - numberWidth / 2 - 11, y: capsule.midY),
                         anchor: .center)
        }
        context.draw(Text(readout)
            .font(.system(size: 28, weight: .bold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.95)),
            at: CGPoint(x: textX, y: capsule.midY), anchor: .center)

        // Pie bajo la cápsula: autonomía restante o estado de carga.
        let foot = gauge.isCharging ? "cargando"
            : (gauge.remainingText.map { "\($0) restantes" } ?? "con batería")
        context.draw(Text(foot)
            .font(.system(size: 10))
            .foregroundStyle(tint.opacity(0.8)),
            at: CGPoint(x: capsule.minX, y: capsule.maxY + 14), anchor: .leading)

        // Mosaicos de métricas: salud, ciclos, carga/consumo instantáneo y adaptador.
        let tiles: [(String, String, String, Color)] = [
            ("SALUD", gauge.healthText, gauge.conditionText,
             gauge.conditionText == "Normal" ? .green : .orange),
            ("CICLOS", gauge.cyclesText, "de carga", .white),
            (gauge.isCharging ? "CARGA" : "CONSUMO", gauge.wattsText, "instantáneo",
             gauge.isCharging ? .green : .white),
            ("ADAPTADOR", gauge.adapterText,
             gauge.adapterText == "—" ? "sin conexión" : "conectado", .white),
            ("AUTONOMÍA", gauge.autonomyText ?? (gauge.isCharging ? "cargando" : "—"),
             "uso actual", gauge.autonomyText == nil ? .white : .white),
        ]
        let zoneX = capsule.maxX + 44
        let spacing: CGFloat = 12
        let tileWidth = (rect.maxX - inset - zoneX - spacing * CGFloat(tiles.count - 1))
            / CGFloat(tiles.count)
        for (index, tile) in tiles.enumerated() {
            let box = CGRect(x: zoneX + CGFloat(index) * (tileWidth + spacing), y: top,
                             width: tileWidth, height: height)
            context.fill(Path(roundedRect: box, cornerRadius: 12),
                         with: .color(.white.opacity(0.05)))
            context.draw(Text(tile.0)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4)),
                at: CGPoint(x: box.minX + 10, y: box.minY + 12), anchor: .leading)
            let valueStyle: AnyShapeStyle = tile.3 == .white ? AnyShapeStyle(.white.opacity(0.95))
                : AnyShapeStyle(tile.3.opacity(0.9))
            context.draw(Text(tile.1)
                .font(.system(size: 17, weight: .bold).monospacedDigit())
                .foregroundStyle(valueStyle),
                at: CGPoint(x: box.minX + 10, y: box.midY + 2), anchor: .leading)
            context.draw(Text(tile.2)
                .font(.system(size: 8))
                .foregroundStyle(.white.opacity(0.35)),
                at: CGPoint(x: box.minX + 10, y: box.maxY - 10), anchor: .leading)
        }
    }

    /// Ajuste de línea propio: `Canvas` no envuelve texto largo y las tarjetas miden 260 pt, así que
    /// se parte por palabras hasta lo que quepa (tres líneas como mucho).
    private func drawWrapped(_ context: GraphicsContext, _ text: String, origin: CGPoint,
                             width: CGFloat, size: CGFloat, opacity: Double, maxLines: Int = 3) {
        var remaining = text.split(separator: " ").map(String.init)
        var line = 0
        while !remaining.isEmpty, line < maxLines {
            var taken = 1
            while taken < remaining.count,
                  NotchPanelLayout.textWidth(remaining[0..<taken + 1].joined(separator: " "),
                                             size: size, weight: .regular) <= width {
                taken += 1
            }
            let fragment = remaining.prefix(taken).joined(separator: " ")
            remaining.removeFirst(min(taken, remaining.count))
            let isLast = line == maxLines - 1 && !remaining.isEmpty
            let drawn = isLast ? fragment + "…" : fragment
            if isLast { remaining = [] }
            context.draw(Text(drawn)
                .font(.system(size: size))
                .foregroundStyle(.white.opacity(opacity)),
                at: CGPoint(x: origin.x, y: origin.y + CGFloat(line) * (size + 4)), anchor: .leading)
            line += 1
        }
    }

    /// Tarjetas de listado (Portapapeles y Estante, H6): cabecera fina y filas con su glifo a la
    /// derecha. Los mismos rectángulos los usa `NotchPanelLayout.rowHit` para el pulso.
    private func drawList(_ context: GraphicsContext, card: NotchContent.Card,
                          rect: CGRect, layout: NotchPanelLayout) {
        let inset: CGFloat = 14
        if let secondary = card.secondary {
            context.draw(Text(secondary)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45)),
                at: CGPoint(x: rect.minX + inset, y: rect.minY + 32), anchor: .leading)
        }
        for (index, row) in layout.rows(in: rect, count: card.lines.count).enumerated() {
            let line = card.lines[index]
            if index % 2 == 1 {
                context.fill(Path(roundedRect: row.insetBy(dx: 2, dy: 2), cornerRadius: 4),
                             with: .color(.white.opacity(0.035)))
            }
            // Fila enriquecida (pestaña Rápidos): icono fino a la izquierda.
            var textX = row.minX + 4
            if let symbol = line.symbol,
               let icon = Self.tinted(symbol, pointSize: 10, opacity: 0.65) {
                context.draw(Image(nsImage: icon),
                             at: CGPoint(x: row.minX + 9, y: row.midY), anchor: .center)
                textX = row.minX + 21
            }
            context.draw(Text(line.text)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(line.mark == "◆" ? 0.95 : 0.75)),
                at: CGPoint(x: textX, y: row.midY), anchor: .leading)
            // Zona derecha: glifos +/− como siempre; chapa de conmutador si la fila es un toggle,
            // y valor grueso antes de todo ello.
            var trailingX = row.maxX - 4
            let hasPill = line.on != nil && line.mark == nil
            if hasPill { trailingX -= 30 }
            if line.mark != nil { trailingX -= NotchPanelLayout.markZone }
            if line.mark2 != nil { trailingX -= NotchPanelLayout.markZone }
            if let value = line.value {
                let valueColor: AnyShapeStyle = line.on == true
                    ? AnyShapeStyle(Color.green.opacity(0.9)) : AnyShapeStyle(.white.opacity(0.9))
                context.draw(Text(value)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(valueColor),
                    at: CGPoint(x: trailingX, y: row.midY), anchor: .trailing)
            }
            if let on = line.on, hasPill {
                let pill = CGRect(x: row.maxX - 4 - 26, y: row.midY - 7, width: 26, height: 14)
                context.fill(Path(roundedRect: pill, cornerRadius: 7),
                             with: .color(on ? Color.green.opacity(0.85)
                                             : Color.white.opacity(0.18)))
                let knob = CGRect(x: on ? pill.maxX - 12 : pill.minX + 2,
                                  y: pill.midY - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: knob), with: .color(.white.opacity(0.95)))
            }
            if let mark = line.mark {
                context.draw(Text(mark)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(mark == "✕" ? 0.5 : 0.85)),
                    at: CGPoint(x: row.maxX - 4, y: row.midY), anchor: .trailing)
            }
            if let mark2 = line.mark2 {
                context.draw(Text(mark2)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(mark2 == "✕" ? 0.5 : 0.85)),
                    at: CGPoint(x: row.maxX - NotchPanelLayout.markZone - 4, y: row.midY),
                    anchor: .trailing)
            }
        }
    }

    /// Rejilla de celdas de una tarjeta: miniaturas del estante (imagen del archivo con su nombre
    /// debajo y una ✕ de quitar en la esquina) o conmutadores de ajustes (chapa con título y glifo
    /// de estado). Los mismos rectángulos los usa `NotchPanelLayout.cellHit` para el pulso.
    private func drawCells(_ context: GraphicsContext, card: NotchContent.Card,
                           rect: CGRect, layout: NotchPanelLayout) {
        let rects = layout.cells(in: rect, count: card.cells.count, columns: card.cellColumns,
                                 style: card.cellStyle)
        for (index, cellRect) in rects.enumerated() {
            let cell = card.cells[index]
            switch card.cellStyle {
            case .thumbs:
                var thumb = cellRect
                thumb.size.height -= 14
                if let data = cell.thumb, let image = NSImage(data: data) {
                    // Recorte proporcional: la miniatura llena su hueco sin deformarse.
                    var clipped = context
                    clipped.clip(to: Path(roundedRect: thumb, cornerRadius: 8))
                    let scale = max(thumb.width / image.size.width, thumb.height / image.size.height)
                    let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    clipped.draw(Image(nsImage: image),
                                 in: CGRect(x: thumb.midX - drawn.width / 2,
                                            y: thumb.midY - drawn.height / 2,
                                            width: drawn.width, height: drawn.height))
                } else {
                    context.fill(Path(roundedRect: thumb, cornerRadius: 8),
                                 with: .color(.white.opacity(0.06)))
                    if let symbol = cell.symbol,
                       let icon = Self.tinted(symbol, pointSize: 22, opacity: 0.7) {
                        context.draw(Image(nsImage: icon),
                                     at: CGPoint(x: thumb.midX, y: thumb.midY))
                    }
                }
                context.draw(Text(cell.title)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.65)),
                    at: CGPoint(x: cellRect.minX + 2, y: cellRect.maxY - 7), anchor: .leading)
                let zone = CGRect(x: cellRect.maxX - NotchPanelLayout.thumbDeleteZone,
                                  y: cellRect.minY,
                                  width: NotchPanelLayout.thumbDeleteZone,
                                  height: NotchPanelLayout.thumbDeleteZone)
                context.fill(Path(ellipseIn: zone.insetBy(dx: 2, dy: 2)),
                             with: .color(.black.opacity(0.55)))
                context.draw(Text("✕")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75)),
                    at: CGPoint(x: zone.midX, y: zone.midY))
            case .tabs:
                let on = cell.on ?? false
                context.fill(Path(roundedRect: cellRect, cornerRadius: cellRect.height / 2),
                             with: .color(.white.opacity(on ? 0.14 : 0.05)))
                if let symbol = cell.symbol,
                   let icon = Self.tinted(symbol, pointSize: 10, opacity: on ? 0.95 : 0.45) {
                    context.draw(Image(nsImage: icon),
                                 at: CGPoint(x: cellRect.minX + 14, y: cellRect.midY))
                }
                context.draw(Text(cell.title)
                    .font(.system(size: 11, weight: on ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(on ? 0.95 : 0.5)),
                    at: CGPoint(x: cellRect.minX + 26, y: cellRect.midY), anchor: .leading)
                context.draw(Text(on ? "✓" : "○")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(on ? 0.9 : 0.35)),
                    at: CGPoint(x: cellRect.maxX - 8, y: cellRect.midY), anchor: .trailing)
            }
        }
    }

    /// Aviso transitorio («copiado», «fuera»…): píldora flotante al pie del cuerpo, encima del
    /// mosaico. Vive en `NotchContent.notice` y el controlador la borra a los ~1,2 s.
    private func drawNotice(_ context: GraphicsContext, _ layout: NotchPanelLayout) {
        guard let notice = content.notice else { return }
        let width = NotchPanelLayout.textWidth(notice, size: 11, weight: .semibold) + 28
        let rect = CGRect(x: layout.body.midX - width / 2, y: layout.body.maxY - 34,
                          width: width, height: 24)
        context.fill(Path(roundedRect: rect, cornerRadius: 12),
                     with: .color(Color(.sRGB, red: 58 / 255, green: 58 / 255, blue: 60 / 255)))
        context.draw(Text(notice)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.95)),
            at: CGPoint(x: rect.midX, y: rect.midY))
    }

    /// Icono de sistema ya teñido de blanco: `Canvas` no tiñe `NSImage` por sí solo.
    private static func tinted(_ symbol: String, pointSize: CGFloat, opacity: CGFloat = 1,
                              color: NSColor = .white) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return nil }
        let size = base.size
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = CGRect(origin: .zero, size: size)
        base.draw(in: rect)
        NSColor.white.withAlphaComponent(opacity).set()
        rect.fill(using: .sourceAtop)
        image.unlockFocus()
        return image
    }

    /// Igual que `tinted` pero con la tinta elegida: el HUD con `reverseHUDColors` va en negro.
    private static func tintedRelative(_ symbol: String, pointSize: CGFloat,
                                       color: NSColor) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return nil }
        let image = NSImage(size: base.size)
        image.lockFocus()
        let rect = CGRect(origin: .zero, size: base.size)
        base.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        image.unlockFocus()
        return image
    }

    /// Cuerpo del panel: ancho en el borde de pantalla (con el mismo chaflán de 45° medido en la
    /// píldora en reposo) y cantos inferiores redondeados.
    static func panelShape(body: CGRect, flare: CGFloat = 8.5, radius: CGFloat = 24) -> Path {
        let r = min(radius, body.width / 2, body.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: body.minX - flare, y: 0))
        p.addLine(to: CGPoint(x: body.maxX + flare, y: 0))
        p.addLine(to: CGPoint(x: body.maxX, y: flare))
        p.addLine(to: CGPoint(x: body.maxX, y: body.maxY - r))
        p.addQuadCurve(to: CGPoint(x: body.maxX - r, y: body.maxY), control: CGPoint(x: body.maxX, y: body.maxY))
        p.addLine(to: CGPoint(x: body.minX + r, y: body.maxY))
        p.addQuadCurve(to: CGPoint(x: body.minX, y: body.maxY - r), control: CGPoint(x: body.minX, y: body.maxY))
        p.addLine(to: CGPoint(x: body.minX, y: flare))
        p.closeSubpath()
        return p
    }

    /// Rectángulos del cromo de isla, en coordenadas de la ventana (origen arriba-izquierda).
    struct NotchIslandLayout {
        let body: CGRect
        let icon: CGRect
        let text: CGRect
        let titleY: CGFloat
        let bodyY: CGFloat
        let waveY: CGFloat
        let corner: CGFloat
        /// Alturas de la onda de llamada [INF]: el tipo observado `CompactCallWaveform` no revela el
        /// dibujo, así que es una firma propia.
        let waveHeights: [CGFloat] = [4, 7, 10, 6, 3]

        init(size: CGSize, geometry g: NotchGeometry, card: NotchContent.IslandCard?) {
            let bodyWidth = min(size.width - NotchGeometry.islandBodyInset * 2,
                                (card?.windowWidth ?? NotchGeometry.islandMaxWindowWidth)
                                    - NotchGeometry.islandBodyInset * 2)
            let height = card?.bodyHeight ?? NotchGeometry.islandBodyHeight(rows: 3)
            let body = CGRect(x: (size.width - bodyWidth) / 2, y: 0, width: bodyWidth, height: height)
            self.body = body
            self.corner = 20
            // Dos iconos medidos: el de la app emisora (40 pt a 20 del borde, isla de aviso) y el
            // glifo dentro de anillo (50 pt a 12,5, isla de batería baja).
            let usesAppIcon = card?.kind.usesAppIcon ?? true
            let iconSize = usesAppIcon ? NotchGeometry.islandIconSize : NotchGeometry.islandGlyphSize
            let iconInset = usesAppIcon ? NotchGeometry.islandIconInset : NotchGeometry.islandGlyphInset
            let iconGap: CGFloat = usesAppIcon ? NotchGeometry.islandTextGap : 8
            self.icon = CGRect(x: body.minX + iconInset, y: usesAppIcon ? 63 : 47.5,
                               width: iconSize, height: iconSize)
            let textX = icon.maxX + iconGap
            self.text = CGRect(x: textX, y: 0,
                               width: max(40, body.maxX - NotchGeometry.islandIconInset - textX),
                               height: height)
            self.titleY = 65
            self.bodyY = 85
            self.waveY = 106
            // Pulsadores del cromo (isla de permiso): dextralignados dentro del cuerpo, con 8 pt de aire
            // entre botones. Con botones la isla siempre es de tres filas.
            let buttons = card?.actions ?? []
            var right = body.maxX - 12
            self.actionRects = buttons.reversed().map { action in
                let width = NotchPanelLayout.textWidth(action.title, size: 11, weight: .semibold) + 18
                let rect = CGRect(x: right - width, y: body.maxY - 30, width: width, height: 20)
                right = rect.minX - 8
                return (action, rect)
            }.reversed()
        }

        /// `(acción, rectángulo)` de cada pulsador, en el orden de lectura izquierda→derecha.
        let actionRects: [(action: Island.Action, rect: CGRect)]

        /// Qué pulsador cae bajo un punto de la ventana de la isla.
        func action(at point: CGPoint) -> Island.Action? {
            actionRects.first { $0.rect.contains(point) }?.action
        }
    }

    /// Filas que caben bajo la barra en la altura de ventana disponible.
    private func contentLimit(for size: CGSize) -> Int {
        let available = size.height - geometry.menuBarInset - 20
        return max(1, Int(available / 15))
    }

    private func drawRows(in context: GraphicsContext, box: CGSize, limit: Int) {
        let rows = Array(content.rows.prefix(limit))
        guard !rows.isEmpty else { return }

        let inset: CGFloat = 18
        let shift = max(0, (geometry.expandedWindowWidth - box.width) / 2)
        let left = inset + shift
        let right = box.width - left
        var y = geometry.menuBarInset + 14
        for row in rows {
            context.draw(Text(row.label)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.white.opacity(0.62)),
                at: CGPoint(x: left, y: y), anchor: .leading)
            if let value = row.value {
                context.draw(Text(value)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.92)),
                    at: CGPoint(x: right, y: y), anchor: .trailing)
            }
            y += 15
            if let fraction = row.fraction {
                let bar = CGRect(x: left, y: y - 5, width: right - left, height: 2)
                context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(.white.opacity(0.18)))
                let filled = CGRect(x: bar.minX, y: bar.minY,
                                    width: bar.width * min(1, max(0, fraction)), height: bar.height)
                context.fill(Path(roundedRect: filled, cornerRadius: 1), with: .color(.white.opacity(0.7)))
                y += 4
            }
        }
    }

    /// Reposo: la silueta del propio notch. Con `hang == 0` lo dibujado coincide píxel a píxel con
    /// el recorte físico, así que el notch se ve normal; con `hang > 0` la píldora cuelga esa franja
    /// por debajo con sus cantos redondeados, que es donde se lee la línea compacta. `size.width` es
    /// el ancho de la ventana, que siempre es mayor que la píldora.
    static func restingShape(in size: CGSize, geometry g: NotchGeometry, pillWidth: CGFloat, hang: CGFloat) -> Path {
        let center = size.width / 2
        let width = min(pillWidth, size.width)
        let x0 = center - width / 2
        let x1 = center + width / 2
        let depth = hang == 0 ? g.notchRestDepth : g.notchHeight + hang
        let corner = min(hang == 0 ? g.notchBottomRadius : g.cornerRadius, width / 2, depth)
        let shoulder = min(g.notchShoulder, width / 2, depth)
        let topX0 = x0 - shoulder
        let topX1 = x1 + shoulder

        var p = Path()
        p.move(to: CGPoint(x: topX0, y: 0))
        // Chaflán de 45°: el perfil medido de Notchy baja 3,5 pt hacia dentro en 3,5 pt de forma
        // casi lineal (430, 426, 424, 422, 420, 418 px); con arco convexo quedábamos 2 px más ancho.
        p.addLine(to: CGPoint(x: x0, y: shoulder))
        p.addLine(to: CGPoint(x: x0, y: depth - corner))
        p.addQuadCurve(to: CGPoint(x: x0 + corner, y: depth), control: CGPoint(x: x0, y: depth))
        p.addLine(to: CGPoint(x: x1 - corner, y: depth))
        p.addQuadCurve(to: CGPoint(x: x1, y: depth - corner), control: CGPoint(x: x1, y: depth))
        p.addLine(to: CGPoint(x: x1, y: shoulder))
        p.addLine(to: CGPoint(x: topX1, y: 0))
        p.closeSubpath()
        return p
    }

    /// Columnas del mosaico: las tres medidas en `evidence/notchy-expanded.png`, se usen o no.
    static let measuredColumns = 3

    /// Franja que cuelga bajo el recorte cuando hay línea compacta: lo justo para un texto de 10 pt.
    static let restHang: CGFloat = 14

    /// Panel expandido: el recorte sigue arriba y el cromo nace en el borde inferior de la barra.
    /// `size.width` es el ancho del lienzo, que en este estado coincide con el de la ventana.
    static func chromeShape(in size: CGSize, geometry g: NotchGeometry) -> Path {
        let bar = g.menuBarInset
        let notch = g.notchWidth
        let x0 = (size.width - notch) / 2
        let x1 = x0 + notch
        let corner = min(g.chromeRadius, size.width / 2, size.height / 2)
        let shoulder = min(g.shoulderRadius, max(0, x0 - corner))

        var p = Path()
        p.move(to: CGPoint(x: x0, y: 0))
        p.addLine(to: CGPoint(x: x0, y: bar - shoulder))
        p.addQuadCurve(to: CGPoint(x: x0 - shoulder, y: bar), control: CGPoint(x: x0, y: bar))
        p.addLine(to: CGPoint(x: corner, y: bar))
        p.addQuadCurve(to: CGPoint(x: 0, y: bar + corner), control: CGPoint(x: 0, y: bar))
        p.addLine(to: CGPoint(x: 0, y: size.height - corner))
        p.addQuadCurve(to: CGPoint(x: corner, y: size.height), control: CGPoint(x: 0, y: size.height))
        p.addLine(to: CGPoint(x: size.width - corner, y: size.height))
        p.addQuadCurve(to: CGPoint(x: size.width, y: size.height - corner),
                       control: CGPoint(x: size.width, y: size.height))
        p.addLine(to: CGPoint(x: size.width, y: bar + corner))
        p.addQuadCurve(to: CGPoint(x: size.width - corner, y: bar), control: CGPoint(x: size.width, y: bar))
        p.addLine(to: CGPoint(x: x1 + shoulder, y: bar))
        p.addQuadCurve(to: CGPoint(x: x1, y: bar - shoulder), control: CGPoint(x: x1, y: bar))
        p.addLine(to: CGPoint(x: x1, y: 0))
        p.closeSubpath()
        return p
    }
}
