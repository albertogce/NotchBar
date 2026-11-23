import Foundation
import Security

/// Servidor de socket UNIX por el que los agentes (Claude Code, Codex y compañía) avisan de lo que
/// están haciendo. La app observada declara `AgentHookSocket` con `init(path:readTimeout:tokenPath:)`,
/// `start()`/`stop()`, `containerDirectory()`, `newToken()`, `writeToken(_:to:)`,
/// `isAuthorized(_:token:)` y los campos `listenFD`, `acceptSource`, `clients[Int32:Client]`,
/// `readTimeout`, `replyTimeout`, `maximumClients`, `maxPayloadBytes`, `onEvent` y `onEventAbandoned`
/// (símbolos en `evidence/`): es un servidor de flujo con token, no TCP. Aquí está escrito desde cero.
///
/// El cliente es un `/bin/sh` mínimo que manda una línea JSON con `provider`, `event`, `pid`, `token`
/// y el `raw` que el agente pipeó. Los eventos que piden decisión (`PermissionRequest` y
/// `PreToolUseApproval`) dejan la conexión abierta hasta que `onEvent` contesta.
final class AgentHookSocket {
    /// Evento ya validado y decodificado.
    struct Event: Equatable {
        enum Kind: String {
            case sessionStart = "SessionStart"
            case userPromptSubmit = "UserPromptSubmit"
            case preToolUse = "PreToolUse"
            case postToolUse = "PostToolUse"
            case notification = "Notification"
            case stop = "Stop"
            case sessionEnd = "SessionEnd"
            case permissionRequest = "PermissionRequest"
            case preToolUseApproval = "PreToolUseApproval"
        }

        let provider: String
        let kind: Kind
        let pid: Int
        /// El JSON que el agente pasó por la entrada estándar del forwarder, ya abierto.
        let raw: [String: Any]
        /// Herramienta pedida, si el evento la trae.
        let tool: String?
        /// Texto libre del evento (mensaje de aviso, última respuesta…).
        let message: String?

        /// Eventos que dejan la conexión a la espera de una respuesta.
        var isBlocking: Bool { kind == .permissionRequest || kind == .preToolUseApproval }

        /// `Equatable` escrito a mano: `[String: Any]` no lo es.
        static func == (lhs: Event, rhs: Event) -> Bool {
            lhs.provider == rhs.provider && lhs.kind == rhs.kind && lhs.pid == rhs.pid
                && lhs.tool == rhs.tool && lhs.message == rhs.message
        }
    }

    enum Failure: Error, CustomStringConvertible {
        case pathTooLong(URL)
        case staleListenerPresent(URL)
        case socketSystem(Int32)
        case bind(Int32)
        case listen(Int32)

        var description: String {
            switch self {
            case .pathTooLong(let url): return "la ruta del socket no cabe en sockaddr_un: \(url.path)"
            case .staleListenerPresent(let url): return "hay otro agente escuchando en \(url.path)"
            case .socketSystem(let e): return "socket() falló (errno \(e))"
            case .bind(let e): return "bind() falló (errno \(e))"
            case .listen(let e): return "listen() falló (errno \(e))"
            }
        }
    }

    let socketURL: URL
    let tokenURL: URL
    private(set) var token: String?

    /// Tiempo que se tolera una conexión que no termina su línea.
    var readTimeout: TimeInterval = 5
    /// Tiempo que se espera la decisión del usuario antes de dar el evento por abandonado.
    var replyTimeout: TimeInterval = 25
    var maximumClients = 8
    var maxPayloadBytes = 1_048_576

    /// `reply` solo se usa en eventos bloqueantes; contestar `nil` es dejar que el agente siga su vía.
    var onEvent: ((_ event: Event, _ reply: @escaping (String?) -> Void) -> Void)?
    /// Se avisa cuando un evento bloqueante caduca sin decisión.
    var onAbandon: ((Event) -> Void)?

