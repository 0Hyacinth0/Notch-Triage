import SwiftUI

private enum SavedHome {
    static let revision = "NotchTriage.Home.revision"
    static let credentials = CredentialStore(namespace: "home")
    static let key = "home-assistant"

    static func read() -> HomeAccount? {
        guard let value = credentials.read(key) else { return nil }
        return try? JSONDecoder().decode(HomeAccount.self, from: Data(value.utf8))
    }

    static func message(_ error: Error) -> String {
        switch error {
        case HomeError.address: return "请使用 HTTPS 根地址，或通过本机隧道连接 http://127.0.0.1:8123"
        case HomeError.authentication: return "认证失败，请检查访问令牌"
        case HomeError.command: return "操作未执行，请检查设备状态与权限"
        case HomeError.timeout: return "操作结果未知，请先核对设备状态"
        case is AIUsageError: return "钥匙串操作失败，请重试"
        default: return "连接中断，请检查服务器地址与网络"
        }
    }
}

struct HomeSettingsView: View {
    @AppStorage(SavedHome.revision) private var revision = ""
    @StateObject private var mi = BrandStore(.xiaomi)
    @StateObject private var pet = BrandStore(.petkit)
    @State private var address = ""
    @State private var token = ""
    @State private var status = ""
    @State private var test: Task<Void, Never>?
    @State private var client: HomeAssistant?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("智能家庭", systemImage: "house.fill").font(.title.bold())
            BrandSettings(store: mi)
            BrandSettings(store: pet)
            DisclosureGroup("华为智慧生活 · 路由器") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("需要可访问家庭局域网的 HA。安装对应社区集成后，在下方配置 HA 连接。仅支持路由数据，不会导入智慧生活全屋设备。")
                    Link("华为 AX3 Pro · Huawei Router", destination: URL(string: "https://github.com/c3h3-ci/ha-huawei-router")!)
                    Link("荣耀路由 3 · Honor X3", destination: URL(string: "https://github.com/juacas/honor_x3")!)
                }.font(.callout).padding(.vertical, 8)
            }
            Divider()
            LocalHomeSettings()
            Divider()
            DisclosureGroup("可选接入 · Home Assistant") {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Link("Xiaomi Home", destination: URL(string: "https://github.com/XiaoMi/ha_xiaomi_home")!)
                        Link("PetKit", destination: URL(string: "https://github.com/RobertD502/home-assistant-petkit")!)
                    }
                    Text("填写自己的 HA 地址和长期访问令牌。凭证仅存于本机钥匙串，打开家庭面板时连接，收起后断开。")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    TextField("https://ha.example.com", text: $address)
                        .disabled(test != nil)
                        .accessibilityLabel("服务器地址")
                    SecureField("长期访问令牌", text: $token).disabled(test != nil)
                    HStack {
                        Button("验证并保存", action: verify)
                            .buttonStyle(.borderedProminent)
                            .disabled(address.isEmpty || token.isEmpty || test != nil)
                        if test != nil { ProgressView().controlSize(.small) }
                        Spacer()
                        if !revision.isEmpty {
                            Button("移除连接", role: .destructive) {
                                do {
                                    try SavedHome.credentials.remove(SavedHome.key)
                                    revision = ""
                                    address = ""
                                    token = ""
                                    status = ""
                                } catch { status = SavedHome.message(error) }
                            }.disabled(test != nil)
                        }
                    }
                    if !status.isEmpty { Text(LocalizedStringKey(status)).foregroundStyle(.secondary) }
                    Divider()
                    Text("支持灯、风扇、加湿器和扫地机控制，可查看空调与部分传感器状态。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .onAppear {
            if !revision.isEmpty {
                address = SavedHome.read()?.address ?? ""
                status = address.isEmpty ? "钥匙串操作失败，请重试" : "已配置，更换连接时请重新输入令牌"
            }
        }
        .onDisappear {
            test?.cancel()
            client?.close()
            test = nil
            client = nil
            token = ""
        }
    }

    private func verify() {
        let account = HomeAccount(address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                                  token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        status = "正在连接…"
        test = Task { @MainActor in
            defer {
                if !Task.isCancelled { test = nil; client = nil }
            }
            do {
                let connection = try HomeAssistant(account)
                client = connection
                try await connection.observe { devices in
                    defer { connection.close() }
                    guard !Task.isCancelled else { return }
                    do {
                        let value = String(decoding: try JSONEncoder().encode(account), as: UTF8.self)
                        try SavedHome.credentials.save(value, for: SavedHome.key)
                        revision = UUID().uuidString
                        address = account.address
                        token = ""
                        status = devices.isEmpty ? "连接已保存，未发现支持的设备" : "验证成功，连接已保存"
                    } catch { status = SavedHome.message(error) }
                }
            } catch {
                if !Task.isCancelled { status = SavedHome.message(error) }
            }
        }
    }
}

