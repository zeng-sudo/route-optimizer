import UIKit
import WebKit
import Network

/// 主控制器：内置极简本地 HTTP 服务器，用 http://127.0.0.1 加载单文件 HTML，
/// 使网页 origin 为 localhost（与网页版一致），从而让高德 JS Key 的域名白名单校验通过。
/// 通过注入 JS 拦截 /api/ai/* 请求，转交原生 Swift 调豆包方舟 API，
/// 并处理高德 URL Scheme 跳转（amapuri:// / iosamap://）。
final class RouteViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {

    private var webView: WKWebView!
    // 请求 ID → 回调，用于把原生结果回填给网页 fetch Promise
    private var pendingAI: [String: (kind: String, resolveJS: String)] = [:]
    private var aiSeq = 0

    // 本地 HTTP 服务器
    private var httpServer: LocalHTTPServer?
    private var serverPort: UInt16 = 0

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white

        let config = WKWebViewConfiguration()
        let handler = URLSchemeHandler()
        config.setURLSchemeHandler(handler, forURLScheme: "amapuri")
        config.setURLSchemeHandler(handler, forURLScheme: "iosamap")
        config.setURLSchemeHandler(handler, forURLScheme: "androidamap")
        config.setURLSchemeHandler(handler, forURLScheme: "amap")

        let contentController = config.userContentController
        contentController.add(self, name: "native")
        // 注入桥接脚本：拦截 /api/ai/parse 与 /api/ai/recommend，改为走原生
        contentController.addUserScript(WKUserScript(source: Self.bridgeJS,
                                                     injectionTime: .atDocumentStart,
                                                     forMainFrameOnly: false))

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.navigationDelegate = self
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.allowsBackForwardNavigationGestures = true
        webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView.isOpaque = false
        webView.backgroundColor = .white
        view.addSubview(webView)

        startServerAndLoad()
    }

    // MARK: - 本地 HTTP 服务器（解决 file:// 下高德 JS Key 白名单校验失败）

    private func startServerAndLoad() {
        guard let htmlData = loadHTMLData() else {
            showFatal("未找到内置页面 route-optimizer-standalone.html")
            return
        }
        // 把 HTML 数据交给服务器持有，服务器负责返回
        let server = LocalHTTPServer(htmlData: htmlData)
        do {
            let port = try server.start()
            httpServer = server
            serverPort = port
            let url = URL(string: "http://127.0.0.1:\(port)/route-optimizer-standalone.html")!
            webView.load(URLRequest(url: url))
        } catch {
            // 兜底：服务器启动失败则退回 file:// 加载（高德可能仍失败，但不至于白屏）
            httpServer = nil
            loadLocalHTMLFallback()
        }
    }

    private func loadHTMLData() -> Data? {
        var url = Bundle.main.url(forResource: "route-optimizer-standalone", withExtension: "html")
        if url == nil {
            url = Bundle.main.url(forResource: "route-optimizer-standalone",
                                  withExtension: "html", subdirectory: "Resources")
        }
        guard let htmlURL = url else { return nil }
        return try? Data(contentsOf: htmlURL)
    }

    private func loadLocalHTMLFallback() {
        var url = Bundle.main.url(forResource: "route-optimizer-standalone", withExtension: "html")
        if url == nil {
            url = Bundle.main.url(forResource: "route-optimizer-standalone",
                                  withExtension: "html", subdirectory: "Resources")
        }
        guard let htmlURL = url else {
            showFatal("未找到内置页面 route-optimizer-standalone.html")
            return
        }
        webView.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
    }

    private func showFatal(_ msg: String) {
        let label = UILabel()
        label.text = msg
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 0
        label.frame = view.bounds.insetBy(dx: 32, dy: 32)
        view.addSubview(label)
    }

    // MARK: - 桥接 JS（注入到网页）

    /// 在 document 开始时注入：
    /// 1. 标记处于 App 内环境，供网页端识别（豆包已原生集成、跳过本地代理检测）。
    /// 2. 包一层 window.fetch，把 AI 请求转给原生。
    static let bridgeJS = """
    (function(){
      if (window.__routeBridgeInstalled) return;
      window.__routeBridgeInstalled = true;

      // App 内环境标记：网页端据此认为豆包/算路服务已原生集成、无需本地 Node 代理
      window.__nativeAppEnv = true;

      var pending = {};
      var seq = 0;

      window.__nativeAIResult = function(id, json){
        var p = pending[id];
        if (!p) return;
        delete pending[id];
        var text = JSON.stringify(json);
        var resp = {
          ok: true, status: 200,
          json: function(){ return Promise.resolve(JSON.parse(text)); },
          text: function(){ return Promise.resolve(text); }
        };
        p.resolve(resp);
      };

      var origFetch = window.fetch;
      window.fetch = function(input, init){
        var url = (typeof input === 'string') ? input : (input && input.url) || '';
        var isAI = url.indexOf('/api/ai/parse') >= 0 || url.indexOf('/api/ai/recommend') >= 0;
        if (!isAI || !(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.native)) {
          return origFetch.apply(this, arguments);
        }
        // 解析出请求体
        var body = (init && init.body) ? JSON.parse(init.body) : {};
        var id = 'ai_' + (++seq);
        var action = url.indexOf('/api/ai/parse') >= 0 ? 'aiParse' : 'aiRecommend';
        var msg = { action: action, id: id };
        if (action === 'aiParse') {
          msg.text = body.text || '';
          msg.currentOrigin = body.currentOrigin || '';
          msg.currentDestination = body.currentDestination || '';
        } else {
          msg.payload = body;
        }
        return new Promise(function(resolve, reject){
          pending[id] = { resolve: resolve, reject: reject };
          try {
            window.webkit.messageHandlers.native.postMessage(msg);
          } catch(e) {
            delete pending[id];
            reject(e);
          }
          // 兜底超时：25 秒未返回则走失败
          setTimeout(function(){
            if (pending[id]) {
              delete pending[id];
              var err = new Error('AI 请求超时');
              reject(err);
            }
          }, 25000);
        });
      };
    })();
    """

    // MARK: - WKScriptMessageHandler（网页调原生）

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "native",
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }

        switch action {
        case "aiParse":
            handleAiParse(body)
        case "aiRecommend":
            handleAiRecommend(body)
        default:
            break
        }
    }

    private func handleAiParse(_ body: [String: Any]) {
        let id = body["id"] as? String ?? ""
        let text = body["text"] as? String ?? ""
        let currentOrigin = body["currentOrigin"] as? String ?? ""
        let currentDestination = body["currentDestination"] as? String ?? ""

        Task {
            var response: [String: Any] = ["ok": true]
            do {
                let parsed = try await DoubaoClient.parse(text: text,
                                                          currentOrigin: currentOrigin,
                                                          currentDestination: currentDestination)
                if var r = parsed["result"] as? [String: Any] {
                    r["local"] = false
                    r["degraded"] = ""
                    response["result"] = r
                }
            } catch {
                response["ok"] = false
                response["error"] = (error as NSError).localizedDescription
            }
            self.respondToJS(id: id, payload: response)
        }
    }

    private func handleAiRecommend(_ body: [String: Any]) {
        let id = body["id"] as? String ?? ""
        let payload = body["payload"] as? [String: Any] ?? [:]

        Task {
            var response: [String: Any] = ["ok": true]
            do {
                let result = try await DoubaoClient.recommend(payload: payload)
                if let r = result["result"] as? [String: Any] {
                    // 网页端 requestAi 期望 data.content 为 JSON 字符串
                    if let data = try? JSONSerialization.data(withJSONObject: r),
                       let str = String(data: data, encoding: .utf8) {
                        response["content"] = str
                    }
                }
            } catch {
                response["ok"] = false
                response["error"] = (error as NSError).localizedDescription
            }
            self.respondToJS(id: id, payload: response)
        }
    }

    private func respondToJS(id: String, payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        let js = "if (typeof window.__nativeAIResult === 'function') { window.__nativeAIResult('\(id)', \(json)); }"
        DispatchQueue.main.async {
            self.webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        // 高德 App URL Scheme：交给系统打开（调起高德地图 App）
        if ["amapuri", "iosamap", "androidamap", "amap"].contains(url.scheme?.lowercased() ?? "") {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
            return
        }

        decisionHandler(.allow)
    }
}

