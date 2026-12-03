import Foundation

// MARK: - 通用错误

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// MARK: - 高德 REST 服务（JS Key + 安全密钥）

/// 高德 JS Key 直接调 Web 服务接口会返回 USERKEY_PLAT_NOMATCH（Key 类型隔离）。
/// 但带上 JS API 的标识参数 `platform=JS&s=rsv3&jscode=安全密钥` 后即可正常调用，
/// 这正是网页版 JS API 内部实际发出的请求格式，且不校验 Referer / 域名白名单。
enum AMapService {

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }()

    /// JSON 值 → Double（高德部分字段返回字符串，兼容两种）
    private static func dbl(_ v: Any?) -> Double {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
    }

    /// JSON 值 → String（空数组 [] 等异常返回视为空串）
    private static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    /// v4 接口（如骑行）没有 status 字段，用 errcode == 0 表示成功
    private static func request(_ path: String, _ params: [String: String], v4: Bool = false) async throws -> [String: Any] {
        var items = [
            URLQueryItem(name: "platform", value: "JS"),
            URLQueryItem(name: "s", value: "rsv3"),
            URLQueryItem(name: "key", value: AMapConfig.jsKey),
            URLQueryItem(name: "jscode", value: AMapConfig.securityJsCode)
        ]
        for (k, v) in params { items.append(URLQueryItem(name: k, value: v)) }

        guard var comp = URLComponents(string: "https://restapi.amap.com" + path) else {
            throw AppError("高德接口地址无效")
        }
        comp.queryItems = items
        guard let url = comp.url else { throw AppError("高德接口地址无效") }

        let (data, resp) = try await session.data(for: URLRequest(url: url))
        guard let http = resp as? HTTPURLResponse else { throw AppError("高德无响应") }
        guard http.statusCode == 200 else { throw AppError("高德接口 HTTP \(http.statusCode)") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError("高德返回格式异常")
        }
        if v4 {
            if str(obj["errcode"]) != "0" {
                throw AppError("高德：\(str(obj["errmsg"]))（\(str(obj["errcode"]))）")
            }
        } else if str(obj["status"]) != "1" {
            throw AppError("高德：\(str(obj["info"]))（\(str(obj["infocode"]))）")
        }
        return obj
    }

    // MARK: 地点 → 坐标

    /// 依次尝试 POI 关键字搜索 → 地理编码，返回第一个带坐标的结果。
    static func resolvePlace(_ keyword: String) async throws -> PlacePoint {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { throw AppError("地点名称为空") }
        if let list = try? await searchPOI(kw), let first = list.first { return first }
        if let list = try? await geocode(kw), let first = list.first { return first }
        throw AppError("找不到「\(kw)」，请换个写法（如加上所在城市）")
    }

    /// POI 关键字搜索（相当于网页版 inputtips，自动跳过无坐标结果）
    static func searchPOI(_ keyword: String) async throws -> [PlacePoint] {
        let obj = try await request("/v3/place/text", [
            "keywords": keyword,
            "citylimit": "false",
            "offset": "10",
            "page": "1",
            "extensions": "base",
            "output": "JSON"
        ])
        let pois = obj["pois"] as? [[String: Any]] ?? []
        return pois.compactMap { poi -> PlacePoint? in
            let loc = str(poi["location"]).split(separator: ",").map { Double($0) ?? 0 }
            guard loc.count == 2, loc[0] != 0, loc[1] != 0 else { return nil }
            let name = str(poi["name"])
            return PlacePoint(
                name: name.isEmpty ? keyword : name,
                lng: loc[0],
                lat: loc[1],
                district: str(poi["district"]) + (str(poi["address"]).isEmpty ? "" : " " + str(poi["address"]))
            )
        }
    }

    /// 地理编码（行政区划 / 详细地址）
    static func geocode(_ address: String) async throws -> [PlacePoint] {
        let obj = try await request("/v3/geocode/geo", ["address": address, "output": "JSON"])
        let list = obj["geocodes"] as? [[String: Any]] ?? []
        return list.compactMap { g -> PlacePoint? in
            let loc = str(g["location"]).split(separator: ",").map { Double($0) ?? 0 }
            guard loc.count == 2, loc[0] != 0, loc[1] != 0 else { return nil }
            let name = str(g["formatted_address"])
            return PlacePoint(
                name: name.isEmpty ? address : name,
                lng: loc[0],
                lat: loc[1],
                district: str(g["district"])
            )
        }
    }

    // MARK: 驾车算路

    /// 按策略驾车算路。policy 取值：10 默认 / 13 不走高速 / 16 少走高速 / 12 避免拥堵 / 19 高速优先 / 0 时间优先
    static func driving(origin: PlacePoint, destination: PlacePoint,
                        waypoints: [PlacePoint], policy: Int) async throws -> [AMapPath] {
        var params = [
            "origin": fmt(origin),
            "destination": fmt(destination),
            "strategy": String(policy),
            "extensions": "all",
            "output": "JSON"
        ]
        if !waypoints.isEmpty {
            params["waypoints"] = waypoints.map { fmt($0) }.joined(separator: ";")
        }
        let obj = try await request("/v3/direction/driving", params)
        let route = obj["route"] as? [String: Any] ?? [:]
        let paths = route["paths"] as? [[String: Any]] ?? []
        return paths.enumerated().map { parsePath($1, policy: policy, index: $0) }
    }

    // MARK: 分段算路（手绘路线）

    /// 手绘路线：相邻两个节点之间按出行方式沿道路连接（取第一条路线）。
    /// 驾车 → v3 driving；步行 → v3 walking；骑行 → v4 bicycling。
    static func segment(from a: PlacePoint, to b: PlacePoint, travel: DrawTravel) async throws -> AMapPath {
        let path: AMapPath
        switch travel {
        case .driving:
            let paths = try await driving(origin: a, destination: b, waypoints: [], policy: 10)
            guard let first = paths.first else { throw AppError("未找到可行车路线") }
            path = first
        case .walking:
            let obj = try await request("/v3/direction/walking", [
                "origin": fmt(a), "destination": fmt(b), "output": "JSON"
            ])
            let paths = (obj["route"] as? [String: Any])?["paths"] as? [[String: Any]] ?? []
            guard let first = paths.first else { throw AppError("未找到可行走路线") }
            path = parsePath(first, policy: 10, index: 0)
        case .cycling:
            let obj = try await request("/v4/direction/bicycling", [
                "origin": fmt(a), "destination": fmt(b)
            ], v4: true)
            let paths = (obj["data"] as? [String: Any])?["paths"] as? [[String: Any]] ?? []
            guard let first = paths.first else { throw AppError("未找到可骑行路线") }
            path = parsePath(first, policy: 10, index: 0)
        }
        return path
    }

    private static func fmt(_ p: PlacePoint) -> String {
        String(format: "%.6f,%.6f", p.lng, p.lat)
    }

    private static func parsePath(_ p: [String: Any], policy: Int, index: Int) -> AMapPath {
        var steps: [AMapStep] = []
        var points: [[Double]] = []
        for s in p["steps"] as? [[String: Any]] ?? [] {
            var stepPoints: [[Double]] = []
            for pair in str(s["polyline"]).split(separator: ";") {
                let xy = pair.split(separator: ",").map { Double($0) ?? 0 }
                guard xy.count == 2 else { continue }
                let pt = [(xy[0] * 100000).rounded() / 100000, (xy[1] * 100000).rounded() / 100000]
                if let last = points.last, last == pt { continue }
                stepPoints.append(pt)
                points.append(pt)
            }
            steps.append(AMapStep(
                instruction: str(s["instruction"]),
                road: str(s["road"]),
                distance: Int(dbl(s["distance"])),
                duration: Int(dbl(s["duration"])),
                tolls: Int(dbl(s["tolls"])),
                tollDistance: Int(dbl(s["toll_distance"])),
                points: stepPoints
            ))
        }
        return AMapPath(
            policy: policy,
            index: index,
            distance: Int(dbl(p["distance"])),
            duration: Int(dbl(p["duration"])),
            tolls: Int(dbl(p["tolls"])),
            restriction: Int(dbl(p["restriction"])),
            steps: steps,
            points: points
        )
    }
}

