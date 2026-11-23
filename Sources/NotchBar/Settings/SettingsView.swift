import Combine
import Observation
import SwiftUI

/// Ventana de Ajustes. Los controles escriben directamente en `UserDefaults` con los nombres de
/// clave observados (`settings.*`), así que el volcado de `defaults read` es isomorfo al de la app
/// real: solo aparecen las claves que el usuario ha tocado.
///
/// No hay `@State` en este fichero: la macro `SwiftUIMacros` no se instala con las CommandLineTools
/// y el proyecto se compila sin Xcode. El estado que no cabe en `UserDefaults` vive en modelos
/// `@Observable` (macro de `ObservationMacros`, esa sí disponible) y la selección de panel se guarda
/// en la propia clave `settings.lastPane`.
struct SettingsView: View {
    @AppStorage("settings.lastPane") private var lastPaneRaw = SettingsPane.general.rawValue

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, id: \.self, selection: paneBinding) { pane in
                Label(pane.title, systemImage: pane.symbol)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            detail
                .navigationSplitViewColumnWidth(min: 460, ideal: 500)
        }
        .frame(width: 700, height: 712)
    }

    /// La última vista elegida es el estado de selección: sin duplicado que mantener. `List` escribe
    /// `nil` en cuanto el foco pasa a otro lado, así que ese valor se ignora y la clave guarda siempre
    /// un panel con nombre.
    private var paneBinding: Binding<SettingsPane?> {
        Binding(get: { SettingsPane(rawValue: lastPaneRaw) ?? .general },
               set: { if let pane = $0 { lastPaneRaw = pane.rawValue } })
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
        case .general: return "gearshape"
        case .modules: return "square.stack.3d.up"
        case .motion: return "waveform.path"
        case .battery: return "battery.50"
        case .notifications: return "bell"
        case .weather: return "cloud.sun"
        case .system: return "chart.bar.xaxis"
        case .desktop: return "display"
        case .agents: return "terminal"
        case .shortcuts: return "keyboard"
        case .permissions: return "lock.shield"
        case .about: return "info.circle"
        }
    }
}

/// Cuadro de una fila: título arriba, control y explicación debajo.
private struct Row<Content: View>: View {
    let title: String
    var footnote: String?
    @ViewBuilder let content: Content

