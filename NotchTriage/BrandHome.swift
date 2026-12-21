import Foundation
import SwiftUI

enum HomeBrand: String, CaseIterable, Codable {
    case xiaomi, petkit
    var title: String { self == .xiaomi ? "米家" : "小佩宠物" }
    var dependencies: [String] {
        self == .xiaomi ? ["micloud==0.6", "python-miio==0.5.12"] : ["petkitaio==0.1.12", "aiohttp>=3.9,<4"]
    }
    var folder: URL {
        URL.applicationSupportDirectory.appending(path: "NotchTriage/Home/").appending(path: rawValue)
    }
    var python: URL { folder.appending(path: "bin/python3") }
    var key: String { "NotchTriage.Home." + rawValue }
}

struct BrandItem: Codable, Identifiable {
    let id, name, kind, state, detail: String
    let token, host, reading: String?

    var device: HomeDevice {
        var action: String?
        if host != nil && token != nil {
            if detail.hasPrefix("zhimi.airpurifier.") {
                action = state == "on" ? "turn_off" : state == "off" ? "turn_on" : "status"
            } else if detail.hasPrefix("roborock.vacuum.") || detail.hasPrefix("rockrobo.vacuum.") {
                action = ["docked", "idle", "paused"].contains(state) ? "start" : state == "cleaning" ? "return_to_base" : "status"
            }
        }
        if kind == "water_fountains" && state != "unavailable" { action = "smart" }
        let symbol = ["vacuum":"robotic.vacuum.fill", "airpurifier":"air.purifier.fill",
                      "aircondition":"air.conditioner.horizontal", "water_fountains":"drop.fill",
                      "feeders":"fork.knife", "litter_boxes":"pawprint.fill", "light":"lightbulb.fill"]
        return HomeDevice(id: id, name: name, state: state, detail: reading ?? detail,
                          symbol: symbol[kind] ?? "house.fill", action: action)
    }
}

struct BrandAccount: Codable {
    let user, password: String
    var items: [BrandItem]
    let date: Date
}

enum BrandBridge {
    enum Failure: Error { case dependency, login, command, install, missing }
    struct Request: Encodable {
        let brand: HomeBrand
        let op, user, password: String
        let item: BrandItem?
    }
    struct Reply: Decodable {
        let items: [BrandItem]?
        let error: String?
    }

    // Pass credentials only on stdin. No shell, inherited Python path or library logs.
    private static func run(_ executable: URL, _ arguments: [String], input: Data? = nil) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let task = Process()
            task.executableURL = executable
            task.arguments = ["-I", "-B"] + arguments
            task.currentDirectoryURL = URL(fileURLWithPath: "/")
            task.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG":"en_US.UTF-8"]
            let out = Pipe(), pipe = Pipe()
            task.standardInput = pipe
            task.standardOutput = out
            task.standardError = FileHandle.nullDevice
            try task.run()
            let timer = DispatchWorkItem { if task.isRunning { task.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + (input == nil ? 180 : 40), execute: timer)
            defer { timer.cancel() }
            if let input { try pipe.fileHandleForWriting.write(contentsOf: input) }
            try pipe.fileHandleForWriting.close()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw Failure.command }
            return data
        }.value
    }

    static func install(_ brand: HomeBrand) async throws {
        let paths = ["/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
                     "/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        guard let python = paths.first(where: FileManager.default.isExecutableFile) else { throw Failure.install }
        do {
            _ = try await run(URL(fileURLWithPath: python), ["-m", "venv", brand.folder.path])
            _ = try await run(brand.python, ["-m","pip","--isolated","install","--disable-pip-version-check",
                                          "--no-input","--index-url","https://pypi.org/simple"] + brand.dependencies)
            let check = brand == .xiaomi ? "from micloud import MiCloud; import miio" : "from petkitaio import PetKitClient; import aiohttp"
            _ = try await run(brand.python, ["-c",check])
        } catch { throw Failure.install }
    }

    static func request(_ req: Request) async throws -> [BrandItem] {
        guard let resource = Bundle.main.url(forResource: "HomeBridge", withExtension: "txt"),
              FileManager.default.isExecutableFile(atPath: req.brand.python.path) else { throw Failure.dependency }
        let output = try await run(req.brand.python, [resource.path], input: JSONEncoder().encode(req))
        let reply = try JSONDecoder().decode(Reply.self, from: output)
        if reply.error == "dependency" { throw Failure.dependency }
        guard let items = reply.items else { throw req.op == "sync" ? Failure.login : Failure.command }
        return items
    }

    static func message(_ error: Error) -> String {
        switch error {
        case Failure.dependency: return "请先安装对应的 Python 接入组件"
        case Failure.install: return "安装失败，请检查 Python 3 和 PyPI 网络连接"
        case Failure.login: return "同步失败，请检查账号、地区和网络。需要验证码时可改用 HA。"
        case is AIUsageError: return "钥匙串操作失败，请重试"
        default: return "操作结果未知，请在原 App 核对设备状态"
        }
    }
}

