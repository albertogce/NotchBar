import Foundation

/// Escribe y quita los enganches de hook en la configuración de cada agente. La app observada declara
/// `AgentHookInstaller` con las rutas del binario (`evidence/aiusage-hook-strings.txt` saca
/// `.claude/settings.json` y `.codex/hooks.json`), así que el objetivo es el mismo; el guion del
/// forwarder, la forma del comando y el marcador son propios.
///
/// Todo se hace **sumando o quitando nuestras entradas**: si el fichero ya existe y no se puede leer
/// como JSON, se aborta sin tocarlo, y al desmontar se conserva cualquier comando de otro proveedor.
final class AgentHookInstaller {
    /// Un agente con su fichero de configuración y los eventos a los que se engancha. Los nombres son
    /// los del protocolo público de cada CLI (los mismos que trae el JSON por la entrada estándar).
    struct Target {
        var id: String
        var directory: String
        var file: String
        var events: [String]
    }

    static let targets: [Target] = [
        Target(id: "claude", directory: ".claude", file: "settings.json",
               events: ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                        "Notification", "PermissionRequest", "PreToolUseApproval", "Stop",
                        "SessionEnd"]),
        Target(id: "codex", directory: ".codex", file: "hooks.json",
               events: ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                        "Notification", "PermissionRequest", "Stop", "SessionEnd"]),
    ]

    /// Carpeta donde vive el usuario. Es parámetro y no `Environment.homeDirectory` para que la
    /// verificación pueda montar y desmontar en un HOME de prueba sin escribir nunca en el real.
    private let home: URL
    private let socketDirectory: URL
    /// Binario que hace de cliente del socket. Es parámetro porque el banco de pruebas no vive dentro
    /// de un `.app`.
    private let binaryPath: String

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         socketDirectory: URL = AgentHookSocket.containerDirectory(),
         binaryPath: String = Bundle.main.executablePath ?? "") {
        self.home = home
        self.socketDirectory = socketDirectory
        self.binaryPath = binaryPath
    }

    /// El forwarder se guarda junto al socket: el comando del hook solo tiene que invocar una ruta.
    var forwarderURL: URL { socketDirectory.appendingPathComponent("agent-hook.sh") }

    /// `true` si el fichero de configuración de ese agente ya tiene nuestras entradas.
    func isInstalled(_ target: Target) -> Bool {
        guard let document = read(configURL(for: target)) else { return false }
        guard let hooks = document["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { value in
            entries(value).contains { command(of: $0).contains(marker) }
        }
    }

    var installedTargets: [Target] { Self.targets.filter(isInstalled) }

    func configURL(for target: Target) -> URL {
        home.appendingPathComponent(target.directory).appendingPathComponent(target.file)
    }

    /// Instala en todos los objetivos. Devuelve los ids tocados; un directorio de agente que no
    /// existe **se crea**, que es lo que hace instalar un hook en una CLI recién puesta.
    @discardableResult
    func install() throws -> [String] {
        guard !binaryPath.isEmpty else { throw Failure.missingBinary }
        try writeForwarder()
        var touched: [String] = []
        for target in Self.targets {
            let url = configURL(for: target)
            var document = try readOrEmpty(url)
            var hooks = (document["hooks"] as? [String: Any]) ?? [:]
            for event in target.events {
                var list = entries(hooks[event])
                list.removeAll { command(of: $0).contains(marker) }
                list.append(entry(for: target, provider: target.id))
                hooks[event] = list
            }
            document["hooks"] = hooks
            try write(document, to: url)
            touched.append(target.id)
        }
        NSLog("%@", "[NotchBar] hook de agentes: instalado en \(touched.joined(separator: ", "))")
        return touched
    }

    /// Quita solo nuestras entradas y deja el resto del fichero tal cual.
    @discardableResult
    func uninstall() throws -> [String] {
        var touched: [String] = []
        for target in Self.targets {
            let url = configURL(for: target)
            guard var document = read(url) else { continue }
            guard var hooks = document["hooks"] as? [String: Any] else { continue }
            var changed = false
            for (event, value) in hooks {
                let list = entries(value).filter { !command(of: $0).contains(marker) }
                if list.count != entries(value).count { changed = true }
                hooks[event] = list
            }
            guard changed else { continue }
            document["hooks"] = hooks
            try write(document, to: url)
            touched.append(target.id)
        }
        NSLog("%@", "[NotchBar] hook de agentes: retirado de \(touched.joined(separator: ", "))")
        return touched
    }

    // MARK: - Piezas

    /// Marcador que identifica nuestras entradas: la ruta del forwarder. Vale para montar y desmontar
    /// sin tocar lo que puso otro.
    private var marker: String { forwarderURL.path }

    /// Cadena de eventos del protocolo público, que es lo que hay que declarar en cada clave.
    private func entry(for target: Target, provider: String) -> [String: Any] {
        ["matcher": "",
         "hooks": [["type": "command",
                    "command": "/bin/sh \(quote(forwarderURL.path)) \(provider)",
                    "timeout": 60]]]
    }

    /// Comilla simple para el `/bin/sh`: las rutas de esta máquina llevan espacios.
    private func quote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Guion propio: suelta en la entrada estándar el JSON que le pasa el agente y ejecuta al cliente del
    /// binario. No se resuelve con `nc` porque el de macOS se va en cuanto ve EOF en la entrada — medido:
    /// la respuesta posterior se pierde — y con la entrada abierta se queda aunque el servidor ya haya
    /// cerrado. Quién espera y quién corta lo sabe el socket, así que lo hace `AgentHookForwarder`.
    private var forwarderScript: String {
        """
        #!/bin/sh
        # NotchBar: pasa el evento del agente a la píldora y devuelve lo que esta responda.
        directory=$(dirname "$0")
        exec \(quote(binaryPath)) --hook-forward "$1" --hook-dir "$directory"
        """
    }

    private func writeForwarder() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: socketDirectory, withIntermediateDirectories: true)
        try forwarderScript.write(to: forwarderURL, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: forwarderURL.path)
    }

    private func read(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Si no existe, se parte de un documento vacío. Si existe y no es JSON válido se aborta: mejor
    /// no escribir que cargarse la configuración de un agente.
    private func readOrEmpty(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        guard let document = read(url) else {
            throw Failure.unreadableConfig(url)
        }
        return document
    }

    private func entries(_ value: Any?) -> [[String: Any]] {
        (value as? [[String: Any]]) ?? []
    }

    private func command(of entry: [String: Any]) -> String {
        let own = (entry["command"] as? String) ?? ""
        let nested = (entry["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
        return ([own] + nested).joined(separator: " ")
    }

    private func write(_ document: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: document,
                                              options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    enum Failure: Error, CustomStringConvertible {
        case unreadableConfig(URL)
        case missingBinary

        var description: String {
            switch self {
            case .unreadableConfig(let url):
                return "\(url.path) no es JSON: no se escribe encima para no perder su contenido"
            case .missingBinary:
                return "no se conoce la ruta del binario: sin cliente del socket el enganche no sirve"
            }
        }
    }
}