    private let queue = DispatchQueue(label: "dev.notchbar.agent-hook")
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int32: Client] = [:]

    private final class Client {
        let fd: Int32
        var input = Data()
        var source: DispatchSourceRead?
        var timeout: DispatchWorkItem?
        var replied = false
        init(fd: Int32) { self.fd = fd }
    }

    init(directory: URL) {
        socketURL = directory.appendingPathComponent("agent-hook.sock")
        tokenURL = directory.appendingPathComponent("agent-hook.token")
    }

    /// Ruta en la que la app observada crea el socket: `~/Library/Application Support/<App>` [INF por
    /// evidencia de disco: `…/Application Support/Notchy/agent-hook.sock` (`srw-------`)].
    static func containerDirectory() -> URL {
        ApplicationSupport.root
    }

    func start() {
        queue.async { [weak self] in self?.startLocked() }
    }

    func stop() {
        queue.async { [weak self] in self?.stopLocked() }
    }

    private func startLocked() {
        guard listenFD < 0 else { return }
        let directory = socketURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        token = Self.ensureToken(at: tokenURL)
        guard token != nil else {
            NSLog("%@", "[NotchBar] hook de agentes: sin token, no se escucha")
            return
        }
        if Self.hasListener(at: socketURL) {
            NSLog("%@", "[NotchBar] hook de agentes: \(Failure.staleListenerPresent(socketURL))")
            return
        }
        unlink(socketURL.path)
        guard socketURL.path.utf8.count < MemoryLayout<sockaddr_un>.size - 2 else {
            NSLog("%@", "[NotchBar] hook de agentes: \(Failure.pathTooLong(socketURL))")
            return
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            NSLog("%@", "[NotchBar] hook de agentes: \(Failure.socketSystem(errno))")
            return
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        guard let address = Self.address(for: socketURL) else { close(fd); return }
        let bound = withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            NSLog("%@", "[NotchBar] hook de agentes: \(Failure.bind(errno))")
            close(fd)
            return
        }
        chmod(socketURL.path, 0o600)
        guard listen(fd, 8) == 0 else {
            NSLog("%@", "[NotchBar] hook de agentes: \(Failure.listen(errno))")
            close(fd)
            unlink(socketURL.path)
            return
        }
        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptClients() }
        source.setCancelHandler { close(fd) }
        source.resume()
        acceptSource = source
        NSLog("%@", "[NotchBar] hook de agentes: escuchando en \(socketURL.path)")
    }

    private func stopLocked() {
        for client in clients.values {
            client.source?.cancel()
            client.timeout?.cancel()
            close(client.fd)
        }
        clients.removeAll()
        acceptSource?.cancel()
        acceptSource = nil
        listenFD = -1
        unlink(socketURL.path)
    }

    private func acceptClients() {
        while clients.count < maximumClients {
            let fd = accept(listenFD, nil, nil)
            guard fd >= 0 else {
                if errno != EAGAIN && errno != EWOULDBLOCK {
                    NSLog("%@", "[NotchBar] hook de agentes: accept() falló (errno \(errno))")
                }
                break
            }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            let client = Client(fd: fd)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.readFrom(client) }
            source.setCancelHandler { close(fd) }
            client.source = source
            clients[fd] = client
            let work = DispatchWorkItem { [weak self] in self?.drop(client, reason: "sin línea completa") }
            client.timeout = work
            queue.asyncAfter(deadline: .now() + readTimeout, execute: work)
            source.resume()
        }
    }

    private func readFrom(_ client: Client) {
        var buffer = [UInt8](repeating: 0, count: 8192)
        let got = buffer.withUnsafeMutableBytes { read(client.fd, $0.baseAddress, $0.count) }
        if got <= 0 {
            drop(client, reason: got == 0 ? "cliente cerró" : "lectura interrumpida")
            return
        }
        client.input.append(contentsOf: buffer[0..<got])
        guard client.input.count <= maxPayloadBytes else {
            drop(client, reason: "payload demasiado grande")
            return
        }
        guard let newline = client.input.firstIndex(of: 0x0A) else { return }
        let line = client.input.subdata(in: client.input.startIndex..<newline)
        client.input = client.input.subdata(in: newline..<client.input.endIndex)
        handle(client, payload: line)
    }

    private func handle(_ client: Client, payload: Data) {
        client.timeout?.cancel()
        client.timeout = nil
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let sent = object["token"] as? String, sent == token else {
            NSLog("%@", "[NotchBar] hook de agentes: mensaje con token ausente o inválido, descartado")
            drop(client, reason: "token inválido")
            return
        }
        guard let name = object["event"] as? String, let kind = Event.Kind(rawValue: name),
              let provider = object["provider"] as? String else {
            drop(client, reason: "evento no reconocido")
            return
        }
        let raw = (object["raw"] as? [String: Any]) ?? [:]
        let event = Event(provider: provider, kind: kind,
                          pid: (object["pid"] as? Int) ?? 0, raw: raw,
                          tool: Self.toolName(in: raw), message: Self.message(in: raw))
        if event.isBlocking {
            let reply: (String?) -> Void = { [weak self] outcome in
                self?.queue.async { [weak self] in
                    self?.send(client, outcome: outcome)
                    self?.drop(client, reason: "respondido", quietly: true)
                }
            }
            let work = DispatchWorkItem { [weak self] in
                guard let self, !client.replied else { return }
                self.onAbandon?(event)
                self.drop(client, reason: "sin decisión dentro del plazo")
            }
            client.timeout = work
            queue.asyncAfter(deadline: .now() + replyTimeout, execute: work)
            onEvent?(event, reply)
        } else {
            onEvent?(event, { _ in })
            drop(client, reason: "evento sin respuesta", quietly: true)
        }
    }

    /// Formato de respuesta del `PermissionRequest` de Claude Code, que es público: la decisión vive en
    /// `hookSpecificOutput.decision.behavior` (clave `hookSpecificOutput` también observada en el
    /// binario de la app de referencia).
    private func send(_ client: Client, outcome: String?) {
        client.replied = true
        guard let outcome else { return }
        let output: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": ["behavior": outcome],
            ],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: output) else { return }
        var mutable = data
        mutable.append(0x0A)
        _ = mutable.withUnsafeBytes { write(client.fd, $0.baseAddress, $0.count) }
    }

    private func drop(_ client: Client, reason: String, quietly: Bool = false) {
        client.timeout?.cancel()
        client.source?.cancel()
        clients.removeValue(forKey: client.fd)
        if !quietly { NSLog("%@", "[NotchBar] hook de agentes: conexión cerrada (\(reason))") }
    }

    private static func toolName(in raw: [String: Any]) -> String? {
        if let name = raw["tool_name"] as? String { return name }
        if let name = raw["toolName"] as? String { return name }
        return nil
    }

    private static func message(in raw: [String: Any]) -> String? {
        for key in ["message", "prompt", "last_assistant_message", "text"] {
            if let value = raw[key] as? String, !value.isEmpty { return value }
        }
        if let input = raw["tool_input"] as? [String: Any] {
            for key in ["command", "description", "prompt", "filePath"] {
                if let value = input[key] as? String, !value.isEmpty { return value }
            }
        }
        return nil
    }

    /// El token se genera una vez y se comparte con el forwarder por el fichero de modo 0600.
    private static func ensureToken(at url: URL) -> String? {
        let saved = ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !saved.isEmpty { return saved }
        let generated = newToken()
        return writeToken(generated, to: url) ? generated : nil
    }

    static func newToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    static func writeToken(_ value: String, to url: URL) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            chmod(url.path, 0o600)
            return true
        } catch {
            NSLog("%@", "[NotchBar] hook de agentes: no se pudo escribir el token (\(error))")
            return false
        }
    }

    static func isAuthorized(_ sent: String?, token: String?) -> Bool {
        guard let sent, let token else { return false }
        return sent == token
    }

    /// `sockaddr_un` con la ruta copiada dentro. `sun_path` es una tupla de `Int8`, así que se rellena
    /// por rebote de memoria en vez de `strcpy` sobre punteros crudos. Lo usa también el forwarder.
    static func address(for url: URL) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(url.path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: Int8.self, capacity: bytes.count) { target in
                bytes.withUnsafeBufferPointer { source in
                    _ = memcpy(target, source.baseAddress, bytes.count)
                }
            }
        }
        return address
    }

    /// Comprueba si el fichero del socket tiene alguien detrás antes de apropiárselo.
    private static func hasListener(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard let address = address(for: url) else { return false }
        let connected = withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        // Conectado: alguien escucha de verdad. Cerramos sin enviar nada.
        return connected == 0
    }
}
