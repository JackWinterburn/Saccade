import FormeModel
import Foundation
import Network

/// Answers AI apps on this computer, and nobody else: it can't be reached from the network, and wants its key every time.
@MainActor
final class AssistantServer {
    enum State: Equatable { case off, starting, on(port: UInt16), failed(String) }

    private(set) var state = State.off { didSet { if state != oldValue { onChange(state) } } }
    var onChange: (State) -> Void = { _ in }
    private let key: String
    private let answers: AssistantProtocol
    private var listener: NWListener?
    /// What each app that has introduced itself is called.
    private var names: [String: String] = [:]

    init(key: String, tools: @escaping (_ by: String) -> LibraryTools) {
        self.key = key
        answers = AssistantProtocol(tools: tools)
    }

    /// - Parameter port: 0 for any that's free.
    func start(port: UInt16) {
        stop()
        state = .starting
        let options = NWParameters.tcp
        options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        options.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: options)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self, weak listener] new in
                MainActor.assumeIsolated {
                    guard let self, let listener, listener === self.listener else { return }
                    switch new {
                    case .ready: self.state = .on(port: listener.port?.rawValue ?? port)
                    case .failed(let error), .waiting(let error):
                        listener.cancel()
                        self.listener = nil
                        self.state = .failed(error == .posix(.EADDRINUSE) ? "Another app is using port \(port)." : error.localizedDescription)
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated {
                    guard let self else { return connection.cancel() }
                    connection.start(queue: .main)
                    let giveUp = Task { try? await Task.sleep(for: .seconds(30)); if !Task.isCancelled { connection.cancel() } }
                    self.receive(HTTPRequest.Reader(), on: connection, giveUp)
                }
            }
            listener.start(queue: .main)
        } catch { state = .failed(error.localizedDescription) }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        state = .off
    }

    private func receive(_ reader: HTTPRequest.Reader, on connection: NWConnection, _ giveUp: Task<Void, Never>) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isDone, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                var reader = reader
                switch reader.take(data ?? Data()) {
                case .more:
                    guard !isDone, error == nil else { giveUp.cancel(); return connection.cancel() }
                    self.receive(reader, on: connection, giveUp)
                case .bad(let status):
                    giveUp.cancel()
                    self.send(HTTPReply(status: status), on: connection)
                case .done(let request):
                    giveUp.cancel()
                    Task { self.send(await self.reply(to: request), on: connection) }
                }
            }
        }
    }

    private func send(_ reply: HTTPReply, on connection: NWConnection) {
        connection.send(content: reply.data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    func reply(to request: HTTPRequest) async -> HTTPReply {
        // A web page can send requests here too. A browser says which page is asking, and which name it looked up to get here.
        guard request["origin"] == nil, let host = request["host"], ["127.0.0.1", "localhost"].contains(host.split(separator: ":").first.map(String.init) ?? "") else { return HTTPReply(status: 403) }
        guard isKey(request["authorization"]) else { return HTTPReply(status: 401, headers: ["WWW-Authenticate": "Bearer"]) }
        guard request.path == "/mcp" else { return HTTPReply(status: 404) }
        // There's nothing to say that hasn't been asked for, so there's no stream to open.
        guard request.method == "POST" else { return HTTPReply(status: request.method == "DELETE" ? 200 : 405, headers: ["Allow": "POST"]) }
        var headers: [String: String] = [:]
        if let message = try? JSONDecoder().decode(JSONValue.self, from: request.body).object, message["method"]?.string == "initialize" {
            let session = UUID().uuidString, info = message["params"]?.object?["clientInfo"]?.object
            if names.count > 200 { names = [:] }
            names[session] = Self.name(info?["title"]?.string ?? info?["name"]?.string)
            headers["Mcp-Session-Id"] = session
        }
        let name = request["mcp-session-id"].flatMap { names[$0] } ?? "An AI app"
        guard let answer = await answers.answer(request.body, by: name), let body = try? JSONEncoder().encode(answer) else { return HTTPReply(status: 202) }
        headers["Content-Type"] = "application/json"
        return HTTPReply(status: 200, headers: headers, body: body)
    }

    /// It's shown to people, so it's kept to something short.
    private static func name(_ name: String?) -> String {
        let name = (name ?? "").components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces).prefix(40)
        return name.isEmpty ? "An AI app" : name == "claude-code" ? "Claude Code" : String(name)
    }

    /// Takes as long whatever is wrong with it, so that it can't be guessed a letter at a time.
    private func isKey(_ header: String?) -> Bool {
        let given = Array((header ?? "").utf8), right = Array("Bearer \(key)".utf8)
        guard given.count == right.count else { return false }
        return zip(given, right).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

struct HTTPRequest {
    var method = "", path = ""
    /// Names in lower case.
    var headers: [String: String] = [:]
    var body = Data()
    subscript(name: String) -> String? { headers[name] }

    /// Puts a request together from the pieces it arrives in.
    struct Reader {
        enum Result { case more, done(HTTPRequest), bad(Int) }
        static let most = 8_000_000
        private var data = Data()
        private var request: HTTPRequest?
        private var length = 0

        mutating func take(_ piece: Data) -> Result {
            data.append(piece)
            if request == nil {
                guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > 65536 ? .bad(431) : .more }
                guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .bad(400) }
                var lines = head.components(separatedBy: "\r\n")
                let first = lines.removeFirst().split(separator: " ")
                guard first.count == 3 else { return .bad(400) }
                var request = HTTPRequest(method: String(first[0]), path: String(first[1].prefix { $0 != "?" }))
                for line in lines {
                    guard let colon = line.firstIndex(of: ":") else { return .bad(400) }
                    request.headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                guard request["transfer-encoding"] == nil else { return .bad(411) }
                let length = request["content-length"].map { Int($0) ?? -1 } ?? 0
                guard length >= 0 else { return .bad(400) }
                guard length <= Self.most else { return .bad(413) }
                self.length = length
                self.request = request
                data = Data(data[end.upperBound...])
            }
            guard var request, data.count >= length else { return .more }
            request.body = data.prefix(length)
            return .done(request)
        }
    }
}

struct HTTPReply {
    var status: Int
    var headers: [String: String] = [:]
    var body = Data()

    private var reason: String {
        switch status {
        case 200: "OK"
        case 202: "Accepted"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 431: "Request Header Fields Too Large"
        default: "Bad Request"
        }
    }

    var data: Data {
        let lines = ["HTTP/1.1 \(status) \(reason)", "Content-Length: \(body.count)", "Connection: close", "Cache-Control: no-store"] + headers.map { "\($0): \($1)" }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
    }
}
