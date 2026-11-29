import AppKit
import Combine
import SwiftUI

@MainActor private struct LyricsOverlayContent: View {
    @ObservedObject var store: LyricsStore
    let hidesNotchPanel: Bool

    var body: some View {
        if hidesNotchPanel {
            let protectedPadding = max(0, LyricsDisplayMetrics.topInset(store.appearance) - max(0, store.appearance.gap))
            content.mask(alignment: .top) { Rectangle().padding(.top, protectedPadding) }
        } else {
            content
        }
    }

    private var content: some View {
        Group {
            if store.previewing {
                LyricsDisplayView(document: .demo, appearance: store.appearance, elapsed: { _ in 0 }, demo: true)
            } else if let document = store.document {
                LyricsDisplayView(document: document, appearance: store.appearance, elapsed: { store.elapsed(at: $0) }, playing: store.isPlaybackProgressing, spectrum: store.spectrum)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}

@MainActor final class LyricsOverlayController {
    private let model: AppModel
    private let panel: NSPanel
    private var subscriptions = Set<AnyCancellable>()
    private var asleep = false
    private var refreshPending = false
    private var measuredDocument: LyricsDocument?
    private var measuredAppearance: LyricsAppearance?
    private var measuredWidth: CGFloat = 0
    private var measuredHeight: CGFloat = 100
    init(model: AppModel) {
        self.model = model
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
        panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
        model.lyrics.objectWillChange.sink { [weak self] in
            // Published emits before assignment; update visibility with the committed values.
            self?.scheduleRefresh()
        }.store(in: &subscriptions)
        model.$hidesNotchPanel.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &subscriptions)
        model.$panelState.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &subscriptions)
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: event).sink { [weak self] _ in self?.asleep = true; self?.refresh() }.store(in: &subscriptions)
        }
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: event).sink { [weak self] _ in self?.asleep = false; self?.refresh() }.store(in: &subscriptions)
        }
        refresh()
    }
    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in self?.refreshPending = false; self?.refresh() }
    }
    private func refresh() {
        let store = model.lyrics
        let hidesNotchPanel = model.hidesNotchPanel
        guard !asleep, hidesNotchPanel || model.panelState.mode == .compact,
              store.previewing || (store.appearance.enabled && store.document != nil && store.canSynchronize),
              let screen = NotchScreen.lyricsDisplay(hidesNotchPanel: hidesNotchPanel) else {
            store.setSpectrumVisible(false)
            panel.orderOut(nil)
            // Remove the animated tree as well as the window while hidden.
            panel.contentView = nil
            return
        }
        store.setSpectrumVisible(!store.previewing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let width = min(LyricsDisplayMetrics.width(contentWidth: store.appearance.width, appearance: store.appearance), screen.frame.width - 8)
        let document = store.previewing ? LyricsDocument.demo : store.document ?? .demo
        // Single-line metrics no longer require shaping every lyric in the song
        // synchronously before its first frame can appear.
        if measuredDocument != document || measuredAppearance != store.appearance || measuredWidth != width {
            measuredHeight = LyricsDisplayMetrics.maximumHeight(store.appearance)
            measuredDocument = document; measuredAppearance = store.appearance; measuredWidth = width
        }
        let menu = NotchLayout.menuBarHeight(screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
        let topOffset = NotchLayout.lyricsTopOffset(
            menuBarHeight: menu,
            safeAreaTop: screen.safeAreaInsets.top,
            gap: store.appearance.gap,
            hidesNotchPanel: hidesNotchPanel
        )
        let inset = LyricsDisplayMetrics.topInset(store.appearance)
        let top = screen.frame.maxY - topOffset + inset
        let height = min(max(1, top - screen.frame.minY), measuredHeight)
        let frame = NSRect(x: screen.frame.midX - width / 2, y: top - height, width: width, height: height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if let hosting = panel.contentView as? NSHostingView<LyricsOverlayContent> {
            if hosting.rootView.hidesNotchPanel != hidesNotchPanel {
                hosting.rootView = LyricsOverlayContent(store: store, hidesNotchPanel: hidesNotchPanel)
            }
        } else {
            let hosting = NSHostingView(rootView: LyricsOverlayContent(store: store, hidesNotchPanel: hidesNotchPanel))
            hosting.sizingOptions = []
            panel.contentView = hosting
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

enum NotchScreen {
    @MainActor static var preferred: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    @MainActor static func lyricsDisplay(hidesNotchPanel: Bool) -> NSScreen? {
        if hidesNotchPanel, let builtIn = NSScreen.screens.first(where: { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }) {
            return builtIn
        }
        return preferred
    }
}
