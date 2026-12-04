import Foundation

/// AI models interpret requests and review actual map results, never authorize prohibited roads.
enum AIOrchestrator {
    static func parse(text: String, currentOrigin: String, currentDestination: String, policies: [Int], currentWaypoints: [String], roads: Set<String> = Set(RoadStrategy.keys), congestion: Bool = false) async throws -> [String:Any] {
        if !RuntimeCredentials.value("doubaoAPIKey").isEmpty {
            do {
                var parsed = try await DoubaoClient.parse(text:text,currentOrigin:currentOrigin,currentDestination:currentDestination,policies:policies,currentWaypoints:currentWaypoints,roads:roads,congestion:congestion)
                parsed["provider"] = "豆包"; return parsed
            } catch { /* local deterministic fallback */ }
        }
        let local = RoutePolicy.endpoints(text)
        guard local != nil || (!currentOrigin.isEmpty && !currentDestination.isEmpty) else { throw AppError("AI 解析不可用，请手动填写起点和终点后按策略规划") }
        let policy = RoutePolicy.explicit(text) ?? policies.first ?? 10
        let simple = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !["先走","再走","途经","经过","必须经过","之后"].contains(where:{simple.contains($0)}) else { throw AppError("分段描述需要可用的 AI 接口，或请手动设置途经点") }
        return ["result":["origin":local?.0 ?? "","destination":local?.1 ?? "","waypoints":currentWaypoints,"policies":[policy],"avoidHighway":RoutePolicy.noHighway(text) || !roads.contains("highway"),"interpretation":"AI 不可用，使用本地规则及当前策略算路"],"provider":"本地规则"]
    }

}
