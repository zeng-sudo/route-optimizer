import Foundation
import SwiftUI
import Combine

/// 主视图模型：持有界面状态，处理 AI 智能规划、算路、地图绘制、发送高德、语音等逻辑。
final class RouteViewModel: ObservableObject {

    // MARK: - 输入状态

    @Published var originText = ""
    @Published var destinationText = ""
    @Published var waypoints: [String] = []
    @Published var description = ""

    /// 路线策略（多选）
    @Published var policies: [RoutePolicy] = RoutePolicy.all

    /// 道路占比（结果展示：AI 预测 / 选中路线实测）
    @Published var roadShares: [RoadShare] = RoadShare.categories
    @Published var roadSharesSource = ""
    var avoidHighway = false

    // MARK: - 结果状态

    @Published var candidates: [CandidateRoute] = []
    @Published var selectedId: String?
    @Published var resolvedOrigin: PlacePoint?
    @Published var resolvedDestination: PlacePoint?
    @Published var resolvedWaypoints: [PlacePoint] = []
    @Published var aiPlan: AIPlanResult?
    @Published var isPlanning = false
    @Published var isCalculating = false
    @Published var isRecommending = false
    @Published var statusMessage = ""

    // MARK: - 浮层交互

    /// 当前是否显示设置浮层（上拉显示/下拉隐藏）
    @Published var isPanelVisible = true

    // MARK: - 地图

    @Published var mapMode: MapMode = .amap
    @Published var mapNote = "高德地图加载中…"
    @Published var fitToken = 0

    // MARK: - 子控制器

    let speechController = SpeechController()
    let mapBridge = MapBridge()

    private var cancellables = Set<AnyCancellable>()
    private var resolvedOriginKey = ""
    private var resolvedDestinationKey = ""
    private var resolvedWaypointKeys: [String] = []

    init() {
        // 嵌套的 ObservableObject 不会自动传递给 SwiftUI，这里手动转发，语音按钮状态才能实时刷新
        speechController.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        speechController.onResult = { [weak self] text in self?.description = text }
        speechController.onStatus = { [weak self] msg in self?.statusMessage = msg }
        mapBridge.onRouteTap = { [weak self] id in self?.select(id) }
        mapBridge.onStateChange = { [weak self] state in self?.handleMapState(state) }
    }

    var selectedRoute: CandidateRoute? {
        candidates.first(where: { $0.id == selectedId }) ?? candidates.first
    }

    // MARK: - 语音

    func toggleSpeech() {
        speechController.toggle()
    }

    // MARK: - AI 智能规划（唯一入口：解析 → 回填 → 自动算路 → AI 择优）

    func smartPlan() {
        let desc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !desc.isEmpty || !originText.isEmpty || !destinationText.isEmpty else {
            statusMessage = "请先输入路线描述，或填写起点和终点"
            return
        }
        guard !isPlanning else { return }

        isPlanning = true
        statusMessage = "AI 智能规划中…"
        let selectedPolicies = policies.filter { $0.isOn }.map { $0.id }
        let oText = originText
        let dText = destinationText

        Task { @MainActor [self] in
            defer { isPlanning = false }
            do {
                let parsed = try await DoubaoClient.parse(
                    text: desc, currentOrigin: oText, currentDestination: dText, policies: selectedPolicies
                )
                let result = parsed["result"] as? [String: Any] ?? [:]
                applyParse(result)
                isPlanning = false
                statusMessage = "AI 解析完成，正在按策略算路…"
                _ = try await planRoutes(useAIRecommend: true)
            } catch {
                statusMessage = "AI 智能规划未完成：\(error.localizedDescription)"
            }
        }
    }

    /// 把 AI 解析结果回填到界面（起终点 / 途经点 / 道路占比 / 策略）
    private func applyParse(_ result: [String: Any]) {
        if let o = result["origin"] as? String, !o.isEmpty { originText = o }
        if let d = result["destination"] as? String, !d.isEmpty { destinationText = d }
        if let wps = result["waypoints"] as? [String] { waypoints = Array(wps.prefix(3)) }

        if let prefs = result["roadPreferences"] as? [String: Int] {
            roadShares = RoadShare.list(from: prefs)
            roadSharesSource = "AI 预测"
        }
        if let aiPolicies = result["policies"] as? [Int], !aiPolicies.isEmpty {
            policies = RoutePolicy.all.map { p in
                var q = p
                q.isOn = aiPolicies.contains(p.id)
                return q
            }
        }
        if let ah = result["avoidHighway"] as? Bool { avoidHighway = ah }

        let interpretation = result["interpretation"] as? String ?? ""
        aiPlan = AIPlanResult(
            interpretation: interpretation,
            origin: result["origin"] as? String,
            destination: result["destination"] as? String,
            waypoints: result["waypoints"] as? [String] ?? [],
            policies: result["policies"] as? [Int] ?? [],
            roadShares: roadShares,
            recommendation: nil,
            tips: [],
            caveats: []
        )
    }

