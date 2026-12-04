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
    private var mixedPlan: [[String: Any]] = []
    private var initialPolicy = 10
    private var initialRoadKind = "any"
    private var parsedPolicyIds: [Int] = []
    private var manualPolicy = false
    @Published var selectedRoads = Set(RoadStrategy.keys)
    @Published var avoidCongestion = false
    private var completedRoads = Set(RoadStrategy.keys)
    private var completedCongestion = false
    private var manualRoads = false
    private var manualCongestion = false
    private var completedPolicy = 10
    private var aiProvider = ""
    var activePolicy: Int { policies.first(where: { $0.isOn })?.id ?? 10 }

    func choosePolicy(_ id: Int) {
        guard !isPlanning, !isCalculating, !drawMode else { return }
        guard id != activePolicy || !manualPolicy else { return }
        manualPolicy = true
        policies = RoutePolicy.selection(id)
        invalidateStrategy()
    }
    private var completedInput: [String] = []
    private var preferredShares: [String:Int] = [:]
    func toggleRoad(_ key: String) {
        guard !isPlanning, !isCalculating, !drawMode else { return }
        if selectedRoads.contains(key) {
            guard selectedRoads.count > 1 else { statusMessage = "至少选择一种道路"; return }
            selectedRoads.remove(key)
        } else { selectedRoads.insert(key) }
        manualRoads = true
        invalidateStrategy()
    }

    func toggleCongestion() {
        guard !isPlanning, !isCalculating, !drawMode else { return }
        avoidCongestion.toggle()
        manualCongestion = true
        invalidateStrategy()
    }

    private func invalidateStrategy() {
        candidates.removeAll { !$0.isUserDrawn }
        if selectedRoute?.isUserDrawn != true {
            selectedId = nil; roadShares = RoadShare.categories; roadSharesSource = ""
        }
        completedInput = []
        if !drawPoints.isEmpty { finalizedDrawing=false; drawOptimizationNote="" }
        statusMessage = "策略已更新，请手动点击规划按钮"
    }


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

    @Published var mapMode: MapMode = .apple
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
    var displayDrawPoints: [PlacePoint] {
        var points=drawPoints
        guard points.count>=2,let match=drawHistory[points.count],match.stops.count==points.count else { return points }
        points[0]=match.stops[0]; points[points.count-1]=match.stops[points.count-1]
        return points
    }
    /// 还没匹配到道路的相邻节点对（先用直线预览）
    @Published private(set) var drawGaps: [[PlacePoint]] = []
    /// 正在匹配道路的段数
    @Published private(set) var drawPending = 0
    @Published private(set) var drawOptimizing = false
    private var finalizedDrawing = false
    private var drawOptimizationNote = ""

    /// 已匹配到道路的段：第 i 段 = 节点 i → 节点 i+1
    private var drawHistory: [Int: SketchJunctionPlanner.Match] = [:]
    private var drawTask: Task<Void,Never>?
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
        guard !isPlanning, !isCalculating, !drawMode else { return }

        isPlanning = true
        candidates = []; selectedId = nil; aiPlan = nil
        mixedPlan = []; preferredShares = [:]; avoidHighway = false; initialPolicy = 10; initialRoadKind = "any"; parsedPolicyIds = []
        statusMessage = "AI 智能规划中…"
        let selectedPolicies = policies.filter { $0.isOn }.map { $0.id }
        let oText = originText
        let dText = destinationText
        let viaText = waypoints

        Task { @MainActor [self] in
            defer { isPlanning = false }
            do {
                if desc.isEmpty {
                    _ = try await planRoutes(useAIRecommend: true)
                    return
                }
                let parsed = try await AIOrchestrator.parse(
                    text: desc, currentOrigin: oText, currentDestination: dText, policies: selectedPolicies, currentWaypoints: viaText, roads: selectedRoads, congestion: avoidCongestion
                )
                let result = parsed["result"] as? [String: Any] ?? [:]
                guard description.trimmingCharacters(in: .whitespacesAndNewlines) == desc, originText == oText, destinationText == dText, waypoints == viaText, policies.filter({$0.isOn}).map({$0.id}) == selectedPolicies else { throw AppError("输入已修改，请重新规划") }
                aiProvider = parsed["provider"] as? String ?? "AI"
                applyParse(result)
                statusMessage = "AI 解析完成，正在按策略算路…"
                _ = try await planRoutes(useAIRecommend: true)
            } catch {
                statusMessage = "AI 智能规划未完成：\(error.localizedDescription)"
            }
        }
    }

    /// 把 AI 解析结果回填到界面（起终点 / 途经点 / 道路占比 / 策略）
    private func applyParse(_ result: [String: Any]) {
        if let endpoints = RoutePolicy.endpoints(description) {
            originText = endpoints.0; destinationText = endpoints.1
        } else {
            if originText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let o = result["origin"] as? String, !o.isEmpty { originText = o }
            if destinationText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let d = result["destination"] as? String, !d.isEmpty { destinationText = d }
        }
        if let wps = result["waypoints"] as? [String], !wps.isEmpty {
            // 已由用户填写的必经点不能被模型丢弃。
            let existing = waypoints.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if existing.isEmpty { waypoints = wps }
            else if wps.filter({existing.contains($0)}) == existing { waypoints = wps }
            else { waypoints = existing + wps.filter { !existing.contains($0) } }
        }
        mixedPlan = result["mixedPlan"] as? [[String:Any]] ?? []
        initialPolicy = result["initialPolicy"] as? Int ?? 10
        initialRoadKind = result["initialRoadKind"] as? String ?? "any"
        let text = description
        if ["国道","省道","县道","乡道"].contains(where: { text.contains($0) }) {
            preferredShares = result["roadPreferences"] as? [String:Int] ?? [:]
        }

        if let prefs = result["roadPreferences"] as? [String: Int] {
            roadShares = RoadShare.list(from: prefs)
            roadSharesSource = "AI 预测"
        }
        parsedPolicyIds = result["policies"] as? [Int] ?? []
        if !manualPolicy {
            let fee = RoutePolicy.free(description) ? 1 : (["少收费","省钱","少花钱"].contains(where:{description.contains($0)}) ? 14 : 10)
            policies = RoutePolicy.selection(fee)
        }
        if !manualRoads && mixedPlan.isEmpty {
            if RoutePolicy.noHighway(description) || (result["avoidHighway"] as? Bool) == true {
                selectedRoads.remove("highway")
                if selectedRoads.isEmpty { selectedRoads = Set(["national","provincial","county"]) }
            } else if RoutePolicy.explicit(description) == 19 {
                selectedRoads = Set(["highway"])
            }
        }
        if !manualCongestion && RoutePolicy.explicit(description) == 12 { avoidCongestion = true }
        avoidHighway = RoutePolicy.noHighway(description) || !selectedRoads.contains("highway")


        let interpretation = result["interpretation"] as? String ?? ""
        aiPlan = AIPlanResult(
            interpretation: interpretation,
            origin: result["origin"] as? String,
            destination: result["destination"] as? String,
            waypoints: result["waypoints"] as? [String] ?? [],
            policies: [activePolicy],
            roadShares: roadShares,
            recommendation: nil,
            tips: [],
            caveats: []
        )
    }

    // MARK: - 算路

    /// 开始算路（用当前起终点 + 勾选策略）
    func calculate() {
        guard !isPlanning, !isCalculating, !drawMode else { return }
        if !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { smartPlan(); return }
        mixedPlan = []; preferredShares = [:]; avoidHighway = false; initialPolicy = 10; initialRoadKind = "any"; parsedPolicyIds = []; aiPlan = nil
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

        guard !isCalculating, !drawMode else { throw AppError("正在规划或手绘，请先完成当前操作") }
        clearDraw()
        candidates = []; selectedId = nil; roadShares = RoadShare.categories; roadSharesSource = ""
        isCalculating = true
        defer { isCalculating = false }
        statusMessage = "正在定位起终点…"
        let beforeResolve = [originText,destinationText,description]+waypoints
        let beforePolicies = policies.filter{$0.isOn}.map{$0.id}
        let (origin, destination, vias) = try await resolveAll()
        guard beforeResolve == [originText,destinationText,description]+waypoints, beforePolicies == policies.filter({$0.isOn}).map({$0.id}) else { throw AppError("定位期间输入已修改，请重新规划") }
        let inputSnapshot = [originText, destinationText, description] + waypoints
        let policySnapshot = policies.filter { $0.isOn }.map { $0.id }
        let selected = policySnapshot.first ?? 10
        let explicitMixed = !mixedPlan.isEmpty
        let roadSnapshot = selectedRoads
        let congestionSnapshot = avoidCongestion
        avoidHighway = !roadSnapshot.contains("highway") || RoutePolicy.noHighway(description)
        let requireFree = selected == 1 || RoutePolicy.free(description)
        if avoidHighway && explicitMixed && (initialPolicy == 19 || mixedPlan.contains { ($0["policy"] as? Int) == 19 || ($0["roadKind"] as? String) == "highway" }) {
            throw AppError("道路策略禁止高速，与分段高速要求冲突")
        }
        var ranking: [Int] = [selected]
        if requireFree { ranking.append(16) }
        if congestionSnapshot { ranking.append(12) }
        if roadSnapshot == Set(["highway"]) { ranking.append(19) }
        var ids = RoutePolicy.requests(selected,avoid:avoidHighway,free:requireFree)
        if congestionSnapshot { for id in (avoidHighway ? (requireFree ? [18] : [15]) : (requireFree ? [17] : [12,20])) where !ids.contains(id) { ids.append(id) } }
        statusMessage = "正在搜索多种道路走廊…"
        let basePaths = await withTaskGroup(of: [AMapPath].self) { group in
            for p in ids { group.addTask { (try? await AMapService.driving(origin:origin,destination:destination,waypoints:vias,policy:p)) ?? [] } }
            var out: [AMapPath] = []
            for await part in group { out += part }
            return out
        }
        var preferences = preferredShares
        if avoidHighway { preferences.removeValue(forKey: "highway") }
        let avoid = avoidHighway
        let usable = basePaths.filter { HybridPlanner.allowed($0, avoid:avoid, free:requireFree) && HybridPlanner.visits($0, stops:[origin]+vias+[destination]) }
        let baseline = usable.map { $0.distance }.min() ?? 0
        func score(_ path: AMapPath) -> Double { HybridPlanner.score(path,preferences:preferences,baseline:baseline,policies:ranking,roads:roadSnapshot) }
        var paths = explicitMixed ? [] : usable
        var mandatory = vias
        if explicitMixed {
            let changes = mixedPlan.compactMap { $0["place"] as? String }
            let keys = waypoints.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            // 使用明确给出的顺序，不自行猜测必经地点与分段点的先后。
            let orderedKeys: [String]
            if keys.isEmpty || keys == changes { orderedKeys = changes }
            else if changes.allSatisfy({ keys.contains($0) }) { orderedKeys = keys }
            else if keys.allSatisfy({ changes.contains($0) }) { orderedKeys = changes }
            else { throw AppError("分段点与必经点顺序不明确，请将所有分段点按顺序填写为途经点") }
            guard orderedKeys.count <= 8 else { throw AppError("最多支持8个必经点，请拆分规划") }
            mandatory = []
            for key in orderedKeys {
                if let index = keys.firstIndex(of:key), vias.indices.contains(index) { mandatory.append(vias[index]) }
                else { mandatory.append(try await AMapService.resolvePlace(key)) }
            }
            var segmentIds = [[initialPolicy]]
            var segmentKinds = [initialRoadKind]
            var currentKind = initialRoadKind
            var current = initialPolicy
            for key in orderedKeys {
                if let change = mixedPlan.first(where: { ($0["place"] as? String) == key }) { current = change["policy"] as? Int ?? 10; currentKind = change["roadKind"] as? String ?? "any" }
                segmentIds.append([current]); segmentKinds.append(currentKind)
            }
            statusMessage = "正在逐段执行用户指定道路策略…"
            paths = try await HybridPlanner.search(stops:[origin]+mandatory+[destination],segmentPolicies:segmentIds.map { $0 == [13] ? [13,15,16] : $0 },segmentKinds:segmentKinds,preferences:preferences,avoid:avoid,baseline:baseline,rankingPolicies:ranking,free:requireFree,roads:roadSnapshot)
        } else if !usable.isEmpty {
            // 从真实路线提取最多两组走廊，逐段请求高速、普通道路等可行路段，再进行有限组合搜索。
            var corridors: [AMapPath] = []
            for p in usable.sorted(by: { score($0) < score($1) }) where !corridors.contains(where: { HybridPlanner.sameRoute($0,p) }) {
                corridors.append(p); if corridors.count == 2 { break }
            }
            for (index, corridor) in corridors.enumerated() where corridor.distance >= 15000 && vias.isEmpty && (selected == 10 || selected == 1 || roadSnapshot.count < 4) {
                let sample = HybridPlanner.samples(corridor.points,count:2).map { PlacePoint(name:"混合搜索节点",lng:$0[0],lat:$0[1]) }
                guard !sample.isEmpty else { continue }
                let stops = [origin]+sample+[destination]
                let options = Array(RoutePolicy.requests(selected,avoid:avoid,free:requireFree).prefix(2))
                statusMessage = "正在组合第 \(index+1) 个道路走廊…"
                let hybrids = try await HybridPlanner.search(stops:stops,segmentPolicies:Array(repeating:options,count:stops.count-1),preferences:preferences,avoid:avoid,baseline:baseline,rankingPolicies:ranking,free:requireFree,roads:roadSnapshot)
                paths += hybrids
            }
            if !vias.isEmpty {
                let stops = [origin]+vias+[destination]
                let options = RoutePolicy.requests(selected,avoid:avoid,free:requireFree)
                paths += try await HybridPlanner.search(stops:stops,segmentPolicies:Array(repeating:options,count:stops.count-1),preferences:preferences,avoid:avoid,baseline:baseline,rankingPolicies:ranking,free:requireFree,roads:roadSnapshot)
            }
        }
        let feasible = paths.filter { HybridPlanner.allowed($0,avoid:avoid,free:requireFree) && $0.restriction == 0 && HybridPlanner.visits($0,stops:[origin]+mandatory+[destination]) }
        let withinDistance = HybridPlanner.distanceFilter(feasible)
        let removedLong = feasible.count-withinDistance.count
        var unique: [AMapPath] = []
        for path in withinDistance.sorted(by: { score($0) < score($1) }) {
            if !unique.contains(where: { HybridPlanner.sameRoute($0,path) }) { unique.append(path) }
            if unique.count >= 12 { break }
        }
        guard !unique.isEmpty else { throw AppError(explicitMixed ? "未找到满足分段要求且连续的路线，请调整分段点" : (avoid || requireFree ? "未找到符合禁高速/免费约束的路线，不会自动切换高速。请检查高德接口配置或添加普通道路途经点" : "未找到有效路线，请检查地点、接口鉴权和网络")) }
        guard inputSnapshot == [originText,destinationText,description]+waypoints, policySnapshot == policies.filter({$0.isOn}).map({$0.id}) else { throw AppError("规划期间输入已修改，请重新规划") }
        var cands: [CandidateRoute] = unique.enumerated().map { i,p in
            var path = p; path.index = i
            var c = makeCandidate(path,colorIndex:i)
            c.navigationStops = [origin]+HybridPlanner.distinctAnchors(path,mandatory:mandatory,alternatives:unique.filter { !HybridPlanner.sameRoute($0,path) })+[destination]
            c.navigationPolicy = avoid ? (requireFree ? 16 : 13) : (requireFree || selected == 14 ? 14 : (congestionSnapshot ? 12 : path.policy))
            return c
        }
        cands[0].isAIChoice = true
        cands[0].aiReason = "收费策略：\(RoutePolicy.all.first(where: { $0.id == selected })?.label ?? "高德默认")；按真实道路、耗时及收费排序。"
        guard inputSnapshot == [originText,destinationText,description]+waypoints, policySnapshot == policies.filter({$0.isOn}).map({$0.id}) else { throw AppError("规划期间输入已修改，请重新规划") }
        resolvedWaypoints = mandatory
        resolvedWaypointKeys = ["__invalid__"]
        completedInput = inputSnapshot
        completedPolicy = selected
        completedRoads = roadSnapshot
        completedCongestion = congestionSnapshot
        candidates = cands
        let chosen = cands.first(where: { $0.isAIChoice }) ?? cands[0]
        selectedId = chosen.id
        applyShares(of: chosen)
        fitToken += 1

        // 收起面板，露出地图上的路线；点底部卡片/顶部箭头可再展开
        isPanelVisible = false
        let unknown = chosen.shares["unknown"] ?? 0
        statusMessage = "已按当前策略规划 \(cands.count) 条路线" + (useAIRecommend && !aiProvider.isEmpty ? "（\(aiProvider)）" : "") + "；高德重算可能改变路线" + (removedLong > 0 ? "；已过滤过长候选" : "") + (unknown > 0 ? "；未识别道路 \(unknown)%" : "")
        return cands
    }

    private func makeCandidate(_ path: AMapPath, colorIndex: Int) -> CandidateRoute {
        let info = RoadClassifier.analyze(path.steps)
        let label = "方案 \(colorIndex + 1) · " + RoutePolicy.policyName(path.policy)
        return CandidateRoute(
            id: UUID().uuidString,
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
        guard wKeys.count <= 8 else { throw AppError("最多支持8个途经点") }
        var vias: [PlacePoint] = []
        if resolvedWaypointKeys == wKeys {
            vias = resolvedWaypoints
        } else {
            for k in wKeys.prefix(8) {
                vias.append(try await AMapService.resolvePlace(k))
            }
        }

        guard oKey == originText.trimmingCharacters(in: .whitespacesAndNewlines), dKey == destinationText.trimmingCharacters(in: .whitespacesAndNewlines), wKeys == waypoints.map({$0.trimmingCharacters(in: .whitespacesAndNewlines)}).filter({!$0.isEmpty}) else { throw AppError("定位期间输入已修改，请重新规划") }
        resolvedOrigin = origin
        resolvedDestination = destination
        resolvedWaypoints = vias

        // 保留原始地址，避免把详细地点替换成同名 POI。
        resolvedOriginKey = oKey
        resolvedDestinationKey = dKey
        resolvedWaypointKeys = wKeys
        return (origin, destination, vias)
    }

    // MARK: - 选择 / 发送高德

    private func applyShares(of c: CandidateRoute) {
        roadShares = c.shareList
        roadSharesSource = "实际路线估算（其他道路并入县乡道）"
    }

    func select(_ id: String) {
        guard let c = candidates.first(where: { $0.id == id }) else { return }
        selectedId = id
        applyShares(of: c)
        statusMessage = "\(c.label)：\(c.summary)"
    }

    /// 候选路线独立保存导航节点，绝不拿其他候选的起终点或途经点替代。
    func sendToAMap(_ requested: CandidateRoute, segment: Int? = nil, batch: Int? = nil, web: Bool = false) {
        guard !isCalculating, !isPlanning, let c = candidates.first(where: { $0.id == requested.id }) else {
            statusMessage = "路线已更新，请重新选择"; return
        }
        if !c.isUserDrawn && (completedInput != [originText,destinationText,description]+waypoints || completedPolicy != activePolicy || completedRoads != selectedRoads || completedCongestion != avoidCongestion) { statusMessage = "路线输入已修改，请重新规划后再发送"; return }
        if c.isUserDrawn && (drawPending > 0 || !drawGaps.isEmpty || !finalizedDrawing) { statusMessage = "请完成手绘路线二次优化后再发送"; return }
        let stops = c.navigationStops
        guard stops.count >= 2 else { statusMessage = "没有可发送的路线节点"; return }
        let subset: [PlacePoint]
        if let batch = batch {
            guard c.navigationBatches.indices.contains(batch) else { return }
            subset = Array(stops[c.navigationBatches[batch]])
        } else if let i = segment {
            guard i >= 0, i+1 < stops.count else { return }
            subset = Array(stops[i...i+1])
        } else {
            guard c.canSendWhole else { statusMessage = "请选择分批或逐段发送"; isPanelVisible = true; return }
            subset = stops
        }
        guard let a = subset.first, let b = subset.last else { return }
        let vias = Array(subset.dropFirst().dropLast())
        select(c.id)
        let label = c.label
        AMapLauncher.launch(origin:a,destination:b,vias:vias,policy:c.navigationPolicy,travel:c.navigationTravel,preferWeb:web) { [weak self] message in
            self?.statusMessage = label + "：" + message
        }
    }

    func stopName(_ i: Int) -> String {
        guard let stops = selectedRoute?.navigationStops, stops.indices.contains(i) else { return "" }
        return stops[i].name
    }

    // MARK: - 手绘路线

    /// 进入手绘模式：收起面板，点击地图即可添加节点
    func beginDraw() {
        guard !isPlanning, !isCalculating else { return }
        drawMode = true
        withAnimation { isPanelVisible = false }
        statusMessage = drawPoints.isEmpty
            ? "点击地图添加节点，相邻节点之间会自动沿\(drawTravel.rawValue)道路连接，可以加任意多个"
            : "继续手绘：点击地图添加节点（已有 \(drawPoints.count) 个）"
    }

    /// New nodes immediately schedule road matching; only the last junction is reconsidered.
    func addDrawPoint(_ coord: CLLocationCoordinate2D) {
        guard drawMode else { return }
        let p = PlacePoint(name:"节点 \(drawPoints.count+1)",lng:(coord.longitude*1e6).rounded()/1e6,lat:(coord.latitude*1e6).rounded()/1e6)
        if let last=drawPoints.last, HybridPlanner.meters(HybridPlanner.coordinate(last),HybridPlanner.coordinate(p)) < 5 {
            statusMessage = "节点过近，请继续在前方添加"; return
        }
        drawPoints.append(p)
        finalizedDrawing=false; drawOptimizing=false; drawOptimizationNote=""
        refreshDrawRoute()
        if drawPoints.count >= 2 { scheduleDrawMatch() }
        else { statusMessage = "已点第 1 处，继续点击添加下一个节点" }
    }

    private func scheduleDrawMatch() {
        drawTask?.cancel()
        drawRevision += 1
        let revision = drawRevision
        let nodes = drawPoints
        let travel = drawTravel
        let start = (drawHistory.keys.max() ?? 1) + 1
        guard nodes.count >= 2, start <= nodes.count else {
            drawPending = 0; drawTask = nil; return
        }
        drawPending = nodes.count-start+1
        statusMessage = "正在匹配道路并优化相邻段衔接…"
        drawTask = Task { @MainActor [self] in
            defer { if revision == drawRevision { drawPending = 0; drawTask = nil } }
            do {
                for count in start...nodes.count {
                    try Task.checkCancellation()
                    let match = try await SketchJunctionPlanner.extend(nodes:Array(nodes.prefix(count)),travel:travel,
                        previous:drawHistory[count-1],earlier:drawHistory[count-2])
                    guard revision == drawRevision, !Task.isCancelled else { return }
                    drawHistory[count] = match
                    drawPending = nodes.count-count
                    refreshDrawRoute()
                }
                statusMessage = "已匹配 \(nodes.count) 个节点，衔接已优化"
            } catch {
                guard revision == drawRevision, !Task.isCancelled else { return }
                refreshDrawRoute()
                statusMessage = "部分节点未能连续匹配：\(error.localizedDescription)。可撤销或调整节点后重试"
            }
        }
    }

    private func refreshDrawRoute() {
        let n = drawPoints.count
        let count = drawHistory.keys.filter { $0 <= n }.max() ?? 1
        let match = drawHistory[count]
        drawGaps = []
        if n >= 2 && count < n {
            for i in max(0,count-1)..<(n-1) {
                var start = drawPoints[i]
                if i == count-1, let last=match?.path.points.last { start.lng=last[0]; start.lat=last[1] }
                drawGaps.append([start,drawPoints[i+1]])
            }
        }
        let wasSelected = selectedId == Self.drawnRouteId
        candidates.removeAll { $0.id == Self.drawnRouteId }
        guard let m=match else {
            if wasSelected { selectedId=candidates.first?.id }
            return
        }
        let path=m.path
        let info=RoadClassifier.analyze(path.steps)
        var c=CandidateRoute(id:Self.drawnRouteId,label:"手绘路线 · "+drawTravel.rawValue,policy:10,
            distanceKm:Double(path.distance)/1000,durationMin:Int((Double(path.duration)/60).rounded()),
            tolls:Double(path.tolls),restriction:path.restriction,shares:info.shares,roadNames:info.roads,
            points:path.points,steps:path.steps)
        c.isUserDrawn=true; c.nodeCount=n
        c.aiReason=drawOptimizationNote
        c.navigationStops=m.stops
        if drawTravel == .driving && finalizedDrawing { c.navigationStops=NearbyRoadRepair.navigationControls(match:m) }
        c.navigationTravel=drawTravel
        c.navigationPolicy = !selectedRoads.contains("highway") ? (activePolicy == 1 ? 16 : 13) : (activePolicy == 1 || activePolicy == 14 ? 14 : (avoidCongestion ? 12 : 10))
        candidates.append(c)
        if drawMode || wasSelected || selectedId == nil { selectedId=c.id; applyShares(of:c) }
    }

    func undoDrawPoint() {
        guard !drawPoints.isEmpty else { return }
        drawTask?.cancel(); drawRevision += 1; drawPending=0
        drawOptimizing=false; finalizedDrawing=false; drawOptimizationNote=""
        drawPoints.removeLast()
        drawHistory=drawHistory.filter { $0.key <= drawPoints.count }
        refreshDrawRoute()
        if drawPoints.count >= 2 && drawHistory[drawPoints.count] == nil { scheduleDrawMatch() }
        else { statusMessage="已撤销，当前 \(drawPoints.count) 个节点" }
    }

    func clearDraw() {
        drawTask?.cancel(); drawTask=nil; drawRevision += 1; drawPending=0
        drawPoints=[]; drawHistory=[:]; drawGaps=[]
        drawOptimizing=false; finalizedDrawing=false; drawOptimizationNote=""
        let wasSelected=selectedId == Self.drawnRouteId
        candidates.removeAll { $0.id == Self.drawnRouteId }
        if wasSelected { selectedId=candidates.first?.id }
        if drawMode { statusMessage="已清空，点击地图重新添加节点" }
    }

    func endDraw() {
        guard drawPending == 0 else { statusMessage="正在匹配最后一段"; return }
        guard drawPoints.count >= 2 else {
            drawMode=false; clearDraw(); statusMessage="手绘路线至少需要 2 个节点，已取消"; return
        }
        guard let original=drawHistory[drawPoints.count] else {
            statusMessage="尚有未匹配路段，正在重试"; scheduleDrawMatch(); return
        }
        let nodes=drawPoints, travel=drawTravel, fee=activePolicy, roads=selectedRoads, congestion=avoidCongestion
        drawTask?.cancel(); drawRevision += 1
        let revision=drawRevision
        drawPending=1; drawOptimizing=true; finalizedDrawing=false
        statusMessage="正在修正起终点并检查会车困难路段…"
        drawTask=Task { @MainActor [self] in
            defer { if revision == drawRevision { drawPending=0; drawOptimizing=false; drawTask=nil } }
            do {
                let result=try await SketchFinalOptimizer.optimize(nodes:nodes,original:original,travel:travel,fee:fee,roads:roads,congestion:congestion)
                guard revision == drawRevision, !Task.isCancelled else { return }
                drawHistory[nodes.count]=result.match
                finalizedDrawing=true
                if result.changed {
                    let saved=Double(original.path.distance-result.match.path.distance)/1000
                    drawOptimizationNote=saved>0.05 ? "二次优化完成，减少绕行约 "+String(format:"%.1f",saved)+" km；已保留全部手绘节点" : "二次优化完成，优先易行与衔接；已保留全部手绘节点"
                } else {
                    drawOptimizationNote=result.fetched ? "已复核候选，保留原路线" : "未取得额外可用候选，保留已匹配原路线"
                }
                if result.endpointShift.count==2 {
                    drawOptimizationNote += "；起点修正约\(result.endpointShift[0])米，终点约\(result.endpointShift[1])米"
                }
                if result.avoidedWarnings>0 { drawOptimizationNote += "；已减少\(result.avoidedWarnings)处已识别难行提示" }
                if result.remainingWarnings>0 { drawOptimizationNote += "；仍有\(result.remainingWarnings)处难行提示，请核对后出发" }
                refreshDrawRoute()
                drawMode=false; selectedId=Self.drawnRouteId; fitToken += 1
                statusMessage=drawOptimizationNote+"。高德 App 将重新算路"
            } catch {
                guard revision == drawRevision, !Task.isCancelled else { return }
                statusMessage="二次优化未完成：\(error.localizedDescription)。请调整节点或清空重绘"
            }
        }
    }

    func setDrawTravel(_ travel: DrawTravel) {
        guard travel != drawTravel else { return }
        drawTask?.cancel(); drawRevision += 1; drawPending=0
        drawTravel=travel; drawHistory=[:]
        drawOptimizing=false; finalizedDrawing=false; drawOptimizationNote=""
        refreshDrawRoute()
        if drawPoints.count >= 2 { scheduleDrawMatch() }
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
