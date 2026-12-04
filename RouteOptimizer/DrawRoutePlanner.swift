import Foundation

/// Joint route matching. Never invent a connector or publish a disconnected polyline.
enum DrawRoutePlanner {
    struct Result {
        var path: AMapPath
        var stops: [PlacePoint]
    }
    typealias Fetch = (PlacePoint,PlacePoint,[PlacePoint],DrawTravel,Int) async throws -> [AMapPath]

    private static func distance(_ point: [Double], to a: [Double], _ b: [Double]) -> (Double,[Double],Double) {
        let scale = cos(point[1] * Double.pi / 180)
        let x = (a[0]-point[0])*scale, y = a[1]-point[1]
        let dx = (b[0]-a[0])*scale, dy = b[1]-a[1]
        let norm = dx*dx+dy*dy
        let t = norm > 0 ? max(0,min(1,-(x*dx+y*dy)/norm)) : 0
        return (hypot(x+t*dx,y+t*dy)*111195,[a[0]+t*(b[0]-a[0]),a[1]+t*(b[1]-a[1])],t)
    }

    /// Snap nodes to ordered positions on the actual path; preserve every user node.
    static func matchedStops(_ path: AMapPath, nodes: [PlacePoint], tolerance: Double = 150) -> [PlacePoint]? {
        let pts = path.points
        guard nodes.count >= 2, pts.count >= 2, pts.allSatisfy({$0.count >= 2}),
              HybridPlanner.meters(pts[0],HybridPlanner.coordinate(nodes[0])) <= tolerance,
              HybridPlanner.meters(pts[pts.count-1],HybridPlanner.coordinate(nodes[nodes.count-1])) <= tolerance else { return nil }
        var stops = nodes
        stops[0].lng = pts[0][0]; stops[0].lat = pts[0][1]
        var cursor = 0.0
        for i in nodes.indices.dropFirst().dropLast() {
            var best = Double.infinity, bestIndex = cursor
            var bestPoint: [Double]?
            let point = HybridPlanner.coordinate(nodes[i])
            for j in Int(cursor)..<(pts.count-1) {
                let (d,p,t) = distance(point,to:pts[j],pts[j+1])
                let pos = Double(j)+t
                guard pos >= cursor else { continue }
                if d < best { best=d; bestPoint=p; bestIndex=pos }
                if best < 3 { break }
            }
            guard best <= tolerance, let p=bestPoint else { return nil }
            cursor=bestIndex; stops[i].lng=p[0]; stops[i].lat=p[1]
        }
        stops[stops.count-1].lng=pts[pts.count-1][0]; stops[stops.count-1].lat=pts[pts.count-1][1]
        return stops
    }

    /// Penalize reversal at a join (not ordinary legal turns); distance sampled away from noisy end vertices.
    static func reversal(_ a: AMapPath, _ b: AMapPath) -> Double {
        guard let end=a.points.last, let start=b.points.first,
              let before=a.points.reversed().first(where:{HybridPlanner.meters($0,end)>=15}),
              let after=b.points.first(where:{HybridPlanner.meters(start,$0)>=15}) else { return 0 }
        let scale=cos(end[1]*Double.pi/180)
        let x=(end[0]-before[0])*scale, y=end[1]-before[1]
        let u=(after[0]-start[0])*scale, v=after[1]-start[1]
        let denom=hypot(x,y)*hypot(u,v)
        guard denom>0 else { return 0 }
        return max(0,-(x*u+y*v)/denom-0.5)*2
    }

    static func join(_ a: AMapPath,_ b: AMapPath) -> AMapPath? {
        guard let end=a.points.last, let start=b.points.first, HybridPlanner.meters(end,start)<=8,
              let merged=HybridPlanner.combine(a,b) else { return nil }
        var result=merged
        result.segmentPreferencePenalty += reversal(a,b)*12
        return result
    }

