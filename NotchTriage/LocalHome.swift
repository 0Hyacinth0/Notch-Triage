import Foundation
import Network

struct LocalHomeItem: Codable, Identifiable, Equatable {
    let name: String
    let address: String?
    var id: String { address.map { "yeelight:" + $0 } ?? "shortcut:" + name }
    static let key = "NotchTriage.Home.local"

    static func items(_ data: Data) -> [Self] {
        (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    static func validAddress(_ address: String) -> Bool {
        guard let ip = IPv4Address(address), !address.contains("%") else { return false }
        let bytes = Array(ip.rawValue)
        guard bytes.map(String.init).joined(separator: ".") == address else { return false }
        return bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1]))
            || (bytes[0] == 192 && bytes[1] == 168)
    }

    func device(power: String = "unavailable", brightness: String? = nil) -> HomeDevice {
        HomeDevice(id: id, name: name, state: address == nil ? "shortcut" : power,
                   detail: brightness.map { $0 + "%" }, symbol: address == nil ? "command" : "lightbulb.fill",
                   action: address == nil ? "run" : power == "on" ? "turn_off" : power == "off" ? "turn_on" : nil)
    }
}

enum MacShortcuts {
    static func execute(name: String?) async throws -> [String] {
        try await Task.detached(priority: .userInitiated) {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            if let name {
                guard !name.isEmpty, !name.hasPrefix("-") else { throw HomeError.command }
                task.arguments = ["run", name]
            } else { task.arguments = ["list"] }
            let pipe = Pipe()
            task.standardOutput = name == nil ? pipe : FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            task.standardInput = FileHandle.nullDevice
            try task.run()
            let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + (name == nil ? 8 : 60), execute: timeout)
            defer { timeout.cancel() }
            let data = name == nil ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw HomeError.command }
            return String(decoding: data, as: UTF8.self).split(whereSeparator: { $0.isNewline }).map(String.init)
        }.value
    }
}

// One LAN command per connection. All callbacks and timeout handling share the main queue.
@MainActor
final class YeelightRequest {
    private var connection: NWConnection?
    private var completion: CheckedContinuation<[String], Error>?
    private var buffer = Data()

    static func payload(power: Bool?) throws -> Data {
        let params: [Any] = power.map { [$0 ? "on" : "off", "sudden", 0] } ?? ["power", "bright"]
        let body: [String: Any] = ["id":1, "method":power == nil ? "get_prop" : "set_power", "params":params]
        return try JSONSerialization.data(withJSONObject: body) + Data([13, 10])
    }

    func send(to address: String, power: Bool? = nil) async throws -> [String] {
        guard LocalHomeItem.validAddress(address), let ip = IPv4Address(address) else { throw HomeError.address }
        let payload = try Self.payload(power: power)
        let socket = NWConnection(host: .ipv4(ip), port: 55443, using: .tcp)
        connection = socket
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                completion = continuation
                socket.start(queue: .main)
                socket.send(content: payload, completion: .contentProcessed { error in
                    Task { @MainActor in
                        if error != nil { self.finish(.failure(HomeError.connection)) }
                        else { self.receive() }
                    }
                })
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.finish(.failure(HomeError.timeout)) }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, done, error in
            Task { @MainActor in
                if let data { self.buffer.append(data) }
                while let end = self.buffer.range(of: Data([13, 10])) {
                    let line = self.buffer[..<end.lowerBound]
                    self.buffer.removeSubrange(..<end.upperBound)
                    guard let response = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          response["id"] as? Int == 1 else { continue }
                    guard let result = response["result"] as? [String] else {
                        self.finish(.failure(HomeError.command))
                        return
                    }
                    self.finish(.success(result))
                    return
                }
                if done || error != nil || self.buffer.count > 16384 { self.finish(.failure(HomeError.connection)) }
                else { self.receive() }
            }
        }
    }

    private func finish(_ result: Result<[String], Error>) {
        connection?.cancel()
        connection = nil
        completion?.resume(with: result)
        completion = nil
    }
}

@MainActor
final class LocalHomeProvider: HomeProvider {
    let items: [LocalHomeItem]
    private var closed = false
    private var readings = [String: HomeDevice]()
    private var publish: (([HomeDevice]) -> Void)?

    init(items: [LocalHomeItem]) { self.items = items }

    func close() {
        closed = true
        publish = nil
    }

    func observe(_ update: @escaping ([HomeDevice]) -> Void) async throws {
        publish = update
        update(items.map { $0.device() })
        let lamps = items.filter { $0.address != nil }
        while !closed && !lamps.isEmpty {
            await withTaskGroup(of: Void.self) { group in
                for lamp in lamps { group.addTask { await self.refresh(lamp) } }
            }
            try await Task.sleep(for: .seconds(15))
        }
    }

    private func refresh(_ item: LocalHomeItem) async {
        guard !closed, !Task.isCancelled, let address = item.address else { return }
        let result = try? await YeelightRequest().send(to: address)
        guard !closed, !Task.isCancelled else { return }
        if let result, result.count == 2, ["on", "off"].contains(result[0]) {
            readings[item.id] = item.device(power: result[0], brightness: result[0] == "on" ? result[1] : nil)
        } else { readings[item.id] = nil }
        publish?(items.map { readings[$0.id] ?? $0.device() })
    }

    func perform(_ device: HomeDevice) async throws {
        guard !closed, let item = items.first(where: { $0.id == device.id }) else { throw HomeError.command }
        if let address = item.address {
            guard readings[item.id] == device, let action = device.action else { throw HomeError.command }
            let reply = try await YeelightRequest().send(to: address, power: action == "turn_on")
            guard reply == ["ok"] else { throw HomeError.command }
            await refresh(item)
        } else {
            _ = try await MacShortcuts.execute(name: item.name)
        }
    }
}