    init(_ title: String, footnote: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footnote = footnote
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            content
            if let footnote {
                Text(footnote).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}

struct GeneralPane: View {
    @AppStorage("settings.idleClockEnabled") private var idleClock = false
    @AppStorage("settings.hideWhileMirroring") private var hideWhileMirroring = false
    @AppStorage("settings.peekOnHover") private var peekOnHover = false
    @AppStorage("settings.batteryBannerOnWake") private var batteryOnWake = true
    @AppStorage("settings.dockIconEnabled") private var dockIcon = true

    var body: some View {
        Form {
            Row("Reloj en la píldora cerrada",
                footnote: "Muestra la hora mientras no haya ningún aviso que dibujar.") {
                Toggle("Con la píldora cerrada", isOn: $idleClock)
            }
            Row("Ocultar al duplicar pantalla",
                footnote: "Sin la píldora cuando el vídeo está duplicado o reflejado.") {
                Toggle("Con duplicación activa", isOn: $hideWhileMirroring)
            }
            Row("Franja previa al abrir con el puntero",
                footnote: "Apagado, el hover abre el panel directo. Encendido reproduce el «Peek on "
                    + "Hover» de la app observada: una franja ancha con la primera fila antes del panel.") {
                Toggle("Mostrar el peek", isOn: $peekOnHover)
            }
            Row("Resumen al abrir la tapa",
                footnote: "Al despertar, una isla con el porcentaje de batería y la hora actual "
                    + "durante unos segundos.") {
                Toggle("Batería y hora al despertar", isOn: $batteryOnWake)
            }
            Row("Icono en el Dock",
                footnote: "La app vive en la muesca y no tiene ventana propia; con esto su icono se "
                    + "queda en el Dock mientras corre y entra en ⌘-Tab. Apagado vuelve a ser una app "
                    + "agregada, sin icono.") {
                Toggle("Mientras NotchBar esté abierta", isOn: $dockIcon)
            }
        }
        .padding(24)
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
            moduleRow(.timer, isOn: $timer)
            moduleRow(.weather, isOn: $weather)
            moduleRow(.battery, isOn: $battery)
        }
        .padding(24)
    }

    @ViewBuilder
    private func moduleRow(_ module: NotchModule, isOn: Binding<Bool>) -> some View {
        Row(module.title, footnote: module.footnote) {
            Toggle("Visible en el notch", isOn: isOn)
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
    @AppStorage("settings.hoverResponse") private var hoverResponse = 0.22
    @AppStorage("settings.hoverDamping") private var hoverDamping = 1.0
    @AppStorage("settings.contentResponse") private var contentResponse = 0.30
    @AppStorage("settings.contentDamping") private var contentDamping = 1.0

    var body: some View {
        Form {
            Row("Perfil", footnote: "Snappy recorre la distancia antes; Calm la tarda más. Off congela la barra.") {
                Picker("Perfil", selection: $profile) {
                    Text("Snappy").tag("brisk")
                    Text("Calm").tag("calm")
                    Text("Apagado").tag("off")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            Row("Auto-cierre",
                footnote: "Cierra el panel aunque el puntero siga encima. 0 deja el panel abierto.") {
                HStack {
                    Slider(value: $collapseDelay, in: 0...12, step: 0.5)
                    Text(collapseDelay == 0 ? "Nunca" : String(format: "%.1f s", collapseDelay))
                        .monospacedDigit().frame(width: 58, alignment: .trailing)
                }
            }
            channel("Apertura", response: $openResponse, damping: $openDamping)
            channel("Cierre", response: $closeResponse, damping: $closeDamping)
            channel("Puntero", response: $hoverResponse, damping: $hoverDamping)
            channel("Contenido", response: $contentResponse, damping: $contentDamping)
        }
        .padding(24)
    }

    @ViewBuilder
    private func channel(_ title: String, response: Binding<Double>, damping: Binding<Double>) -> some View {
        Row("\(title) — respuesta y amortiguación",
            footnote: "Respuesta: tiempo en cubrir la distancia. Amortiguación 1,00 sin rebote; 0,60 con rebote.") {
            HStack {
                VStack(alignment: .leading) {
                    Text("Respuesta").font(.caption).foregroundStyle(.secondary)
                    Slider(value: response, in: 0.1...1.2)
                }
                VStack(alignment: .leading) {
                    Text("Amortiguación").font(.caption).foregroundStyle(.secondary)
                    Slider(value: damping, in: 0.5...1.2)
                }
            }
        }
    }
}

struct BatteryPane: View {
    @AppStorage("settings.lowBatteryThreshold") private var threshold = 15
    @AppStorage("settings.chargingNotificationEnabled") private var charging = false

    var body: some View {
        Form {
            Row("Umbral de batería baja",
                footnote: "Por debajo de este porcentaje aparece la isla de batería.") {
                HStack {
                    Slider(value: $threshold.doubled, in: 5...60, step: 5)
                    Text("\(threshold) %").monospacedDigit().frame(width: 48, alignment: .trailing)
                }
            }
            Row("Avisos de carga",
                footnote: "Isla al conectar, al desconectar y al cargarse del todo.") {
                Toggle("Con cambios de corriente", isOn: $charging)
            }
        }
        .padding(24)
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
            Row("Espejar avisos de las apps",
                footnote: "Lee el banner del Centro de notificaciones por Accessibilidad y lo presenta "
                    + "en la isla del notch.") {
                Toggle("Activo", isOn: $mirror)
            }
            Row("Banner de macOS",
                footnote: "Ocultar: lo saca de pantalla, como la app observada. Después: espera a que "
                    + "jubile. Los dos: lo deja visible.") {
                Picker("", selection: $bannerMode) {
                    Text("Ocultar").tag("hide")
                    Text("Después de macOS").tag("after")
                    Text("Los dos").tag("both")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            Row("Islas de mensaje",
                footnote: "Mensajería y correo: el aviso sale con su icono y su cuerpo completo.") {
                Toggle("Activo", isOn: $messages)
            }
            Row("Islas de llamada",
                footnote: "FaceTime, Zoom, Meet y compañía al entrar.") {
                Toggle("Activo", isOn: $calls)
            }
            Row("Llamadas de conferencia",
                footnote: "Reuniones en curso además de las llamadas entrantes.") {
                Toggle("Activo", isOn: $conferences)
            }
            Row("De qué apps quiero avisos",
                footnote: "Desmarca una app para no espejar sus avisos: no salen en la isla ni entran "
                    + "en el registro, y su banner de macOS sigue su curso. La lista sale de las apps "
                    + "que ya se han espejado alguna vez.") {
                if apps.known.isEmpty {
                    Text("Aún no se ha espejado ningún aviso; la lista aparecerá en cuanto llegue el primero.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(apps.known, id: \.self) { app in
                            Toggle(app, isOn: allowedBinding(app))
                        }
                    }
                }
            }
        }
        .onAppear { apps.refresh() }
        .padding(24)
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

/// Apps conocidas para el filtro de avisos: la unión del registro espejado en disco y lo que ya está
/// vetado. El modelo lee el mismo fichero que escribe `NotificationMirror`, así que la vista no se
/// acopla al servicio (que vive en el controlador del notch).
@Observable
final class NotificationAppsModel {
    static let shared = NotificationAppsModel()

    private(set) var known: [String] = []

    private struct Capture: Decodable { let app: String }

    func refresh() {
        let url = ApplicationSupport.file("notifications.json")
        let stored = (try? Data(contentsOf: url))
            .flatMap { try? JSONDecoder().decode([Capture].self, from: $0) } ?? []
        let blocked = (UserDefaults.standard.string(forKey: "settings.notificationBlockedApps") ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        known = Set(stored.map(\.app)).union(blocked).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }
}

struct WeatherPane: View {
    @AppStorage("settings.weather.city") private var city = ""
    @AppStorage("settings.idleWeatherEnabled") private var idleWeather = true
    private var cities = WeatherCityModel.shared

    var body: some View {
        Form {
            Row("Ciudad",
                footnote: "Escribe y elige de la lista: la elegida se guarda con sus coordenadas "
                    + "exactas, así que las ciudades homónimas no se confunden. Con ciudad vacía no "
                    + "se hace ninguna petición: el módulo queda apagado.") {
                VStack(alignment: .leading, spacing: 6) {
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
                }
                .frame(maxWidth: 320, alignment: .leading)
            }
            Row("Tiempo en la píldora cerrada",
                footnote: "Con la píldora en reposo muestra la temperatura y la descripción. Si el "
                    + "reloj en reposo también está encendido (General), salen los dos juntos.") {
                Toggle("Temperatura en reposo", isOn: $idleWeather)
            }
        }
        .padding(24)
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
            Row("Botones de estadísticas",
                footnote: "Dibuja la aguja y el listado en la cabecera del panel. El reposo del puntero "
                    + "sobre ellos saca su tarjeta —CPU, GPU, temperatura, memoria, volúmenes y red en "
                    + "la aguja; procesos activos y su consumo en el listado— y un clic la deja fijada "
                    + "hasta el clic siguiente.") {
                Toggle("Con el panel abierto", isOn: $statsButton)
            }
            Row("Chip de batería",
                footnote: "Porcentaje al lado de la aguja. Solo aparece si hay batería que leer.") {
                Toggle("Con el panel abierto", isOn: $batteryButton)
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
                .frame(maxWidth: 220)
            }
            Row("Historial de tráfico de red",
                footnote: "Guarda los totales acumulados para poder enseñarlos por período. Aquí está "
                    + "apagado, como en la app observada, y el indicador solo muestra lo del instante.") {
                Toggle("Acumular por día", isOn: $networkHistory)
            }
        }
        .padding(24)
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
            Row("HUD de nivel",
                footnote: "Al cambiar el nivel, la píldora enseña el cromo medido: 380×142 pt durante "
                    + "1,6 s, cola de 504×168 y pliegue. Bloq Mayús mide 408 pt.") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Volumen", isOn: $volumeHUD)
                    Toggle("Brillo", isOn: $brightnessHUD)
                    Toggle("Bloq Mayús", isOn: $capsLockHUD)
                    Toggle("Teclas pulsadas", isOn: $keystrokeHUD)
                        .disabled(true)
                }
            }
            Row("Colores invertidos",
                footnote: "Fondo claro y tinta oscura en el HUD, como el ajuste homónimo observado.") {
                Toggle("Invertir el HUD", isOn: $reverseHUD)
            }
            Row("Ocultar el indicador de macOS",
                footnote: "Se queda con las teclas de volumen, silencio y brillo y aplica el cambio "
                    + "desde NotchBar, sin el OSD de la esquina. Necesita Accesibilidad: si falta, se "
                    + "pide con el diálogo del sistema y el enganche se instala solo al concederla, sin "
                    + "reiniciar. Cada recompilación puede retirarla.") {
                Toggle("Suprimir el OSD nativo", isOn: $suppressOSD)
            }
            Row("Pestañas en la barra del sistema",
                footnote: "Lista separada por comas con el nombre interno de cada pestaña. La app "
                    + "observada traía «clipboard».") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("clipboard", text: $barTabs)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 320)
                    Toggle("Plegar tras un solo botón", isOn: $iconsCollapsed)
                }
            }
            Row("Cafeína",
                footnote: "Mantiene la pantalla despierta con una aserción de energía propia; se "
                    + "comprueba con `pmset -g assertions`. Con plazo elegido, se apaga sola al "
                    + "cumplirse; «Sin límite» la deja encendida hasta que se pulse de nuevo.") {
                HStack(spacing: 12) {
                    Toggle("Activa", isOn: $caffeine)
                    Picker("Duración", selection: $caffeineMinutes) {
                        Text("Sin límite").tag(0)
                        ForEach([5, 10, 15, 30, 45, 60, 90, 120], id: \.self) { minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                    }
                    .frame(width: 160)
                }
            }
            Row("Limpiar pantalla",
                footnote: "Cortina negra a nivel de protector de pantalla durante los segundos "
                    + "elegidos. Se retira sola. Con el bloqueo activo se tragan además las teclas "
                    + "mientras dura la cortina. Si solo quieres fregar el teclado sin pantalla "
                    + "negra, «Bloquear solo el teclado» traga la tecla ese tiempo y la suelta sola "
                    + "(avisa al empezar y al liberar). Necesita Accesibilidad, y sin ella la "
                    + "cortina sale igual pero el teclado sigue vivo.") {
                HStack(spacing: 12) {
                    Stepper(value: $cleanSeconds, in: 3...120, step: 1) {
                        Text("\(cleanSeconds) s").monospacedDigit()
                    }
                    .frame(width: 140)
                    Toggle("Bloquear el teclado", isOn: $cleanLock)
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
            Row("Pestaña del lanzador",
                footnote: "Añade una octava celda con las aplicaciones de /Applications. La rueda "
                    + "radial de la app observada queda fuera del alcance de esta réplica.") {
                Toggle("En la barra del panel", isOn: $launcherTab)
            }
        }
        .padding(24)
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
            Row("Pestaña de agentes",
                footnote: "La barra medida en la app observada tiene siete celdas: esta es la octava y "
                    + "hay que pedirla.") {
                Toggle("En la barra del panel", isOn: $tabVisible)
            }
            Row("Rastrear sesiones de agentes",
                footnote: "Cuenta los archivos de sesión por proveedor y estado. Lee solo metadatos de "
                    + "las carpetas de sesiones, nunca su contenido ni los ficheros de credenciales.") {
                Toggle("Activo", isOn: $activity)
            }
            Row("Permisos en la isla",
                footnote: "Cuando un agente pide autorización, la píldora la presenta con sus botones y "
                    + "responde por el socket. Sin esto, el agente espera a su propio tiempo.") {
                Toggle("Activo", isOn: $approvals)
            }
            Row("Islas de coste por turno",
                footnote: "Al terminar una sesión, isla con lo consumido en el turno.") {
                Toggle("Activo", isOn: $turnCost)
            }
            Row("Ocultar datos personales",
                footnote: "La isla de permiso dice «pide permiso» sin nombrar la herramienta ni el mandato.") {
                Toggle("Activo", isOn: $hidePersonalInfo)
            }
            Row("Enganches de hook",
                footnote: "Montar añade un comando propio por evento en la configuración de cada CLI; "
                    + "quitar solo borra el nuestro y deja intacto lo de otros. Si el fichero no es "
                    + "JSON válido, se aborta sin escribir.") {
                HStack {
                    Button("Montar") { hooks.install() }
                    Button("Quitar") { hooks.uninstall() }
                        .disabled(hooks.isEmpty)
                    Text(hooks.status.isEmpty
                         ? (hooks.isEmpty ? "Sin enganches."
                              : "Enganchado en \(hooks.installed.joined(separator: ", ")).")
                         : hooks.status)
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Row("Cuotas remotas",
                footnote: "Las claves de límite de tokens y umbrales de aviso están registradas con su "
                    + "defecto, pero su motor lee el uso al servicio del proveedor y ese motor está fuera "
                    + "del alcance de esta réplica.") {
                EmptyView()
            }
        }
        .padding(24)
        .onAppear { hooks.refresh() }
    }
}

struct ShortcutsPane: View {
    @AppStorage("settings.hotkey.togglePanel") private var togglePanel = ""
    @AppStorage("settings.hotkey.openSettings") private var openSettings = "⌃⌥,"
    @AppStorage("settings.hotkey.startTimer") private var startTimer = ""

    var body: some View {
        Form {
            Row("Abrir y cerrar la píldora") {
                HotkeyCaptureRow(key: Hotkeys.Name.togglePanel.key, value: $togglePanel)
            }
            Row("Abrir los ajustes") {
                HotkeyCaptureRow(key: Hotkeys.Name.openSettings.key, value: $openSettings)
            }
            Row("Temporizador de 5 minutos") {
                HotkeyCaptureRow(key: Hotkeys.Name.startTimer.key, value: $startTimer)
            }
            Row("Cómo abrir sin atajos",
                footnote: "La píldora se abre con el puntero, con un clic y desde el menú de la barra de estados.") {
                EmptyView()
            }
        }
        .padding(24)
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
                .frame(width: 170, alignment: .leading)
                .foregroundStyle(recording ? Color.secondary : Color.primary)
            Button(recording ? "Cancelar" : "Grabar") {
                if recording {
                    recorder.stop()
                } else {
                    recorder.start(key: key, into: $value)
                }
            }
            Button("Quitar") { value = "" }
                .disabled(value.isEmpty)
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
            ForEach(model.rows, id: \.key) { row in
                Row(row.title, footnote: row.note) {
                    HStack {
                        Text(row.state)
                            .foregroundStyle(row.granted ? Color.green : Color.orange)
                        if !row.granted, let url = row.settingsURL {
                            Link("Abrir Ajustes del Sistema", destination: url)
                        }
                    }
                }
            }
            Button("Revisar de nuevo") { model.refresh() }
        }
        .padding(24)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            model.refresh()
        }
    }
}

struct AboutPane: View {
    @AppStorage("settings.motionProfile") private var profile = "calm"

    var body: some View {
        Form {
            Row("NotchBar",
                footnote: "Réplica de conducta de una barra de notch. Versión \(AppInfo.version) "
                    + "(\(AppInfo.build)). Código y dibujo propios.") {
                Text("Perfil de movimiento: \(profile)")
            }
            Row("Arranque", footnote: "Se registra solo la primera vez que se ejecuta.") {
                Text(LoginItem.statusTitle)
            }
        }
        .padding(24)
    }
}

private extension Binding where Value == Int {
    /// Enlace de doble para los deslizadores, que solo aceptan `Double`.
    var doubled: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) },
                        set: { (value: Double) in wrappedValue = Int(value.rounded()) })
    }
}
