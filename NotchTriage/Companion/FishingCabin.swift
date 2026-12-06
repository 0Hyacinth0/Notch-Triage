import AppKit
import Combine
import SwiftUI

@MainActor final class FishingCabinController: NSObject {
    private struct Placement: Codable {
        var displayID: UInt32
        var x: CGFloat
        var y: CGFloat

        func origin(in frame: CGRect, panelSize: CGSize) -> CGPoint {
            CGPoint(
                x: frame.minX + x * max(0, frame.width - panelSize.width),
                y: frame.minY + y * max(0, frame.height - panelSize.height))
        }
    }
    private static let placementKey = "NotchTriage.Fishing.placement"
    private let panel = NSPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
    private let state = FishingCabinState()
    private let store: CompanionStore
    private let basketWindow = NSPanel(
        contentRect: CGRect(x: 0, y: 0, width: 538, height: 530),
        styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
    private var subscriptions = Set<AnyCancellable>()
    private var screenTimer: Timer?
    private var animationTimer: Timer?
    private var asleep = false
    private var placement: Placement?
    private var lastVisibleFrame: CGRect?
    private var dragOffset: CGPoint?

    init(store: CompanionStore) {
        self.store = store
        if let data = UserDefaults.standard.data(forKey: Self.placementKey) {
            placement = try? JSONDecoder().decode(Placement.self, from: data)
        }
        super.init()
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = FishingCabinHostingView(rootView: FishingCabinView(
            store: store, state: state,
            onResize: { [weak self] in self?.resize() },
            onDrag: { [weak self] event in self?.drag(with: event) }))
        host.sizingOptions = []
        panel.contentView = host
        panel.setAccessibilityLabel("钓鱼小屋")

        basketWindow.title = "鱼篓、图鉴与小铺"
        basketWindow.contentMinSize = CGSize(width: 420, height: 390)
        basketWindow.isReleasedWhenClosed = false
        basketWindow.hidesOnDeactivate = false
        basketWindow.contentView = NSHostingView(rootView: FishingCollectionView(state: state))
        basketWindow.center()
        store.openFishBasket = { [weak self] in self?.showBasket() }
        if state.hasHiddenCatch { store.meetRiverCompanion() }
        state.$phase.sink { [weak self] phase in
            guard phase == .landed, let self, self.state.hookedFish?.species.isHidden == true else { return }
            if self.state.hasHiddenCatch { self.store.meetRiverCompanion() }
        }.store(in: &subscriptions)
        store.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.refresh() }
        }.store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.publisher(for: name).sink { [weak self] _ in
                self?.asleep = true
                self?.hide()
                self?.basketWindow.orderOut(nil)
            }.store(in: &subscriptions)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.publisher(for: name).sink { [weak self] _ in
                self?.asleep = false
                self?.refresh()
            }.store(in: &subscriptions)
        }
        screenTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if let screenTimer { RunLoop.main.add(screenTimer, forMode: .common) }
        refresh()
    }

    func stop() {
        subscriptions.removeAll()
        screenTimer?.invalidate()
        screenTimer = nil
        store.openFishBasket = nil
        hide()
        basketWindow.orderOut(nil)
    }

    private func showBasket() {
        guard !asleep else { return }
        NSApp.activate(ignoringOtherApps: true)
        basketWindow.makeKeyAndOrderFront(nil)
    }

    private func refresh() {
        let preferred = NSScreen.screens.first { displayID(for: $0) == store.preferredDisplayID }
        guard store.enabled, !store.fishingCabinHidden, !asleep,
              let screen = display ?? preferred ?? NotchScreen.preferred,
              !isFullscreen(on: screen) else {
            hide()
            return
        }
        show(on: screen)
    }

    private func isFullscreen(on screen: NSScreen) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let top = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let target = CGRect(x: screen.frame.minX, y: top - screen.frame.maxY,
                            width: screen.frame.width, height: screen.frame.height)
        return windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? Int32 == front.processIdentifier,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            let overlap = frame.intersection(target)
            return overlap.width >= target.width - 2 && overlap.height >= target.height - 2
        }
    }

    var display: NSScreen? {
        guard let placement else { return nil }
        return NSScreen.screens.first { displayID(for: $0) == placement.displayID }
    }

    private func displayID(for screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func visibleFrame(for screen: NSScreen) -> CGRect {
        screen.visibleFrame.insetBy(dx: 4, dy: 4)
    }

    private var size: CGSize { CGSize(width: state.width, height: state.width + FishingCabinView.toolbarHeight) }

    func show(on screen: NSScreen) {
        let frame = visibleFrame(for: screen)
        if dragOffset == nil && (!panel.isVisible || lastVisibleFrame != frame) {
            let position = display == nil
                ? Placement(displayID: 0, x: 0.97, y: 0.08)
                : placement
            panel.setFrame(CGRect(origin: position?.origin(in: frame, panelSize: size) ?? frame.origin, size: size),
                           display: true)
            lastVisibleFrame = frame
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        guard !store.restingInNest else {
            pauseFishing()
            return
        }
        guard animationTimer == nil else { return }
        state.update(now: ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.state.update(now: ProcessInfo.processInfo.systemUptime) }
        }
        animationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
        dragOffset = nil
        pauseFishing()
    }

    private func pauseFishing() {
        animationTimer?.invalidate()
        animationTimer = nil
        state.suspend(now: ProcessInfo.processInfo.systemUptime)
    }

    private func resize() {
        state.miniature.toggle()
        guard let screen = panel.screen else { return }
        let current = panel.frame
        let origin = CGPoint(x: current.midX - size.width / 2, y: current.minY)
        place(origin, on: screen)
    }

    private func drag(with event: NSEvent) {
        let pointer = panel.convertPoint(toScreen: event.locationInWindow)
        switch event.type {
        case .leftMouseDown:
            let origin = panel.frame.origin
            dragOffset = CGPoint(x: pointer.x - origin.x, y: pointer.y - origin.y)
        case .leftMouseDragged:
            guard let offset = dragOffset else { return }
            panel.setFrameOrigin(CGPoint(x: pointer.x - offset.x, y: pointer.y - offset.y))
        case .leftMouseUp:
            guard let offset = dragOffset else { return }
            dragOffset = nil
            let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? panel.screen
            guard let screen else { return }
            place(CGPoint(x: pointer.x - offset.x, y: pointer.y - offset.y), on: screen)
        default: break
        }
    }

    private func place(_ origin: CGPoint, on screen: NSScreen) {
        let frame = visibleFrame(for: screen)
        let spaceX = max(0, frame.width - size.width)
        let spaceY = max(0, frame.height - size.height)
        let offsetX = min(spaceX, max(0, origin.x - frame.minX))
        let offsetY = min(spaceY, max(0, origin.y - frame.minY))
        panel.setFrame(CGRect(x: frame.minX + offsetX, y: frame.minY + offsetY,
                              width: size.width, height: size.height), display: true)
        lastVisibleFrame = frame
        guard let id = displayID(for: screen) else { return }
        let position = Placement(displayID: id, x: spaceX > 0 ? offsetX / spaceX : 0,
                                 y: spaceY > 0 ? offsetY / spaceY : 0)
        placement = position
        if let data = try? JSONEncoder().encode(position) {
            UserDefaults.standard.set(data, forKey: Self.placementKey)
        }
    }
}

private final class FishingCabinHostingView: NSHostingView<FishingCabinView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct FishingCabinMenuButton: View {
    @ObservedObject var store: CompanionStore

    var body: some View {
        if store.enabled {
            Button(store.fishingCabinHidden ? "显示钓鱼小屋" : "隐藏钓鱼小屋") {
                store.setFishingCabinHidden(!store.fishingCabinHidden)
            }
            Button(store.restingInNest ? "带伙伴去钓鱼" : "让伙伴回小窝", action: store.toggleNest)
            Divider()
        }
    }
}

struct FishingCabinDragArea: NSViewRepresentable {
    let onDrag: (NSEvent) -> Void

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) { view.onDrag = onDrag }

    final class DragView: NSView {
        var onDrag: ((NSEvent) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onDrag?(event) }
        override func mouseDragged(with event: NSEvent) { onDrag?(event) }
        override func mouseUp(with event: NSEvent) { onDrag?(event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
}
