import AppKit
import Combine
import Observation
import ServiceManagement
import SwiftUI

/// Ventana de Ajustes. Los controles escriben directamente en `UserDefaults` con los nombres de
/// clave observados (`settings.*`), así que el volcado de `defaults read` es isomorfo al de la app
/// real: solo aparecen las claves que el usuario ha tocado.
///
/// No hay `@State` en este fichero: la macro `SwiftUIMacros` no se instala con las CommandLineTools
/// y el proyecto se compila sin Xcode. El estado que no cabe en `UserDefaults` vive en modelos
/// `@Observable` (macro de `ObservationMacros`, esa sí disponible) y la selección de panel se guarda
/// en la propia clave `settings.lastPane`.
///
/// Estilo: el de los Ajustes del Sistema de Ventura en adelante — barra lateral con secciones y
/// iconos en pastilla de color, y detalle con `Form` en estilo agrupado (tarjetas con pie de
/// explicación), título a la izquierda y control a la derecha.
struct SettingsView: View {
    @AppStorage("settings.lastPane") private var lastPaneRaw = SettingsPane.general.rawValue
    private var layout: SettingsLayout { .shared }

    var body: some View {
        NavigationSplitView(columnVisibility: columnBinding) {
            List(selection: paneBinding) {
                Section {
                    paneRow(.general)
                    paneRow(.modules)
                    paneRow(.motion)
                }
                Section {
                    paneRow(.battery)
                    paneRow(.notifications)
                    paneRow(.weather)
                    paneRow(.system)
                } header: {
                    sectionHeader("Contenido")
                }
                Section {
                    paneRow(.desktop)
                    paneRow(.agents)
                    paneRow(.shortcuts)
                } header: {
                    sectionHeader("Escritorio")
                }
                Section {
                    paneRow(.permissions)
                    paneRow(.about)
                }
            }
            .navigationSplitViewColumnWidth(min: layout.sidebarCollapsed ? 64 : 210,
                                            ideal: layout.sidebarCollapsed ? 64 : 232,
                                            max: layout.sidebarCollapsed ? 64 : 320)
            // El botón nativo de contraer anima la columna hacia 0 antes de que el binding la
            // devuelva como riel de 64 pt, y ese ida-y-vuelta es el salto raro. Se quita y se
            // pone uno propio que solo cambia el ancho del riel.
            .toolbar(removing: .sidebarToggle)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button {
                        withAnimation(.snappy) { layout.sidebarCollapsed.toggle() }
                    } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .help(layout.sidebarCollapsed ? "Mostrar los nombres de las secciones"
                                                  : "Contraer a iconos")
                }
            }
        } detail: {
            detail
                .frame(minWidth: 470)
        }
        .frame(minWidth: 760, idealWidth: 840, minHeight: 560, idealHeight: 680)
    }

    /// La barra lateral nunca se oculta del todo: el `get` siempre responde `all`, así que cualquier
    /// intento de dejar solo el detalle (aún a través de atajos del sistema) se convierte en
    /// «pasa a riel de iconos de 64 pt» mediante `sidebarCollapsed`.
    private var columnBinding: Binding<NavigationSplitViewVisibility> {
        Binding(get: { .all },
                set: { newValue in
                    if newValue == .detailOnly { layout.sidebarCollapsed.toggle() }
                })
    }

    @ViewBuilder
    private func sectionHeader(_ title: String) -> some View {
        if layout.sidebarCollapsed {
            EmptyView()
        } else {
            Text(title)
        }
    }

    /// La última vista elegida es el estado de selección: sin duplicado que mantener. `List` escribe
    /// `nil` en cuanto el foco pasa a otro lado, así que ese valor se ignora y la clave guarda siempre
    /// un panel con nombre.
    private var paneBinding: Binding<SettingsPane?> {
        Binding(get: { SettingsPane(rawValue: lastPaneRaw) ?? .general },
               set: { if let pane = $0 { lastPaneRaw = pane.rawValue } })
    }

    private func paneRow(_ pane: SettingsPane) -> some View {
        PaneLabel(pane: pane).tag(pane)
    }

    @ViewBuilder
    private var detail: some View {
        switch SettingsPane(rawValue: lastPaneRaw) ?? .general {
        case .general: GeneralPane()
        case .modules: ModulesPane()
        case .motion: MotionPane()
        case .battery: BatteryPane()
        case .notifications: NotificationsPane()
        case .weather: WeatherPane()
        case .system: SystemPane()
        case .desktop: DesktopPane()
        case .agents: AgentsPane()
        case .shortcuts: ShortcutsPane()
        case .permissions: PermissionsPane()
        case .about: AboutPane()
        }
    }
}

/// Estado de la ventanilla de Ajustes que no cabe en `UserDefaults` y que no puede vivir en
/// `@State` (sin macro `SwiftUIMacros`). Compartido porque lo leen tanto la vista como el resto de
/// paneles.
@Observable
final class SettingsLayout {
    static let shared = SettingsLayout()
    /// `true` con la barra lateral reducida a riel de iconos.
    var sidebarCollapsed = false
}

enum SettingsPane: String, CaseIterable {
    case general, modules, motion, battery, notifications, weather, system, desktop, agents, shortcuts, permissions, about

