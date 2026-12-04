import Foundation

/// Second pass only after the user presses Finish. Uses real returned paths; never invents roads.
enum SketchFinalOptimizer {
    typealias Match = SketchJunctionPlanner.Match
    typealias Fetch = (PlacePoint,PlacePoint,[PlacePoint],DrawTravel,Int) async throws -> [AMapPath]
    struct Result {
        var match: Match
        var changed: Bool
        var fetched: Bool
        var avoidedWarnings: Int = 0
        var remainingWarnings: Int = 0
        var endpointShift: [Int] = []
    }

    // Road names and navigation instructions are indicators, not measured road width or condition.
    static func difficulty(_ path:AMapPath, travel:DrawTravel) -> Double {
        var result=0.0
        var lastRoad=""
        if travel == .driving { result += Double(NearbyRoadRepair.warningCount(path))*20 }
        for step in path.steps {
            let road=step.road
            let action=step.instruction+" "+step.assistantAction
            let km=Double(max(0,step.distance))/1000
            if action.contains("掉头") || action.contains("调头") { result += 6 }
            if ["非铺装","砂石路","土路","施工便道","机耕路"].contains(where:{road.contains($0) || action.contains($0)}) {
                result += 5 + km*4
            } else if travel == .driving && ["弄堂","小巷","胡同","窄路","便道"].contains(where:{road.contains($0) || action.contains($0)}) {
                result += 2 + km*2
            }
            if travel == .driving && ["进入匝道","驶入匝道","驶出匝道","进入辅路","驶入辅路","连续变道"].contains(where:{action.contains($0)}) { result += 1.2 }
            if !road.isEmpty && !lastRoad.isEmpty && road != lastRoad { result += 0.25 }
            if !road.isEmpty { lastRoad=road }
        }
        return result
    }

    static func score(_ p:AMapPath,fee:Int,roads:Set<String>,congestion:Bool,travel:DrawTravel) -> Double {
        var policies:[Int]=travel == .driving ? [fee] : [10]
        if congestion && travel == .driving { policies.append(12) }
        return HybridPlanner.score(p,preferences:[:],baseline:0,policies:policies,roads:travel == .driving ? roads : Set(RoadStrategy.keys))
            + Double(p.distance)/1000*0.7 + difficulty(p,travel:travel)
    }

    static func eligible(_ p:AMapPath,travel:DrawTravel,fee:Int,roads:Set<String>) -> Bool {
        HybridPlanner.allowed(p,avoid:travel == .driving && !roads.contains("highway"),free:travel == .driving && fee == 1) && p.restriction == 0
    }

    /// Keep every drawn point in order, and do not move it materially farther from its original snap.
    static func preserves(_ match:Match,nodes:[PlacePoint],original:Match) -> Bool {
        guard nodes.count == match.stops.count, nodes.count == original.stops.count else { return false }
        for i in nodes.indices {
            let point=HybridPlanner.coordinate(nodes[i])
            let before=HybridPlanner.meters(point,HybridPlanner.coordinate(original.stops[i]))
            let after=HybridPlanner.meters(point,HybridPlanner.coordinate(match.stops[i]))
            if after > min(350,max(75,before+35)) { return false }
        }
        return true
    }