@MainActor
final class HomePanelStore: ObservableObject {
    @Published var devices = [HomeDevice]()
    @Published var message = ""
    @Published var busy = Set<String>()
    @Published var connected = false
    private var provider: (any HomeProvider)?

    func stop() {
        provider?.close()
        provider = nil
        busy.removeAll()
        devices = []
        connected = false
        message = ""
    }

    func connect(local: [LocalHomeItem]? = nil) async {
        stop()
        do {
            let source: any HomeProvider
            if let local { source = LocalHomeProvider(items: local) }
            else if let account = SavedHome.read() { source = try HomeAssistant(account) }
            else { message = "钥匙串操作失败，请重试"; return }
            provider = source
            try await withTaskCancellationHandler {
                try await source.observe { [weak self] list in
                    guard let self, self.provider === source, !Task.isCancelled else { return }
                    self.connected = true
                    self.devices = list
                }
            } onCancel: {
                Task { @MainActor in source.close() }
            }
        } catch {
            guard !Task.isCancelled else { return }
            stop()
            message = SavedHome.message(error)
        }
    }

    func run(_ device: HomeDevice) {
        guard let provider, busy.insert(device.id).inserted else { return }
        message = ""
        Task {
            do {
                try await provider.perform(device)
                if self.provider === provider, device.action == "run" { message = "快捷指令已执行" }
            }
            catch { if self.provider === provider { message = SavedHome.message(error) } }
            if self.provider === provider { busy.remove(device.id) }
        }
    }
}

struct HomePanelView: View {
    let configure: () -> Void
    @AppStorage(SavedHome.revision) private var revision = ""
    @StateObject private var store = HomePanelStore()
    @State private var retry = 0
    @AppStorage(HomeBrand.xiaomi.key) private var miRevision = ""
    @AppStorage(HomeBrand.petkit.key) private var petRevision = ""

    @AppStorage(LocalHomeItem.key) private var data = Data()
    @StateObject private var local = HomePanelStore()

    var body: some View {
        VStack(spacing: 10) {
            if miRevision.isEmpty && petRevision.isEmpty && revision.isEmpty && LocalHomeItem.items(data).isEmpty {
                Spacer()
                Image(systemName: "house.fill").font(.largeTitle).foregroundStyle(.secondary)
                Text("添加品牌账号、局域网灯具或 Mac 快捷指令")
                Button("配置智能家庭", action: configure)
                Spacer()
            } else {
                HStack {
                    Text("我的设备与场景").font(.headline)
                    Spacer()
                    Button("管理", action: configure)
                    Button { retry += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .help("重新连接")
                }
                ScrollView {
                    if !miRevision.isEmpty { BrandSection(brand: .xiaomi, revision: miRevision) }
                    if !petRevision.isEmpty { BrandSection(brand: .petkit, revision: petRevision) }
                    if !LocalHomeItem.items(data).isEmpty { group(local) }
                    if !revision.isEmpty {
                        HStack {
                            Circle().fill(store.connected ? Color.green : .secondary).frame(width: 7, height: 7)
                            Text("Home Assistant").font(.subheadline)
                            Spacer()
                        }
                        group(store)
                    }
                }
            }
        }
        .task(id: revision + String(retry)) {
            if revision.isEmpty { store.stop() } else { await store.connect() }
        }
        .task(id: LocalHomeItem.items(data).map(\.id) + [String(retry)]) {
            await local.connect(local: LocalHomeItem.items(data))
        }
        .onDisappear { store.stop(); local.stop() }
    }

    @ViewBuilder private func group(_ source: HomePanelStore) -> some View {
        if !source.message.isEmpty { Text(LocalizedStringKey(source.message)).foregroundStyle(.secondary) }
        if source.connected {
            if source.devices.isEmpty { Text("未发现支持的设备").foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(source.devices) { device in
                    HomeTile(device: device, busy: source.busy.contains(device.id)) { source.run(device) }
                }
            }
        } else if source.message.isEmpty { ProgressView() }
    }

}

private struct BrandSection: View {
    @StateObject var store: BrandStore
    let revision: String

    init(brand: HomeBrand, revision: String) {
        _store = StateObject(wrappedValue: BrandStore(brand))
        self.revision = revision
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(LocalizedStringKey(store.brand.title)).font(.headline)
                if let date = store.date {
                    Text("上次导入").foregroundStyle(.secondary)
                    Text(date, style: .relative).foregroundStyle(.secondary)
                }
                Spacer()
                if store.busy { ProgressView().controlSize(.small) }
                if store.brand == .petkit {
                    Button("同步") { Task { await store.resync() } }.disabled(store.busy)
                }
            }
            if !store.message.isEmpty { Text(LocalizedStringKey(store.message)).foregroundStyle(.secondary) }
            if store.devices.isEmpty { Text("未发现支持的设备") }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(store.devices) { device in
                    HomeTile(device: device, busy: store.busy) { Task { await store.perform(device) } }
                }
            }
        }.task(id: revision) { store.load() }
    }
}

