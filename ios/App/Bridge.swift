import SwiftUI
import WebKit
import Network

@MainActor
final class Link: NSObject, ObservableObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    @Published var selection = Route.auto { didSet { change() } }
    @Published var status = "正在连接"
    @Published var current: Route?
    let transport: Transport
    let routes: [Route]
    private let monitor = NWPathMonitor()
    private var wifi = true
    @Published private(set) var revision = 0
    private weak var page: WKWebView?

    init(_ config: Pairing) {
        routes = Route.allCases.filter(config.supports)
        transport = Transport(config)
        super.init()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
                self.change()
            }
        }
        monitor.start(queue: DispatchQueue(label: "pv.network"))
    }

    func change() {
        current = nil
        status = "正在连接"
        Task {
            await transport.reset(selection, wifi: wifi)
            revision += 1
            _ = try? await page?.evaluateJavaScript("document.dispatchEvent(new Event('visibilitychange'))")
        }
    }

    func stop() {
        revision += 1
        monitor.cancel()
        page?.configuration.userContentController.removeScriptMessageHandler(forName: "mobile", contentWorld: .page)
        Task { [transport] in await transport.stop() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let file = Bundle.main.url(forResource: "index", withExtension: "html")
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url == file ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.webView === page,
              let fields = message.body as? [String:String],
              let path = fields["path"], path == "frame" || path == "input",
              let body = fields["body"], (path == "frame") == body.isEmpty
        else { return replyHandler(nil,"无效请求") }
        let version = revision
        Task {
            do {
                let request = try Request(data: body.isEmpty ? nil : Data(body.utf8), tag: fields["tag"])
                let (route, result) = try await transport.request(request)
                guard version == revision else { throw PVError.stale }
                current = route
                status = route.rawValue
                replyHandler(["code":result.status, "headers":result.headers,
                              "payload":result.body.base64EncodedString()], nil)
            } catch {
                if version == revision {
                    if case PVError.denied = error {
                        status = "请检查配对凭据"
                    } else if path == "frame" { status = "重连中" }
                    if path == "frame" { current = nil }
                }
                replyHandler(nil,"连接中断")
            }
        }
    }

    func makePage() -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "mobile")
        // Render only the bundled client. Native code owns all credentials,
        // destinations, route discovery and input delivery.
        let script = """
        window.pvFullWindow = true;
        window.fetch = async (path, options) => {
          const tag = options.headers['If-None-Match'];
          const req = {path,body:options.body || ''};
          if (tag) req.tag = tag;
          const {code,headers,payload} = await window.webkit.messageHandlers.mobile.postMessage(req);
          const data = payload ? Uint8Array.from(atob(payload), c=>c.charCodeAt(0)) : null;
          return new Response(data,{status:code,headers});
        };
        """
        settings.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: settings)
        page = web
        web.navigationDelegate = self
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque = false
        let file = Bundle.main.url(forResource: "index", withExtension: "html")!
        web.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        return web
    }
}

struct Conversation: UIViewRepresentable {
    let link: Link
    func makeUIView(context: Context) -> WKWebView { link.makePage() }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