    static func optimize(nodes:[PlacePoint],original:Match,travel:DrawTravel,fee:Int,roads:Set<String>,congestion:Bool,
        repair: Bool = true,
        repairFetch: @escaping NearbyRoadRepair.Fetch = { a,b,v,p,polygon in try await AMapService.driving(origin:a,destination:b,waypoints:v,policy:p,avoidPolygons:polygon) },
        fetch:@escaping Fetch = { a,b,v,t,p in
            if t == .driving { return try await AMapService.driving(origin:a,destination:b,waypoints:v,policy:p) }
            return try await AMapService.segmentCandidates(from:a,to:b,travel:t)
        }) async throws -> Result {
        guard nodes.count >= 2,nodes.count == original.stops.count else { throw AppError("手绘节点不完整") }
        let avoid=travel == .driving && !roads.contains("highway")
        let free=travel == .driving && fee == 1
        var ids = travel == .driving ? Array(RoutePolicy.requests(fee,avoid:avoid,free:free).prefix(3)) : [10]
        if congestion && travel == .driving {
            let id=avoid ? (free ? 18 : 15) : (free ? 17 : 12)
            if !ids.contains(id) { ids.append(id) }
        }
        // Eight intermediate controls per request; preserve ordered nodes across overlapping windows.
        let corrected = NearbyRoadRepair.correctedEndpoints(nodes:nodes,matched:original)
        let capacity=travel == .driving ? 10 : 2
        var beam:[Match]=[]
        var start=0
        var fetched=false
        while start<nodes.count-1 {
            try Task.checkCancellation()
            let end=min(nodes.count-1,start+capacity-1)
            let window=Array(nodes[start...end])
            let requestWindow=Array(corrected[start...end])
            let prefixes:[Match?]=start==0 ? [nil] : beam.map{Optional($0)}
            var next:[Match]=[]
            for prefix in prefixes {
                var from=requestWindow[0]
                if let last=prefix?.path.points.last { from.lng=last[0]; from.lat=last[1] }
                let to=requestWindow[requestWindow.count-1], vias=Array(requestWindow.dropFirst().dropLast())
                let paths=await withTaskGroup(of:[AMapPath].self) { group in
                    for id in ids { group.addTask { (try? await fetch(from,to,vias,travel,id)) ?? [] } }
                    var out:[AMapPath]=[]
                    for await result in group { out += result }
                    return out
                }
                for p in paths {
                    guard eligible(p,travel:travel,fee:fee,roads:roads),
                          let stops=SketchJunctionPlanner.snap(window,to:p) else { continue }
                    if let prefix=prefix {
                        guard let joined=SketchJunctionPlanner.join(prefix.path,p) else { continue }
                        next.append(Match(path:joined,stops:Array(prefix.stops.dropLast())+stops))
                    } else { next.append(Match(path:p,stops:stops)) }
                }
            }
            // Keep a small beam, never silently use a disconnected candidate.
            next.sort { score($0.path,fee:fee,roads:roads,congestion:congestion,travel:travel) < score($1.path,fee:fee,roads:roads,congestion:congestion,travel:travel) }
            beam=[]
            for candidate in next where !beam.contains(where:{HybridPlanner.sameRoute($0.path,candidate.path)}) {
                beam.append(candidate)
                if beam.count==3 { break }
            }
            if beam.isEmpty { break }
            start=end
        }
        try Task.checkCancellation()
        var pool:[Match]=[]
        if start==nodes.count-1 {
            pool=beam.filter { preserves($0,nodes:nodes,original:original) }
            fetched = !pool.isEmpty
        }
        let originalOK=eligible(original.path,travel:travel,fee:fee,roads:roads)
        if originalOK { pool.append(original) }
        guard !pool.isEmpty else { throw AppError("未找到满足收费、道路及手绘节点约束的路线") }
        let shortest=pool.map{$0.path.distance}.min() ?? 0
        let filtered=pool.filter { Double($0.path.distance)<Double(shortest)*1.5 }
        // Prefer the original over a longer/difficult replacement unless the original itself is excessive.
        let originalInRange=originalOK && Double(original.path.distance)<Double(shortest)*1.5
        let acceptable=filtered.filter { m in
            if !originalInRange { return true }
            let cap=Double(original.path.distance)*1.05
            return Double(m.path.distance)<=cap
        }
        guard let best=acceptable.min(by:{ score($0.path,fee:fee,roads:roads,congestion:congestion,travel:travel)<score($1.path,fee:fee,roads:roads,congestion:congestion,travel:travel) }) else {
            throw AppError("无符合距离上限的连续路线")
        }
        var final=best
        if repair && travel == .driving && NearbyRoadRepair.warningCount(best.path)>0 {
            final=try await NearbyRoadRepair.repair(match:best,nodes:nodes,original:original,fee:fee,roads:roads,congestion:congestion,minimumDistance:shortest,fetch:repairFetch)
        }
        let before=NearbyRoadRepair.warningCount(original.path)
        let after=NearbyRoadRepair.warningCount(final.path)
        let shifts=[0,nodes.count-1].map { Int(HybridPlanner.meters(HybridPlanner.coordinate(nodes[$0]),HybridPlanner.coordinate(final.stops[$0])).rounded()) }
        return Result(match:final,changed:final.path.points != original.path.points,fetched:fetched,avoidedWarnings:max(0,before-after),remainingWarnings:after,endpointShift:shifts)
    }
}
