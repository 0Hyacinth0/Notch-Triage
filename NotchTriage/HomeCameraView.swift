import SwiftUI
import WebKit

extension HomeAccount {
    func cameraStreamURL(_ path: String) throws -> URL {
        guard path.hasPrefix("/api/hls/"), !path.contains("\\"),
              let relative = URLComponents(string: path),
              relative.scheme == nil, relative.host == nil, relative.fragment == nil,
              !relative.path.split(separator: "/").contains(where: { $0 == ".." }),
              let url = URL(string: path, relativeTo: try cameraOrigin())?.absoluteURL else {
            throw HomeError.address
        }
        return url
    }

    func cameraOrigin() throws -> URL {
        guard var parts = URLComponents(url: try endpoint(), resolvingAgainstBaseURL: false) else {
            throw HomeError.address
        }
        parts.scheme = parts.scheme == "wss" ? "https" : "http"
        parts.path = ""
        guard let url = parts.url else { throw HomeError.address }
        return url
    }
}

struct HomeCameraView: View {
    let account: HomeAccount
    let entityID: String
    @State private var phase = Phase.connecting

    enum Phase {
        case connecting, playing, failed
    }

    var body: some View {
        ZStack {
            Color.black
            if phase != .failed {
                HomeCameraPlayer(account: account, entityID: entityID) { phase = $0 }
            }
            switch phase {
            case .connecting:
                ProgressView("正在连接直播…").colorScheme(.dark).allowsHitTesting(false)
            case .failed:
                VStack(spacing: 8) {
                    Text("暂时无法播放直播").font(.subheadline)
                    Button("重试") {
                        phase = .connecting
                    }
                }
                .colorScheme(.dark)
            case .playing:
                EmptyView()
            }
        }
    }
}

