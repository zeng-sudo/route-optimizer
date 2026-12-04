import Foundation

/// 有限候选走廊搜索：高德提供可行路段，本应用组合、约束和排序。
/// 不等价于持有完整路网的全局最短路算法。
enum HybridPlanner {
    static func meters(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count >= 2, b.count >= 2 else { return .infinity }
        let r = Double.pi / 180
        let x = (b[0] - a[0]) * r * cos((a[1] + b[1]) * r / 2)
        let y = (b[1] - a[1]) * r
        return 6_371_000 * hypot(x, y)
    }

    static func coordinate(_ p: PlacePoint) -> [Double] { [p.lng, p.lat] }

    // 按距离而非折线点数量采样，避免密集城市路段权重失真。
    static func samples(_ points: [[Double]], count: Int) -> [[Double]] {
        guard points.count > 1, count > 0 else { return [] }
        var distances = [0.0]
        for i in 1..<points.count { distances.append(distances[i-1] + meters(points[i-1], points[i])) }
        guard let total = distances.last, total.isFinite, total > 0 else { return [] }
        var result: [[Double]] = []
        var j = 1
        for k in 1...count {
            let target = total * Double(k) / Double(count + 1)
            while j < distances.count - 1 && distances[j] < target { j += 1 }
            // 选真实路线上已有坐标，不用地名中心点
            let i = abs(distances[j] - target) < abs(distances[j-1] - target) ? j : j-1
            if i > 0 && i < points.count - 1 && result.last != points[i] { result.append(points[i]) }
        }
        return result
    }

    static func sameRoute(_ a: AMapPath, _ b: AMapPath) -> Bool {
        if a.points == b.points { return true }
        guard abs(a.distance - b.distance) <= max(100, min(a.distance,b.distance)/100) else { return false }
        let x = samples(a.points, count: 32), y = samples(b.points, count: 32)
        guard x.count == y.count, x.count >= 4 else { return false }
        return zip(x,y).allSatisfy { meters($0.0,$0.1) < 100 }
    }

    /// Apply only after hard constraints and ordered waypoint checks. Equality is excluded.
    static func distanceFilter(_ paths: [AMapPath]) -> [AMapPath] {
        let valid = paths.filter { $0.distance > 0 }
        guard let shortest = valid.map({$0.distance}).min() else { return [] }
        return valid.filter { Double($0.distance) < 1.5 * Double(shortest) }
    }

    static func roadMeters(_ path: AMapPath) -> [String: Int] {
        var result: [String: Int] = [:]
        for step in path.steps where step.distance > 0 {
            result[RoadClassifier.classifyStep(step), default: 0] += step.distance
        }
        return result
    }

    static func allowed(_ path: AMapPath, avoid: Bool, free: Bool = false) -> Bool {
        guard path.points.count >= 2, path.distance > 0, path.duration > 0, !path.steps.isEmpty else { return false }
        if free && (!path.tollReported || path.tolls > 0 || path.steps.contains { $0.tolls > 0 || $0.tollDistance > 0 }) { return false }
        if avoid && ((roadMeters(path)["highway"] ?? 0) > 0 || path.steps.contains { RoadClassifier.classifyStep($0) == "highway" }) { return false }
        return true
    }

    /// 目标函数单位为分钟：耗时 + 里程/收费/道路偏好惩罚。无用户偏好时不虚构道路配比。
    static func score(_ path: AMapPath, preferences: [String: Int], baseline: Int, policies: [Int], roads selectedRoads: Set<String> = Set(RoadStrategy.keys)) -> Double {
        let km = Double(path.distance) / 1000
        let roads = roadMeters(path)
        let total = Double(max(1, roads.values.reduce(0,+)))
        let highway = Double(roads["highway"] ?? 0) / 1000
        let costWeight = policies.contains(14) || policies.contains(16) || policies.contains(1) ? 3.0 : 0.35
        var score = Double(path.duration) / 60 + km * 0.30 + Double(path.tolls) * costWeight
        if policies.contains(19) { score += (km - highway) * 0.9; score -= min(highway * 0.3, km * 0.3) }
        if policies.contains(12) {
            let known = path.steps.compactMap { $0.congestedDistance }
            if !known.isEmpty { score += Double(known.reduce(0,+)) / 1000 * 3 }
            else if ![12,15,17,18,20].contains(path.policy) { score += 8 }
        }
        if policies.contains(13) || policies.contains(15) { score += highway * 0.6 }
        if !preferences.isEmpty {
            let sum = Double(max(1, preferences.values.reduce(0,+)))
            let error = preferences.reduce(0.0) { $0 + abs(Double(roads[$1.key] ?? 0)/total - Double($1.value)/sum) }
            score += km * 0.8 * error
        }
        if baseline > 0 { score += max(0, Double(path.distance) / Double(baseline) - 1.15) * km * 2 }
        if path.restriction != 0 { score += 10000 }
        return score + path.segmentPreferencePenalty + RoadStrategy.penalty(roads,selected:selectedRoads)
    }

