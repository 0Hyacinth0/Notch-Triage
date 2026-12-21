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
    @ObservedObject var model: AppModel
    @AppStorage(SavedHome.revision) private var revision = ""
    @AppStorage(HomeDashboard.selectionKey) private var pets = ""
    @AppStorage(HomeDashboard.pathKey) private var path = ""
    @State private var candidates = [String: String]()
    @State private var search = ""
    @State private var copied = false
    @State private var savedAddress = ""
    @State private var address = ""
    @State private var token = ""
    @State private var status = ""
    @State private var test: Task<Void, Never>?
    @State private var client: HomeAssistant?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("智能家庭", systemImage: "house.fill").font(.title.bold())
            Toggle("在刘海面板显示家庭", isOn: Binding(
                get: { model.homeEnabled },
                set: { model.setHomeEnabled($0) }
            ))
            Text("关闭后保留连接与设备设置。")
                .font(.callout).foregroundStyle(.secondary)
            Text("Home Assistant").font(.title2.bold())
            VStack(alignment: .leading, spacing: 12) {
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
                                    pets = ""; path = ""; candidates = [:]; savedAddress = ""
                                    address = ""
                                    token = ""
                                    status = ""
                                } catch { status = SavedHome.message(error) }
                            }.disabled(test != nil)
                        }
                    }
                    if !status.isEmpty { Text(LocalizedStringKey(status)).foregroundStyle(.secondary) }
            }
            if !revision.isEmpty { dashboardSettings }
            Divider()
            DisclosureGroup("在 HA 中安装集成") {
                VStack(alignment: .leading, spacing: 9) {
                    Link("Xiaomi Home", destination: URL(string: "https://github.com/XiaoMi/ha_xiaomi_home")!)
                    Link("PetKit · 设备状态", destination: URL(string: "https://github.com/RobertD502/home-assistant-petkit")!)
                    Link("PetKit · 抓拍与录像", destination: URL(string: "https://github.com/fcapuano/homeassistant_petkit_repository")!)
                    Text("小佩集成按型号选择一种。直播需要独立可用的视频源，录像可能需要订阅。")
                    Link("华为 AX3 Pro · Huawei Router", destination: URL(string: "https://github.com/c3h3-ci/ha-huawei-router")!)
                    Link("荣耀路由 3 · Honor X3", destination: URL(string: "https://github.com/juacas/honor_x3")!)
                    Text("路由器集成需要 HA 能访问家庭局域网。")
                }.font(.callout).padding(.vertical, 8)
            }
            DisclosureGroup("其他本机操作") { LocalHomeSettings() }
        }
        .textFieldStyle(.roundedBorder)
        .onAppear {
            if !revision.isEmpty {
                address = SavedHome.read()?.address ?? ""
                savedAddress = address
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

    private var dashboardSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Label("喵星中控", systemImage: "pawprint.fill").font(.headline)
            TextField("仪表盘路径，如 /dashboard-cats/pets", text: $path)
            if let url = HomeDashboard.url(address: savedAddress, path: path) {
                Link("打开完整仪表盘", destination: url)
            } else { Text("请填写同一台 HA 上的路径，不含域名。").foregroundStyle(.orange) }
            Button("从 HA 加载可选实体") {
                guard let saved = SavedHome.read() else { status = "钥匙串操作失败，请重试"; return }
                verify(saved, save: false)
            }.disabled(test != nil)
            if !candidates.isEmpty {
                TextField("搜索设备名称或实体 ID", text: $search)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(candidates.keys.sorted().filter {
                            search.isEmpty || $0.localizedCaseInsensitiveContains(search) ||
                            (candidates[$0] ?? "").localizedCaseInsensitiveContains(search)
                        }, id: \.self) { id in
                            Toggle(isOn: Binding(get: { HomeDashboard.selected(pets).contains(id) },
                                set: { enabled in
                                    var ids = HomeDashboard.selected(pets)
                                    if enabled { ids.insert(id) } else { ids.remove(id) }
                                    pets = ids.sorted().joined(separator: ",")
                                    copied = false
                                })) {
                                VStack(alignment: .leading) {
                                    Text(verbatim: candidates[id] ?? id)
                                    Text(verbatim: id).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }.frame(height: 172)
            }
            if !pets.isEmpty {
                HStack {
                    Button(copied ? "已复制配置" : "复制仪表盘配置") {
                        if let config = try? HomeDashboard.config(HomeDashboard.selected(pets)) {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(config, forType: .string)
                        }
                    }
                    Button("清空选择") { pets = ""; copied = false }
                }
                Text("在 HA 新建空白仪表盘，打开原始配置编辑器粘贴并保存。不要覆盖已有仪表盘。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func verify() {
        verify(HomeAccount(address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                           token: token.trimmingCharacters(in: .whitespacesAndNewlines)), save: true)
    }

    private func verify(_ account: HomeAccount, save: Bool) {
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
                        if !save {
                            candidates = connection.candidates
                            status = candidates.isEmpty ? "未发现支持的设备" : ""
                            return
                        }
                        let value = String(decoding: try JSONEncoder().encode(account), as: UTF8.self)
                        try SavedHome.credentials.save(value, for: SavedHome.key)
                        if savedAddress != account.address { pets = ""; path = ""; copied = false }
                        savedAddress = account.address
                        candidates = connection.candidates
                        revision = UUID().uuidString
                        address = account.address
                        token = ""
                        status = devices.isEmpty && candidates.isEmpty ? "连接已保存，未发现支持的设备" : "验证成功，连接已保存"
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

    func connect(local: [LocalHomeItem]? = nil, selected: Set<String> = []) async {
        stop()
        do {
            let source: any HomeProvider
            if let local { source = LocalHomeProvider(items: local) }
            else if let account = SavedHome.read() { source = try HomeAssistant(account, selected: selected) }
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
    let isClosing: Bool
    private struct LiveCamera {
        let device: HomeDevice
        let account: HomeAccount
    }

    @State private var liveCamera: LiveCamera?
    let configure: () -> Void
    @AppStorage(SavedHome.revision) private var revision = ""
    @StateObject private var store = HomePanelStore()
    @State private var retry = 0
    @AppStorage(HomeDashboard.selectionKey) private var pets = ""
    @AppStorage(HomeDashboard.pathKey) private var path = ""
    @State private var address = ""

    @AppStorage(LocalHomeItem.key) private var data = Data()
    @StateObject private var local = HomePanelStore()

    var body: some View {
        VStack(spacing: 10) {
            if revision.isEmpty && LocalHomeItem.items(data).isEmpty {
                Spacer()
                Image(systemName: "house.fill").font(.largeTitle).foregroundStyle(.secondary)
                Text("连接 Home Assistant，查看和控制家庭设备")
                Button("配置智能家庭", action: configure)
                Spacer()
            } else {
                HStack {
                    Text("我的设备与场景").font(.headline)
                    Spacer()
                    if !revision.isEmpty, let url = HomeDashboard.url(address: address, path: path) {
                        Link("完整仪表盘", destination: url)
                    }
                    Button("管理", action: configure)
                    Button { retry += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .help("重新连接")
                }
                if let liveCamera, !isClosing, !revision.isEmpty {
                    cameraPreview(liveCamera)
                }
                ScrollView {
                    if !revision.isEmpty {
                        HStack {
                            Circle().fill(store.connected ? Color.green : .secondary).frame(width: 7, height: 7)
                            Text("Home Assistant").font(.subheadline)
                            Spacer()
                        }
                        group(store)
                    }
                    if !LocalHomeItem.items(data).isEmpty { group(local) }
                }
            }
        }
        .task(id: [revision, pets, String(retry)]) {
            if revision.isEmpty { store.stop() }
            else {
                address = SavedHome.read()?.address ?? ""
                await store.connect(selected: HomeDashboard.selected(pets))
            }
        }
        .task(id: LocalHomeItem.items(data).map(\.id) + [String(retry)]) {
            await local.connect(local: LocalHomeItem.items(data))
        }
        .onChange(of: isClosing) { _, closing in if closing { liveCamera = nil } }
        .onChange(of: revision) { _, _ in liveCamera = nil }
        .onDisappear { store.stop(); local.stop() }
    }

    private func cameraPreview(_ liveCamera: LiveCamera) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: liveCamera.device.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Button("关闭直播") { self.liveCamera = nil }
            }
            HomeCameraView(account: liveCamera.account, entityID: liveCamera.device.id)
                .id(liveCamera.device.id)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxHeight: 264)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder private func group(_ source: HomePanelStore) -> some View {
        if !source.message.isEmpty { Text(LocalizedStringKey(source.message)).foregroundStyle(.secondary) }
        if source.connected {
            if source.devices.isEmpty { Text("未发现支持的设备").foregroundStyle(.secondary) }
            let ids = HomeDashboard.selected(pets)
            let pinned = source.devices.filter { ids.contains($0.id) }
            if !pinned.isEmpty {
                Label("喵星中控", systemImage: "pawprint.fill").font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                tiles(pinned, source)
                Divider()
            }
            tiles(source.devices.filter { !ids.contains($0.id) }, source)
        } else if source.message.isEmpty { ProgressView() }
    }

    private func tiles(_ devices: [HomeDevice], _ source: HomePanelStore) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(devices) { device in
                if device.id.hasPrefix("camera.") {
                    HomeTile(device: device, busy: false, actionTitle: "看直播") {
                        guard let account = SavedHome.read() else { return }
                        liveCamera = LiveCamera(device: device, account: account)
                    }
                } else {
                    HomeTile(device: device, busy: source.busy.contains(device.id),
                             actionTitle: device.action.map { HomeTile.actions[$0] ?? $0 }) {
                        source.run(device)
                    }
                }
            }
        }
    }
}

private struct HomeTile: View {
    let device: HomeDevice
    let busy: Bool
    let actionTitle: String?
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
            if let actionTitle {
                Button(LocalizedStringKey(actionTitle)) { run() }
                    .disabled(busy).controlSize(.small)
            }
        }
        .lineLimit(1).padding(10).frame(maxWidth: .infinity, minHeight: 62)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .help(device.id)
    }

    static let actions = ["smart":"智能模式", "status":"读取", "run":"运行", "turn_off":"关闭", "turn_on":"开启", "start":"清扫", "return_to_base":"回充"]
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