@MainActor
final class BrandStore: ObservableObject {
    let brand: HomeBrand
    @Published var devices = [HomeDevice]()
    @Published var busy = false
    @Published var message = ""
    @Published var date: Date?
    private let keys = CredentialStore(namespace: "home")
    private var account: BrandAccount?

    init(_ brand: HomeBrand) { self.brand = brand }

    func load() {
        guard !busy else { return }
        if let text = keys.read(brand.rawValue), let saved = try? JSONDecoder().decode(BrandAccount.self, from: Data(text.utf8)) {
            display(saved)
        } else { display(nil) }
    }

    private func display(_ saved: BrandAccount?) {
        account = saved
        devices = saved?.items.map(\.device) ?? []
        date = saved?.date
        message = ""
    }

    func remove() {
        do {
            try keys.remove(brand.rawValue)
            display(nil)
            UserDefaults.standard.removeObject(forKey: brand.key)
        } catch { message = BrandBridge.message(error) }
    }

    func install() async {
        await execute {
            try await BrandBridge.install(brand)
            message = "接入组件安装成功"
        }
    }

    func sync(user: String, password: String) async {
        await execute {
            let items = try await BrandBridge.request(.init(brand: brand, op: "sync", user: user, password: password, item: nil))
            try save(BrandAccount(user: brand == .petkit ? user : "", password: brand == .petkit ? password : "",
                                  items: items, date: Date()))
            message = items.isEmpty ? "连接已保存，未发现支持的设备" : "验证成功，连接已保存"
        }
    }

    func resync() async {
        guard brand == .petkit, let account else { return }
        await sync(user: account.user, password: account.password)
    }

    private func save(_ value: BrandAccount) throws {
        try keys.save(String(decoding: try JSONEncoder().encode(value), as: UTF8.self), for: brand.rawValue)
        display(value)
        UserDefaults.standard.set(UUID().uuidString, forKey: brand.key)
    }

    func perform(_ device: HomeDevice) async {
        guard let account, let item = account.items.first(where: { $0.id == device.id }),
              device == item.device, let action = device.action else { return }
        await execute {
            let result = try await BrandBridge.request(.init(brand: brand, op: action, user: account.user,
                                                            password: account.password, item: item))
            if brand == .xiaomi, let fresh = result.first, fresh.id == item.id {
                devices = devices.map { $0.id == item.id ? fresh.device : $0 }
                var changed = account
                changed.items = account.items.map { $0.id == item.id ? fresh : $0 }
                self.account = changed
            } else { message = "已发送智能模式指令，请在小佩中核对" }
        }
    }

    private func execute(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        message = ""
        defer { busy = false }
        do { try await operation() }
        catch { message = BrandBridge.message(error) }
    }
}

struct BrandSettings: View {
    @ObservedObject var store: BrandStore
    @State private var user = ""
    @State private var password = ""
    @State private var consent = false

    var body: some View {
        DisclosureGroup(LocalizedStringKey(store.brand.title)) {
            VStack(alignment: .leading, spacing: 10) {
                Text("中国大陆账号 · 非官方本机组件，通过 PyPI 安装到独立 Python 环境。")
                Text(verbatim: store.brand.dependencies.joined(separator: "  ")).font(.caption.monospaced())
                Button("安装或修复接入组件") { Task { await store.install() } }
                TextField(store.brand == .petkit ? "小佩手机号" : "小米账号", text: $user)
                SecureField("密码", text: $password)
                if store.brand == .petkit {
                    Toggle("我了解登录可能使手机退出，建议使用家庭共享副账号。账号密码将保存到钥匙串。", isOn: $consent)
                } else {
                    Text("仅导入设备和局域网凭证到钥匙串，不保存小米密码。")
                }
                HStack {
                    Button("登录并同步") {
                        let secret = password
                        password = ""
                        Task { await store.sync(user: user, password: secret) }
                    }.disabled(password.isEmpty || user.isEmpty || (store.brand == .petkit && !consent))
                    if store.busy { ProgressView().controlSize(.small) }
                    if store.date != nil {
                        Spacer()
                        Button("移除连接", role: .destructive) { store.remove(); user = ""; password = ""; consent = false }
                    }
                }
                Text(LocalizedStringKey(store.message))
            }
            .disabled(store.busy).font(.callout).padding(.vertical, 8)
        }
        .onAppear { store.load() }
        .onDisappear { password = "" }
    }
}
