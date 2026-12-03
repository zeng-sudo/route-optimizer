import Foundation
import SwiftUI
import WebKit

// MARK: - 地图页面（map.html 资源，内嵌 Key / 安全密钥）

enum MapPage {
    static let html: String = {
        guard let url = Bundle.main.url(forResource: "map", withExtension: "html"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return "<html><body style='margin:0;background:#e5e7eb'></body></html>"
        }
        return raw
            .replacingOccurrences(of: "__AMAP_KEY__", with: AMapConfig.jsKey)
            .replacingOccurrences(of: "__AMAP_SECURITY__", with: AMapConfig.securityJsCode)
    }()
}

// MARK: - 原生 ↔ JS 地图桥

/// 持有 WKWebView，负责加载高德 JS API 页面、接收 JS 回调、下发绘制指令。
final class MapBridge: ObservableObject {

    enum State: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var state: State = .loading

    /// 点击了地图上的某条路线
    var onRouteTap: ((String) -> Void)?
    /// 地图状态变化（加载中 / 可用 / 失败）
    var onStateChange: ((State) -> Void)?

    private weak var webView: WKWebView?
    /// 最近一次要绘制的路线（地图 ready 后再回放）
    private var lastPayload: Data?
    private var timeoutItem: DispatchWorkItem?

    func attach(_ webView: WKWebView) {
        self.webView = webView
    }

    func detach() {
        timeoutItem?.cancel()
        webView = nil
    }

    func load() {
        guard let webView = webView else { return }
        timeoutItem?.cancel()
        setState(.loading)
        webView.loadHTMLString(MapPage.html, baseURL: nil)

        // 超时保护：25 秒内地图没加载完成 → 判定失败，由外层切换苹果地图
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if case .loaded = self.state { return }
            self.setState(.failed("加载超时"))
        }
        timeoutItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: item)
    }

    /// JS 端 postMessage 入口
    func handle(_ body: Any) {
        guard let dict = body as? [String: Any], let type = dict["type"] as? String else { return }
        switch type {
        case "ready":
            break
        case "loaded":
            timeoutItem?.cancel()
            setState(.loaded)
            apply()
        case "error":
            timeoutItem?.cancel()
            setState(.failed(dict["message"] as? String ?? "地图加载失败"))
        case "routeTap":
            if let id = dict["id"] as? String { onRouteTap?(id) }
        default:
            break
        }
    }

    private func setState(_ s: State) {
        guard state != s else { return }
        state = s
        onStateChange?(s)
    }

    // MARK: 绘制指令

    func draw(routes: [CandidateRoute], selectedId: String?, waypoints: [PlacePoint]) {
        let payload: [String: Any] = [
            "routes": routes.map { c in
                ["id": c.id, "policy": c.policy, "selected": c.id == selectedId, "points": c.points] as [String: Any]
            },
            "waypoints": waypoints.map { [$0.lng, $0.lat] }
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        lastPayload = data
        apply()
    }

    func fit() {
        run("window.RouteMap&&window.RouteMap.fit();")
    }

    /// 只切换高亮（不重绘、不缩放）
    func select(_ id: String) {
        run("window.RouteMap&&window.RouteMap.select(\"\(id)\");")
    }

    func clear() {
        lastPayload = nil
        run("window.RouteMap&&window.RouteMap.clear();")
    }

    private func apply() {
        guard case .loaded = state,
              let data = lastPayload,
              let json = String(data: data, encoding: .utf8) else { return }
        run("window.RouteMap&&window.RouteMap.drawRoutes(\(json));")
    }

    private func run(_ js: String) {
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }
}

// MARK: - WKWebView 封装

struct AMapWebView: UIViewRepresentable {

    let bridge: MapBridge

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "amapMap")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.93, green: 0.94, blue: 0.95, alpha: 1)
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.navigationDelegate = context.coordinator

        bridge.attach(webView)
        bridge.load()
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "amapMap")
        coordinator.bridge.detach()
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let bridge: MapBridge

        init(bridge: MapBridge) {
            self.bridge = bridge
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            bridge.handle(message.body)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            bridge.handle(["type": "error", "message": "页面加载失败：\(error.localizedDescription)"])
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            bridge.handle(["type": "error", "message": "页面加载失败：\(error.localizedDescription)"])
        }
    }
}

// MARK: - 地图容器：高德 JS API（主）/ 苹果地图（兜底）

struct MapContainerView: View {
    @ObservedObject var vm: RouteViewModel

    /// 路线集合变化（新增/重新算路）→ 整体重绘并适配视野
    private var routeSignature: String {
        vm.candidates.map { "\($0.id)#\($0.points.count)" }.joined(separator: ",")
            + "|" + String(vm.resolvedWaypoints.count)
    }

    var body: some View {
        ZStack {
            if vm.mapMode == .amap {
                AMapWebView(bridge: vm.mapBridge)
            } else {
                AppleMapView(
                    routes: vm.candidates,
                    selectedId: vm.selectedId,
                    fitToken: vm.fitToken,
                    startName: vm.resolvedOrigin?.name ?? "起点",
                    endName: vm.resolvedDestination?.name ?? "终点",
                    onTap: { id in vm.select(id) }
                )
            }
        }
        .onAppear { redraw() }
        .onChange(of: routeSignature) { _ in redraw() }
        // 仅选中项变化 → 只切换高亮，不重新缩放地图
        .onChange(of: vm.selectedId) { id in
            if vm.mapMode == .amap { vm.mapBridge.select(id ?? "") }
        }
        .onChange(of: vm.fitToken) { _ in vm.mapBridge.fit() }
    }

    private func redraw() {
        vm.mapBridge.draw(routes: vm.candidates, selectedId: vm.selectedId, waypoints: vm.resolvedWaypoints)
    }
}
