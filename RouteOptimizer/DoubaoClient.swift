import Foundation

/// 豆包方舟 API 客户端：把原 server.js 中的 AI 解析与推荐逻辑移植到 iOS 端，
/// 使手机 App 无需本地 Node 服务也能完整使用 AI 智能规划。
struct DoubaoClient {

    /// 内嵌密钥（仅个人自用，风险自担）
    static var apiKey: String { RuntimeCredentials.value("doubaoAPIKey") }
    static let endpoint = "https://ark.cn-beijing.volces.com/api/v3/chat/completions"
    static let model = "doubao-seed-2-1-pro-260915"

    // MARK: - 通用请求

    private static func chat(
        system: String,
        user: String,
        temperature: Double,
        budget: Int,
        timeout: TimeInterval = 30
    ) async throws -> (content: String, reasoning: String) {
        let url = URL(string: endpoint)!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard !apiKey.isEmpty else { throw AppError("未配置豆包 API Key") }
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ],
            "temperature": temperature,
            "max_completion_tokens": budget,
            "thinking": ["type": "disabled"]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.routeData(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw NSError(domain: "Doubao", code: -1, userInfo: [NSLocalizedDescriptionKey: "无响应"])
        }
        guard http.statusCode == 200 else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "Doubao", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "豆包接口返回 \(http.statusCode)：\(text.prefix(400))"])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else {
            throw NSError(domain: "Doubao", code: -2, userInfo: [NSLocalizedDescriptionKey: "豆包返回格式异常"])
        }
        let message = first["message"] as? [String: Any] ?? [:]
        let content = (message["content"] as? String) ?? ""
        let reasoning = (message["reasoning_content"] as? String) ?? ""
        return (content, reasoning)
    }

    /// 提取 JSON 对象（去掉 markdown 代码块、截取首尾花括号）
    private static func extractJSON(_ text: String) -> [String: Any]? {
        var t = text
            .replacingOccurrences(of: "```json", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = t.firstIndex(of: "{"),
              let end = t.lastIndex(of: "}"),
              start < end else { return nil }
        t = String(t[start...end])
        guard let data = t.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    // MARK: - 解析自然语言描述

    static let parseSystemPrompt = """
    你是一名长途驾车路线规划助手。用户用一句自然语言描述想走的路线，例如"从郑州去洛阳，先走国道到巩义再上高速，过了洛阳再走省道到厂区，别走小路"。
    请把这句话解析成结构化的路线设置。只输出一个紧凑的 JSON 对象，不要 Markdown 代码块，不要任何解释文字。格式严格如下：
    {
      "origin": "起点地名（明确提到才填，否则空字符串）",
      "destination": "终点地名（明确提到才填，否则空字符串）",
      "waypoints": ["途经点地名数组，最多8个"],
      "roadPreferences": { "highway": 0, "national": 30, "provincial": 30, "county": 40 },
      "avoidHighway": true,
      "policies": [10,12,13,14,15,16,19 中的数字数组，1-4个],
      "initialPolicy": 13,
      "initialRoadKind": "national",
      "mixedPlan": [ {"place":"分段点地名","policy":13或19,"note":"普通道路","roadKind":"national|provincial|county|highway|any"} ],
      "interpretation": "不超过70字中文复述理解"
    }
    重要规则：
    - roadPreferences 是四类**道路占比结果**（AI 规划后预测的构成），四个数之和必须等于100，且都是5的倍数：highway(高速)、national(国道)、provincial(省道)、county(县乡道路，含县道/乡镇/厂区/城市/其他)。
    - 默认值：highway=5, national=30, provincial=30, county=35。
    - **必须参考用户勾选的路线策略**：用户勾选「高速优先」则 highway 占比应明显偏高；勾选「不走高速」则 highway=0；勾选「少走高速、避免拥堵」则 highway 偏低且说明考虑了拥堵；勾选「避免拥堵」侧重避开拥堵路段。
    - "不走高速/别上高速"：avoidHighway=true，highway=0，把份额分给其他三类。
    - "走高速/赶时间/高速优先"：avoidHighway=false，highway可提高，policies 含 19（高速优先）。
    - "国道/省道"相应调高；"乡镇/村道/厂区/县道/小路/风景"调高 county。
    - "省钱/少收费"policies含14；"避开拥堵"policies含12。
    - 路线策略合并规则：时间优先与高速优先已合并为「高速优先」(19)；「不走高速、避免拥堵」(15)，「不走高速、避免收费」(16)。
    - policies 只能从 [10(高德默认), 19(高速优先), 13(不走高速), 15(不走高速、避免拥堵), 16(不走高速、避免收费), 14(避免收费), 12(避免拥堵)] 中选择，1-4个。
    - mixedPlan 是关键：当用户描述包含"先…再…后…"、"上高速/下高速"、"到X之后走Y"等分段意图时，务必提取。每个分段点用 place 记录地名，policy 表示该点之后那一段的策略（高速段用19，普通段用13，默认用10），note 用简短中文标注。
    - 例："先走国道到巩义再上高速"→ mixedPlan=[{"place":"巩义","policy":19,"note":"上高速"}]。
    - 每一段还要填写 roadKind，只有明确偏好才选 national(国道)、provincial(省道)、county(县乡道)、highway(高速)，否则 any。initialRoadKind 同理。没有明确分段意图时 mixedPlan 返回空数组 []。initialPolicy 表示起点至第一分段点的策略；明确先走普通道路填13，先走高速填19，否则10。若允许局部高速，avoidHighway=false。waypoints 必须按行驶顺序包含用户明确要求的必经地点及分段点，不能编造。
    - 地名原样提取，不要补充用户没说的地点。
    """

    static func parse(text: String, currentOrigin: String, currentDestination: String,
                      policies: [Int] = [], currentWaypoints: [String] = [], roads: Set<String> = Set(RoadStrategy.keys), congestion: Bool = false) async throws -> [String: Any] {
        let policyNames: [Int: String] = [
            10: "允许收费", 1: "免费（零收费）", 19: "高速优先", 13: "不走高速",
            16: "不走高速、避免收费", 15: "不走高速、避免拥堵", 14: "避免收费", 12: "避免拥堵"
        ]
        let policyDesc = policies.isEmpty
            ? "（未勾选策略，按默认处理）"
            : "（用户已勾选策略：" + policies.map { policyNames[$0] ?? "\($0)" }.joined(separator: "、") + "）"

        let user = "收费策略和道路选择互相独立。用户选择道路：\(roads.sorted().joined(separator: ","))；避堵：\(congestion)。不得将允许收费等同于高速或免费等同于不走高速。\n用户描述：\(text)\n\n当前起点：\(currentOrigin.isEmpty ? "未设置" : currentOrigin)\n当前终点：\(currentDestination.isEmpty ? "未设置" : currentDestination)\n当前必经点（必须保留顺序）：\(currentWaypoints.joined(separator:"、"))\n用户勾选的路线策略：\(policyDesc)\n（重要：用户选择非默认策略时它是主策略，不得改成互斥策略。13表示不走高速且免费，19表示高速优先。10默认时可从描述推断策略。不能虚构地点。如果用户描述里没有明确起点/终点，origin/destination 返回空字符串。）"

        // 与 server.js 一致：预算逐级加大重试 2 次
        let budgets = [2000, 4000]
        var lastError: Error?
        for budget in budgets {
            do {
                let (content, reasoning) = try await chat(system: parseSystemPrompt, user: user,
                                                          temperature: 0.1, budget: budget)
                let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    // 从 reasoning_content 里抢救 JSON
                    if let rescued = extractJSON(reasoning), rescued["origin"] != nil || rescued["destination"] != nil {
                        return ["result": normalizeParse(rescued), "local": false]
                    }
                    lastError = NSError(domain: "Doubao", code: -3,
                                        userInfo: [NSLocalizedDescriptionKey: "豆包接口未返回文本内容"])
                    continue
                }
                guard let obj = extractJSON(text) else {
                    lastError = NSError(domain: "Doubao", code: -4,
                                        userInfo: [NSLocalizedDescriptionKey: "AI 返回内容不是 JSON"])
                    continue
                }
                return ["result": normalizeParse(obj), "local": false]
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NSError(domain: "Doubao", code: -5, userInfo: [NSLocalizedDescriptionKey: "豆包解析失败"])
    }

    /// 归一化解析结果（移植 server.js 的 normalizeParseResult）
    static func normalizeParse(_ r: [String: Any]) -> [String: Any] {
        let defaults = ["highway": 5, "national": 30, "provincial": 30, "county": 35]
        var prefs: [String: Int] = [:]
        let roadPrefs = r["roadPreferences"] as? [String: Any] ?? [:]
        for k in ["highway", "national", "provincial", "county"] {
            var v = (roadPrefs[k] as? NSNumber)?.intValue ?? defaults[k]!
            if v < 0 { v = 0 }
            if v > 100 { v = 100 }
            prefs[k] = (v / 5) * 5
        }
        var sum = prefs.values.reduce(0, +)
        if sum != 100 && sum > 0 {
            let keys = ["highway", "national", "provincial", "county"]
            for k in keys { prefs[k] = (prefs[k]! * 20 / sum) * 5 }
            sum = prefs.values.reduce(0, +)
            var diff = 100 - sum
            var i = 0
            while diff != 0 && i < 100 {
                let k = keys[i % keys.count]
                let step = diff > 0 ? 5 : -5
                if prefs[k]! + step >= 0 { prefs[k]! += step; diff -= step }
                i += 1
            }
        }
        if (r["avoidHighway"] as? Bool) == true { prefs["highway"] = 0 }

        let validPolicies = [10, 12, 13, 14, 15, 16, 19]
        var policies: [Int] = (r["policies"] as? [Any] ?? [])
            .compactMap { ($0 as? NSNumber)?.intValue }
            .filter { validPolicies.contains($0) }
        policies = Array(Set(policies)).sorted().prefix(4).map { $0 }
        if policies.isEmpty { policies = ((r["avoidHighway"] as? Bool) == true) ? [13, 16] : [10, 19] }

        let waypoints = (r["waypoints"] as? [Any] ?? [])
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(8).map { $0 }

        let mixedPlan = (r["mixedPlan"] as? [Any] ?? []).compactMap { item -> [String: Any]? in
            guard let s = item as? [String: Any],
                  let place = (s["place"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !place.isEmpty else { return nil }
            let policyNum = (s["policy"] as? NSNumber)?.intValue ?? 13
            let policy = validPolicies.contains(policyNum) ? policyNum : 13
            return ["place": place, "policy": policy, "note": (s["note"] as? String) ?? "", "roadKind": (s["roadKind"] as? String) ?? "any"]
        }.prefix(4).map { $0 }

        return [
            "origin": (r["origin"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            "destination": (r["destination"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            "waypoints": waypoints,
            "roadPreferences": prefs,
            "avoidHighway": (r["avoidHighway"] as? Bool) ?? false,
            "initialPolicy": validPolicies.contains((r["initialPolicy"] as? NSNumber)?.intValue ?? 10) ? ((r["initialPolicy"] as? NSNumber)?.intValue ?? 10) : 10,
            "policies": policies,
            "mixedPlan": mixedPlan,
            "initialRoadKind": (r["initialRoadKind"] as? String) ?? "any",
            "interpretation": String(((r["interpretation"] as? String) ?? "").prefix(120))
        ]
    }

    // MARK: - AI 推荐

    static let recommendSystemPrompt = """
    你是一名资深长途驾车路线规划顾问，熟悉国道、省道、县乡道路、厂区道路的组合选择，也精通"普通道路+高速+普通道路"这类分段衔接路线。
    用户会给出起终点、四类道路的百分比偏好、勾选的算路策略、分段方案，以及由高德地图算出的候选路线及其结构化指标（含每条路线的道路构成百分比 roadMixPercent 和主要道路名 majorRoads）。
    请综合用户的全部设置、每条路线的道路构成、里程、耗时、收费、限行、以及上下高速的衔接便利性，选出最合适的一条路线。
    关键判分原则：
    - 道路构成优先：你要根据 roadMixPercent 里 highway(高速)/national(国道)/provincial(省道)/county(县乡) 的实际占比来判断，而不是只看路线名或策略标签。高德"不走高速"策略有时为了不收费会绕远，若存在道路构成相近但里程明显更短的路线，应优先选里程短的，避免让用户绕路。
    - 避高速硬约束：若提示"避开高速=是"，则只允许在 roadMixPercent 里 highway 占比为 0 的候选中选择，绝不选含高速的路线；哪怕含高速路线里程更短也不得推荐。
    - 若提示"避开高速=否"或用户偏好走高速，则高速公路占比合理、耗时短的路线优先。
    - 里程/耗时与道路构成的平衡：在满足道路构成要求的前提下，里程短、耗时段、收费少的优先；不要为了凑道路占比而去推荐明显绕远的路。
    若用户设置了分段混合路线，优先推荐它，并说明分段理由。
    若候选中含"手绘区间择优"路线（按用户手绘锚点逐段择优拼接），说明用户已预先指定道路走向；在分段衔接合理且无明显绕行时优先推荐它，并逐段说明选择理由。
    手绘路线会附 junctions（换乘点道路级衔接）信息，每条含 name（路口/道路名）和 desc（切换说明，如"由 G207 切换至 S317"）。请在 tips 中把这些换乘点转成具体、可执行的换路线指令，例如"在 G207 与 S317 交汇处右转进入 S317，注意会车"。
    只输出一个紧凑 JSON 对象，不要 Markdown 代码块或解释文字。格式严格如下：
    {"routeId":"候选路线 id","reason":"不超过130字推荐理由","tips":["2-3条驾驶提示，含上下高速衔接提醒"],"caveats":["1-2条风险提示"]}
    """

    static func recommend(payload: [String: Any]) async throws -> [String: Any] {
        var lines: [String] = [
            "起点：\(payload["origin"] as? String ?? "未知")",
            "终点：\(payload["destination"] as? String ?? "未知")"
        ]
        let prefs = payload["preferences"] as? [String] ?? []
        lines.append("四类道路百分比偏好：" + (prefs.isEmpty ? "默认" : prefs.joined(separator: "、")))
        let policies = payload["policies"] as? [String] ?? []
        lines.append("勾选的算路策略：" + (policies.isEmpty ? "默认" : policies.joined(separator: "、")))
        lines.append("是否避开高速：" + (((payload["avoidHighway"] as? Bool) == true) ? "是" : "否"))
        if let desc = payload["userDescription"] as? String, !desc.isEmpty {
            lines.append("用户的原始描述：" + desc)
        }
        if let mixed = payload["mixedPlan"] as? [[String: Any]], !mixed.isEmpty {
            if let d = try? JSONSerialization.data(withJSONObject: mixed),
               let s = String(data: d, encoding: .utf8) {
                lines.append("分段方案：" + s)
            }
        }
        if let junctions = payload["junctions"] as? [[String: Any]], !junctions.isEmpty {
            if let d = try? JSONSerialization.data(withJSONObject: junctions),
               let s = String(data: d, encoding: .utf8) {
                lines.append("换乘点 junctions：" + s)
            }
        }
        let candidates = payload["candidates"] as? [[String: Any]] ?? []
        if let d = try? JSONSerialization.data(withJSONObject: candidates, options: .prettyPrinted),
           let s = String(data: d, encoding: .utf8) {
            lines.append("")
            lines.append("候选路线（JSON）：")
            lines.append(s)
        }
        let user = lines.joined(separator: "\n")

        let budgets = [1200, 2400]
        var lastError: Error?
        for budget in budgets {
            do {
                let (content, reasoning) = try await chat(system: recommendSystemPrompt, user: user,
                                                          temperature: 0.2, budget: budget)
                let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    if let rescued = extractJSON(reasoning) {
                        return ["result": rescued]
                    }
                    lastError = NSError(domain: "Doubao", code: -3,
                                        userInfo: [NSLocalizedDescriptionKey: "豆包接口未返回文本内容"])
                    continue
                }
                guard let obj = extractJSON(text) else {
                    lastError = NSError(domain: "Doubao", code: -4,
                                        userInfo: [NSLocalizedDescriptionKey: "AI 返回内容不是 JSON"])
                    continue
                }
                return ["result": obj]
            } catch {
                lastError = error
            }
        }
        throw lastError ?? NSError(domain: "Doubao", code: -5, userInfo: [NSLocalizedDescriptionKey: "豆包推荐失败"])
    }
}
