import AppKit
import SwiftUI

struct LyricsSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store: LyricsStore
    @ObservedObject private var appleMusicAccount = AppleMusicAccount.shared
    private enum AppearanceTab: String, CaseIterable {
        case typography = "字体与位置"
        case color = "配色与质感"
        case motion = "逐字动画"
        case ornaments = "两侧提示"
    }

    @State private var appearanceTab: AppearanceTab = .typography
    @State private var previewWidth: CGFloat = 500
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previewPaused = false
    @State private var lightPreview = false
    @State private var selectedPlayers = PlaybackPlayerPreference.selectedPlayers
    init(model: AppModel) { self.model = model; store = model.lyrics }
    var body: some View {
        SettingsPage(title: "歌词显示", subtitle: "让歌词在刘海下方随音乐流动。", symbol: "text.quote") {
            SettingsGroup(title: "外观与特效") {
                Toggle("启用歌词显示", isOn: $store.appearance.enabled)
                Toggle("隐藏刘海面板", isOn: $model.hidesNotchPanel)
                Text("隐藏 Notch Triage 的刘海面板后，歌词仍可显示在屏幕顶部区域下方。可从菜单栏音符图标恢复面板。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Image(systemName: store.document == nil ? "music.note" : "checkmark.circle.fill")
                        .foregroundStyle(store.document == nil ? Color.secondary : Color.green)
                    Text(model.localized(store.status)).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    if store.media != .idle {
                        Text("播放器").foregroundStyle(.tertiary)
                        Text(model.localized(store.media.sourceName))
                    }
                    if let document = store.document {
                        if store.media != .idle {
                            Divider().frame(height: 12).padding(.horizontal, 4)
                        }
                        Text("歌词来源").foregroundStyle(.tertiary)
                        Text(model.localized(document.source))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                preview
                HStack {
                    Button { lightPreview.toggle() } label: {
                        Image(systemName: lightPreview ? "moon" : "sun.max")
                    }.buttonStyle(.borderless)
                    .help(model.localized(lightPreview ? "切换至深色预览" : "切换至浅色预览"))
                    .accessibilityLabel(model.localized(lightPreview ? "切换至深色预览" : "切换至浅色预览"))
                    Button { previewPaused.toggle() } label: {
                        Image(systemName: previewPaused ? "play.fill" : "pause.fill")
                    }.buttonStyle(.borderless)
                    .help(model.localized(previewPaused ? "继续示意" : "暂停示意"))
                    .accessibilityLabel(model.localized(previewPaused ? "继续示意" : "暂停示意"))
                    Spacer()
                    Button(store.previewing ? "结束桌面预览" : "在桌面预览 30 秒") { store.togglePreview() }
                }
                Divider()
                Picker("外观与特效", selection: $appearanceTab) {
                    ForEach(AppearanceTab.allCases, id: \.self) { tab in
                        Text(LocalizedStringKey(tab.rawValue)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                switch appearanceTab {
                case .typography: typographyOptions
                case .color: colorOptions
                case .motion: motionOptions
                case .ornaments: ornamentOptions
                }
                Divider()
                Button("恢复歌词外观默认值", action: resetAppearance)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
            SettingsGroup(title: "播放器与账户") {
                if store.media != .idle {
                    SettingsStatusRow(title: store.media.sourceName,
                                      subtitle: "\(store.media.title) · \(store.media.artist)",
                                      symbol: "music.note", tint: .green)
                    Text("播放进度：\(store.progressSourceLabel) · 歌词：\(store.document?.source ?? "查找中")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup {
                    ForEach(PlaybackPlayerPreference.allCases) { player in
                        Toggle(player.title, isOn: Binding(
                            get: { selectedPlayers.contains(player) },
                            set: { enabled in
                                if enabled { selectedPlayers.insert(player) }
                                else if selectedPlayers.count > 1 { selectedPlayers.remove(player) }
                                model.selectPlaybackPlayers(selectedPlayers)
                            }
                        ))
                    }
                } label: {
                    HStack {
                        Text("播放器")
                        Spacer()
                        Text(String(format: model.localized("已选择 %d 个"), selectedPlayers.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("自动识别跟随系统播放源。只选 Apple Music、Spotify 或单个浏览器时可直连；多选时按系统当前播放源取舍。")
                    .font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("浏览器连接说明") {
                    Text("浏览器播放头需要 macOS 自动化授权，并在浏览器中开启「允许通过 Apple 事件执行 JavaScript」。应用读取各窗口的活动标签页；未授权时，自动识别可沿用系统进度，仅指定浏览器则无法直连。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Label(appleMusicAccount.isConnected ? "Apple Music 在线歌词已连接" : "Apple Music 在线歌词未连接",
                          systemImage: appleMusicAccount.isConnected ? "checkmark.circle.fill" : "link")
                        .foregroundStyle(appleMusicAccount.isConnected ? Color.green : Color.secondary)
                    Spacer()
                    if appleMusicAccount.isConnected {
                        Button("断开") { appleMusicAccount.disconnect(); store.retry() }
                    } else {
                        Button(appleMusicAccount.isConnecting ? "连接中…" : "连接 Apple Music") {
                            appleMusicAccount.connect()
                        }.disabled(appleMusicAccount.isConnecting)
                    }
                }
                .onChange(of: appleMusicAccount.isConnected) { _, _ in store.retry() }
                if let message = appleMusicAccount.message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                Text("连接后可查询 Apple Music 在线歌词；需有效订阅。令牌仅存本机钥匙串。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SettingsGroup(title: "歌词来源") {
                Picker("自动选词方式", selection: $store.sourcePreferences.mode) {
                    ForEach(LyricsSourceSelectionMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text("自动选择优先使用真实逐字歌词，再比较歌曲版本匹配度；需要固定来源时可按下方顺序查找。")
                    .font(.caption).foregroundStyle(.secondary)
                DisclosureGroup {
                    ForEach(store.sourcePreferences.order, id: \.self) { source in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Toggle(source.title, isOn: Binding(
                                    get: { store.sourcePreferences.enabled.contains(source) },
                                    set: { store.setSource(source, enabled: $0) }
                                ))
                                if let state = store.sourceStatus[source] {
                                    Text(model.localized(state)).font(.caption).foregroundStyle(.secondary)
                                        .padding(.leading, 19)
                                }
                            }
                            Spacer(minLength: 0)
                            if store.sourcePreferences.mode == .priority {
                                Button { store.moveSource(source, by: -1) } label: { Image(systemName: "chevron.up") }
                                    .disabled(store.sourcePreferences.order.first == source)
                                    .help("提高来源优先级")
                                Button { store.moveSource(source, by: 1) } label: { Image(systemName: "chevron.down") }
                                    .disabled(store.sourcePreferences.order.last == source)
                                    .help("降低来源优先级")
                            }
                        }
                    }
                    Text("Apple Music 本地歌词仅在 Music.app 播放且已留下歌词缓存时可用；未命中会继续查询已启用的在线来源。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("酷狗本地歌词仅在酷狗播放、客户端已下载 KRC 时可用；没有缓存会继续查询其他来源。")
                        .font(.caption).foregroundStyle(.secondary)
                } label: {
                    HStack {
                        Text("来源列表")
                        Spacer()
                        Text(String(format: model.localized("已启用 %d 个"), store.sourcePreferences.enabled.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            SettingsGroup(title: "同步与纠错") {
                HStack {
                    Button("重新查找") { store.retry() }.disabled(!store.appearance.enabled)
                    Button("重新自动匹配") { store.rematch() }
                        .disabled(!store.appearance.enabled || store.media == .idle)
                    Button("导入歌词…") { store.importLyrics() }
                }
                if let feedback = store.rematchFeedback {
                    Text(feedback).font(.caption).foregroundStyle(.secondary)
                }
                if !store.candidates.isEmpty {
                    Menu {
                        Button("自动选择") { store.selectCandidate(nil) }
                        Divider()
                        ForEach(store.candidates, id: \.selectionID) { candidate in
                            Button("\(candidate.source) · \(candidate.matchedTitle ?? store.media.title) — \(candidate.matchedArtist ?? store.media.artist) · \(candidate.matchedAlbum ?? "专辑未知") · \(candidate.hasWordTiming ? "逐字" : "逐行")") {
                                store.selectCandidate(candidate.selectionID)
                            }
                        }
                    } label: {
                        Label(store.selectedCandidateID == nil ? "选择歌词版本" : "已固定歌词版本", systemImage: "list.bullet.rectangle")
                    }
                    Text("找错版本时可手动固定；选择“自动选择”恢复逐字优先的自动匹配。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                slider("歌词提前量", value: $store.appearance.offset, range: -5...5, suffix: "s")
                DisclosureGroup("同步说明与隐私") {
                    Text("启用的在线来源会收到歌名和歌手；匹配时还会核对可获得的专辑与时长。优先使用真实逐字时间轴；仅有逐行歌词时默认整句显示。支持导入 LRC、增强 LRC、YRC，以及解码后的 QRC、KRC。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("正值使歌词提前，负值使歌词延后。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func resetAppearance() {
        var defaults = LyricsAppearance()
        defaults.enabled = store.appearance.enabled
        defaults.offset = store.appearance.offset
        store.appearance = defaults
    }

    @ViewBuilder private var typographyOptions: some View {
        Picker("字体", selection: $store.appearance.fontFamily) {
            Text("系统字体").tag("System")
            ForEach(NSFontManager.shared.availableFontFamilies.sorted(), id: \.self) { Text($0).tag($0) }
        }
        Picker("字重", selection: option(\.fontWeight, resolved: \.weight)) {
            ForEach(LyricsFontWeight.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
        }
        slider("字间距", value: option(\.tracking, resolved: \.letterSpacing), range: 0...12, suffix: "pt")
        slider("字号", value: $store.appearance.fontSize, range: 8...120, suffix: "pt")
        Picker("中文显示", selection: Binding(get: { store.appearance.variant }, set: { store.appearance.chineseVariant = $0 })) {
            ForEach(LyricsChineseVariant.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
        }
        DisclosureGroup("下一句、译文与罗马音") {
            Toggle("显示下一句", isOn: $store.appearance.showNext)
            Toggle("显示歌词译文", isOn: option(\.showTranslation, resolved: \.showsTranslation))
            Toggle("显示罗马音", isOn: option(\.showRomanization, resolved: \.showsRomanization))
            if store.appearance.showsSupportingLines {
                slider("辅助行字号", value: option(\.secondaryScale, resolved: \.supportingScale), range: 0.65...1.6, suffix: "")
                slider("辅助行不透明度", value: option(\.secondaryOpacity, resolved: \.supportingOpacity), range: 0.2...1, suffix: "")
                ColorPicker("辅助行颜色", selection: customColor(\.secondaryColor, resolved: \.supportingColor))
                if store.appearance.secondaryColor != nil {
                    Button("辅助行跟随待唱颜色") { store.appearance.secondaryColor = nil }
                }
            }
        }
        let screenWidth = NotchScreen.lyricsDisplay(hidesNotchPanel: model.hidesNotchPanel)?.frame.width ?? 1440
        let widthRange = LyricsDisplayMetrics.contentWidthRange(store.appearance, screenWidth: screenWidth)
        if widthRange.lowerBound < widthRange.upperBound {
            slider("长句显示宽度", value: clamped($store.appearance.width, widthRange), range: widthRange, suffix: "pt")
        }
        if model.hidesNotchPanel {
            slider("距顶部区域间隔", value: Binding(
                get: { max(0, store.appearance.gap) },
                set: { store.appearance.gap = $0 }
            ), range: 0...160, suffix: "pt")
        } else {
            slider("距刘海间隔", value: $store.appearance.gap, range: -30...160, suffix: "pt")
            Text("长句保持单行并横向滚动；展开刘海面板时暂时隐藏歌词。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var colorOptions: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(LyricsLightPreset.allCases.filter { $0 != .custom }, id: \.self) { preset in
                presetCard(preset)
            }
        }
        Text("配色预设应用于主行文字与柔光。")
            .font(.caption).foregroundStyle(.secondary)
        DisclosureGroup("自定义颜色与柔光") {
            ColorPicker("光效主色", selection: colorBinding(\.highlight))
            ColorPicker("光效尾色", selection: Binding(get: { store.appearance.endColor.color }, set: {
                store.appearance.glowEnd = RingColor($0); store.appearance.lightPreset = .custom
            }))
            ColorPicker("待唱颜色", selection: colorBinding(\.resting))
            slider("光效强度", value: $store.appearance.glow, range: 0...1, suffix: "")
            if store.appearance.glow > 0 {
                slider("柔光范围", value: option(\.glowSpread, resolved: \.spread), range: 0...1, suffix: "")
            }
        }
        DisclosureGroup("描边、阴影与底板") {
            slider("描边粗细", value: option(\.outlineWidth, resolved: \.outline), range: 0...5, suffix: "pt")
            if store.appearance.outline > 0 {
                ColorPicker("描边颜色", selection: customColor(\.outlineColor, resolved: \.outlineTint))
            }
            slider("文字阴影", value: option(\.shadowStrength, resolved: \.shadow), range: 0...1, suffix: "")
            slider("主行底板不透明度", value: option(\.backdropOpacity, resolved: \.backdrop), range: 0...0.85, suffix: "")
            if store.appearance.backdrop > 0 {
                ColorPicker("主行底板颜色", selection: customColor(\.backdropColor, resolved: \.backdropTint))
            }
        }
    }

    @ViewBuilder private var motionOptions: some View {
        Picker("歌词视觉效果", selection: Binding(get: { store.appearance.style }, set: { store.appearance.visualStyle = $0 })) {
            ForEach(LyricsVisualStyle.allCases, id: \.self) { style in
                Text(LocalizedStringKey(style.title)).tag(style)
            }
        }.pickerStyle(.segmented)
        Text(LocalizedStringKey(store.appearance.style.detail))
            .font(.caption).foregroundStyle(.secondary)
        if reduceMotion {
            Text("系统已开启“减少动态效果”，逐字位移与换行动画已停用。")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Picker("高亮形式", selection: $store.appearance.motion) {
                ForEach(LyricsAnimation.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
            }.pickerStyle(.segmented)
            Text(LocalizedStringKey(motionDescription)).font(.caption).foregroundStyle(.secondary)
            if store.appearance.motion == .wave {
                slider("波浪高度", value: $store.appearance.lift, range: 0...40, suffix: "pt")
            }
            if store.appearance.motion == .dock {
                slider("放大幅度", value: option(\.dockScale, resolved: \.dockAmount), range: 0.1...1.2, suffix: "")
            }
            if store.appearance.style == .elastic {
                slider("弹性强度", value: option(\.elasticStrength, resolved: \.elasticity), range: 0...1.5, suffix: "")
            }
            Picker("换行过渡", selection: option(\.lineTransition, resolved: \.transition)) {
                ForEach(LyricsLineTransition.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
            }
            if let document = store.document, !document.hasWordTiming {
                Text(store.appearance.usesEstimatedTiming
                     ? "当前歌词按整句时间估算逐字效果。"
                     : "当前歌词只有整句时间，预览仍使用示例逐字歌词。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        DisclosureGroup("逐字时间轴") {
            Toggle("无逐字数据时估算动画", isOn: Binding(get: { store.appearance.usesEstimatedTiming }, set: { store.appearance.estimatedAnimation = $0 }))
            Text("估算会将整句时间分配给文字，不能保证与演唱同步。默认只对真实逐字数据播放逐字动画。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var ornamentOptions: some View {
        Picker("两侧效果", selection: option(\.sideEffect, resolved: \.resolvedSideEffect)) {
            ForEach(LyricsSideEffect.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
        }
        .pickerStyle(.segmented)

        switch store.appearance.resolvedSideEffect {
        case .off:
            EmptyView()
        case .interlude:
            cueStylePicker
            sidePreview {
                LyricsInterludeView(appearance: store.appearance, viewport: 108, centerY: 27, progress: 0.65)
            }
            slider("提示不透明度", value: option(\.ornamentOpacity, resolved: \.sideOpacity), range: 0.1...1, suffix: "")
        case .audio:
            Picker("律动样式", selection: option(\.ornamentStyle, resolved: \.ornament)) {
                ForEach(LyricsOrnamentStyle.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
            }
            if store.appearance.ornament == .pulse { cueStylePicker }
            if reduceMotion {
                Text("系统已开启“减少动态效果”，音乐律动已停用。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                sidePreview {
                    LyricsOrnamentsView(appearance: store.appearance, viewport: 108, centerY: 27, spectrum: nil, demonstration: true)
                }
                Text("这里使用示例信号。桌面音乐律动通过真实频谱驱动。")
                    .font(.caption).foregroundStyle(.secondary)
                slider("装饰不透明度", value: option(\.ornamentOpacity, resolved: \.sideOpacity), range: 0.1...1, suffix: "")
                slider("频谱灵敏度", value: option(\.ornamentSensitivity, resolved: \.sideSensitivity), range: 0.3...2, suffix: "")
            }
            Toggle("启用真实频谱", isOn: option(\.spectrumEnabled, resolved: \.capturesSpectrum))
            if store.appearance.capturesSpectrum {
                LyricsSpectrumStatus(spectrum: store.spectrum, model: model)
                DisclosureGroup("音频权限与连接") {
                    HStack {
                        Button("重试音频连接") { store.retrySpectrum() }
                            .disabled(!store.appearance.enabled || reduceMotion)
                        Button("系统音频权限设置") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
                        }
                    }
                    Text("频谱仅分析系统输出音频。音频不保存、不上传，也不使用麦克风。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var cueStylePicker: some View {
        Picker("两侧造型", selection: option(\.cueStyle, resolved: \.resolvedCueStyle)) {
            ForEach(LyricsCueStyle.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private func sidePreview<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(height: 54)
            .background(Color(red: 0.09, green: 0.11, blue: 0.17))
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func option<Value>(_ key: WritableKeyPath<LyricsAppearance, Value?>, resolved: KeyPath<LyricsAppearance, Value>) -> Binding<Value> {
        Binding(get: { store.appearance[keyPath: resolved] }, set: { store.appearance[keyPath: key] = $0 })
    }

    private func customColor(_ key: WritableKeyPath<LyricsAppearance, RingColor?>, resolved: KeyPath<LyricsAppearance, RingColor>) -> Binding<Color> {
        let value = option(key, resolved: resolved)
        return Binding(get: { value.wrappedValue.color }, set: { value.wrappedValue = RingColor($0) })
    }

    private func colorBinding(_ key: WritableKeyPath<LyricsAppearance, RingColor>) -> Binding<Color> {
        Binding(get: { store.appearance[keyPath: key].color }, set: {
            store.appearance[keyPath: key] = RingColor($0)
            store.appearance.lightPreset = .custom
        })
    }
    private func presetCard(_ preset: LyricsLightPreset) -> some View {
        let selected = store.appearance.lightPreset == preset
        return Button {
            var appearance = store.appearance; appearance.apply(preset); store.appearance = appearance
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(LocalizedStringKey(preset.title)).font(.callout.weight(.semibold))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(preset.colors.0.color) }
                }
                Text("让音乐流动").font(.system(size: 20, weight: .medium))
                    .foregroundStyle(LinearGradient(colors: [preset.colors.0.color, preset.colors.1.color], startPoint: .leading, endPoint: .trailing))
                    .shadow(color: preset.colors.0.color.opacity(preset == .clean ? 0 : 0.45), radius: 5)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [Color(red: 0.09, green: 0.13, blue: 0.21), Color(red: 0.14, green: 0.13, blue: 0.23)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? preset.colors.0.color.opacity(0.85) : Color.white.opacity(0.08), lineWidth: selected ? 1.5 : 0.5))
        }.buttonStyle(.plain)
        .accessibilityLabel(LocalizedStringKey(preset.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var preview: some View {
        let hidesNotchPanel = model.hidesNotchPanel
        let screen = NotchScreen.lyricsDisplay(hidesNotchPanel: hidesNotchPanel)
        let virtualWidth = min(
            LyricsDisplayMetrics.width(contentWidth: store.appearance.width, appearance: store.appearance),
            (screen?.frame.width ?? 1440) - 8
        )
        let menuHeight = screen.map {
            NotchLayout.menuBarHeight(screenFrame: $0.frame, visibleFrame: $0.visibleFrame)
        } ?? model.menuBarHeight
        let topOffset = NotchLayout.lyricsTopOffset(
            menuBarHeight: menuHeight,
            safeAreaTop: screen?.safeAreaInsets.top ?? 0,
            gap: store.appearance.gap,
            hidesNotchPanel: hidesNotchPanel
        )
        let lyricInset = topOffset - LyricsDisplayMetrics.topInset(store.appearance)
        let lyricHeight = LyricsDocument.demo.lines.map {
            LyricsDisplayMetrics.height(document: .demo, time: $0.start, appearance: store.appearance, width: virtualWidth)
        }.max() ?? 140
        let height = lyricInset + lyricHeight
        let scale = min(1, previewWidth / virtualWidth, 240 / max(1, height))
        let colors = lightPreview
            ? [Color(red: 0.94, green: 0.95, blue: 0.98), Color(red: 0.76, green: 0.82, blue: 0.91)]
            : [Color(red: 0.1, green: 0.13, blue: 0.24), Color(red: 0.2, green: 0.14, blue: 0.29)]
        return GeometryReader { geometry in
            ZStack(alignment: .top) {
                if !hidesNotchPanel {
                    UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18)
                        .fill(.black).frame(width: model.notchWidth, height: menuHeight)
                }
                LyricsDisplayView(document: .demo, appearance: store.appearance, elapsed: { _ in 0 }, playing: !previewPaused, demo: true)
                    .frame(width: virtualWidth, height: lyricHeight)
                    .offset(y: lyricInset)
            }
            .frame(width: virtualWidth, height: height, alignment: .top)
            .scaleEffect(scale, anchor: .top)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .frame(height: max(80, height * scale))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { previewWidth = $0 }
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
        .clipped()
    }
    private var motionDescription: String {
        switch store.appearance.motion {
        case .sweep: return "高亮沿文字从左向右连续推进，类似播放器的卡拉 OK。"
        case .wave: return "唱到的字发光并轻轻抬起、落下，形成连续的波浪。"
        case .dock: return "像程序坞一样，当前文字放大，邻近文字平滑过渡并向两侧让开。"
        }
    }
    private func clamped(_ value: Binding<Double>, _ range: ClosedRange<Double>) -> Binding<Double> {
        Binding(
            get: { min(range.upperBound, max(range.lowerBound, value.wrappedValue)) },
            set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) }
        )
    }
    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, suffix: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(LocalizedStringKey(title)); Spacer()
                Group {
                    if suffix.isEmpty {
                        TextField("", value: clamped(value, range), format: .percent.precision(.fractionLength(0)))
                    } else {
                        TextField("", value: clamped(value, range), format: .number.precision(.fractionLength(0...1)))
                    }
                }
                .textFieldStyle(.roundedBorder).frame(width: 70).multilineTextAlignment(.trailing)
                .accessibilityLabel(LocalizedStringKey(title))
                Text(suffix).foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }
}

private struct LyricsSpectrumStatus: View {
    @ObservedObject var spectrum: LyricsSpectrum
    @ObservedObject var model: AppModel
    var body: some View { Text(model.localized(spectrum.status)).font(.caption).foregroundStyle(.secondary) }
}
