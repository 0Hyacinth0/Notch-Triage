import Foundation
import XCTest
@testable import NotchTriage

private final class FakeHomeSocket: HomeSocket {
    typealias Message = URLSessionWebSocketTask.Message
    let stream = AsyncStream<Message>.makeStream()
    var sent = [[String: Any]]()
    func resume() { push(["type":"auth_required"]) }
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) { stream.continuation.finish() }
    func push(_ frame: [String: Any]) {
        stream.continuation.yield(.data(try! JSONSerialization.data(withJSONObject: frame)))
    }
    func receive() async throws -> Message {
        for await message in stream.stream { return message }
        throw HomeError.connection
    }
    func send(_ message: Message) async throws {
        guard case let .string(text) = message,
              let frame = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw HomeError.command
        }
        sent.append(frame)
        let id = frame["id"] as? Int ?? 0
        let light: [String: Any] = ["entity_id":"light.desk", "state":"off", "attributes":["friendly_name":"Desk"]]
        switch frame["type"] as? String {
        case "auth": push(["type":"auth_ok"])
        case "subscribe_events": push(["id":id, "type":"result", "success":true])
        case "get_states":
            push(["id":id, "type":"result", "success":true, "result":[light]])
        case "call_service":
            push(["id":id, "type":"result", "success":true])
            var changed = light
            changed["state"] = "on"
            push(["id":1, "type":"event", "event":["data":["entity_id":"light.desk", "new_state":changed]]])
        default: throw HomeError.command
        }
    }
}

final class SmartHomeTests: XCTestCase {
    @MainActor
    func testLAN() throws {
        XCTAssertTrue(LocalHomeItem.validAddress("192.168.1.20"))
        XCTAssertTrue(LocalHomeItem.validAddress("172.31.1.3"))
        XCTAssertFalse(LocalHomeItem.validAddress("172.32.1.3"))
        XCTAssertFalse(LocalHomeItem.validAddress("8.8.8.8"))
        XCTAssertFalse(LocalHomeItem.validAddress("localhost"))
        let command = try YeelightRequest.payload(power: false)
        XCTAssertEqual(Array(command.suffix(2)), [13, 10])
        let json = try JSONSerialization.jsonObject(with: command) as? [String: Any]
        XCTAssertEqual(json?["method"] as? String, "set_power")
        XCTAssertEqual((json?["params"] as? [Any])?.first as? String, "off")
        let item = LocalHomeItem(name: "Lamp", address: "192.168.1.20")
        XCTAssertNil(item.device().action)
        XCTAssertEqual(item.device(power: "off").action, "turn_on")
        XCTAssertEqual(LocalHomeItem.items(try JSONEncoder().encode([item])), [item])
        XCTAssertEqual(LocalHomeItem(name: "Evening", address: nil).device().action, "run")
    }

    func testRouterEntities() throws {
        func item(_ id: String, _ state: String, _ attrs: [String: String]) throws -> HomeDevice? {
            let data = try JSONSerialization.data(withJSONObject: ["entity_id":id, "state":state, "attributes":attrs])
            return try JSONDecoder().decode(HAState.self, from: data).device
        }
        XCTAssertEqual(try item("sensor.huawei_total_clients", "7", [:])?.detail, "7")
        XCTAssertEqual(try item("binary_sensor.wan", "on", ["device_class":"connectivity"])?.state, "online")
        XCTAssertEqual(try item("device_tracker.example", "home", ["source_type":"router"])?.state, "home")
        XCTAssertNil(try item("device_tracker.example", "home", ["source_type":"gps"]))
        XCTAssertNil(try item("sensor.huawei_wan_ip", "192.168.1.8", [:]))
    }

