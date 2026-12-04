import Foundation

/// Explicit route warnings and local, bounded avoidance queries. No live road-width database is assumed.
enum NearbyRoadRepair {
    typealias Match = SketchJunctionPlanner.Match
    typealias Fetch = (PlacePoint,PlacePoint,[PlacePoint],Int,String) async throws -> [AMapPath]
    static func hasWarning(_ text:String) -> Bool {
        ["会车困难","会车难","不易会车","难以会车","无法会车","会车不便","道路狭窄","窄路","狭窄道路","单车道","非铺装","施工便道","机耕路","砂石路","土路"].contains { text.contains($0) }
    }
    static func isRisk(_ s:AMapStep) -> Bool {
        hasWarning(s.road+" "+s.instruction+" "+s.assistantAction+" "+s.roadWarning)
    }
    static func warningCount(_ p:AMapPath) -> Int {
        let count=p.steps.filter(isRisk).count
        return count == 0 && hasWarning(p.routeWarning) ? 1 : count
    }

    static func correctedEndpoints(nodes:[PlacePoint],matched:Match) -> [PlacePoint] {
        guard nodes.count>=2,matched.stops.count==nodes.count,
              let a=matched.path.points.first,let b=matched.path.points.last,a.count>=2,b.count>=2 else { return nodes }
        var corrected=nodes
        for (i,xy) in [(0,a),(nodes.count-1,b)] {
            if HybridPlanner.meters(HybridPlanner.coordinate(nodes[i]),xy)<=350 {
                corrected[i].lng=xy[0]; corrected[i].lat=xy[1]
                corrected[i].poiID=""
            }
        }
        return corrected
    }

    struct Zone {
        var center:[Double]
        var radius:Double
        var polygon:String {
            let dy=radius/111195
            let dx=dy/max(0.1,abs(cos(center[1]*Double.pi/180)))
            let x=center[0],y=center[1]
            return [[x-dx,y-dy],[x-dx,y+dy],[x+dx,y+dy],[x+dx,y-dy]].map {
                String(format:"%.6f,%.6f",locale:Locale(identifier:"en_US_POSIX"),$0[0],$0[1])
            }.joined(separator:";")
        }
        func touches(_ path:AMapPath) -> Bool {
            for (a,b) in zip(path.points,path.points.dropFirst()) where a.count>=2 && b.count>=2 {
                if SketchJunctionPlanner.projection(center,a,b).0<radius { return true }
            }
            return false
        }
    }

    static func zones(_ p:AMapPath) -> [Zone] {
        var out:[Zone]=[]
        for s in p.steps where isRisk(s) {
            let pts=s.points.filter{$0.count>=2}
            guard pts.count>=2 else { continue }
            let a=pts[0],b=pts[pts.count-1]
            // Target the middle of a problematic road section, not an entire district.
            let samples=HybridPlanner.samples(pts,count:3)
            let center=samples.isEmpty ? [(a[0]+b[0])/2,(a[1]+b[1])/2] : samples[samples.count/2]
            let r=min(90,max(20,Double(s.distance)*0.12))
            if !out.contains(where:{HybridPlanner.meters($0.center,center)<max($0.radius,r)}) {
                out.append(Zone(center:center,radius:r))
            }
            if out.count>=4 { break }
        }
        return out
    }

