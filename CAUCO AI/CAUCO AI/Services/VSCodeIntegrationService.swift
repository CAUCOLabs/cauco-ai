import Foundation
import Network
import Combine
import AppKit
import os

struct VSCodeContext: Codable, Equatable {
    let workspaceName: String
    let workspaceRoot: String
    let filePath: String?
    let language: String?
    let selection: String
    let document: String

    var chatAttachment: ChatAttachment {
        let selected = !selection.isEmpty
        let source = selected ? selection : document
        let path = filePath ?? "(untitled)"
        let languageName = language ?? "unknown"
        let content = "[Path: \(path)]\n[Language: \(languageName)]\n[Selection: \(selected ? "yes" : "no")]\n\(source)"
        return ChatAttachment(id: UUID(), filename: path, contentType: "com.cauco.vscode.editor-context", content: content, archivePath: path)
    }
}

@MainActor
final class VSCodeIntegrationService: ObservableObject {
    private let sendLogger = Logger(subsystem: "com.cauco.ai", category: "EditorSend")
    @Published private(set) var status = "Disconnected"
    @Published private(set) var pairingCode = ""
    @Published private(set) var port: UInt16?
    @Published private(set) var context: VSCodeContext?

    private let maxMessageBytes = 1_000_000
    private var listener: NWListener?
    private var connection: NWConnection?
    private var token = ""
    private var receiveBuffer = Data()
    private var automaticPairingRequested = false
    private var authenticatedConnection: NWConnection?
    private var pendingRequest: (id: UUID, continuation: CheckedContinuation<VSCodeContext, Error>, task: Task<Void, Never>)?
    private var connectionGeneration = UUID()
    private let requestTimeout: Duration = .seconds(8)