    // MARK: - 算路

    /// 开始算路（用当前起终点 + 勾选策略）
    func calculate() {
        Task { @MainActor [self] in
            do {
                try await planRoutes(useAIRecommend: false)
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    /// 完整算路：定位起终点 → 多策略并行算路 → 去重 → （可选）AI 择优 → 展示到地图
    @MainActor
    @discardableResult
    func planRoutes(useAIRecommend: Bool) async throws -> [CandidateRoute] {
        let oText = originText.trimmingCharacters(in: .whitespacesAndNewlines)
        let dText = destinationText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oText.isEmpty, !dText.isEmpty else { throw AppError("请先填写起点和终点") }

        isCalculating = true
        defer { isCalculating = false }

        // 1. 起终点 / 途经点 → 坐标（文本未变则复用上次结果）
        statusMessage = "正在定位起终点…"
        let (origin, destination, vias) = try await resolveAll()

        // 2. 多策略并行算路（单个策略失败不阻塞其它策略）
        var policyIds = policies.filter { $0.isOn }.map { $0.id }
        if policyIds.isEmpty { policyIds = [10] }
        statusMessage = "正在按 \(policyIds.count) 种策略算路…"
        let results = try await withThrowingTaskGroup(of: (Int, [AMapPath], String?).self) { group in
            for p in policyIds {
                group.addTask {
                    do {
                        let paths = try await AMapService.driving(origin: origin, destination: destination, waypoints: vias, policy: p)
                        return (p, paths, nil)
                    } catch {
                        return (p, [], error.localizedDescription)
                    }
                }
            }
            var out: [(Int, [AMapPath], String?)] = []
            for try await item in group { out.append(item) }
            return out
        }

        // 3. 合并 + 去重（不同策略可能算出同一条路）
        var cands: [CandidateRoute] = []
        var lastError: String?
        for (_, paths, err) in results.sorted(by: { $0.0 < $1.0 }) {
            if paths.isEmpty {
                if let e = err { lastError = e }
                continue
            }
            for path in paths.prefix(2) {
                let c = makeCandidate(path)
                let duplicated = cands.contains {
                    abs($0.distanceKm - c.distanceKm) < 0.3 && abs($0.durationMin - c.durationMin) <= 1
                }
                if !duplicated { cands.append(c) }
            }
        }
        guard !cands.isEmpty else {
            throw AppError("没有算出路线" + (lastError.map { "：\($0)" } ?? "，请检查起终点是否正确"))
        }

        // 4. AI 择优（失败不阻塞，默认选第一条）
        if useAIRecommend {
            await recommend(&cands, origin: origin, destination: destination)
        }

        candidates = cands
        let chosen = cands.first(where: { $0.isAIChoice }) ?? cands[0]
        selectedId = chosen.id
        applyShares(of: chosen)
        fitToken += 1

        // 收起面板，露出地图上的路线；点底部卡片/顶部箭头可再展开
        isPanelVisible = false
        statusMessage = "已规划 \(cands.count) 条路线，点路线卡片或地图上的线条可切换"
        return cands
    }

    private func makeCandidate(_ path: AMapPath) -> CandidateRoute {
        let info = RoadClassifier.analyze(path.steps)
        let label = RoutePolicy.policyName(path.policy) + (path.index > 0 ? " 备选\(path.index + 1)" : "")
        return CandidateRoute(
            id: "p\(path.policy)-\(path.index)",
            label: label,
            policy: path.policy,
            distanceKm: Double(path.distance) / 1000,
            durationMin: Int((Double(path.duration) / 60).rounded()),
            tolls: Double(path.tolls),
            restriction: path.restriction,
            shares: info.shares,
            roadNames: info.roads,
            points: path.points,
            steps: path.steps
        )
    }

    /// 起终点 / 途经点定位，带缓存（文本没变就不重复请求）
    @MainActor
    private func resolveAll() async throws -> (origin: PlacePoint, destination: PlacePoint, waypoints: [PlacePoint]) {
        let oKey = originText.trimmingCharacters(in: .whitespacesAndNewlines)
        let dKey = destinationText.trimmingCharacters(in: .whitespacesAndNewlines)
        let wKeys = waypoints
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let origin: PlacePoint
        if let cached = resolvedOrigin, resolvedOriginKey == oKey {
            origin = cached
        } else {
            origin = try await AMapService.resolvePlace(oKey)
        }
        let destination: PlacePoint
        if let cached = resolvedDestination, resolvedDestinationKey == dKey {
            destination = cached
        } else {
            destination = try await AMapService.resolvePlace(dKey)
        }
        var vias: [PlacePoint] = []
        if resolvedWaypointKeys == wKeys {
            vias = resolvedWaypoints
        } else {
            for k in wKeys.prefix(3) {
                vias.append(try await AMapService.resolvePlace(k))
            }
        }

        resolvedOrigin = origin
        resolvedDestination = destination
        resolvedWaypoints = vias

        // 用高德返回的规范名称回填，并把缓存 key 对齐到回填后的文本
        originText = origin.name
        destinationText = destination.name
        resolvedOriginKey = origin.name
        resolvedDestinationKey = destination.name
        resolvedWaypointKeys = wKeys
        return (origin, destination, vias)
    }

    /// AI 择优：把候选路线指标交给豆包，选一条并给出理由（失败不阻塞）
    @MainActor
    private func recommend(_ cands: inout [CandidateRoute], origin: PlacePoint, destination: PlacePoint) async {
        guard !cands.isEmpty else { return }
        isRecommending = true
        defer { isRecommending = false }
        statusMessage = "算路完成，AI 正在择优…"

        let prefs = RoadShare.categories.map { "\($0.label)\($0.percent)%" }
        let candidateDicts: [[String: Any]] = cands.prefix(6).map { c in
            [
                "id": c.id,
                "label": c.label,
                "strategy": RoutePolicy.policyName(c.policy),
                "distanceKm": (c.distanceKm * 10).rounded() / 10,
                "minutes": c.durationMin,
                "tolls": Int(c.tolls),
                "restriction": c.restriction,
                "roadMixPercent": c.shares,
                "majorRoads": Array(c.roadNames.prefix(8)),
                "userDrawn": false
            ] as [String: Any]
        }
        let payload: [String: Any] = [
            "origin": origin.name,
            "destination": destination.name,
            "preferences": prefs,
            "avoidHighway": avoidHighway,
            "policies": policies.filter { $0.isOn }.map { $0.label },
            "userDescription": description,
            "mixedPlan": [[String: Any]](),
            "candidates": candidateDicts
        ]
        guard let parsed = try? await DoubaoClient.recommend(payload: payload),
              let r = parsed["result"] as? [String: Any] else {
            cands[0].isAIChoice = true
            return
        }
        let rid = r["routeId"] as? String ?? ""
        let idx = cands.firstIndex(where: { $0.id == rid }) ?? 0
        cands[idx].isAIChoice = true
        cands[idx].aiReason = r["reason"] as? String ?? ""
        aiPlan?.recommendation = cands[idx].aiReason
        aiPlan?.tips = r["tips"] as? [String] ?? []
        aiPlan?.caveats = r["caveats"] as? [String] ?? []
    }

    // MARK: - 选择 / 发送高德

    private func applyShares(of c: CandidateRoute) {
        roadShares = c.shareList
        roadSharesSource = "选中路线实测"
    }

    func select(_ id: String) {
        guard let c = candidates.first(where: { $0.id == id }) else { return }
        selectedId = id
        applyShares(of: c)
        statusMessage = "\(c.label)：\(c.summary)"
    }

    /// 发送到高德 App 导航。segment = nil 表示整条路线（含途经点）；否则发送第 segment 段（0 起）
    func sendToAMap(_ c: CandidateRoute, segment: Int? = nil) {
        guard let o = resolvedOrigin, let d = resolvedDestination else {
            statusMessage = "请先算路，再发送到高德"
            return
        }
        let pts = [o] + resolvedWaypoints + [d]
        if let s = segment {
            guard s >= 0, s + 1 < pts.count else { return }
            let installed = AMapLauncher.launch(origin: pts[s], destination: pts[s + 1], vias: [], policy: c.policy)
            statusMessage = installed ? "已发送第 \(s + 1) 段到高德导航" : "未检测到高德地图 App，已打开高德网页版"
        } else {
            let installed = AMapLauncher.launch(origin: o, destination: d, vias: resolvedWaypoints, policy: c.policy)
            statusMessage = installed ? "已发送到高德导航：\(o.name) → \(d.name)" : "未检测到高德地图 App，已打开高德网页版"
        }
    }

    /// 地点序号 → 名称：0=起点，1..n=途经点，n+1=终点
    func stopName(_ i: Int) -> String {
        let pts = [resolvedOrigin].compactMap { $0 } + resolvedWaypoints + [resolvedDestination].compactMap { $0 }
        guard i >= 0, i < pts.count else { return "" }
        return pts[i].name
    }

    // MARK: - 地图

    func toggleMapMode() {
        if mapMode == .amap {
            mapMode = .apple
            flashNote("已切换为苹果地图（再点可切回高德）")
        } else {
            mapMode = .amap
            mapNote = "高德地图加载中…"
        }
    }

    /// 地图提示，几秒后自动消失
    private func flashNote(_ text: String, after: TimeInterval = 8) {
        mapNote = text
        DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
            if self?.mapNote == text { self?.mapNote = "" }
        }
    }

    private func handleMapState(_ state: MapBridge.State) {
        switch state {
        case .loading:
            if mapMode == .amap { mapNote = "高德地图加载中…" }
        case .loaded:
            mapNote = ""
        case .failed(let reason):
            if mapMode == .amap {
                mapMode = .apple
                flashNote("高德地图未能加载（\(reason)），已切换为苹果地图", after: 10)
            }
        }
    }
}