    /// Add real approach/departure controls close to the bypass, retaining all user stops.
    /// Do not silently discard a mandatory point within the avoidance zone.
    static func nearbyControls(match:Match,zone:Zone) -> [PlacePoint]? {
        let pts=match.path.points
        guard pts.count>=3, let at=pts.indices.min(by:{HybridPlanner.meters(pts[$0],zone.center)<HybridPlanner.meters(pts[$1],zone.center)}) else { return nil }
        if match.stops.contains(where:{HybridPlanner.meters(HybridPlanner.coordinate($0),zone.center)<zone.radius*1.5}) { return nil }
        let before=pts.indices.prefix(at).reversed().first { HybridPlanner.meters(pts[$0],zone.center)>zone.radius+100 }
        let after=pts.indices.dropFirst(at+1).first { HybridPlanner.meters(pts[$0],zone.center)>zone.radius+100 }
        func nearest(_ p:PlacePoint)->Int { pts.indices.min(by:{HybridPlanner.meters(pts[$0],HybridPlanner.coordinate(p))<HybridPlanner.meters(pts[$1],HybridPlanner.coordinate(p))}) ?? 0 }
        var tagged=match.stops.dropFirst().dropLast().map { (nearest($0),$0) }
        for i in [before,after].compactMap({$0}) where i>0 && i<pts.count-1 {
            if !tagged.contains(where:{HybridPlanner.meters(HybridPlanner.coordinate($0.1),pts[i])<50}) {
                tagged.append((i,PlacePoint(name:"局部绕行控制点",lng:pts[i][0],lat:pts[i][1])))
            }
        }
        guard tagged.count<=16 else { return nil }
        return tagged.sorted{$0.0<$1.0}.map{$0.1}
    }

    static func outsideDeviation(_ old:AMapPath,_ new:AMapPath,zone:Zone) -> Bool {
        // Retain the existing corridor outside the local repair area.
        let points=HybridPlanner.samples(old.points,count:24).filter{HybridPlanner.meters($0,zone.center)>max(600,zone.radius*5)}
        for p in points {
            var nearest=Double.infinity
            for (a,b) in zip(new.points,new.points.dropFirst()) where a.count>=2 && b.count>=2 {
                nearest=min(nearest,SketchJunctionPlanner.projection(p,a,b).0)
                if nearest<150 { break }
            }
            if nearest>200 { return false }
        }
        return true
    }

    static func repair(match:Match,nodes:[PlacePoint],original:Match,fee:Int,roads:Set<String>,congestion:Bool,minimumDistance:Int,
                       fetch:@escaping Fetch) async throws -> Match {
        var best=match
        let initial=zones(match.path)
        let avoid = !roads.contains("highway"), free = fee==1
        let ids=Array(RoutePolicy.requests(fee,avoid:avoid,free:free).prefix(2))
        for zone in initial {
            try Task.checkCancellation()
            guard zone.touches(best.path),let a=best.stops.first,let b=best.stops.last,
                  let controls=nearbyControls(match:best,zone:zone) else { continue }
            var pool:[Match]=[]
            for id in ids {
                let paths=(try? await fetch(a,b,controls,id,zone.polygon)) ?? []
                for path in paths {
                    guard SketchFinalOptimizer.eligible(path,travel:.driving,fee:fee,roads:roads),
                          !zone.touches(path),
                          Double(path.distance)<Double(minimumDistance)*1.5,
                          Double(path.distance)<=Double(best.path.distance)*1.15+500,
                          warningCount(path)<warningCount(best.path),
                          outsideDeviation(best.path,path,zone:zone),
                          let stops=SketchJunctionPlanner.snap(nodes,to:path) else { continue }
                    let m=Match(path:path,stops:stops)
                    if SketchFinalOptimizer.preserves(m,nodes:nodes,original:original) { pool.append(m) }
                }
            }
            if let next=pool.min(by:{SketchFinalOptimizer.score($0.path,fee:fee,roads:roads,congestion:congestion,travel:.driving)<SketchFinalOptimizer.score($1.path,fee:fee,roads:roads,congestion:congestion,travel:.driving)}) { best=next }
        }
        return best
    }

    /// Export real route controls in addition to all hand-drawn stops when the URI budget allows.
    static func navigationControls(match:Match)->[PlacePoint] {
        guard let a=match.stops.first,let b=match.stops.last,match.stops.count<10 else { return match.stops }
        return [a]+HybridPlanner.anchors(match.path,mandatory:Array(match.stops.dropFirst().dropLast()))+[b]
    }
}
