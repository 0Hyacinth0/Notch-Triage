import Foundation

struct HomeAccount: Codable {
    let address: String
    let token: String

    func endpoint() throws -> URL {
        guard var parts = URLComponents(string: address),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil,
              parts.fragment == nil, ["", "/"].contains(parts.path) else { throw HomeError.address }
        switch parts.scheme?.lowercased() {
        case "https": parts.scheme = "wss"
        case "http" where ["127.0.0.1", "localhost", "[::1]"].contains(host.lowercased()):
            parts.scheme = "ws"
        default: throw HomeError.address
        }
        parts.path = "/api/websocket"
        guard let url = parts.url else { throw HomeError.address }
        return url
    }
}

struct HAState: Decodable {
    let entity_id: String
    let state: String
    let attributes: Attributes
    struct Attributes: Decodable {
        let friendly_name: String?
        let unit_of_measurement: String?
        let current_temperature: Double?
        let temperature: Double?
        let device_class: String?
        let brightness: Double?
        let source_type: String?
    }

    var device: HomeDevice? { device(including: []) }

    func device(including selected: Set<String>) -> HomeDevice? {
        let domain = String(entity_id.prefix { $0 != "." })
        let available = !["unknown", "unavailable"].contains(state)
        var action: String?
        var detail: String?
        let symbol: String
        if selected.contains(entity_id), HomeDashboard.valid(entity_id) {
            let media = domain == "camera" || domain == "image"
            let value = media ? "HA" : String(state.prefix(60)) + (attributes.unit_of_measurement ?? "")
            return HomeDevice(id: entity_id, name: attributes.friendly_name ?? entity_id,
                              state: available ? value : state, detail: nil,
                              symbol: media ? "video.fill" : "pawprint.fill", action: nil)
        }
        switch domain {
        case "camera":
            symbol = "video.fill"
        case "light", "fan", "humidifier":
            symbol = domain == "light" ? "lightbulb.fill" : domain == "fan" ? "fan.fill" : "humidity.fill"
            if state == "on" { action = "turn_off" }
            if state == "off" { action = "turn_on" }
            if domain == "light", state == "on", let brightness = attributes.brightness {
                detail = (brightness / 255).formatted(.percent.precision(.fractionLength(0)))
            }
        case "vacuum":
            symbol = "robotic.vacuum.fill"
            if ["docked", "idle", "paused"].contains(state) { action = "start" }
            if state == "cleaning" { action = "return_to_base" }
        case "climate":
            symbol = "air.conditioner.horizontal.fill"
            if let current = attributes.current_temperature {
                detail = current.formatted() + "°"
                if let target = attributes.temperature { detail = current.formatted() + "° → " + target.formatted() + "°" }
            }
        case "device_tracker":
            guard attributes.source_type == "router" else { return nil }
            symbol = "wifi"
        case "binary_sensor":
            guard ["connectivity", "moisture", "problem"].contains(attributes.device_class ?? "") else { return nil }
            symbol = attributes.device_class == "connectivity" ? "wifi" : "exclamationmark.triangle"
        case "sensor":
            let router = entity_id.contains("huawei") || entity_id.contains("honor")
            if router && (entity_id.contains("client") || entity_id.contains("count")),
               Double(state) != nil {
                symbol = "wifi.router"
                detail = state
                break
            }
            guard let kind = attributes.device_class,
                  ["temperature", "humidity", "pm25", "aqi", "battery", "weight", "data_rate"].contains(kind) else { return nil }
            symbol = ["humidity":"humidity", "temperature":"thermometer.medium", "battery":"battery.75percent",
                      "weight":"scalemass"][kind] ?? "aqi.medium"
            if available { detail = state + (attributes.unit_of_measurement ?? "") }
        default: return nil
        }
        let displayState = domain == "binary_sensor" && attributes.device_class == "connectivity"
            ? (state == "on" ? "online" : state == "off" ? "unavailable" : state) : state
        return HomeDevice(id: entity_id, name: attributes.friendly_name ?? entity_id,
                          state: displayState, detail: available ? detail : nil, symbol: symbol, action: action)
    }
}

// Never follow a redirect to a different server with a saved credential.
final class HomeSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

protocol HomeSocket: AnyObject {
    func resume()
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
    func send(_ message: URLSessionWebSocketTask.Message) async throws
    func receive() async throws -> URLSessionWebSocketTask.Message
}

extension URLSessionWebSocketTask: HomeSocket {}