    static func combine(_ a: AMapPath, _ b: AMapPath) -> AMapPath? {
        guard let end = a.points.last, let start = b.points.first, meters(end,start) <= 80 else { return nil }
        var out = a
        out.policy = 99
        out.distance += b.distance; out.duration += b.duration; out.tolls += b.tolls
        out.tollReported = a.tollReported && b.tollReported
        out.routeWarning = [a.routeWarning,b.routeWarning].filter{!$0.isEmpty}.joined(separator:" ")
        out.restriction = max(a.restriction,b.restriction)
        out.segmentPreferencePenalty += b.segmentPreferencePenalty
        out.steps += b.steps
        out.points += end == start ? Array(b.points.dropFirst()) : b.points
        return out
    }

    /// 检查实际折线按顺序到达必经点附近，不仅信任接口标签。
    static func visits(_ path: AMapPath, stops: [PlacePoint], tolerance: Double = 350) -> Bool {
        guard let first = path.points.first, let last = path.points.last, let a = stops.first, let b = stops.last,
              meters(first,coordinate(a)) <= tolerance, meters(last,coordinate(b)) <= tolerance else { return false }
        var cursor = 0
        for stop in stops.dropFirst().dropLast() {
            guard let i = path.points.indices.dropFirst(cursor).first(where:{meters(path.points[$0],coordinate(stop)) <= tolerance}) else { return false }
            cursor = i
        }
        return true
    }