    var title: String {
        switch self {
        case .general: return "General"
        case .modules: return "Módulos"
        case .motion: return "Movimiento"
        case .battery: return "Batería"
        case .notifications: return "Avisos"
        case .weather: return "Clima"
        case .system: return "Sistema"
        case .desktop: return "Escritorio"
        case .agents: return "Agentes"
        case .shortcuts: return "Atajos"
        case .permissions: return "Permisos"
        case .about: return "Acerca de"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .modules: return "square.stack.3d.up.fill"
        case .motion: return "waveform.path"
        case .battery: return "battery.100.bolt"
        case .notifications: return "bell.fill"
        case .weather: return "cloud.sun.fill"
        case .system: return "chart.bar.xaxis"
        case .desktop: return "desktopcomputer"
        case .agents: return "terminal.fill"
        case .shortcuts: return "keyboard"
        case .permissions: return "lock.shield.fill"
        case .about: return "info.circle.fill"
        }
    }

    /// Color de la pastilla del icono en la barra lateral, al modo de los Ajustes del Sistema.
    var tint: Color {
        switch self {
        case .general: return Color(white: 0.55)
        case .modules: return .purple
        case .motion: return .pink
        case .battery: return .green
        case .notifications: return .red
        case .weather: return .cyan
        case .system: return .blue
        case .desktop: return .indigo
        case .agents: return Color(red: 0.25, green: 0.28, blue: 0.32)
        case .shortcuts: return Color(white: 0.45)
        case .permissions: return .orange
        case .about: return .blue
        }
    }
}

/// Icono en pastilla de color + nombre, como las entradas de la barra lateral de Ajustes. Con la
/// barra reducida a riel se dibuja solo la pastilla: `Label` a 64 pt dejaría ver la primera letra
/// truncada.
private struct PaneLabel: View {
    let pane: SettingsPane

    var body: some View {
        if SettingsLayout.shared.sidebarCollapsed {
            icon
        } else {
            Label {
                Text(pane.title)
            } icon: {
                icon
            }
        }
    }