    static func score(_ p: AMapPath,nodes:[PlacePoint],fee:Int,roads:Set<String>,congestion:Bool) -> Double {
        var policies:[Int]=[fee]
        if congestion { policies.append(12) }
        let sketchLength=zip(nodes,nodes.dropFirst()).reduce(0.0) { $0+HybridPlanner.meters(HybridPlanner.coordinate($1.0),HybridPlanner.coordinate($1.1)) }
        let uturns=p.steps.filter { ($0.instruction+$0.assistantAction).contains("掉头") || ($0.instruction+$0.assistantAction).contains("调头") }.count
        let samples=HybridPlanner.samples(p.points,count:48)
        var deviation=0.0
        for point in samples {
            let d=zip(nodes,nodes.dropFirst()).map { distance(point,to:HybridPlanner.coordinate($0.0),HybridPlanner.coordinate($0.1)).0 }.min() ?? 0
            deviation += d
        }
        let meanDeviation=deviation/Double(max(1,samples.count))
        return HybridPlanner.score(p,preferences:[:],baseline:0,policies:policies,roads:roads)
            + max(0,Double(p.distance)-sketchLength)/1000*0.8 + Double(uturns)*5 + meanDeviation/1000*4
    }

    static func plan(nodes:[PlacePoint],travel:DrawTravel,fee:Int,roads:Set<String>,congestion:Bool,
        fetch: @escaping Fetch = { a,b,v,t,p in
            if t == .driving { return try await AMapService.driving(origin:a,destination:b,waypoints:v,policy:p) }
            return try await AMapService.segmentCandidates(from:a,to:b,travel:t)
        }) async throws -> Result {
        guard nodes.count>=2 else { throw AppError("至少两个节点") }
        let avoid=travel == .driving && !roads.contains("highway")
        let free=travel == .driving && fee==1
        let policies = travel == .driving ? Array(RoutePolicy.requests(fee,avoid:avoid,free:free).prefix(3)) : [10]
        let capacity = travel == .driving ? 18 : 2
        var beam:[AMapPath]=[]
        var index=0
        while index<nodes.count-1 {
            try Task.checkCancellation()
            let end=min(nodes.count-1,index+capacity-1)
            let window=Array(nodes[index...end])
            let predecessors:[AMapPath?] = beam.isEmpty ? [nil] : beam.map{Optional($0)}
            var next:[AMapPath]=[]
            var failure:String?
            for prefix in predecessors {
                try Task.checkCancellation()
                var start=window[0]
                if let last=prefix?.points.last { start.lng=last[0]; start.lat=last[1] }
                let vias=Array(window.dropFirst().dropLast())
                let fetched=await withTaskGroup(of:([AMapPath],String?).self) { group in
                    for id in policies {
                        group.addTask {
                            do { return (try await fetch(start,window[window.count-1],vias,travel,id),nil) }
                            catch { return ([],error.localizedDescription) }
                        }
                    }
                    var paths:[AMapPath]=[]; var error:String?
                    for await item in group { paths += item.0; if error==nil { error=item.1 } }
                    return (paths,error)
                }
                failure=failure ?? fetched.1
                for p in fetched.0 {
                    guard HybridPlanner.allowed(p,avoid:avoid,free:free), p.restriction==0,
                          matchedStops(p,nodes:window) != nil else { continue }
                    if let prefix=prefix {
                        if let joined=join(prefix,p) { next.append(joined) }
                    } else { next.append(p) }
                }
            }
            let prefixNodes=Array(nodes[0...end])
            next.sort { score($0,nodes:prefixNodes,fee:fee,roads:roads,congestion:congestion) < score($1,nodes:prefixNodes,fee:fee,roads:roads,congestion:congestion) }
            beam=[]
            for candidate in next where !beam.contains(where:{HybridPlanner.sameRoute($0,candidate)}) {
                beam.append(candidate)
                if beam.count>=3 { break }
            }
            guard !beam.isEmpty else { throw AppError(failure ?? "第 \(index+1)–\(end+1) 个节点之间无法连续衔接或不满足策略") }
            index=end
        }
        for path in beam {
            if let stops=matchedStops(path,nodes:nodes) { return Result(path:path,stops:stops) }
        }
        throw AppError("无法按绘制顺序匹配全部节点")
    }
}