    func testDashboard() throws {
        let root = "https://example.org:8123"
        XCTAssertEqual(HomeDashboard.url(address: root, path: "/dashboard-cats/pets")?.absoluteString,
                       root + "/dashboard-cats/pets")
        XCTAssertNil(HomeDashboard.url(address: root, path: "//attacker.invalid"))
        XCTAssertNil(HomeDashboard.url(address: root, path: "/../config"))
        XCTAssertThrowsError(try HomeDashboard.config(["button.feed", "switch.clean"]))
        let ids = HomeDashboard.selected("camera.feeder,sensor.cat_weight,binary_sensor.full,button.feed")
        let config = try HomeDashboard.config(ids)
        XCTAssertTrue(config.contains("history-graph"))
        XCTAssertTrue(config.contains("picture-entity"))
        XCTAssertTrue(config.contains("logbook"))
        XCTAssertFalse(config.contains("button.feed"))
        let entity = try JSONDecoder().decode(HAState.self, from: Data(#"{"entity_id":"sensor.cat_weight","state":"4.22","attributes":{"unit_of_measurement":"kg"}}"#.utf8))
        XCTAssertEqual(entity.device(including: ids)?.state, "4.22kg")
        XCTAssertNil(entity.device(including: ids)?.action)
    }

    func testCameraPlaybackEndpointsAndDiscovery() throws {
        let account = HomeAccount(address: "https://ha.example.org:9443/", token: "fake")
        XCTAssertEqual(try account.cameraOrigin().absoluteString, "https://ha.example.org:9443")
        XCTAssertEqual(try account.cameraStreamURL("/api/hls/session/master_playlist.m3u8").absoluteString,
                       "https://ha.example.org:9443/api/hls/session/master_playlist.m3u8")
        for path in ["//other.example.org/api/hls/stream", "/api/hls/%2E%2E/config", "/api/hls/../api", "/api/camera_proxy/camera.desk"] {
            XCTAssertThrowsError(try account.cameraStreamURL(path))
        }
        let camera = try JSONDecoder().decode(HAState.self, from: Data(#"{"entity_id":"camera.desk","state":"idle","attributes":{"friendly_name":"Desk Camera"}}"#.utf8))
        XCTAssertEqual(camera.device?.name, "Desk Camera")
        XCTAssertNil(camera.device?.action)
    }

    func testHomeWorkspaceVisibility() {
        XCTAssertTrue(WorkspaceSection.available(homeEnabled: true).contains(.home))
        XCTAssertEqual(WorkspaceSection.available(homeEnabled: false), [.power, .notifications, .shelf, .clipboard])
        XCTAssertEqual(WorkspaceSection.restored(from: "home", homeEnabled: false), .notifications)
        XCTAssertEqual(WorkspaceSection.restored(from: "home", homeEnabled: true), .home)
    }

    func testEndpoint() throws {
        XCTAssertThrowsError(try HomeAccount(address: "http://example.org", token: "a").endpoint())
        XCTAssertThrowsError(try HomeAccount(address: "https://user@example.org", token: "a").endpoint())
        XCTAssertEqual(try HomeAccount(address: "http://127.0.0.1:8123", token: "a").endpoint().absoluteString,
                       "ws://127.0.0.1:8123/api/websocket")
    }

    @MainActor
    func testHA() async throws {
        let socket = FakeHomeSocket()
        let ha = try HomeAssistant(HomeAccount(address: "https://example.org", token: "fake"), transport: socket)
        var states = [String]()
        var command: Task<Void, Error>?
        let observation = Task {
            try await ha.observe { list in
                guard let light = list.first else { return }
                states.append(light.state)
                if light.state == "off" {
                    command = Task { try await ha.perform(light) }
                } else { ha.close() }
            }
        }
        try await observation.value
        try await command?.value
        XCTAssertEqual(states, ["off", "on"])
        XCTAssertEqual(socket.sent.first?["access_token"] as? String, "fake")
        XCTAssertEqual(socket.sent.last?["service"] as? String, "turn_on")
        XCTAssertEqual((socket.sent.last?["target"] as? [String:String])?["entity_id"], "light.desk")
    }
}