    private var icon: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(pane.tint.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Fila de ajuste: título a la izquierda y control a la derecha; la explicación va debajo en gris.
/// `wide: true` para los controles que necesitan la línea entera (deslizadores dobles, listas).
private struct Row<Content: View>: View {
    let title: String
    var footnote: String?
    var wide = false
    @ViewBuilder let content: Content

    init(_ title: String, footnote: String? = nil, wide: Bool = false,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.footnote = footnote
        self.wide = wide
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if wide {
                Text(title)
                content.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LabeledContent(title) { content }
            }
            if let footnote {
                Footnote(text: footnote)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct Footnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Conmutador sin etiqueta: el título lo lleva la fila, la palanca va a la derecha.
private func switchToggle(_ binding: Binding<Bool>) -> some View {
    Toggle("", isOn: binding)
        .labelsHidden()
        .toggleStyle(.switch)
}

struct GeneralPane: View {
    @AppStorage("settings.idleClockEnabled") private var idleClock = false
    @AppStorage("settings.hideWhileMirroring") private var hideWhileMirroring = false
    @AppStorage("settings.batteryBannerOnWake") private var batteryOnWake = true
    @AppStorage("settings.dockIconEnabled") private var dockIcon = true

    var body: some View {
        Form {
            Section {
                Row("Reloj en la píldora cerrada",
                    footnote: "Muestra la hora mientras no haya ningún aviso que dibujar.") {
                    switchToggle($idleClock)
                }
                Row("Ocultar al duplicar pantalla",
                    footnote: "Sin la píldora cuando el vídeo está duplicado o reflejado.") {
                    switchToggle($hideWhileMirroring)
                }
                Row("Resumen al abrir la tapa",
                    footnote: "Al despertar, una isla con el porcentaje de batería y la hora actual "
                        + "durante unos segundos.") {
                    switchToggle($batteryOnWake)
                }
                Row("Icono en el Dock",
                    footnote: "La app vive en la muesca y no tiene ventana propia; con esto su icono se "
                        + "queda en el Dock mientras corre y entra en ⌘-Tab. Apagado vuelve a ser una app "
                        + "agregada, sin icono.") {
                    switchToggle($dockIcon)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Panel «Módulos» (cuarta ronda): qué fuentes de contenido se dibujan en la píldora y en el panel.
/// Ocultar un módulo no lo apaga: el servicio sigue en marcha (el temporizador cuenta, el clima se
/// consulta), solo deja de pintarse. Las claves `settings.module.*` son propias [INF].
struct ModulesPane: View {
    @AppStorage("settings.module.timer") private var timer = true
    @AppStorage("settings.module.weather") private var weather = true
    @AppStorage("settings.module.battery") private var battery = true

    var body: some View {
        Form {
            Section {
                ForEach(NotchModule.allCases, id: \.self) { module in
                    moduleRow(module, isOn: binding(for: module))
                }
            } footer: {
                Footnote(text: "Ocultar un módulo no lo apaga: el servicio sigue en marcha; solo deja "
                    + "de pintarse en la píldora y en el panel.")
            }
        }
        .formStyle(.grouped)
    }

    private func binding(for module: NotchModule) -> Binding<Bool> {
        switch module {
        case .timer: return $timer
        case .weather: return $weather
        case .battery: return $battery
        }
    }

    @ViewBuilder
    private func moduleRow(_ module: NotchModule, isOn: Binding<Bool>) -> some View {
        Row(module.title, footnote: module.footnote) {
            switchToggle(isOn)
        }
    }
}

struct MotionPane: View {
    @AppStorage("settings.motionProfile") private var profile = "calm"
    @AppStorage("settings.autoCollapseDelay") private var collapseDelay = 0.0
    @AppStorage("settings.openResponse") private var openResponse = 0.42
    @AppStorage("settings.openDamping") private var openDamping = 1.0
    @AppStorage("settings.closeResponse") private var closeResponse = 0.34
    @AppStorage("settings.closeDamping") private var closeDamping = 1.0
    @AppStorage("settings.contentResponse") private var contentResponse = 0.30
    @AppStorage("settings.contentDamping") private var contentDamping = 1.0

    var body: some View {
        Form {
            Section("Comportamiento") {
                Row("Perfil", footnote: "Snappy recorre la distancia antes; Calm la tarda más. Off congela la barra.") {
                    Picker("Perfil", selection: $profile) {
                        Text("Snappy").tag("brisk")
                        Text("Calm").tag("calm")
                        Text("Apagado").tag("off")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                Row("Auto-cierre",
                    footnote: "Cierra el panel aunque el puntero siga encima. 0 deja el panel abierto.") {
                    HStack(spacing: 8) {
                        Slider(value: $collapseDelay, in: 0...12, step: 0.5)
                            .frame(width: 220)
                        Text(collapseDelay == 0 ? "Nunca" : String(format: "%.1f s", collapseDelay))
                            .monospacedDigit().frame(width: 58, alignment: .trailing)
                    }
                }
            }
            Section("Canales") {
                Footnote(text: "Respuesta: tiempo en cubrir la distancia. Amortiguación 1,00 sin rebote; 0,60 con rebote.")
                    .padding(.bottom, 2)
                channel("Apertura", response: $openResponse, damping: $openDamping)
                channel("Cierre", response: $closeResponse, damping: $closeDamping)
                channel("Contenido", response: $contentResponse, damping: $contentDamping)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func channel(_ title: String, response: Binding<Double>, damping: Binding<Double>) -> some View {
        Row(title, wide: true) {
            HStack(spacing: 20) {
                miniSlider("Respuesta", value: response, range: 0.1...1.2)
                miniSlider("Amortiguación", value: damping, range: 0.5...1.2)
            }
        }
    }

    private func miniSlider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
        .frame(maxWidth: .infinity)
    }
}

struct BatteryPane: View {
    @AppStorage("settings.lowBatteryThreshold") private var threshold = 15
    @AppStorage("settings.chargingNotificationEnabled") private var charging = false

    var body: some View {
        Form {
            Section {
                Row("Umbral de batería baja",
                    footnote: "Por debajo de este porcentaje aparece la isla de batería.") {
                    HStack(spacing: 8) {
                        Slider(value: $threshold.doubled, in: 5...60, step: 5)
                            .frame(width: 220)
                        Text("\(threshold) %").monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
                Row("Avisos de carga",
                    footnote: "Isla al conectar, al desconectar y al cargarse del todo.") {
                    switchToggle($charging)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Islas de aviso, mensaje y llamada (H7). Las cuatro claves son isomorfas a las del volcado de la
/// app observada; el modo del banner es [INF] y va por defecto en «ocultar», que es lo medido.
struct NotificationsPane: View {
    @AppStorage("settings.appNotificationsEnabled") private var mirror = true
    @AppStorage("settings.messageIslandsEnabled") private var messages = true
    @AppStorage("settings.callIslandsEnabled") private var calls = true
    @AppStorage("settings.conferenceCallIslandsEnabled") private var conferences = true
    @AppStorage("settings.notificationBannerMode") private var bannerMode = "hide"
    @AppStorage("settings.notificationBlockedApps") private var blockedRaw = ""
    private let apps = NotificationAppsModel.shared

    var body: some View {
        Form {
            Section("Espejo") {
                Row("Espejar avisos de las apps",
                    footnote: "Lee el banner del Centro de notificaciones por Accessibilidad y lo presenta "
                        + "en la isla del notch.") {
                    switchToggle($mirror)
                }
                Row("Banner de macOS",
                    footnote: "Ocultar: lo saca de pantalla, como la app observada. Después: espera a que "
                        + "jubile. Los dos: lo deja visible.") {
                    Picker("", selection: $bannerMode) {
                        Text("Ocultar").tag("hide")
                        Text("Después").tag("after")
                        Text("Los dos").tag("both")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            Section("Islas") {
                Row("Islas de mensaje",
                    footnote: "Mensajería y correo: el aviso sale con su icono y su cuerpo completo.") {
                    switchToggle($messages)
                }
                Row("Islas de llamada",
                    footnote: "FaceTime, Zoom, Meet y compañía al entrar.") {
                    switchToggle($calls)
                }
                Row("Llamadas de conferencia",
                    footnote: "Reuniones en curso además de las llamadas entrantes.") {
                    switchToggle($conferences)
                }
            }
            Section("Apps") {
                if apps.known.isEmpty {
                    Footnote(text: "Aún no se ha espejado ningún aviso; la lista aparecerá en cuanto llegue el primero.")
                        .padding(.vertical, 2)
                } else {
                    Footnote(text: "Desmarca una app para no espejar sus avisos: no salen en la isla ni entran "
                        + "en el registro, y su banner de macOS sigue su curso.")
                        .padding(.bottom, 2)
                    Toggle(apps.known.count == apps.allowed.count ? "Todas" : "Permitidas: \(apps.allowed.count) de \(apps.known.count)",
                           isOn: allAllowedBinding)
                        .disabled(apps.known.isEmpty)
                    Divider()
                    ForEach(apps.known, id: \.self) { app in
                        Toggle(app, isOn: allowedBinding(app))
                    }
                }
            }
        }
        .onAppear { apps.refresh() }
        .formStyle(.grouped)
    }

    private var allAllowedBinding: Binding<Bool> {
        Binding(get: { apps.allowed.count == apps.known.count },
                set: { allowed in
                    let list = allowed ? [] : apps.known
                    blockedRaw = list.joined(separator: ", ")
                })
    }

    /// `isOn` = «quiero avisos de esta app»: la clave guarda las vetadas, así que se invierte.
    private func allowedBinding(_ app: String) -> Binding<Bool> {
        Binding(get: { !blockedList.contains(app) },
                set: { allowed in
                    var list = blockedList
                    if allowed { list.removeAll { $0 == app } } else { list.append(app) }
                    blockedRaw = list.joined(separator: ", ")
                })
    }

    private var blockedList: [String] {
        blockedRaw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Apps conocidas para el filtro de avisos: la unión de las instaladas en el equipo, las que ya
/// tienen avisos espejados en disco y las que estén vetadas (para que un veto no borre la fila y
/// quede invisible). El filtro de `NotificationMirror` compara por el nombre con el que el Centro de
/// notificaciones rotula el banner, que es el nombre visible del bundle.
@Observable
final class NotificationAppsModel {
    static let shared = NotificationAppsModel()

    private(set) var known: [String] = []

    private struct Capture: Decodable { let app: String }

    /// El escaneo de bundles es lo único caro y solo cambia entre sesiones: se cachea en estático.
    private static var installedCache: [String]?

    func refresh() {
        let url = ApplicationSupport.file("notifications.json")
        let stored = (try? Data(contentsOf: url))
            .flatMap { try? JSONDecoder().decode([Capture].self, from: $0) } ?? []
        let blocked = (UserDefaults.standard.string(forKey: "settings.notificationBlockedApps") ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if Self.installedCache == nil { Self.installedCache = Self.installedAppNames() }
        known = Set(stored.map(\.app)).union(blocked).union(Self.installedCache ?? [])
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Nombre visible de cada `.app` en las carpetas de aplicaciones del sistema, del usuario y de
    /// Utilidades, resuelto como lo resuelve el Centro de notificaciones: `CFBundleDisplayName`,
    /// `CFBundleName` y, si no hay ninguno, el nombre del fichero.
    private static func installedAppNames() -> [String] {
        let fm = FileManager.default
        let dirs = ["/Applications", "\(NSHomeDirectory())/Applications",
                    "/System/Applications", "/System/Applications/Utilities"]
        var names: Set<String> = []
        for dir in dirs {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for entry in entries where entry.hasSuffix(".app") {
                guard let info = Bundle(path: dir + "/" + entry)?.infoDictionary else { continue }
                let name = (info["CFBundleDisplayName"] as? String)
                    ?? (info["CFBundleName"] as? String)
                    ?? String(entry.dropLast(4))
                if !name.isEmpty { names.insert(name) }
            }
        }
        return Array(names)
    }

    var allowed: [String] {
        let blocked = Set((UserDefaults.standard.string(forKey: "settings.notificationBlockedApps") ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) })
        return known.filter { !blocked.contains($0) }
    }
}

struct WeatherPane: View {
    @AppStorage("settings.weather.city") private var city = ""
    @AppStorage("settings.idleWeatherEnabled") private var idleWeather = true
    private var cities = WeatherCityModel.shared

    var body: some View {
        Form {
            Section("Ciudad") {
                TextField("Sevilla, España", text: $city)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                    .onChange(of: city) { _, newValue in cities.typed(newValue) }
                ForEach(cities.suggestions) { suggestion in
                    Button {
                        city = suggestion.name
                        cities.select(suggestion)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "mappin.and.ellipse")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(suggestion.name)
                                if !suggestion.region.isEmpty {
                                    Text(suggestion.region)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Footnote(text: "Escribe y elige de la lista: la elegida se guarda con sus coordenadas "
                    + "exactas, así que las ciudades homónimas no se confunden. Con ciudad vacía no "
                    + "se hace ninguna petición: el módulo queda apagado.")
            }
            Section {
                Row("Tiempo en la píldora cerrada",
                    footnote: "Con la píldora en reposo muestra la temperatura y la descripción. Si el "
                        + "reloj en reposo también está encendido (General), salen los dos juntos.") {
                    switchToggle($idleWeather)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Autocompletado de la ciudad: consulta el geocodificador de Open-Meteo mientras se teclea (con
/// retardo, desde dos caracteres) y guarda la elegida con sus coordenadas exactas en
/// `settings.weather.coords` [INF], para que el clima no dependa de con qué coincidencia se queda
/// una consulta por nombre.
@Observable
final class WeatherCityModel {
    static let shared = WeatherCityModel()

    struct Suggestion: Equatable, Identifiable {
        var id: String { "\(name)|\(latitude)|\(longitude)" }
        var name: String
        var region: String
        var latitude: Double
        var longitude: Double
    }

    private(set) var suggestions: [Suggestion] = []
    private var pending: DispatchWorkItem?
    private var inFlight: URLSessionDataTask?
    private var lastQuery = ""
    /// Nombre recién elegido: al escribirlo en el campo, `typed` no lo trata como edición manual.
    private var justSelected = ""

    /// Texto escrito a mano: invalida las coordenadas de la candidata anterior (la consulta del
    /// clima volverá a geocodificar por nombre) y relanza la búsqueda.
    func typed(_ text: String) {
        guard text != justSelected else {
            justSelected = ""
            return
        }
        Preferences().setWeatherCoords("")
        search(text)
    }

    func select(_ suggestion: Suggestion) {
        let prefs = Preferences()
        prefs.setWeatherCity(suggestion.name)
        prefs.setWeatherCoords("\(suggestion.latitude),\(suggestion.longitude)")
        suggestions = []
        lastQuery = suggestion.name
        justSelected = suggestion.name
    }

    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespaces)
        pending?.cancel()
        guard query.count >= 2 else {
            suggestions = []
            lastQuery = ""
            return
        }
        guard query != lastQuery else { return }
        let work = DispatchWorkItem { [weak self] in self?.run(query) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func run(_ query: String) {
        lastQuery = query
        var components = URLComponents()
        components.scheme = "https"
        components.host = "geocoding-api.open-meteo.com"
        components.path = "/v1/search"
        components.queryItems = [URLQueryItem(name: "name", value: query),
                                 URLQueryItem(name: "count", value: "6"),
                                 URLQueryItem(name: "language", value: "es")]
        guard let url = components.url else { return }
        inFlight?.cancel()
        let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self, let data,
                  let root = try? JSONDecoder().decode(Geocoding.self, from: data) else { return }
            let found = (root.results ?? []).map { result in
                Suggestion(name: result.name,
                           region: [result.admin1, result.country]
                               .compactMap { $0 }
                               .filter { !$0.isEmpty }
                               .joined(separator: ", "),
                           latitude: result.latitude,
                           longitude: result.longitude)
            }
            DispatchQueue.main.async { self.suggestions = found }
        }
        inFlight = task
        task.resume()
    }

    private struct Geocoding: Decodable {
        struct Result: Decodable {
            let name: String
            let admin1: String?
            let country: String?
            let latitude: Double
            let longitude: Double
        }
        let results: [Result]?
    }
}

/// Panel de Sistema (H8): lo que se dibuja en los dos flyouts de la cabecera. La redacción es propia;
/// de la app observada solo se toman las claves de preferencia y su conducta.
struct SystemPane: View {
    @AppStorage("settings.statsButtonEnabled") private var statsButton = true
    @AppStorage("settings.batteryButtonEnabled") private var batteryButton = true
    @AppStorage("settings.statsProcessRanking") private var ranking = "cpu"
    @AppStorage("settings.networkHistoryEnabled") private var networkHistory = false

    var body: some View {
        Form {
            Section("Cabecera del panel") {
                Row("Botones de estadísticas",
                    footnote: "Dibuja la aguja y el listado en la cabecera del panel. El reposo del puntero "
                        + "sobre ellos saca su tarjeta —CPU, GPU, temperatura, memoria, volúmenes y red en "
                        + "la aguja; procesos activos y su consumo en el listado— y un clic la deja fijada "
                        + "hasta el clic siguiente.") {
                    switchToggle($statsButton)
                }
                Row("Chip de batería",
                    footnote: "Porcentaje al lado de la aguja. Solo aparece si hay batería que leer.") {
                    switchToggle($batteryButton)
                }
                Row("Clasificar procesos por",
                    footnote: "CPU ordena por núcleos consumidos; Energía por despertares por segundo. "
                        + "Es el mismo conmutador que lleva el flyout.") {
                    Picker("", selection: $ranking) {
                        Text("CPU").tag("cpu")
                        Text("Energía").tag("energy")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                Row("Historial de tráfico de red",
                    footnote: "Guarda los totales acumulados para poder enseñarlos por período. Aquí está "
                        + "apagado, como en la app observada, y el indicador solo muestra lo del instante.") {
                    switchToggle($networkHistory)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Panel «Escritorio» (H10): HUD de nivel, pestañas de la barra, cafeína, cortina de limpieza y
/// pestaña del lanzador. Todas las claves son las observadas; la duración de la cortina es propia
/// [INF] porque el volcado de la app observada no guarda su valor.
struct DesktopPane: View {
    @AppStorage("settings.volumeHUDEnabled") private var volumeHUD = true
    @AppStorage("settings.brightnessHUDEnabled") private var brightnessHUD = true
    @AppStorage("settings.capsLockHUDEnabled") private var capsLockHUD = true
    @AppStorage("settings.keystrokeHUDEnabled") private var keystrokeHUD = false
    @AppStorage("settings.reverseHUDColors") private var reverseHUD = false
    @AppStorage("settings.suppressNativeOSD") private var suppressOSD = false
    @AppStorage("settings.menubar.tabs") private var barTabs = "clipboard"
    @AppStorage("settings.menubar.iconsCollapsed") private var iconsCollapsed = false
    @AppStorage("settings.caffeineActive") private var caffeine = false
    @AppStorage("settings.caffeineMinutes") private var caffeineMinutes = 0
    @AppStorage("settings.cleanScreenSeconds") private var cleanSeconds = 10
    @AppStorage("settings.cleanScreenKeyboardLock") private var cleanLock = true
    @AppStorage("settings.tab.launcher") private var launcherTab = false

    var body: some View {
        Form {
            Section {
                Toggle("Volumen", isOn: $volumeHUD)
                Toggle("Brillo", isOn: $brightnessHUD)
                Toggle("Bloq Mayús", isOn: $capsLockHUD)
                Toggle("Teclas pulsadas", isOn: $keystrokeHUD)
                    .disabled(true)
            } header: {
                Text("HUD de nivel")
            } footer: {
                Footnote(text: "Al cambiar el nivel, la píldora enseña el cromo medido: 380×142 pt durante "
                    + "1,6 s, cola de 504×168 y pliegue. Bloq Mayús mide 408 pt.")
            }
            Section {
                Row("Colores invertidos",
                    footnote: "Fondo claro y tinta oscura en el HUD, como el ajuste homónimo observado.") {
                    switchToggle($reverseHUD)
                }
                Row("Ocultar el indicador de macOS",
                    footnote: "Se queda con las teclas de volumen, silencio y brillo y aplica el cambio "
                        + "desde NotchBar, sin el OSD de la esquina. Necesita Accesibilidad: si falta, se "
                        + "pide con el diálogo del sistema y el enganche se instala solo al concederla, sin "
                        + "reiniciar. Cada recompilación puede retirarla.") {
                    switchToggle($suppressOSD)
                }
            }
            Section("Barra del sistema") {
                Row("Pestañas en la barra",
                    footnote: "Lista separada por comas con el nombre interno de cada pestaña. La app "
                        + "observada traía «clipboard».",
                    wide: true) {
                    HStack {
                        TextField("clipboard", text: $barTabs)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                        Spacer()
                    }
                }
                Row("Plegar tras un solo botón",
                    footnote: "Con una sola pestaña, la barra se repliega en un icono.") {
                    switchToggle($iconsCollapsed)
                }
                Row("Pestaña del lanzador",
                    footnote: "Añade una octava celda con las aplicaciones de /Applications. La rueda "
                        + "radial de la app observada queda fuera del alcance de esta réplica.") {
                    switchToggle($launcherTab)
                }
            }
            Section {
                Row("Mantener la pantalla despierta",
                    footnote: "Una aserción de energía propia; se comprueba con `pmset -g assertions`.") {
                    switchToggle($caffeine)
                }
                Row("Duración") {
                    Picker("Duración", selection: $caffeineMinutes) {
                        Text("Sin límite").tag(0)
                        ForEach([5, 10, 15, 30, 45, 60, 90, 120], id: \.self) { minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
            } header: {
                Text("Cafeína")
            } footer: {
                Footnote(text: "Con plazo elegido, se apaga sola al cumplirse; «Sin límite» la deja "
                    + "encendida hasta que se pulse de nuevo.")
            }
            Section {
                Row("Duración de la cortina") {
                    HStack(spacing: 8) {
                        Text("\(cleanSeconds) s").monospacedDigit().foregroundStyle(.secondary)
                        Stepper("", value: $cleanSeconds, in: 3...120, step: 1)
                            .labelsHidden()
                    }
                }
                Row("Bloquear el teclado durante la cortina",
                    footnote: "Necesita Accesibilidad; sin ella la cortina sale igual pero el teclado "
                        + "sigue vivo.") {
                    switchToggle($cleanLock)
                }
                Row("Acciones") {
                    HStack(spacing: 8) {
                        Button("Bloquear solo el teclado") {
                            if !KeyboardLockService.shared.lock(seconds: cleanSeconds) {
                                NSSound.beep()
                            }
                        }
                        Button("Limpiar ahora") {
                            CleanScreenOverlay.shared.show(seconds: Double(cleanSeconds),
                                                           lockKeys: cleanLock)
                        }
                    }
                }
            } header: {
                Text("Limpiar pantalla")
            } footer: {
                Footnote(text: "Cortina negra a nivel de protector de pantalla durante los segundos "
                    + "elegidos; se retira sola. «Bloquear solo el teclado» traga la tecla ese tiempo sin "
                    + "pantalla negra y la suelta sola (avisa al empezar y al liberar).")
            }
        }
        .formStyle(.grouped)
    }
}


/// Modelo del enganche de hooks. Los ficheros de configuración de los agentes se consultan al pintar y
/// al pulsar, así que el estado no puede vivir en la vista (no hay `@State`).
@Observable
final class HookModel {
    static let shared = HookModel()

    private(set) var installed: [String] = []
    private(set) var status: String = ""
    private let installer = AgentHookInstaller()

    var isEmpty: Bool { installed.isEmpty }

    func refresh() {
        installed = installer.installedTargets.map(\.id)
        status = ""
    }

    /// Montar y quitar lo decide el usuario con el botón: aquí solo se ejecuta lo pedido y se informa,
    /// incluido el motivo por el que no se ha escrito nada.
    func install() { act { try installer.install() } }
    func uninstall() { act { try installer.uninstall() } }

    private func act(_ action: () throws -> [String]) {
        do {
            let touched = try action()
            status = touched.isEmpty ? "Nada que cambiar."
                : "Tocados: \(touched.joined(separator: ", "))."
        } catch {
            status = "\(error)"
        }
        installed = installer.installedTargets.map(\.id)
    }
}

/// Panel «Agentes» (H9). Las claves son isomorfas a las del binario
/// (`evidence/aiusage-preference-keys.txt`); solo se exponen las que la réplica honra en su mitad
/// local. El botón de enganches escribe en la configuración de cada CLI: lo pulsa el usuario.
struct AgentsPane: View {
    @AppStorage("settings.tab.aiUsage") private var tabVisible = false
    @AppStorage("settings.aiUsage.agentActivity") private var activity = true
    @AppStorage("settings.aiUsage.agentApprovals") private var approvals = true
    @AppStorage("settings.aiUsage.agentTurnCost") private var turnCost = false
    @AppStorage("settings.aiUsage.hidePersonalInfo") private var hidePersonalInfo = false
    private let hooks = HookModel.shared

    var body: some View {
        Form {
            Section("Pestaña y rastreo") {
                Row("Pestaña de agentes",
                    footnote: "La barra medida en la app observada tiene siete celdas: esta es la octava y "
                        + "hay que pedirla.") {
                    switchToggle($tabVisible)
                }
                Row("Rastrear sesiones de agentes",
                    footnote: "Cuenta los archivos de sesión por proveedor y estado. Lee solo metadatos de "
                        + "las carpetas de sesiones, nunca su contenido ni los ficheros de credenciales.") {
                    switchToggle($activity)
                }
                Row("Permisos en la isla",
                    footnote: "Cuando un agente pide autorización, la píldora la presenta con sus botones y "
                        + "responde por el socket. Sin esto, el agente espera a su propio tiempo.") {
                    switchToggle($approvals)
                }
                Row("Islas de coste por turno",
                    footnote: "Al terminar una sesión, isla con lo consumido en el turno.") {
                    switchToggle($turnCost)
                }
                Row("Ocultar datos personales",
                    footnote: "La isla de permiso dice «pide permiso» sin nombrar la herramienta ni el mandato.") {
                    switchToggle($hidePersonalInfo)
                }
            }
            Section("Enganches de hook") {
                Row("Configuración de las CLIs",
                    footnote: "Montar añade un comando propio por evento en la configuración de cada CLI; "
                        + "quitar solo borra el nuestro y deja intacto lo de otros. Si el fichero no es "
                        + "JSON válido, se aborta sin escribir.",
                    wide: true) {
                    HStack(spacing: 8) {
                        Button("Montar") { hooks.install() }
                        Button("Quitar") { hooks.uninstall() }
                            .disabled(hooks.isEmpty)
                        Text(hooks.status.isEmpty
                             ? (hooks.isEmpty ? "Sin enganches."
                                  : "Enganchado en \(hooks.installed.joined(separator: ", ")).")
                             : hooks.status)
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
            Section {
                Footnote(text: "Cuotas remotas: las claves de límite de tokens y umbrales de aviso están "
                    + "registradas con su defecto, pero su motor lee el uso al servicio del proveedor y ese "
                    + "motor está fuera del alcance de esta réplica.")
            }
        }
        .padding(.bottom, 0)
        .formStyle(.grouped)
        .onAppear { hooks.refresh() }
    }
}

/// Ajustes → Atajos: una fila por función del catálogo `Hotkeys.Name`, cada una con su grabación.
/// El enlace de valor se apoya directamente en `UserDefaults` porque la lista es dinámica y
/// `@AppStorage` exige una propiedad por clave.
struct ShortcutsPane: View {
    var body: some View {
        Form {
            Section {
                ForEach(Hotkeys.Name.allCases, id: \.rawValue) { name in
                    Row(name.title) {
                        HotkeyCaptureRow(key: name.key, value: binding(for: name))
                    }
                }
            } footer: {
                Footnote(text: "Los atajos son globales: funcionan con cualquier app por delante. "
                    + "Grabar sustituye al anterior; Quitar deja la función sin tecla.")
            }
        }
        .formStyle(.grouped)
    }

    private func binding(for name: Hotkeys.Name) -> Binding<String> {
        Binding(get: {
            UserDefaults.standard.string(forKey: name.key) ?? name.defaultText ?? ""
        }, set: {
            UserDefaults.standard.set($0, forKey: name.key)
        })
    }
}

/// Grabación de combinaciones. El estado vive fuera de la vista porque no se puede usar `@State`;
/// un monitor local es suficiente: la ventana de ajustes es la ventana clave mientras se graba, así
/// que no hace falta Accessibilidad para capturar la tecla.
@Observable
final class HotkeyRecorder {
    static let shared = HotkeyRecorder()

    private(set) var recordingKey: String?
    private var monitor: Any?

    var isRecording: Bool { recordingKey != nil }

    func start(key: String, into target: Binding<String>) {
        stop()
        recordingKey = key
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                HotkeyRecorder.shared.stop()
                return event
            }
            guard let combo = Self.combo(from: event) else { return nil }
            target.wrappedValue = combo
            HotkeyRecorder.shared.stop()
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingKey = nil
    }

    private static func combo(from event: NSEvent) -> String? {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var text = ""
        if mods.contains(.control) { text.append("⌃") }
        if mods.contains(.option) { text.append("⌥") }
        if mods.contains(.shift) { text.append("⇧") }
        if mods.contains(.command) { text.append("⌘") }
        guard !text.isEmpty, let glyph = Hotkeys.glyph(for: Int(event.keyCode)) else { return nil }
        return text + glyph
    }
}

struct HotkeyCaptureRow: View {
    let key: String
    @Binding var value: String
    private let recorder = HotkeyRecorder.shared

    var body: some View {
        let recording = recorder.recordingKey == key
        HStack(spacing: 8) {
            Text(recording ? "Pulsa ⌘⌥⌃⇧ + tecla…" : (value.isEmpty ? "Sin asignar" : value))
                .font(.body.monospaced())
                .frame(width: 150, alignment: .trailing)
                .foregroundStyle(recording ? Color.secondary : Color.primary)
            Button(recording ? "Cancelar" : "Grabar") {
                if recording {
                    recorder.stop()
                } else {
                    recorder.start(key: key, into: $value)
                }
            }
            .buttonStyle(.bordered)
            Button("Quitar") { value = "" }
                .disabled(value.isEmpty)
                .buttonStyle(.bordered)
        }
    }
}

/// Modelo del panel de permisos: releer es barato y el estado no puede vivir en la vista.
@Observable
final class PermissionModel {
    static let shared = PermissionModel()

    private(set) var rows: [PermissionRow] = PermissionMonitor().rows(at: Date())
    private let monitor = PermissionMonitor()

    func refresh() {
        rows = monitor.rows(at: Date())
    }
}

struct PermissionsPane: View {
    private let model = PermissionModel.shared

    var body: some View {
        Form {
            Section {
                ForEach(model.rows, id: \.key) { row in
                    Row(row.title) {
                        HStack(spacing: 10) {
                            Image(systemName: row.granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(row.granted ? Color.green : Color.orange)
                            Text(row.state)
                                .foregroundStyle(.secondary)
                            control(for: row)
                        }
                    }
                    Footnote(text: row.note)
                        .padding(.top, -2)
                }
            } footer: {
                Footnote(text: "El estado se repasa solo cada dos segundos: en cuanto concedas un permiso "
                    + "en Ajustes del Sistema, deja de salir pendiente sin tocar nada aquí.")
            }
            Section {
                Button("Revisar de nuevo") { model.refresh() }
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            model.refresh()
        }
    }

    /// El arranque se manda desde aquí mismo (registrar/retirar con `SMAppService`); lo único que
    /// sigue necesitando al sistema es la aprobación pendiente, que se concede en su panel.
    @ViewBuilder
    private func control(for row: PermissionRow) -> some View {
        if row.key == "login" {
            switch SMAppService.mainApp.status {
            case .enabled:
                Button("Retirar") { LoginItem.setRegistered(false) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            // `.notFound` aparece en apps movidas o recién compiladas fuera de /Applications:
            // `register()` aun así funciona y deja el estado en .enabled o .requiresApproval.
            case .notRegistered, .notFound:
                Button("Registrar") { LoginItem.setRegistered(true) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            case .requiresApproval:
                if let url = row.settingsURL {
                    Button("Abrir ajustes") { NSWorkspace.shared.open(url) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            default:
                EmptyView()
            }
        } else if !row.granted, let url = row.settingsURL {
            Button("Abrir ajustes") { NSWorkspace.shared.open(url) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}

struct AboutPane: View {
    @AppStorage("settings.motionProfile") private var profile = "calm"

    var body: some View {
        Form {
            Section {
                HStack(spacing: 18) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 76, height: 76)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NotchBar").font(.title2.weight(.semibold))
                        Text("Versión \(AppInfo.version) (build \(AppInfo.build))")
                            .foregroundStyle(.secondary)
                        Text("Barra de utilidades para la muesca del Mac: avisos, temporizador, "
                            + "portapapeles, clima, estadísticas del sistema y extras de escritorio, "
                            + "todo sin salir de la propia muesca. Código y dibujo propios.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .padding(.vertical, 8)
            }
            Section {
                Row("Perfil de movimiento") {
                    Text(profile == "brisk" ? "Snappy" : (profile == "off" ? "Apagado" : "Calm"))
                        .foregroundStyle(.secondary)
                }
                Row("Arranque con la sesión",
                    footnote: "Se registra y se retira en Ajustes → Permisos.") {
                    Text(LoginItem.statusTitle)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private extension Binding where Value == Int {
    /// Enlace de doble para los deslizadores, que solo aceptan `Double`.
    var doubled: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) },
                        set: { (value: Double) in wrappedValue = Int(value.rounded()) })
    }
}
