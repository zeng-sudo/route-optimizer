import Foundation

/// AI models interpret requests and review actual map results, never authorize prohibited roads.
enum AIOrchestrator {
    private static func gpt(system: String, user: String) async throws -> [String: Any] {
        let key = RuntimeCredentials.value("openAIKey")
        guard !key.isEmpty else { throw AppError("未配置 GPT API Key") }
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        req.httpMethod = "POST"; req.timeoutInterval = 22
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let model = RuntimeCredentials.value("openAIModel")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model.isEmpty ? "gpt-4.1-mini" : model,
            "messages": [["role":"system","content":system],["role":"user","content":user]],
            "response_format": ["type":"json_object"], "max_completion_tokens": 1800
        ])
        let (data, response) = try await URLSession.shared.routeData(for:req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw AppError("GPT 接口不可用") }
        guard let root = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let choices = root["choices"] as? [[String:Any]],
              let message = choices.first?["message"] as? [String:Any],
              let content = message["content"] as? String,
              let body = content.data(using:.utf8),
              let result = try JSONSerialization.jsonObject(with:body) as? [String:Any] else { throw AppError("GPT 返回格式异常") }
        return result
    }

    static func parse(text: String, currentOrigin: String, currentDestination: String, policies: [Int], currentWaypoints: [String]) async throws -> [String:Any] {
        if !RuntimeCredentials.value("doubaoAPIKey").isEmpty {
            do {
                var parsed = try await DoubaoClient.parse(text:text,currentOrigin:currentOrigin,currentDestination:currentDestination,policies:policies,currentWaypoints:currentWaypoints)
                parsed["provider"] = "豆包"; return parsed
            } catch { /* GPT or local deterministic fallback */ }
        }
        if !RuntimeCredentials.value("openAIKey").isEmpty {
            do {
                let result = try await gpt(system:DoubaoClient.parseSystemPrompt + "\n用户当前选择的非默认策略不得改写。返回JSON，不虚构地点。",user:"描述：\(text)\n起点：\(currentOrigin)\n终点：\(currentDestination)\n必经点：\(currentWaypoints)\n主策略：\(policies)")
                return ["result":DoubaoClient.normalizeParse(result),"provider":"GPT"]
            } catch { /* deterministic local fallback */ }
        }
        let local = RoutePolicy.endpoints(text)
        guard local != nil || (!currentOrigin.isEmpty && !currentDestination.isEmpty) else { throw AppError("AI 解析不可用，请手动填写起点和终点后按策略规划") }
        let policy = RoutePolicy.explicit(text) ?? policies.first ?? 10
        let simple = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !["先走","再走","途经","经过","必须经过","之后"].contains(where:{simple.contains($0)}) else { throw AppError("分段描述需要可用的 AI 接口，或请手动设置途经点") }
        return ["result":["origin":local?.0 ?? "","destination":local?.1 ?? "","waypoints":currentWaypoints,"policies":[policy],"avoidHighway":RoutePolicy.noHighway(text) || policy == 13,"interpretation":"AI 不可用，使用本地规则及当前策略算路"],"provider":"本地规则"]
    }

    static func review(description: String, policy: Int, candidates: [CandidateRoute]) async throws -> String {
        guard let first = candidates.first else { return "" }
        let details = candidates.prefix(6).map { c -> [String:Any] in
            ["id":c.id,"distanceKm":c.distanceKm,"durationMin":c.durationMin,"tolls":c.tolls,"roadShares":c.shares,"roads":Array(c.roadNames.prefix(25))]
        }
        let data = try JSONSerialization.data(withJSONObject:details)
        let summary = String(data:data,encoding:.utf8) ?? "[]"
        let result = try await gpt(system:"根据已经校验的真实高德候选路线，复核已选路线与用户主策略是否一致，只返回JSON {\"reason\":\"不超过80字的说明\"}。不得虚构道路、实时交通或承诺未识别路段没有高速。不得更改选中路线。",user:"描述：\(description)\n主策略：\(policy)\n已选ID：\(first.id)\n候选：\(summary)")
        return String((result["reason"] as? String ?? "").prefix(100))
    }
}
