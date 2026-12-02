import UIKit
import WebKit

/// 主控制器：WKWebView 加载本地单文件 HTML，
/// 通过注入 JS 拦截 /api/ai/* 请求，转交原生 Swift 调豆包方舟 API，
/// 并处理高德 URL Scheme 跳转（amapuri:// / iosamap://）。
final class RouteViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {

    private var webView: WKWebView!
    // 请求 ID → 回调，用于把原生结果回填给网页 fetch Promise
    private var pendingAI: [String: (kind: String, resolveJS: String)] = [:]
    private var aiSeq = 0

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()

        let config = WKWebViewConfiguration()
        let handler = URLSchemeHandler()
        config.setURLSchemeHandler(handler, forURLScheme: "amapuri")
        config.setURLSchemeHandler(handler, forURLScheme: "iosamap")
        config.setURLSchemeHandler(handler, forURLScheme: "androidamap")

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
        view.addSubview(webView)

        loadLocalHTML()
    }

    private func loadLocalHTML() {
        // XcodeGen 会把 Resources 目录下的文件直接拍平到 App bundle 根目录，
        // 因此这里先尝试根目录，再尝试 Resources 子目录，确保两种打包方式都能找到。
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

    /// 在 document 开始时注入：包一层 window.fetch，把 AI 请求转给原生。
    /// 原生完成后通过 window.__nativeAIResult(id, json) 回填，promise resolve。
    static let bridgeJS = """
    (function(){
      if (window.__routeBridgeInstalled) return;
      window.__routeBridgeInstalled = true;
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
