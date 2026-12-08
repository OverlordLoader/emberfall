import Foundation
import Combine

// One session socket. Server events include city_delta, tile_delta,
// march_update, march_resolved, battle_report, chat and notification.
@MainActor
final class WSClient: ObservableObject {
    enum State { case disconnected, connecting, connected }
    @Published private(set) var state: State = .disconnected
    var onEvent: ((ServerEvent) -> Void)?
    private var socket: URLSessionWebSocketTask?
    private var connectionLoop: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var generation = UUID()
    private var subscribedBbox: BBox?
    struct BBox: Equatable { let x1, y1, x2, y2: Int }

    func start() {
        guard connectionLoop == nil else { return }
        let current = generation
        connectionLoop = Task { [weak self] in
            guard let self else { return }
            var delay: UInt64 = 1
            while !Task.isCancelled && self.generation == current {
                do {
                    try await APIClient.shared.refreshSession()
                    guard !Task.isCancelled, self.generation == current else { return }
                    let raw = UserDefaults.standard.string(forKey: "emberfall.serverURL") ?? ""
                    guard let token = APIClient.shared.wsToken,
                          let url = KingdomServerURL.websocket(raw, token: token) else {
                        throw APIError.notSignedIn
                    }
                    let connection = URLSession.shared.webSocketTask(with: url)
                    self.socket = connection
                    self.state = .connecting
                    connection.resume()
                    // The server greets the client. A real received frame, not
                    // resume(), confirms that the handshake succeeded.
                    while !Task.isCancelled {
                        let message = try await connection.receive()
                        guard self.generation == current, self.socket === connection else { return }
                        if self.state != .connected {
                            self.state = .connected
                            delay = 1
                            self.sendSubscription()
                            self.startHeartbeat(connection)
                        }
                        let data: Data?
                        switch message {
                        case .string(let text): data = text.data(using: .utf8)
                        case .data(let bytes): data = bytes
                        @unknown default: data = nil
                        }
                        if let data, let event = ServerEvent.parse(data) { self.onEvent?(event) }
                    }
                } catch {
                    guard !Task.isCancelled, self.generation == current else { return }
                }
                self.heartbeat?.cancel()
                self.socket?.cancel(with: .goingAway, reason: nil)
                self.socket = nil
                self.state = .disconnected
                do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) }
                catch { return }
                delay = min(30, delay * 2)
            }
        }
    }

    func stop() {
        generation = UUID()
        connectionLoop?.cancel(); connectionLoop = nil
        heartbeat?.cancel(); heartbeat = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        subscribedBbox = nil
        state = .disconnected
    }

    func subscribeMap(_ bbox: BBox) {
        guard subscribedBbox != bbox else { return }
        subscribedBbox = bbox
        sendSubscription()
    }
    private func sendSubscription() {
        guard let b = subscribedBbox else { return }
        send(["type": "subscribe_map", "bbox": ["x1": b.x1, "y1": b.y1, "x2": b.x2, "y2": b.y2]])
    }
    func unsubscribeMap() { subscribedBbox = nil; send(["type": "unsubscribe_map"]) }
    func chatSend(channel: String, body: String) { send(["type": "chat_send", "channel": channel, "body": body]) }
    private func send(_ dict: [String: Any]) {
        guard state == .connected, let connection = socket,
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return }
        Task {
            do { try await connection.send(.string(text)) }
            catch { connection.cancel(with: .goingAway, reason: nil) }
        }
    }
    private func startHeartbeat(_ connection: URLSessionWebSocketTask) {
        heartbeat?.cancel()
        heartbeat = Task {
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 25_000_000_000)
                    try await connection.send(.string("{\"type\":\"ping\"}"))
                } catch {
                    if !Task.isCancelled { connection.cancel(with: .goingAway, reason: nil) }
                    return
                }
            }
        }
    }
}