    static func anchors(_ path: AMapPath, mandatory: [PlacePoint]) -> [PlacePoint] {
        // 必经点不能删除；按其在路线上的最近位置排序，其他位置使用实测折线点。
        let pts = path.points
        guard pts.count > 2 else { return mandatory }
        func nearest(_ p: [Double]) -> Int {
            pts.indices.min { meters(pts[$0],p) < meters(pts[$1],p) } ?? 0
        }
        // 必经点严格保持用户输入顺序；异常回环不生成可能乱序的额外锚点。
        let required = mandatory.map { (nearest(coordinate($0)), $0) }
        if zip(required,required.dropFirst()).contains(where: { $0.0.0 > $0.1.0 }) { return mandatory }
        var tagged = required
        let budget = max(0, 8 - mandatory.count)
        var candidates: [(Int, PlacePoint)] = []
        // 优先取各主要道路转换处的路段内部坐标，再补均匀采样。
        var previous = ""
        for step in path.steps where step.distance >= 1500 {
            let kind = RoadClassifier.classifyStep(step)
            if kind != previous, step.points.count >= 3, kind != "unknown" {
                let p = step.points[step.points.count/2]
                candidates.append((nearest(p), PlacePoint(name: step.road.isEmpty ? "路线控制点" : step.road, lng:p[0], lat:p[1])))
            }
            previous = kind
        }
        for p in samples(pts,count: budget) {
            candidates.append((nearest(p),PlacePoint(name:"路线控制点",lng:p[0],lat:p[1])))
        }
        for (i,p) in candidates where tagged.count < mandatory.count + budget {
            guard i > 0, i < pts.count-1, meters(pts[0],coordinate(p)) > 1000, meters(pts[pts.count-1],coordinate(p)) > 1000,
                  !tagged.contains(where: { meters(coordinate($0.1),coordinate(p)) < 2000 }) else { continue }
            tagged.append((i,p))
        }
        return tagged.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    /// Prefer a point on this route that is geographically far from each competing route.
    /// Points are taken from real route geometry, never fabricated.
    static func distinctAnchors(_ path: AMapPath, mandatory: [PlacePoint], alternatives: [AMapPath]) -> [PlacePoint] {
        let pts = path.points
        guard pts.count > 2, mandatory.count < 8 else { return mandatory }
        func nearest(_ point: [Double]) -> Int {
            pts.indices.min { meters(pts[$0],point) < meters(pts[$1],point) } ?? 0
        }
        var tagged = mandatory.map { (nearest(coordinate($0)),$0) }
        if zip(tagged,tagged.dropFirst()).contains(where: { $0.0.0 > $0.1.0 }) { return mandatory }
        let pool = samples(pts,count:96)
        func add(_ point: [Double]) {
            guard tagged.count < 8, let first=pts.first, let last=pts.last,
                  meters(first,point)>80, meters(last,point)>80,
                  !tagged.contains(where:{ meters(coordinate($0.1),point)<120 }) else { return }
            tagged.append((nearest(point),PlacePoint(name:"路线控制点",lng:point[0],lat:point[1])))
        }
        for alt in alternatives.prefix(11) {
            let other = alt.points
            guard other.count >= 2 else { continue }
            // Distance to actual polyline segments, not only sparsely sampled vertices.
            func separation(_ point: [Double]) -> Double {
                var best = Double.infinity
                let scale = cos(point[1] * Double.pi / 180)
                for (a,b) in zip(other,other.dropFirst()) where a.count >= 2 && b.count >= 2 {
                    let x = (a[0]-point[0])*scale, y = a[1]-point[1]
                    let dx = (b[0]-a[0])*scale, dy = b[1]-a[1]
                    let norm = dx*dx+dy*dy
                    let t = norm > 0 ? max(0,min(1,-(x*dx+y*dy)/norm)) : 0
                    best = min(best,hypot(x+t*dx,y+t*dy)*111195)
                }
                return best
            }
            if tagged.contains(where:{ separation(coordinate($0.1)) > 60 }) { continue }
            let eligible = pool.filter { point in
                meters(pts[0],point)>80 && meters(pts[pts.count-1],point)>80 &&
                !tagged.contains(where:{meters(coordinate($0.1),point)<120})
            }
            if let best = eligible.map({($0,separation($0))}).max(by:{$0.1<$1.1}), best.1 > 30 { add(best.0) }
        }
        for anchor in anchors(path,mandatory:mandatory) where !mandatory.contains(anchor) { add(coordinate(anchor)) }
        for point in samples(pts,count:8) { add(point) }
        return tagged.sorted{$0.0<$1.0}.map{$0.1}
    }

    /// 每段同时查询多个策略，保留有限 beam，真实路段拼接失败即丢弃。
    static func search(stops: [PlacePoint], segmentPolicies: [[Int]], segmentKinds: [String] = [], preferences: [String:Int], avoid: Bool, baseline: Int, rankingPolicies: [Int], free: Bool = false, roads: Set<String> = Set(RoadStrategy.keys), fetch: @escaping (PlacePoint,PlacePoint,Int) async throws -> [AMapPath] = { a,b,p in try await AMapService.driving(origin:a,destination:b,waypoints:[],policy:p) }) async throws -> [AMapPath] {
        guard stops.count >= 2, segmentPolicies.count == stops.count-1 else { return [] }
        var beam: [AMapPath] = []
        for i in 0..<(stops.count-1) {
            try Task.checkCancellation()
            let a = stops[i], b = stops[i+1], ids = segmentPolicies[i]
            let paths = await withTaskGroup(of: [AMapPath].self) { group in
                for p in ids { group.addTask { (try? await fetch(a,b,p)) ?? [] } }
                var out: [AMapPath] = []
                for await part in group { out += part }
                return out
            }
            let valid = paths.filter { p in
                guard allowed(p,avoid:avoid || Set(ids).isSubset(of: [13,15,16,18]),free:free), let first = p.points.first, let last = p.points.last else { return false }
                if ids == [19] && (roadMeters(p)["highway"] ?? 0) == 0 { return false }
                return meters(first,coordinate(a)) <= 350 && meters(last,coordinate(b)) <= 350
            }
            let kind = segmentKinds.indices.contains(i) ? segmentKinds[i] : "any"
            // 这是明确的分段道路偏好：用实际道路类别筛选和排序，不虚构路网。
            let desired = ["national","provincial","county","highway"].contains(kind)
            let ranked = valid.filter { !desired || (roadMeters($0)[kind] ?? 0) > 0 }.map { p -> AMapPath in
                var out = p
                if desired {
                    let counts = roadMeters(p)
                    let fraction = Double(counts[kind] ?? 0) / Double(max(1,counts.values.reduce(0,+)))
                    out.segmentPreferencePenalty = Double(p.distance)/1000 * (1-fraction) * 1.6
                }
                return out
            }
            let merged = i == 0 ? ranked : beam.flatMap { x in ranked.compactMap { combine(x,$0) } }
            var next: [AMapPath] = []
            for p in merged.sorted(by: { score($0,preferences:preferences,baseline:0,policies:rankingPolicies,roads:roads) < score($1,preferences:preferences,baseline:0,policies:rankingPolicies,roads:roads) }) {
                if !next.contains(where: { sameRoute($0,p) }) { next.append(p) }
                if next.count == 6 { break }
            }
            beam = next
            if beam.isEmpty { return [] }
        }
        return beam.enumerated().map { i,p in var x = p; x.policy = 99; x.index = i; return x }
    }
}
