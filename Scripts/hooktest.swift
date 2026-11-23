import Foundation

/// Banco de pruebas del hito H9 sin interfaz: monta el socket, dispara el forwarder que instala el
/// `AgentHookInstaller` y comprueba la ida y la vuelta. Se compila aparte (`swiftc` sobre los dos
/// ficheros de servicio) y **nunca** toca el HOME real: todo vive en el directorio que se le pasa.
///
/// Salida: una línea por comprobación, `HT-OK <etiqueta>` o `HT-FAIL <etiqueta>`; código de salida 1
/// si alguna falla. `Scripts/verify.sh` las traduce a sus aserciones O19 y O21.
@main
enum HookTest {
    static func main() {
        // El banco se re-ejecuta a sí mismo como cliente del enganche, igual que hace la app con su
        // binario: así el forwarder se prueba de verdad y no solo con `sh -n`.
        if let provider = AgentHookForwarder.provider(in: CommandLine.arguments) {
            exit(AgentHookForwarder.run(provider: provider,
                                        payload: FileHandle.standardInput.readDataToEndOfFile(),
                                        directory: HookTest.hookDirectory(of: CommandLine.arguments)))
        }
        let fail = run()
        exit(fail == 0 ? 0 : 1)
    }

    private static func hookDirectory(of arguments: [String]) -> URL {
        guard let index = arguments.firstIndex(of: "--hook-dir"), index + 1 < arguments.count else {
            return AgentHookSocket.containerDirectory()
        }
        return URL(fileURLWithPath: arguments[index + 1])
    }

    private static var failures = 0

    private static func ok(_ label: String) { print("HT-OK \(label)") }
    private static func bad(_ label: String, _ detail: String = "") {
        failures += 1
        print("HT-FAIL \(label)\(detail.isEmpty ? "" : ": \(detail)")")
    }

    private static func check(_ label: String, _ expected: String, _ got: String) {
        if expected == got { ok(label) } else { bad(label, "esperado \(expected), obtenido \(got)") }
    }

    private static func run() -> Int {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notchbar-hooktest-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let claudeDir = home.appendingPathComponent(".claude", isDirectory: true)
        try? FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)

        // Configuración preexistente del agente: un comando de otro proveedor y una clave ajena. Nada
        // de esto se puede perder al montar ni al desmontar.
        let configURL = claudeDir.appendingPathComponent("settings.json")
        let foreign: [String: Any] = [
            "theme": "dark",
            "hooks": ["PreToolUse": [["matcher": "Bash",
                                      "hooks": [["type": "command",
                                                 "command": "/usr/bin/true ajeno"]]]]],
        ]
        write(foreign, to: configURL)

        let installer = AgentHookInstaller(home: home, socketDirectory: support,
                                           binaryPath: CommandLine.arguments[0])
        do { try installer.install() } catch {
            bad("instalador escribe la configuración", "\(error)")
            return failures
        }

        let after = read(configURL) ?? [:]
        check("conserva la clave ajena", "dark", "\(jsonValue(after["theme"]))")
        let hooks = (after["hooks"] as? [String: Any]) ?? [:]
        check("engancha los nueve eventos", "9", "\(hooks.count)")
        let preEntries = entries(hooks["PreToolUse"])
        check("conserva el comando ajeno", "1", "\(preEntries.filter { isForeign($0) }.count)")
        check("mete el nuestro junto al ajeno", "2", "\(preEntries.count)")
        check("se declara instalado", "si", installer.isInstalled(AgentHookInstaller.targets[0]) ? "si" : "no")
        let forwarder = installer.forwarderURL
        check("el forwarder existe", "si", FileManager.default.fileExists(atPath: forwarder.path) ? "si" : "no")

        // El guion tiene que ser sintácticamente válido antes de fiarse de él.
        let syntax = run("/bin/sh", ["-n", forwarder.path])
        check("sintaxis del forwarder", "0", "\(syntax.status)")

        // --- Ida y vuelta por el socket ---
        let socket = AgentHookSocket(directory: support)
        let inbox = Inbox()
        socket.maximumClients = 4
        socket.readTimeout = 4
        socket.replyTimeout = 10
        socket.onEvent = { event, reply in
            inbox.append(event)
            reply(event.isBlocking ? "allow" : nil)
        }
        socket.start()
        let listening = waitUntil(4) { FileManager.default.fileExists(atPath: support.path + "/agent-hook.sock") }
        check("el socket escucha", "si", listening ? "si" : "no")

