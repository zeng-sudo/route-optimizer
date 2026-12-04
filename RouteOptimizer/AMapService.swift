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
        var items: [URLQueryItem]
        if !RuntimeCredentials.value("amapWebServiceKey").isEmpty {
            items = [URLQueryItem(name:"key",value:RuntimeCredentials.value("amapWebServiceKey"))]
        } else {
            guard !AMapConfig.jsKey.isEmpty, !AMapConfig.securityJsCode.isEmpty else { throw AppError("未配置高德 Web 服务 Key") }
            // 旧版兼容模式；推荐使用官方 Web 服务 Key。
            items = [URLQueryItem(name:"platform",value:"JS"),URLQueryItem(name:"s",value:"rsv3"),URLQueryItem(name:"key",value:AMapConfig.jsKey),URLQueryItem(name:"jscode",value:AMapConfig.securityJsCode)]
        }
        for (k, v) in params { items.append(URLQueryItem(name: k, value: v)) }

        guard var comp = URLComponents(string: "https://restapi.amap.com" + path) else {
            throw AppError("高德接口地址无效")
        }
        comp.queryItems = items
        guard let url = comp.url else { throw AppError("高德接口地址无效") }

        let (data, resp) = try await session.routeData(for: URLRequest(url: url))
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
        let coords = kw.split(separator:",").compactMap{ Double($0.trimmingCharacters(in:.whitespaces)) }
        if coords.count == 2, abs(coords[0]) <= 180, abs(coords[1]) <= 90 {
            return PlacePoint(name:kw,lng:coords[0],lat:coords[1])
        }
        var errors: [String] = []
        // 行政区和门牌地址优先地理编码，其他关键词优先 POI。
        let addressLike = ["省","市","区","县","镇","号"].contains { kw.hasSuffix($0) }
        if addressLike {
            do { if let first = try await geocode(kw).first { return first } } catch { errors.append(error.localizedDescription) }
        }
        do {
            let list = try await searchPOI(kw)
            let exact = list.filter { $0.name == kw }
            let candidates = exact.isEmpty ? list : exact
            if let first = candidates.first {
                // 同名 POI 跨城市或相隔很远时，不静默挑一个地点。
                if !exact.isEmpty && exact.dropFirst().contains(where: { HybridPlanner.meters([first.lng,first.lat],[$0.lng,$0.lat]) > 20000 }) {
                    throw AppError("「\(kw)」存在多个同名地点，请补充城市/区县或输入经纬度")
                }
                return first
            }
        } catch let e as AppError where e.message.contains("同名地点") { throw e }
        catch { errors.append(error.localizedDescription) }
        do { if let first = try await geocode(kw).first { return first } } catch { errors.append(error.localizedDescription) }
        throw AppError("找不到「\(kw)」" + (errors.first.map { "：\($0)" } ?? "，请补充城市或详细地址"))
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
                district: [str(poi["pname"]),str(poi["cityname"]),str(poi["adname"]),str(poi["address"])].filter{!$0.isEmpty}.joined(separator:" "),
                poiID: str(poi["id"])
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

    /// v3 策略：10 默认 / 12 避堵 / 13 不走高速 / 14 避收费 / 15 不走高速+避堵 / 16 不走高速+避收费 / 19 高速优先
    static func driving(origin: PlacePoint, destination: PlacePoint,
                        waypoints: [PlacePoint], policy: Int, avoidPolygons: String = "") async throws -> [AMapPath] {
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
        if !avoidPolygons.isEmpty { params["avoidpolygons"] = avoidPolygons }
        let obj = try await request("/v3/direction/driving", params)
        let route = obj["route"] as? [String: Any] ?? [:]
        let paths = route["paths"] as? [[String: Any]] ?? []
        return paths.enumerated().map { parsePath($1, policy: policy, index: $0) }
    }

    // MARK: 分段算路（手绘路线）

    /// 手绘路线：相邻两个节点之间按出行方式沿道路连接（取第一条路线）。
    /// 驾车 → v3 driving；步行 → v3 walking；骑行 → v4 bicycling。
    static func segment(from a: PlacePoint, to b: PlacePoint, travel: DrawTravel) async throws -> AMapPath {
        guard let first = try await segmentCandidates(from:a,to:b,travel:travel).first else { throw AppError("未找到可行路线") }
        return first
    }

    static func segmentCandidates(from a: PlacePoint, to b: PlacePoint, travel: DrawTravel) async throws -> [AMapPath] {
        switch travel {
        case .driving:
            let paths = try await driving(origin: a, destination: b, waypoints: [], policy: 10)
            return paths
        case .walking:
            let obj = try await request("/v3/direction/walking", [
                "origin": fmt(a), "destination": fmt(b), "output": "JSON"
            ])
            let paths = (obj["route"] as? [String: Any])?["paths"] as? [[String: Any]] ?? []
            return paths.enumerated().map { parsePath($1,policy:10,index:$0) }
        case .cycling:
            let obj = try await request("/v4/direction/bicycling", [
                "origin": fmt(a), "destination": fmt(b)
            ], v4: true)
            let paths = (obj["data"] as? [String: Any])?["paths"] as? [[String: Any]] ?? []
            return paths.enumerated().map { parsePath($1,policy:10,index:$0) }
        }
    }

    private static func fmt(_ p: PlacePoint) -> String {
        String(format: "%.6f,%.6f", p.lng, p.lat)
    }

    /// Preserve explicit warnings when returned; do not assume App-only alerts are in the REST response.
    static func warningText(_ value: Any?) -> String {
        if let s=value as? String { return s }
        if let list=value as? [Any] { return list.map { warningText($0) }.joined(separator:" ") }
        if let dict=value as? [String:Any] { return dict.keys.sorted().map { warningText(dict[$0]) }.joined(separator:" ") }
        return ""
    }
    static func roadWarnings(_ obj:[String:Any]) -> String {
        ["warning","warnings","risk","risks","road_warning","road_warnings","road_status","road_type","roadtype","navi","navigation","action","assistant_action","instruction","description","tips"].map { warningText(obj[$0]) }.filter{!$0.isEmpty}.joined(separator:" ")
    }
    static func parsePath(_ p: [String: Any], policy: Int, index: Int) -> AMapPath {
        var steps: [AMapStep] = []
        var points: [[Double]] = []
        for s in p["steps"] as? [[String: Any]] ?? [] {
            var stepPoints: [[Double]] = []
            for pair in str(s["polyline"]).split(separator: ";") {
                let xy = pair.split(separator: ",").compactMap { Double($0) }
                guard xy.count == 2, xy[0].isFinite, xy[1].isFinite, abs(xy[0]) <= 180, abs(xy[1]) <= 90 else { continue }
                let pt = [(xy[0] * 100000).rounded() / 100000, (xy[1] * 100000).rounded() / 100000]
                if stepPoints.last != pt { stepPoints.append(pt) }
                if points.last != pt { points.append(pt) }
            }
            steps.append(AMapStep(
                instruction: str(s["instruction"]),
                road: str(s["road"]),
                distance: Int(dbl(s["distance"])),
                duration: Int(dbl(s["duration"])),
                tolls: Int(ceil(max(0,dbl(s["tolls"])))),
                tollDistance: Int(dbl(s["toll_distance"])),
                points: stepPoints,
                congestedDistance: (s["tmcs"] as? [[String:Any]]).map { $0.filter { ["拥堵","严重拥堵"].contains(str($0["status"])) }.reduce(0) { $0 + Int(dbl($1["distance"])) } },
                assistantAction: str(s["assistant_action"]),
                roadWarning: roadWarnings(s)
            ))
        }
        return AMapPath(
            policy: policy,
            index: index,
            distance: Int(dbl(p["distance"])),
            duration: Int(dbl(p["duration"])),
            tolls: Int(ceil(max(0,dbl(p["tolls"])))),
            restriction: Int(dbl(p["restriction"])),
            steps: steps,
            points: points,
            tollReported: Double(str(p["tolls"])).map { $0.isFinite && $0 >= 0 } ?? false,
            routeWarning: roadWarnings(p)
        )
    }
}

