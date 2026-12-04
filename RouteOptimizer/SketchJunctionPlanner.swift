import Foundation

/// Incremental sketch matching: retain the earlier prefix, reconsider only the last two legs.
enum SketchJunctionPlanner {
    struct Match {
        var path: AMapPath
        var stops: [PlacePoint]
    }
    typealias Fetch = (PlacePoint,PlacePoint,[PlacePoint],DrawTravel) async throws -> [AMapPath]

    private static func projection(_ p:[Double], _ a:[Double], _ b:[Double]) -> (Double,[Double],Double) {
        let scale=cos(p[1]*Double.pi/180)
        let x=(a[0]-p[0])*scale, y=a[1]-p[1]
        let dx=(b[0]-a[0])*scale, dy=b[1]-a[1]
        let norm=dx*dx+dy*dy
        let t=norm>0 ? max(0,min(1,-(x*dx+y*dy)/norm)) : 0
        return (hypot(x+t*dx,y+t*dy)*111195,[a[0]+t*(b[0]-a[0]),a[1]+t*(b[1]-a[1])],t)
    }

    static func snap(_ nodes:[PlacePoint],to path:AMapPath,tolerance:Double=350) -> [PlacePoint]? {
        let pts=path.points
        guard nodes.count>=2,pts.count>=2,pts.allSatisfy({$0.count>=2}),
              HybridPlanner.meters(pts[0],HybridPlanner.coordinate(nodes[0]))<=tolerance,
              HybridPlanner.meters(pts[pts.count-1],HybridPlanner.coordinate(nodes[nodes.count-1]))<=tolerance else { return nil }
        var stops=nodes
        stops[0].lng=pts[0][0]; stops[0].lat=pts[0][1]
        var cursor=0.0
        for i in nodes.indices.dropFirst().dropLast() {
            let point=HybridPlanner.coordinate(nodes[i])
            var best=Double.infinity, pos=cursor
            var coordinate:[Double]?
            for j in Int(cursor)..<(pts.count-1) {
                let (d,xy,t)=projection(point,pts[j],pts[j+1])
                let at=Double(j)+t
                if at>=cursor && d<best { best=d; pos=at; coordinate=xy }
                if best<3 { break }
            }
            guard let xy=coordinate,best<=tolerance else { return nil }
            cursor=pos; stops[i].lng=xy[0]; stops[i].lat=xy[1]
        }
        stops[stops.count-1].lng=pts[pts.count-1][0]; stops[stops.count-1].lat=pts[pts.count-1][1]
        return stops
    }

    static func reversal(_ a:AMapPath,_ b:AMapPath) -> Double {
        guard let end=a.points.last,let start=b.points.first,
              let before=a.points.reversed().first(where:{HybridPlanner.meters($0,end)>=15}),
              let after=b.points.first(where:{HybridPlanner.meters(start,$0)>=15}) else { return 0 }
        let scale=cos(end[1]*Double.pi/180)
        let x=(end[0]-before[0])*scale,y=end[1]-before[1]
        let u=(after[0]-start[0])*scale,v=after[1]-start[1]
        let denom=hypot(x,y)*hypot(u,v)
        guard denom>0 else { return 0 }
        return max(0,-(x*u+y*v)/denom-0.5)*2
    }

    static func join(_ a:AMapPath,_ b:AMapPath) -> AMapPath? {
        guard let end=a.points.last,let start=b.points.first,HybridPlanner.meters(end,start)<=12,
              var path=HybridPlanner.combine(a,b) else { return nil }
        path.segmentPreferencePenalty += reversal(a,b)*10
        return path
    }

    static func cost(_ p:AMapPath) -> Double {
        let turns=p.steps.filter { let s=$0.instruction+$0.assistantAction; return s.contains("掉头") || s.contains("调头") }.count
        return Double(p.duration)/60 + Double(p.distance)/1000*0.6 + Double(turns)*4 + p.segmentPreferencePenalty
    }

    private static func usable(_ path:AMapPath) -> Bool {
        HybridPlanner.allowed(path,avoid:false) && path.restriction==0
    }

    private static func assemble(prefix:Match?, tail:AMapPath, nodes:[PlacePoint]) -> Match? {
        guard usable(tail),let stops=snap(nodes,to:tail) else { return nil }
        if let prefix=prefix {
            guard let path=join(prefix.path,tail) else { return nil }
            return Match(path:path,stops:Array(prefix.stops.dropLast())+stops)
        }
        return Match(path:tail,stops:stops)
    }

    static func extend(nodes:[PlacePoint],travel:DrawTravel,previous:Match?,earlier:Match?,
        fetch:@escaping Fetch = { a,b,v,t in
            if t == .driving { return try await AMapService.driving(origin:a,destination:b,waypoints:v,policy:10) }
            return try await AMapService.segmentCandidates(from:a,to:b,travel:t)
        }) async throws -> Match {
        guard nodes.count>=2 else { throw AppError("至少两个节点") }
        let n=nodes.count
        let end=nodes[n-1]
        var candidates:[Match]=[]
        var failure:String?
        // Replan only the two adjacent legs, using the preceding real endpoint if present.
        if travel == .driving && n>=3 && (n==3 || earlier != nil) {
            var a=nodes[n-3]
            if let last=earlier?.path.points.last { a.lng=last[0]; a.lat=last[1] }
            let via=nodes[n-2]
            do {
                let paths=try await fetch(a,end,[via],travel)
                for p in paths {
                    if let m=assemble(prefix:earlier,tail:p,nodes:[a,via,end]) { candidates.append(m) }
                }
            } catch { failure=error.localizedDescription }
        }
        try Task.checkCancellation()
        // Also compare a continuation from the actual previous endpoint, never the raw unsnapped node.
        if n==2 || previous != nil {
            var a=nodes[n-2]
            if let last=previous?.path.points.last { a.lng=last[0]; a.lat=last[1] }
            do {
                let paths=try await fetch(a,end,[],travel)
                for p in paths {
                    if let m=assemble(prefix:previous,tail:p,nodes:[a,end]) { candidates.append(m) }
                }
            } catch { failure=failure ?? error.localizedDescription }
        }
        try Task.checkCancellation()
        guard let best=candidates.filter({$0.stops.count==n}).min(by:{cost($0.path)<cost($1.path)}) else {
            throw AppError(failure ?? "相邻道路端点无法连续连接，请将节点移到可通行道路上")
        }
        return best
    }
}