        // Token inválido: no debe entregar nada.
        let rejected = feed(forwarder: forwarder, wrongToken: "no-es-el-nuestro",
                            payload: #"{"hook_event_name":"PreToolUse","tool_name":"Bash"}"#)
        check("rechaza un token ajeno", "0", "\(inbox.count)")
        check("el rechazado no responde", "", rejected.output.trimmingCharacters(in: .whitespacesAndNewlines))

        // Evento normal: el JSON del agente llega abierto y con la herramienta leída, y el cliente se va
        // cuando el socket cierra, no cuando toca dormir. El `\n` final es el que mete `printf` en el
        // pipe del agente: si se engarza en el `raw`, la línea deja de ser JSON.
        let normalStart = Date()
        _ = feed(forwarder: forwarder,
                 payload: #"{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}"# + "\n")
        check("un evento sin respuesta no retiene al agente", "si",
              Date().timeIntervalSince(normalStart) < 3 ? "si" : "no")
        let normal = inbox.last
        check("llega el PreToolUse", "PreToolUse", normal?.kind.rawValue ?? "")
        check("con su herramienta", "Bash", normal?.tool ?? "")
        check("y el raw del agente", "ls",
              ((normal?.raw["tool_input"] as? [String: Any])?["command"] as? String) ?? "")

        // Evento bloqueante: la respuesta del cromo tiene que volver por la misma conexión.
        let blockedStart = Date()
        let blocked = feed(forwarder: forwarder,
                           payload: #"{"hook_event_name":"PermissionRequest","tool_name":"Bash"}"#)
        check("llega el PermissionRequest", "PermissionRequest", inbox.last?.kind.rawValue ?? "")
        check("la decisión vuelve al agente", "si",
              blocked.output.contains("\"behavior\":\"allow\"") ? "si" : "no")
        check("y vuelve al decides, no al final del dormir", "si",
              Date().timeIntervalSince(blockedStart) < 5 ? "si" : "no")

        socket.stop()

        // --- Desmontar ---
        do { _ = try installer.uninstall() } catch {
            bad("instalador desmonta", "\(error)")
        }
        let cleaned = read(configURL) ?? [:]
        let cleanedHooks = (cleaned["hooks"] as? [String: Any]) ?? [:]
        check("desmontado quita las claves nuestras", "0",
              "\(cleanedHooks.values.flatMap { entries($0) }.filter { isOurs($0, marker: forwarder.path) }.count)")
        check("desmontado deja el comando ajeno", "1",
              "\(cleanedHooks.values.flatMap { entries($0) }.filter { isForeign($0) }.count)")
        check("desmontado conserva la clave ajena", "dark", "\(jsonValue(cleaned["theme"]))")

        try? FileManager.default.removeItem(at: root)
        return failures
    }

    // MARK: - Ayudas

    /// Lista compartida entre la cola del socket y el hilo principal: con candado, porque si no la
    /// lectura sería una carrera aunque el proceso hijo ya haya terminado.
    private final class Inbox {
        private let lock = NSLock()
        private var items: [AgentHookSocket.Event] = []

        func append(_ event: AgentHookSocket.Event) {
            lock.lock(); items.append(event); lock.unlock()
        }

        var count: Int { lock.lock(); defer { lock.unlock() }; return items.count }
        var last: AgentHookSocket.Event? { lock.lock(); defer { lock.unlock() }; return items.last }
    }

    /// Ejecuta el forwarder como lo haría el agente: el JSON por la entrada estándar y la respuesta
    /// por la salida. El token se lee del fichero que escribió el socket y nunca se imprime.
    private static func feed(forwarder: URL, wrongToken: String? = nil, payload: String)
        -> (output: String, status: Int32) {
        let tokenURL = forwarder.deletingLastPathComponent()
            .appendingPathComponent("agent-hook.token")
        let saved = try? String(contentsOf: tokenURL, encoding: .utf8)
        if let wrongToken { try? wrongToken.write(to: tokenURL, atomically: true, encoding: .utf8) }
        let result = run("/bin/sh", [forwarder.path, "claude"], input: payload)
        if let saved { try? saved.write(to: tokenURL, atomically: true, encoding: .utf8) }
        return result
    }

    private static func run(_ launch: String, _ arguments: [String], input: String = "")
        -> (output: String, status: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch)
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        let stdinPipe = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = stdinPipe
        do { try process.run() } catch { return ("\(error)", -1) }
        if let data = input.data(using: .utf8) {
            stdinPipe.fileHandleForWriting.write(data)
        }
        try? stdinPipe.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        _ = err.fileHandleForReading.readDataToEndOfFile()
        return (String(data: data, encoding: .utf8) ?? "", process.terminationStatus)
    }

    private static func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    private static func read(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func write(_ document: [String: Any], to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: document,
                                                    options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: url)
    }

    private static func entries(_ value: Any?) -> [[String: Any]] {
        (value as? [[String: Any]]) ?? []
    }

    private static func isOurs(_ entry: [String: Any], marker: String) -> Bool {
        commands(of: entry).contains { $0.contains(marker) }
    }

    private static func isForeign(_ entry: [String: Any]) -> Bool {
        commands(of: entry).contains { $0.contains("ajeno") }
    }

    private static func commands(of entry: [String: Any]) -> [String] {
        let nested = (entry["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
        return (entry["command"] as? String).map { [$0] + nested } ?? nested
    }

    private static func jsonValue(_ value: Any?) -> String {
        (value as? String) ?? "\(value ?? "nil")"
    }
}