/// 极简本地 HTTP 服务器：用 Network.framework 监听 127.0.0.1 的随机端口，
/// 对任意请求返回内置的单文件 HTML（content-type: text/html）。
/// 目的：让 WKWebView 以 http://127.0.0.1 加载页面，origin 为 localhost，
/// 从而通过高德 JS Key 的域名白名单校验，解决 file:// 下地图脚本加载失败的问题。
final class LocalHTTPServer {

    private let htmlData: Data
    private var listener: NWListener?
    private var port: UInt16 = 0

    init(htmlData: Data) {
        self.htmlData = htmlData
    }

    func start() throws -> UInt16 {
        // 用固定端口 18080，避免随机端口读取的时序问题；若被占用再尝试 18081
        let candidatePorts: [UInt16] = [18080, 18081, 18082]
        for p in candidatePorts {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener: NWListener
            do {
                listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: p)!)
            } catch {
                continue
            }
            self.listener = listener

            let semaphore = DispatchSemaphore(value: 0)
            var readyError: Error?
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.port = p
                    semaphore.signal()
                case .failed(let e):
                    readyError = e
                    semaphore.signal()
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.start(queue: .global(qos: .userInitiated))
            _ = semaphore.wait(timeout: .now() + 3)
            if readyError == nil && port == p {
                return p
            }
            listener.cancel()
        }
        throw NSError(domain: "LocalHTTPServer", code: -1,
                      userInfo: [NSLocalizedDescriptionKey: "本地 HTTP 服务器未能绑定端口"])
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, _, error in
            if let error = error {
                connection.cancel()
                return
            }
            // 只要收到请求就返回 HTML（极简实现，不解析具体路径）
            self?.sendResponse(on: connection)
        }
    }

    private func sendResponse(on connection: NWConnection) {
        let header = "HTTP/1.1 200 OK\r\n" +
                     "Content-Type: text/html; charset=utf-8\r\n" +
                     "Content-Length: \(htmlData.count)\r\n" +
                     "Connection: close\r\n" +
                     "Access-Control-Allow-Origin: *\r\n\r\n"
        var response = Data(header.utf8)
        response.append(htmlData)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    deinit {
        listener?.cancel()
    }
}

/// 拦截高德 scheme，转发给系统打开高德 App
final class URLSchemeHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(NSError(domain: "scheme", code: -1))
            return
        }
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
