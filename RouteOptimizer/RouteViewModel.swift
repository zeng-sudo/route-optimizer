import Foundation
import SwiftUI
import CoreLocation

/// 主视图模型：持有界面状态，处理 AI 智能规划、算路、手绘路线、发送高德、语音等逻辑。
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
    @Published var mapNote = ""
    @Published var fitToken = 0

    // MARK: - 手绘路线

    static let drawnRouteId = "drawn"

    /// 手绘模式：点击地图添加节点
    @Published var drawMode = false
    /// 相邻节点之间沿道路连接的出行方式
    @Published var drawTravel: DrawTravel = .driving
    /// 用户点下的节点（按顺序）
    @Published private(set) var drawPoints: [PlacePoint] = []
    /// 还没匹配到道路的相邻节点对（先用直线预览）
    @Published private(set) var drawGaps: [[PlacePoint]] = []
    /// 正在匹配道路的段数
    @Published private(set) var drawPending = 0

    /// 已匹配到道路的段：第 i 段 = 节点 i → 节点 i+1
    private var drawSegments: [Int: AMapPath] = [:]
    /// 每次 撤销 / 清空 / 改出行方式 都 +1，用来丢弃过期的异步结果
    private var drawRevision = 0

    // MARK: - 子控制器

    private var resolvedOriginKey = ""
    private var resolvedDestinationKey = ""
    private var resolvedWaypointKeys: [String] = []

    var selectedRoute: CandidateRoute? {
        candidates.first(where: { $0.id == selectedId }) ?? candidates.first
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

        // 重新规划时，之前的手绘路线不再保留
        if !drawMode { clearDraw() }

        isCalculating = true
        defer { isCalculating = false }

        // 1. 起终点 / 途经点 → 坐标（文本未变则复用上次结果）
        statusMessage = "正在定位起终点…"
        let (origin, destination, vias) = try await resolveAll()

        // 2. 多策略并行算路（单个策略失败不阻塞其它策略）
        var policyIds = policies.filter { $0.isOn }.map { $0.id }
        if policyIds.isEmpty { policyIds = [10] }

        // 根据勾选策略自动推导「是否避高速」：勾了「不走高速」且没勾「高速优先」，就按避高速处理，
        // 这样即便不经过 AI 解析（直接点「开始算路」），AI 择优也会严格执行避高速约束。
        let selectedSet = Set(policyIds)
        if selectedSet.contains(13) && !selectedSet.contains(19) {
            avoidHighway = true
        }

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

        // 3. 合并 + 去重（不同策略可能算出同一条路），每条路线分配一个独立颜色
        var cands: [CandidateRoute] = []
        var lastError: String?
        for (_, paths, err) in results.sorted(by: { $0.0 < $1.0 }) {
            if paths.isEmpty {
                if let e = err { lastError = e }
                continue
            }
            for path in paths.prefix(2) {
                let c = makeCandidate(path, colorIndex: cands.count % RoutePalette.plannedCount)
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
        statusMessage = "已规划 \(cands.count) 条路线，每条一个颜色；点路线卡片或地图上的线条可切换"
        return cands
    }

    private func makeCandidate(_ path: AMapPath, colorIndex: Int) -> CandidateRoute {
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
            steps: path.steps,
            colorIndex: colorIndex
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

        // 用户坚决不走高速时，先把含高速的候选直接剔除，AI 只能在「全程无高速」的路线里选，
        // 从根上避免「勾了不走高速却仍推荐高速」。只有当确实没有任何无高速路线时才放开全部候选。
        let eligible: [CandidateRoute]
        if avoidHighway {
            let noHighway = cands.filter { ($0.shares["highway"] ?? 0) <= 0 }
            eligible = noHighway.isEmpty ? cands : noHighway
        } else {
            eligible = cands
        }

        let prefs = RoadShare.categories.map { "\($0.label)\($0.percent)%" }
        let candidateDicts: [[String: Any]] = eligible.prefix(6).map { c in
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
            // AI 失败时兜底：避高速约束下首选无高速路线，否则第一条
            let fallback = eligible.first(where: { ($0.shares["highway"] ?? 0) <= 0 }) ?? eligible[0]
            if let i = cands.firstIndex(where: { $0.id == fallback.id }) { cands[i].isAIChoice = true }
            return
        }
        let rid = r["routeId"] as? String ?? ""
        let pick = eligible.first(where: { $0.id == rid }) ?? eligible[0]
        guard let i = cands.firstIndex(where: { $0.id == pick.id }) else { return }
        cands[i].isAIChoice = true
        cands[i].aiReason = r["reason"] as? String ?? ""
        aiPlan?.recommendation = cands[i].aiReason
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
        // 手绘路线：节点全部作为途经点传给高德，出行方式与匹配道路时一致
        if c.isUserDrawn {
            guard drawPoints.count >= 2 else {
                statusMessage = "手绘路线还没有节点，请先在地图上点选"
                return
            }
            let origin = drawPoints[0]
            let destination = drawPoints[drawPoints.count - 1]
            // 高德导航途经点有数量上限，超过部分不传（路线本身仍按全部节点匹配）
            let vias = Array(drawPoints.dropFirst().dropLast().prefix(16))
            let installed = AMapLauncher.launch(origin: origin, destination: destination, vias: vias,
                                                policy: 10, travel: drawTravel)
            statusMessage = installed
                ? "已把手绘路线发送到高德导航（\(drawPoints.count) 个节点，\(drawTravel.rawValue)）"
                : "未检测到高德地图 App，已打开高德网页版"
            return
        }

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

    // MARK: - 手绘路线

    /// 进入手绘模式：收起面板，点击地图即可添加节点
    func beginDraw() {
        drawMode = true
        withAnimation { isPanelVisible = false }
        statusMessage = drawPoints.isEmpty
            ? "点击地图添加节点，相邻节点之间会自动沿\(drawTravel.rawValue)道路连接，可以加任意多个"
            : "继续手绘：点击地图添加节点（已有 \(drawPoints.count) 个）"
    }

    /// 手绘模式下点击地图
    func addDrawPoint(_ coord: CLLocationCoordinate2D) {
        guard drawMode else { return }
        let p = PlacePoint(
            name: "节点 \(drawPoints.count + 1)",
            lng: (coord.longitude * 1e6).rounded() / 1e6,
            lat: (coord.latitude * 1e6).rounded() / 1e6
        )
        drawPoints.append(p)
        if drawPoints.count >= 2 {
            planSegment(drawPoints.count - 2)
            statusMessage = "已点 \(drawPoints.count) 处，正在匹配道路…"
        } else {
            statusMessage = "已点第 1 处，继续点击添加下一个节点"
        }
        refreshDrawRoute()
    }

    /// 第 i 段（节点 i → 节点 i+1）沿道路匹配
    private func planSegment(_ i: Int) {
        guard i >= 0, i + 1 < drawPoints.count else { return }
        let a = drawPoints[i]
        let b = drawPoints[i + 1]
        let travel = drawTravel
        let revision = drawRevision
        drawPending += 1
        Task { @MainActor [self] in
            defer { drawPending = max(0, drawPending - 1) }
            do {
                let path = try await AMapService.segment(from: a, to: b, travel: travel)
                guard revision == drawRevision else { return }
                drawSegments[i] = path
                refreshDrawRoute()
            } catch {
                guard revision == drawRevision else { return }
                statusMessage = "第 \(i + 1) 段没能匹配到道路，暂时用直线连接：\(error.localizedDescription)"
            }
        }
    }

    /// 根据当前节点 + 已匹配的段，重建「手绘路线」这条候选路线
    private func refreshDrawRoute() {
        let n = drawPoints.count
        var gaps: [[PlacePoint]] = []
        var points: [[Double]] = []
        var steps: [AMapStep] = []
        var distance = 0
        var duration = 0

        if n >= 2 {
            for i in 0..<(n - 1) {
                if let s = drawSegments[i] {
                    append(s.points, to: &points)
                    steps.append(contentsOf: s.steps)
                    distance += s.distance
                    duration += s.duration
                } else {
                    gaps.append([drawPoints[i], drawPoints[i + 1]])
                    append([[drawPoints[i].lng, drawPoints[i].lat], [drawPoints[i + 1].lng, drawPoints[i + 1].lat]], to: &points)
                }
            }
        }
        drawGaps = gaps

        let wasSelected = selectedId == Self.drawnRouteId
        candidates.removeAll { $0.id == Self.drawnRouteId }
        guard n >= 2 else {
            if wasSelected { selectedId = candidates.first?.id }
            return
        }

        let info = RoadClassifier.analyze(steps)
        var c = CandidateRoute(
            id: Self.drawnRouteId,
            label: "手绘路线 · \(drawTravel.rawValue)",
            policy: 10,
            distanceKm: Double(distance) / 1000,
            durationMin: Int((Double(duration) / 60).rounded()),
            tolls: 0,
            restriction: 0,
            shares: info.shares,
            roadNames: info.roads,
            points: points,
            steps: steps
        )
        c.isUserDrawn = true
        c.nodeCount = n
        candidates.append(c)

        if drawMode || wasSelected || selectedId == nil {
            selectedId = c.id
            applyShares(of: c)
        }
    }

    private func append(_ pts: [[Double]], to out: inout [[Double]]) {
        for p in pts where p.count >= 2 {
            if let last = out.last, abs(last[0] - p[0]) < 1e-7, abs(last[1] - p[1]) < 1e-7 { continue }
            out.append(p)
        }
    }

    /// 撤销最后一个节点
    func undoDrawPoint() {
        guard !drawPoints.isEmpty else { return }
        drawPoints.removeLast()
        let maxIndex = drawPoints.count - 2
        drawSegments = drawSegments.filter { $0.key <= maxIndex }
        drawRevision += 1
        drawPending = 0
        refreshDrawRoute()
        statusMessage = drawPoints.isEmpty ? "已撤销全部节点，点击地图重新添加" : "已撤销，当前 \(drawPoints.count) 个节点"
    }

    /// 清空手绘
    func clearDraw() {
        drawPoints = []
        drawSegments = [:]
        drawGaps = []
        drawRevision += 1
        drawPending = 0
        let wasSelected = selectedId == Self.drawnRouteId
        candidates.removeAll { $0.id == Self.drawnRouteId }
        if wasSelected { selectedId = candidates.first?.id }
        if drawMode { statusMessage = "已清空，点击地图重新添加节点" }
    }

    /// 退出手绘模式；不足 2 个节点则视为取消
    func endDraw() {
        drawMode = false
        guard drawPoints.count >= 2, let c = candidates.first(where: { $0.id == Self.drawnRouteId }) else {
            clearDraw()
            statusMessage = "手绘路线至少需要 2 个节点，已取消"
            return
        }
        selectedId = c.id
        applyShares(of: c)
        fitToken += 1
        statusMessage = "手绘路线完成：\(c.summary)。点「去高德导航」会带着全部节点发送到高德"
    }

    /// 切换出行方式：已有的每一段都重新匹配道路
    func setDrawTravel(_ travel: DrawTravel) {
        guard travel != drawTravel else { return }
        drawTravel = travel
        guard !drawPoints.isEmpty else { return }
        drawSegments = [:]
        drawRevision += 1
        drawPending = 0
        refreshDrawRoute()
        if drawPoints.count >= 2 {
            statusMessage = "正在按\(travel.rawValue)重新匹配道路…"
            for i in 0..<(drawPoints.count - 1) { planSegment(i) }
        }
    }

    // MARK: - 地图

    /// 高德原生地图加载失败（多为 iOS Key 的 Bundle ID 没配好导致鉴权失败）时自动降级到苹果地图。
    func mapFailed() {
        guard mapMode == .amap else { return }
        mapMode = .apple
        flashNote("高德地图加载失败，已自动切换为苹果地图（通常是 iOS Key 的 Bundle ID 没配成 com.routeoptimizer.app）")
    }

    /// 地图提示，几秒后自动消失
    private func flashNote(_ text: String, after: TimeInterval = 6) {
        mapNote = text
        DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
            if self?.mapNote == text { self?.mapNote = "" }
        }
    }
}
