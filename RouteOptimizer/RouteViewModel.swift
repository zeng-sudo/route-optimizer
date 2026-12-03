import Foundation
import SwiftUI
import CoreLocation

/// 主视图模型：持有界面状态，处理 AI 智能规划、语音、算路等逻辑。
final class RouteViewModel: ObservableObject {

    // MARK: - 输入状态

    @Published var originText: String = ""
    @Published var destinationText: String = ""
    @Published var waypoints: [String] = []
    @Published var description: String = ""

    // 路线策略（多选）
    @Published var policies: [RoutePolicy] = RoutePolicy.all

    // 道路占比（结果展示，AI 规划后填充）
    @Published var roadShares: [RoadShare] = RoadShare.categories

    // MARK: - 结果状态

    @Published var candidates: [CandidateRoute] = []
    @Published var aiPlan: AIPlanResult?
    @Published var isPlanning = false
    @Published var isCalculating = false
    @Published var statusMessage: String = ""

    // MARK: - 浮层交互

    /// 当前是否显示设置浮层（上拉显示/下拉隐藏）
    @Published var isPanelVisible = true

    // MARK: - 语音

    let speechController = SpeechController()

    // MARK: - AI 智能规划

    /// 唯一入口：无论输入描述还是手填起终点，统一走智能规划。
    /// 内部会参考当前勾选的路线策略。
    func smartPlan() {
        let desc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasInput = !desc.isEmpty || !originText.isEmpty || !destinationText.isEmpty
        guard hasInput else {
            statusMessage = "请先输入描述或起终点"
            return
        }

        isPlanning = true
        statusMessage = "AI 智能规划中…"

        // 收集当前勾选的策略
        let selectedPolicies = policies.filter { $0.isOn }.map { $0.id }

        Task {
            do {
                let parsed = try await DoubaoClient.parse(
                    text: desc,
                    currentOrigin: originText,
                    currentDestination: destinationText,
                    policies: selectedPolicies
                )

                // parse 返回 ["result": {...}]，取 result
                let result = (parsed["result"] as? [String: Any]) ?? [:]

                // 回填起终点、途经点
                if let o = result["origin"] as? String, !o.isEmpty { originText = o }
                if let d = result["destination"] as? String, !d.isEmpty { destinationText = d }
                if let wps = result["waypoints"] as? [String] { waypoints = Array(wps.prefix(3)) }

                // 道路占比作为结果展示
                if let prefs = result["roadPreferences"] as? [String: Int] {
                    roadShares = RoadShare.categories.map { c in
                        var s = c
                        s.percent = prefs[c.key] ?? 0
                        return s
                    }
                }

                // AI 选定的策略（若返回）
                if let aiPolicies = result["policies"] as? [Int], !aiPolicies.isEmpty {
                    policies = RoutePolicy.all.map { p in
                        var q = p
                        q.isOn = aiPolicies.contains(p.id)
                        return q
                    }
                }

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

                statusMessage = interpretation.isEmpty ? "AI 规划完成" : interpretation
            } catch {
                statusMessage = "AI 暂不可用：\((error as NSError).localizedDescription)"
            }
            isPlanning = false
        }
    }

    /// 开始算路（用当前起终点 + 勾选策略）
    func calculate() {
        guard !originText.isEmpty, !destinationText.isEmpty else {
            statusMessage = "请先填写起点和终点"
            return
        }
        isCalculating = true
        statusMessage = "算路中…"
        // TODO: 接入高德路径规划（AMapSearchKit）后填充 candidates
        // 目前先占位
        isCalculating = false
        statusMessage = "算路功能待接入高德 SDK"
    }
}