private struct HomeTile: View {
    let device: HomeDevice
    let busy: Bool
    let run: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: device.symbol).font(.title3).frame(width: 23)
                .foregroundStyle(device.state == "on" ? Color.yellow : .secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: device.name).font(.headline)
                HStack(spacing: 4) {
                    if !device.id.hasPrefix("sensor.") || device.detail == nil {
                        Text(LocalizedStringKey(Self.states[device.state] ?? device.state))
                    }
                    if let detail = device.detail { Text(verbatim: detail) }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let action = device.action {
                Button(LocalizedStringKey(Self.actions[action] ?? action)) { run() }
                    .disabled(busy).controlSize(.small)
            }
        }
        .lineLimit(1).padding(10).frame(maxWidth: .infinity, minHeight: 62)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .help(device.id)
    }

    private static let actions = ["smart":"智能模式", "status":"读取", "run":"运行", "turn_off":"关闭", "turn_on":"开启", "start":"清扫", "return_to_base":"回充"]
    private static let states = ["online":"在线", "imported":"已导入", "home":"在家", "not_home":"离家", "shortcut":"快捷指令", "on":"已开启", "off":"已关闭", "unknown":"未知", "unavailable":"不可用",
                                 "docked":"已停靠", "cleaning":"清扫中", "returning":"回充中", "paused":"已暂停",
                                 "idle":"待机", "heat":"制热", "cool":"制冷", "auto":"自动", "dry":"除湿", "fan_only":"送风"]
}

private struct LocalHomeSettings: View {
    @AppStorage(LocalHomeItem.key) private var data = Data()
    @State private var name = ""
    @State private var address = ""
    @State private var shortcut = ""
    @State private var choices: [String] = []
    @State private var message = ""
    @State private var loading = false

    private var items: [LocalHomeItem] { LocalHomeItem.items(data) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(items) { item in
                HStack {
                    Image(systemName: item.address == nil ? "command" : "lightbulb.fill")
                    Text(verbatim: item.name)
                    if let ip = item.address { Text(verbatim: ip).foregroundStyle(.secondary) }
                    Spacer()
                    Button("移除", role: .destructive) { save(items.filter { $0.id != item.id }) }
                }
            }
            if !items.isEmpty { Divider() }
            Label("局域网直连 · Yeelight", systemImage: "lightbulb").font(.headline)
            Text("仅适用于已开启局域网控制的兼容灯具。请在可信家庭网络中填写灯具的内网 IPv4 地址。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("灯具名称", text: $name)
                TextField("192.168.1.20", text: $address)
                Button("添加灯具") {
                    let ip = address.trimmingCharacters(in: .whitespaces)
                    guard LocalHomeItem.validAddress(ip) else { message = "请输入有效的内网 IPv4 地址"; return }
                    if add(LocalHomeItem(name: name, address: ip)) { name = ""; address = "" }
                }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || address.isEmpty)
            }
            Divider()
            Label("Mac 快捷指令", systemImage: "command").font(.headline)
            Text("先在这台 Mac 上试运行场景。仅添加你信任的指令，点击运行会立即执行。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("快捷指令名称", text: $shortcut)
                if !choices.isEmpty {
                    Menu("选择") {
                        ForEach(choices, id: \.self) { choice in
                            Button { shortcut = choice } label: { Text(verbatim: choice) }
                        }
                    }.fixedSize()
                }
                Button("读取列表") {
                    loading = true
                    Task {
                        defer { loading = false }
                        do {
                            choices = try await MacShortcuts.execute(name: nil)
                            message = choices.isEmpty ? "未找到快捷指令" : ""
                        } catch { message = "无法读取列表，可手动输入名称" }
                    }
                }.disabled(loading)
                Button("添加场景") {
                    if add(LocalHomeItem(name: shortcut, address: nil)) { shortcut = "" }
                }.disabled(shortcut.trimmingCharacters(in: .whitespaces).isEmpty || shortcut.hasPrefix("-"))
            }
            if !message.isEmpty { Text(LocalizedStringKey(message)).foregroundStyle(.secondary) }
        }
    }

    private func add(_ item: LocalHomeItem) -> Bool {
        guard !items.contains(where: { $0.id == item.id }) else { message = "已添加该设备或场景"; return false }
        save(items + [item])
        return true
    }

    private func save(_ updated: [LocalHomeItem]) {
        if let encoded = try? JSONEncoder().encode(updated) { data = encoded; message = "" }
    }
}