@MainActor
private struct HomeCameraPlayer: NSViewRepresentable {
    let account: HomeAccount
    let entityID: String
    let update: (HomeCameraView.Phase) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(account: account, entityID: entityID, update: update)
    }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.makeView()
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private enum Mode { case webRTC, hls }
        private let account: HomeAccount
        private let entityID: String
        private let update: (HomeCameraView.Phase) -> Void
        private let session = URLSession(configuration: .ephemeral, delegate: HomeSessionDelegate(), delegateQueue: nil)
        private weak var view: WKWebView?
        private var socket: URLSessionWebSocketTask?
        private var reader: Task<Void, Never>?
        private var timeout: Task<Void, Never>?
        private var mode = Mode.webRTC
        private var sessionID: String?
        private var nextCandidateID = 4
        private var started = false
        private var stopped = false

        init(account: HomeAccount, entityID: String, update: @escaping (HomeCameraView.Phase) -> Void) {
            self.account = account
            self.entityID = entityID
            self.update = update
        }

        func makeView() -> WKWebView {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.mediaTypesRequiringUserActionForPlayback = []
            config.preferences.javaScriptCanOpenWindowsAutomatically = false
            config.userContentController.add(self, name: "camera")
            let webView = WKWebView(frame: .zero, configuration: config)
            view = webView
            webView.navigationDelegate = self
            if let origin = try? account.cameraOrigin() {
                // Only the packaged player runs here. The HA token stays in URLSession.
                let page = Self.html.replacingOccurrences(of: "CAMERA_MEDIA_ORIGIN", with: origin.absoluteString)
                webView.loadHTMLString(page, baseURL: origin)
            }
            scheduleDeadline(seconds: 18)
            return webView
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            let isInitialDocument = !started && navigationAction.navigationType == .other
                && (url?.absoluteString == "about:blank" || url?.absoluteString == (try? account.cameraOrigin().absoluteString)
                    || url?.absoluteString == (try? account.cameraOrigin().absoluteString + "/"))
            decisionHandler(isInitialDocument ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !started, !stopped else { return }
            started = true
            reader = Task { [weak self] in
                await self?.connect()
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail() }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !stopped, message.frameInfo.isMainFrame,
                  let data = message.body as? [String: Any], let kind = data["type"] as? String else { return }
            switch kind {
            case "offer" where mode == .webRTC:
                guard let offer = data["offer"] as? String else { return }
                sendCommand(["type": "camera/webrtc/offer", "id": 2, "offer": offer])
            case "candidate" where mode == .webRTC:
                guard let candidate = data["candidate"] as? [String: Any], let sessionID else { return }
                let id = nextCandidateID
                nextCandidateID += 1
                sendCommand(["type": "camera/webrtc/candidate", "id": id, "candidate": candidate, "session_id": sessionID])
            case "playing":
                timeout?.cancel()
                update(.playing)
            case "failed":
                tryFallback()
            default:
                break
            }
        }

        private func connect() async {
            do {
                guard entityID.hasPrefix("camera."), HomeDashboard.valid(entityID) else { throw HomeError.address }
                let socket = session.webSocketTask(with: try account.endpoint())
                self.socket = socket
                socket.resume()
                guard try await receive(socket)["type"] as? String == "auth_required" else { throw HomeError.connection }
                try await send(["type": "auth", "access_token": account.token], on: socket)
                guard try await receive(socket)["type"] as? String == "auth_ok" else { throw HomeError.authentication }
                sendCommand(["id": 1, "type": "camera/webrtc/get_client_config"])
                while !Task.isCancelled, !stopped {
                    await handle(try await receive(socket))
                }
            } catch {
                if !Task.isCancelled { fail() }
            }
        }

        private func handle(_ frame: [String: Any]) async {
            guard !stopped, let id = frame["id"] as? Int else { return }
            if frame["type"] as? String == "result" {
                if frame["success"] as? Bool != true {
                    if id == 3 { fail() }
                    else if (id == 1 || id == 2) && mode == .webRTC { tryFallback() }
                    return
                }
                let result = frame["result"] as? [String: Any] ?? [:]
                if id == 1 && mode == .webRTC {
                    await tellPlayer(kind: "start", value: result)
                } else if id == 3 && mode == .hls {
                    guard let path = result["url"] as? String,
                          let url = try? account.cameraStreamURL(path) else { fail(); return }
                    await tellPlayer(kind: "hls", value: url.absoluteString)
                }
            } else if id == 2, mode == .webRTC, let event = frame["event"] as? [String: Any] {
                if event["type"] as? String == "error" { tryFallback(); return }
                if event["type"] as? String == "session" { sessionID = event["session_id"] as? String }
                await tellPlayer(kind: "signal", value: event)
            }
        }

        private func tellPlayer(kind: String, value: Any) async {
            do {
                _ = try await view?.callAsyncJavaScript(
                    "await window.cameraPlayer(kind, value)", arguments: ["kind": kind, "value": value],
                    in: nil, contentWorld: .page
                )
            } catch {
                if !stopped { tryFallback() }
            }
        }

        private func receive(_ socket: URLSessionWebSocketTask) async throws -> [String: Any] {
            let bytes: Data
            switch try await socket.receive() {
            case .string(let message): bytes = Data(message.utf8)
            case .data(let data): bytes = data
            @unknown default: throw HomeError.connection
            }
            guard let message = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw HomeError.connection }
            return message
        }

        private func send(_ message: [String: Any], on socket: URLSessionWebSocketTask) async throws {
            let data = try JSONSerialization.data(withJSONObject: message)
            try await socket.send(.string(String(decoding: data, as: UTF8.self)))
        }

        private func sendCommand(_ message: [String: Any]) {
            guard !stopped, let socket else { return }
            var command = message
            if command["type"] as? String != "unsubscribe_events" { command["entity_id"] = entityID }
            Task { [weak self] in
                guard let self, !self.stopped else { return }
                do { try await self.send(command, on: socket) }
                catch { self.fail() }
            }
        }

        private func tryFallback() {
            guard !stopped else { return }
            guard mode == .webRTC, socket != nil else { fail(); return }
            mode = .hls
            update(.connecting)
            scheduleDeadline(seconds: 30)
            Task { [weak self] in
                guard let self, !self.stopped else { return }
                await self.tellPlayer(kind: "reset", value: false)
                if self.sessionID != nil {
                    let id = self.nextCandidateID
                    self.nextCandidateID += 1
                    self.sendCommand(["id": id, "type": "unsubscribe_events", "subscription": 2])
                }
                self.sendCommand(["id": 3, "type": "camera/stream", "format": "hls"])
            }
        }

        private func scheduleDeadline(seconds: Int) {
            timeout?.cancel()
            timeout = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(seconds))
                    self?.tryFallback()
                } catch {}
            }
        }

        private func fail() {
            guard !stopped else { return }
            stop()
            update(.failed)
        }

        func stop() {
            guard !stopped else { return }
            stopped = true
            timeout?.cancel()
            reader?.cancel()
            socket?.cancel(with: .goingAway, reason: nil)
            session.invalidateAndCancel()
            if let view {
                view.configuration.userContentController.removeScriptMessageHandler(forName: "camera")
                view.evaluateJavaScript("window.cameraPlayer?.('reset')")
                view.stopLoading()
            }
        }

        private static let html = #"""
        <!doctype html>
        <html lang="en">
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; media-src CAMERA_MEDIA_ORIGIN blob:">
        <style>
        html,body,video{margin:0;width:100%;height:100%;background:#000;overflow:hidden}
        video{object-fit:contain}
        #audio{position:absolute;right:8px;bottom:8px;border:1px solid #ffffff55;border-radius:7px;padding:4px 8px;color:white;background:#161616cc}
        </style>
        <video autoplay muted playsinline aria-label="Live camera"></video><button id="audio" hidden>🔇</button>
        <script>
        const video = document.querySelector('video');
        const audio = document.getElementById('audio');
        let pc, hasSession, outgoing, incoming, mode;
        const post = (type, extra = {}) => window.webkit.messageHandlers.camera.postMessage({type, ...extra});
        function reset() {
          mode = undefined;
          if (pc) { pc.close(); pc = undefined; }
          video.pause();
          video.srcObject?.getTracks().forEach(track => track.stop());
          video.srcObject = null;
          if (video.hasAttribute('src')) { video.removeAttribute('src'); video.load(); }
          audio.hidden = true;
        }
        video.addEventListener('playing', () => { if (mode) { audio.hidden = false; post('playing'); } });
        video.addEventListener('error', () => { if (mode === 'hls') post('failed'); });
        audio.onclick = () => { video.muted = !video.muted; audio.textContent = video.muted ? '🔇' : '🔊'; };
        window.cameraPlayer = async (kind, value) => {
          if (kind === 'reset') { reset(); return; }
          if (kind === 'hls') { reset(); mode = 'hls'; video.src = value; await video.play(); return; }
          if (kind === 'start') {
            reset();
            mode = 'webrtc'; hasSession = false; outgoing = []; incoming = [];
            const peer = pc = new RTCPeerConnection(value.configuration);
            if (value.dataChannel) peer.createDataChannel(value.dataChannel);
            peer.addTransceiver('video', {direction:'recvonly'});
            peer.addTransceiver('audio', {direction:'recvonly'});
            const stream = new MediaStream();
            peer.ontrack = ({track}) => {
              stream.addTrack(track);
              if (track.kind === 'video') {
                video.srcObject = stream;
                video.play().catch(() => { if (pc === peer) post('failed'); });
              }
            };
            peer.onicecandidate = ({candidate}) => {
              if (pc !== peer || !candidate) return;
              if (hasSession) post('candidate', {candidate:candidate.toJSON()});
              else outgoing.push(candidate.toJSON());
            };
            peer.onconnectionstatechange = () => { if (pc === peer && peer.connectionState === 'failed') post('failed'); };
            await peer.setLocalDescription(await peer.createOffer());
            if (pc === peer) post('offer', {offer:peer.localDescription.sdp});
            return;
          }
          if (kind !== 'signal' || !pc) return;
          if (value.type === 'session') {
            hasSession = true;
            outgoing.splice(0).forEach(candidate => post('candidate', {candidate}));
          } else if (value.type === 'answer') {
            await pc.setRemoteDescription({type:'answer', sdp:value.answer});
            for (const candidate of incoming.splice(0)) await pc.addIceCandidate(candidate);
          } else if (value.type === 'candidate') {
            const candidate = {...value.candidate};
            if (candidate.sdpMid == null && candidate.sdpMLineIndex == null) candidate.sdpMLineIndex = 0;
            if (pc.remoteDescription) await pc.addIceCandidate(candidate);
            else incoming.push(candidate);
          }
        };
        </script>
        """#
    }
}
