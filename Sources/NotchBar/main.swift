import AppKit

// Modo cliente del enganche: `NotchBar --hook-forward claude` recibe por la entrada estándar el JSON que
// pipea el agente y escribe en la salida lo que responda la píldora. Se resuelve **antes** de montar la
// aplicación: esto lo invoca un hook, no es una segunda instancia con ventana.
if let provider = AgentHookForwarder.provider(in: CommandLine.arguments) {
    exit(AgentHookForwarder.run(provider: provider,
                                payload: FileHandle.standardInput.readDataToEndOfFile()))
}

let app = NSApplication.shared

// Modo cortina: `NotchBar --clean-screen 5` pinta el negro de limpiar pantalla durante N segundos y
// sale. La verificación lo usa para medir la ventana sin dejar rastro en la sesión.
if let index = CommandLine.arguments.firstIndex(of: "--clean-screen") {
    let raw = CommandLine.arguments.dropFirst(index + 1).first ?? ""
    let seconds = max(1, Double(raw) ?? 10)
    CleanScreenOverlay.shared.show(seconds: seconds)
    let frames = NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" }
        .joined(separator: ",")
    print("cortina: \(NSScreen.screens.count) pantallas (\(frames)) durante \(Int(seconds)) s")
    app.setActivationPolicy(.accessory)
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.3) {
        CleanScreenOverlay.shared.hide()
        print("cortina retirada")
        exit(0)
    }
    app.run()
}

// Modo de sondeo: `NotchBar --stats-probe` imprime un retrato de estadísticas y sale. Sirve para
// verificar el servicio sin tener que leer el Canvas (obligación O3: no hay controles AX que consultar).
if CommandLine.arguments.contains("--stats-probe") {
    let snapshot = SystemStatsService.oneShot()
    let (meters, processes) = snapshot.rows()
    for row in meters {
        print("\(row.label): \(row.value)" + (row.detail.map { "  (\($0))" } ?? "")
            + (row.fraction.map { String(format: "  [%.0f %%]", $0 * 100) } ?? ""))
    }
    print("Más activos:")
    for row in processes { print("  \(row.label) \(row.value)") }
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