// MARK: - 道路归类（移植网页版 classifyRoad / analyzeRoute）

enum RoadClassifier {

    /// 四类归纳：高速 / 国道 / 省道 / 县乡（县道+乡镇+厂区+城市+其他）
    static func classify(_ name: String, tollDistance: Int) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.contains("高速") { return "highway" }
        if matches(n, #"^[Gg]\d{1,2}$"#) { return "highway" }
        if tollDistance > 0 { return "highway" }
        if matches(n, #"^[Gg]\d{3,4}$"#) || n.contains("国道") { return "national" }
        if matches(n, #"^[Ss]\d{2,4}$"#) || n.contains("省道") { return "provincial" }
        return "county"
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 按里程统计四类道路占比（百分比，总和 100）与主要道路名
    static func analyze(_ steps: [AMapStep]) -> (shares: [String: Int], roads: [String]) {
        var totals: [String: Int] = [:]
        var sum = 0
        var roads: [String] = []
        for step in steps {
            let d = max(1, step.distance)
            let cat = classify(step.road, tollDistance: step.tollDistance)
            totals[cat, default: 0] += d
            sum += d
            let road = step.road.trimmingCharacters(in: .whitespaces)
            if !road.isEmpty && !roads.contains(road) { roads.append(road) }
        }
        var shares: [String: Int] = [:]
        for (k, v) in totals { shares[k] = Int((Double(v) / Double(max(1, sum)) * 100).rounded()) }
        // 四类都给值，便于展示
        for k in ["highway", "national", "provincial", "county"] where shares[k] == nil { shares[k] = 0 }
        return (shares, roads)
    }
}