// MARK: - 道路归类（移植网页版 classifyRoad / analyzeRoute）

enum RoadClassifier {

    /// 四类归纳：高速 / 国道 / 省道 / 县乡（县道+乡镇+厂区+城市+其他）
    static func classify(_ name: String, tollDistance: Int) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return "unknown" }
        if n.contains("高速") && !n.contains("高速辅路") { return "highway" }
        if matches(n, #"(^|[^A-Za-z0-9])G(\d{1,2}|\d{4})([^0-9]|$)"#) { return "highway" }
        if matches(n, #"(^|[^A-Za-z0-9])G\d{3}([^0-9]|$)"#) || n.contains("国道") { return "national" }
        if matches(n, #"(^|[^A-Za-z0-9])S\d{3}([^0-9]|$)"#) || n.contains("省道") { return "provincial" }
        if matches(n, #"(^|[^A-Za-z0-9])[XY]\d{2,4}([^0-9]|$)"#) || n.contains("县道") || n.contains("乡道") { return "county" }
        // 收费桥隧不是高速，未命名路段不能据此判定。
        if matches(n, #"^S(\d{1,2}|\d{4})([^0-9]|$)"#) { return "highway" }
        return "other"
    }

    static func classifyStep(_ step: AMapStep) -> String {
        let category = classify(step.road, tollDistance: step.tollDistance)
        let action = step.assistantAction + " " + step.instruction
        if category == "highway" || ["进入高速","驶入高速","上高速","进入高速公路"].contains(where: { action.contains($0) }) { return "highway" }
        return category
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
            let d = max(0, step.distance)
            let cat = classifyStep(step)
            totals[cat, default: 0] += d
            sum += d
            let road = step.road.trimmingCharacters(in: .whitespaces)
            if !road.isEmpty && !roads.contains(road) { roads.append(road) }
        }
        var shares: [String: Int] = [:]
        if sum > 0 {
            let keys = totals.keys.sorted()
            for k in keys { shares[k] = totals[k, default: 0] * 100 / sum }
            let ranked = keys.sorted { (totals[$0, default: 0] * 100 % sum) > (totals[$1, default: 0] * 100 % sum) }
            let remaining = 100 - shares.values.reduce(0,+)
            for k in ranked.prefix(remaining) { shares[k, default: 0] += 1 }
        }
        // 四类都给值，便于展示
        for k in ["highway", "national", "provincial", "county", "other", "unknown"] where shares[k] == nil { shares[k] = 0 }
        return (shares, roads)
    }
}