    func start() {
        guard listener == nil else { return }
        token = Self.randomToken()
        receiveBuffer = Data()
        pairingCode = "127.0.0.1:\(port ?? 0) \(token)"
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
            let listener = try NWListener(using: parameters, on: .any)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    if case .ready = state, let portValue = listener.port {
                        self.port = portValue.rawValue
                        self.pairingCode = "127.0.0.1:\(portValue.rawValue) \(self.token)"
                        self.status = "Waiting for VS Code pairing"
                        if self.automaticPairingRequested {
                            self.automaticPairingRequested = false
                            self.openVSCodePairing()
                        }
                    }
                    if case .failed(let error) = state { self.status = "Listener failed: \(error.localizedDescription)"; self.stop() }
                }
            }
            self.listener = listener
            listener.start(queue: .main)
            status = "Starting listener…"
            listener.port.map { portValue in
                port = portValue.rawValue
                pairingCode = "127.0.0.1:\(portValue.rawValue) \(token)"
                status = "Waiting for VS Code pairing"
            }
        } catch { status = "Unable to start: \(error.localizedDescription)" }
    }

    func stop() {
        finishPending(.failure(VSCodeIntegrationError.disconnected))
        connectionGeneration = UUID()
        connection?.cancel(); connection = nil
        authenticatedConnection = nil
        listener?.cancel(); listener = nil
        port = nil; pairingCode = ""; context = nil; token = ""; receiveBuffer = Data(); automaticPairingRequested = false; status = "Disconnected"
    }

    func connectAutomatically() {
        if listener == nil {
            automaticPairingRequested = true
            start()
            return
        }
        openVSCodePairing()
    }

    private func openVSCodePairing() {
        guard let port else { status = "Listener is still starting…"; return }
        var components = URLComponents()
        components.scheme = "vscode"
        components.host = "undefined_publisher.cauco-local-context"
        components.path = "/connect"
        components.queryItems = [URLQueryItem(name: "endpoint", value: "127.0.0.1:\(port)"), URLQueryItem(name: "token", value: token)]
        guard let url = components.url, NSWorkspace.shared.open(url) else {
            status = "Unable to open VS Code for pairing"
            return
        }
        status = "Opening VS Code for pairing…"
    }

    func requestContext() {
        guard authenticatedConnection != nil else { status = "VS Code is not connected"; return }
        let id = UUID()
        send(["type": "context_request", "requestId": id.uuidString]) { [weak self] error in
            guard let self else { return }
            if let error { self.status = "Unable to request VS Code context: \(error.localizedDescription)" }
        }
        status = "Requesting editor context…"
    }

    func requestFreshContext() async throws -> VSCodeContext {
        sendLogger.info("requestFreshContext auth=\(self.authenticatedConnection != nil, privacy: .public)")
        guard authenticatedConnection != nil else { throw VSCodeIntegrationError.disconnected }
        return try await withCheckedThrowingContinuation { continuation in
            finishPending(.failure(VSCodeIntegrationError.superseded))
            let id = UUID()
            sendLogger.info("requestFreshContext requestId=\(id.uuidString, privacy: .public) sent")
            let task = Task { [weak self] in
                do { try await Task.sleep(for: self?.requestTimeout ?? .seconds(8)) }
                catch { return }
                guard !Task.isCancelled else { return }
                self?.finishPending(.failure(VSCodeIntegrationError.timedOut))
            }
            pendingRequest = (id, continuation, task)
            send(["type": "context_request", "requestId": id.uuidString]) { [weak self] error in
                guard let self, let error else { return }
                self.finishPending(.failure(VSCodeIntegrationError.sendFailed(error.localizedDescription)))
            }
        }
    }

    private func accept(_ candidate: NWConnection) {
        if let existing = connection {
            finishPending(.failure(VSCodeIntegrationError.disconnected))
            existing.cancel()
            connection = nil
            authenticatedConnection = nil
        }
        connection = candidate
        authenticatedConnection = nil
        let generation = UUID(); connectionGeneration = generation
        candidate.stateUpdateHandler = { [weak self, weak candidate] state in
            Task { @MainActor in
                guard let self, self.connectionGeneration == generation, self.connection === candidate else { return }
                if case .ready = state {
                    self.status = "Validating VS Code connection…"
                    self.send(["type": "context_request", "requestId": UUID().uuidString])
                    self.receive(on: candidate!)
                }
                if case .failed = state { self.failConnection(candidate!, error: .disconnected) }
            }
        }
        candidate.start(queue: .main)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: maxMessageBytes) { [weak self, weak connection] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                if let data {
                    self.receiveBuffer.append(data)
                    guard self.receiveBuffer.count <= self.maxMessageBytes else {
                        self.status = "VS Code message exceeded the 1 MB limit"; connection.cancel(); self.connection = nil; return
                    }
                    while let newline = self.receiveBuffer.firstIndex(of: 10) {
                        let frame = self.receiveBuffer.prefix(upTo: newline)
                        self.receiveBuffer.removeSubrange(...newline)
                        guard !frame.isEmpty, let message = try? JSONDecoder().decode(IncomingMessage.self, from: frame) else {
                            self.status = "Invalid VS Code pairing message"; connection.cancel(); self.connection = nil; return
                        }
                        guard message.token == self.token else {
                            self.failConnection(connection, error: .unauthorized); return
                        }
                        self.sendLogger.info("received type=\(message.type, privacy: .public) requestId=\(message.requestId ?? "(none)", privacy: .public)")
                        if self.authenticatedConnection == nil {
                            self.authenticatedConnection = connection
                            self.status = "VS Code connected"
                        }
                        if message.type == "context", let context = message.context {
                            self.context = context
                            self.status = "VS Code connected"
                            if let requestID = message.requestId, let id = UUID(uuidString: requestID), self.pendingRequest?.id == id {
                                self.sendLogger.info("requestFreshContext requestId=\(id.uuidString, privacy: .public) received and matched")
                                self.finishPending(.success(context))
                            }
                        }
                    }
                }
                if !isComplete, error == nil { self.receive(on: connection) } else if self.connection === connection { self.failConnection(connection, error: .disconnected) }
            }
        }
    }

    private func send(_ payload: [String: String], completion: @escaping (Error?) -> Void = { _ in }) {
        guard let connection = authenticatedConnection ?? self.connection,
              let data = try? JSONSerialization.data(withJSONObject: payload), data.count <= maxMessageBytes else {
            completion(VSCodeIntegrationError.disconnected); return
        }
        connection.send(content: data + Data([10]), completion: .contentProcessed { result in
            Task { @MainActor in
                self.sendLogger.info("send completed result=\(String(describing: result), privacy: .public)")
                completion(result)
            }
        })
    }

    private func finishPending(_ result: Result<VSCodeContext, Error>) {
        guard let pending = pendingRequest else { return }
        let outcome = switch result { case .success: "success"; case .failure: "failure" }
        sendLogger.info("pending continuation finished outcome=\(outcome, privacy: .public)")
        pendingRequest = nil; pending.task.cancel()
        switch result { case .success(let value): pending.continuation.resume(returning: value); case .failure(let error): pending.continuation.resume(throwing: error) }
    }

    private func failConnection(_ candidate: NWConnection, error: VSCodeIntegrationError) {
        guard connection === candidate else { return }
        finishPending(.failure(error)); candidate.cancel(); connection = nil; authenticatedConnection = nil; receiveBuffer = Data(); context = nil; status = error.errorDescription ?? "Disconnected"
    }

    private struct IncomingMessage: Decodable {
        let type: String
        let token: String
        let requestId: String?
        let context: VSCodeContext?

        private enum CodingKeys: String, CodingKey { case type, token, requestId, requestID, context }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            type = try values.decode(String.self, forKey: .type)
            token = try values.decode(String.self, forKey: .token)
            let lower = try values.decodeIfPresent(String.self, forKey: .requestId)
            let upper = try values.decodeIfPresent(String.self, forKey: .requestID)
            requestId = lower ?? upper
            context = try values.decodeIfPresent(VSCodeContext.self, forKey: .context)
        }
    }
    // This token is transported in a vscode:// query string.  URLSearchParams
    // treats '+' as a space, so standard Base64 can silently corrupt it.
    // Hex is URI-safe while retaining 192 bits of entropy.
    private static func randomToken() -> String {
        Data((0..<24).map { _ in UInt8.random(in: 0...255) })
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

enum VSCodeIntegrationError: Error, LocalizedError {
    case disconnected, superseded, timedOut, unauthorized, sendFailed(String)
    var errorDescription: String? { switch self { case .disconnected: "VS Code is not connected."; case .superseded: "The editor context request was superseded."; case .timedOut: "VS Code did not return editor context in time."; case .unauthorized: "VS Code authentication failed."; case .sendFailed(let reason): "Could not send the VS Code context request: \(reason)" } }
}
