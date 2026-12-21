import Foundation

enum HomeDashboard {
    static let selectionKey = "NotchTriage.Home.petEntities"
    static let pathKey = "NotchTriage.Home.dashboardPath"

    static func url(address: String, path: String) -> URL? {
        guard let root = URL(string: address), (try? HomeAccount(address: address, token: "").endpoint()) != nil else { return nil }
        let clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return root }
        guard !clean.hasPrefix("//"), clean.range(of: #"^/?[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*/?$"#, options: .regularExpression) != nil else { return nil }
        return root.appendingPathComponent(clean.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    static func valid(_ id: String) -> Bool {
        id.range(of: #"^(camera|image|sensor|binary_sensor|event)\.[a-z0-9_]+$"#, options: .regularExpression) != nil
    }

    static func selected(_ value: String) -> Set<String> {
        Set(value.split(separator: ",").map(String.init).filter(valid))
    }

    // JSON is accepted by HA's YAML editor. Only entity IDs leave this process.
    static func config(_ ids: Set<String>) throws -> String {
        let list = ids.filter(valid).sorted()
        let readings = list.filter { !$0.hasPrefix("camera.") && !$0.hasPrefix("image.") }
        var cards: [[String: Any]] = []
        for id in list where id.hasPrefix("camera.") || id.hasPrefix("image.") {
            var card: [String: Any] = ["type":"picture-entity", "entity":id, "show_state":false]
            if id.hasPrefix("camera.") { card["camera_view"] = "live" }
            cards.append(card)
        }
        if !readings.isEmpty {
            cards.append(["type":"entities", "title":"宠物与设备状态", "entities":readings, "show_header_toggle":false])
        }
        let sensors = readings.filter { $0.hasPrefix("sensor.") || $0.hasPrefix("binary_sensor.") }
        for start in stride(from: 0, to: sensors.count, by: 6) {
            cards.append(["type":"history-graph", "title":"近 24 小时", "hours_to_show":24,
                          "entities":Array(sensors.dropFirst(start).prefix(6))])
        }
        if !readings.isEmpty {
            cards.append(["type":"logbook", "title":"活动记录", "hours_to_show":24, "target":["entity_id":readings]])
        }
        guard !cards.isEmpty else { throw HomeError.command }
        let dashboard: [String: Any] = ["views":[["title":"喵星中控", "path":"pets", "icon":"mdi:cat", "cards":cards]]]
        return String(decoding: try JSONSerialization.data(withJSONObject: dashboard, options:[.prettyPrinted, .sortedKeys]), as: UTF8.self)
    }
}