@MainActor
final class HomeAssistant: HomeProvider {
    private let session = URLSession(configuration: .ephemeral, delegate: HomeSessionDelegate(), delegateQueue: nil)
    private let socket: any HomeSocket
    private let token: String
    private let selected: Set<String>
    private(set) var candidates = [String: String]()
    private var devices = [String: HomeDevice]()
    private var nextID = 3
    private var pending = [Int: CheckedContinuation<Void, Error>]()
    private var heartbeat: Task<Void, Never>?
    private var awaitingPong: Int?
    private var closed = false

    init(_ account: HomeAccount, selected: Set<String> = [], transport: (any HomeSocket)? = nil) throws {
        self.selected = selected
        let url = try account.endpoint()
        if let transport {
            socket = transport
        } else {
            let task = session.webSocketTask(with: url)
            task.maximumMessageSize = 32 * 1024 * 1024
            socket = task
        }
        token = account.token
    }

    func close() {
        guard !closed else { return }
        closed = true
        heartbeat?.cancel()
        socket.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
        for request in pending.values { request.resume(throwing: HomeError.connection) }
        pending.removeAll()
    }

    private func send(_ message: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: message)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }

    private typealias Frame = [String: Any]
    private func receive() async throws -> Frame {
        let data: Data
        switch try await socket.receive() {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: throw HomeError.connection
        }
        guard let frame = try JSONSerialization.jsonObject(with: data) as? Frame else { throw HomeError.connection }
        return frame
    }

    private func parse(_ raw: Any) -> HomeDevice? {
        guard let object = raw as? Frame, let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        guard let entity = try? JSONDecoder().decode(HAState.self, from: data) else { return nil }
        if HomeDashboard.valid(entity.entity_id) {
            candidates[entity.entity_id] = entity.attributes.friendly_name ?? entity.entity_id
        }
        return entity.device(including: selected)
    }

    func observe(_ update: @escaping ([HomeDevice]) -> Void) async throws {
        defer { close() }
        socket.resume()
        let deadline = Task {
            try await Task.sleep(for: .seconds(15))
            close()
        }
        defer { deadline.cancel() }
        guard try await receive()["type"] as? String == "auth_required" else { throw HomeError.connection }
        try await send(["type":"auth", "access_token":token])
        guard try await receive()["type"] as? String == "auth_ok" else { throw HomeError.authentication }
        try await send(["id":1, "type":"subscribe_events", "event_type":"state_changed"])
        try await send(["id":2, "type":"get_states"])
        var subscribed = false
        var loaded = false
        while !closed {
            let frame = try await receive()
            guard let id = frame["id"] as? Int else { continue }
            switch frame["type"] as? String {
            case "pong":
                if awaitingPong == id { awaitingPong = nil }
                continue
            case "result":
                let success = frame["success"] as? Bool == true
                if id > 2 {
                    let request = pending.removeValue(forKey: id)
                    if success { request?.resume() } else { request?.resume(throwing: HomeError.command) }
                    continue
                }
                guard success else { throw HomeError.connection }
                if id == 1 { subscribed = true }
                if id == 2 {
                    guard let rows = frame["result"] as? [Frame] else { throw HomeError.connection }
                    for row in rows {
                        if let device = parse(row) { devices[device.id] = device }
                    }
                    loaded = true
                }
            case "event":
                guard loaded, id == 1, let event = frame["event"] as? Frame,
                      let data = event["data"] as? Frame, let key = data["entity_id"] as? String else { continue }
                let value = data["new_state"].flatMap(parse)
                guard devices[key] != value else { continue }
                devices[key] = value
            default: continue
            }
            if subscribed && loaded {
                deadline.cancel()
                if heartbeat == nil { startHeartbeat() }
                update(devices.values.sorted { ($0.action == nil ? 1 : 0, $0.name, $0.id) < ($1.action == nil ? 1 : 0, $1.name, $1.id) })
            }
        }
    }

    private func startHeartbeat() {
        heartbeat = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                guard awaitingPong == nil else { close(); return }
                let id = nextID
                nextID += 1
                awaitingPong = id
                do { try await send(["type":"ping", "id":id]) } catch { close(); return }
            }
        }
    }

    func perform(_ device: HomeDevice) async throws {
        guard !closed, devices[device.id] == device, let action = device.action else { throw HomeError.command }
        let id = nextID
        nextID += 1
        let domain = String(device.id.prefix { $0 != "." })
        // Register before sending so an immediate response cannot be lost.
        try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do {
                    try await send(["id":id, "type":"call_service", "domain":domain, "service":action,
                                    "target":["entity_id":device.id]])
                } catch { pending.removeValue(forKey: id)?.resume(throwing: error) }
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.pending.removeValue(forKey: id)?.resume(throwing: HomeError.timeout)
            }
        }
    }
}
