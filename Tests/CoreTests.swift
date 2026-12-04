import Foundation
func check(_ value: @autoclosure () -> Bool, _ name: String) {
    guard value() else { fatalError("FAIL: \(name)") }; print("PASS: \(name)")
}
func path(_ road:String,_ points:[[Double]],_ distance:Int=10000,_ policy:Int=13)->AMapPath {
    AMapPath(policy:policy,index:0,distance:distance,duration:600,tolls:0,restriction:0,steps:[AMapStep(instruction:"",road:road,distance:distance,duration:600,tolls:0,tollDistance:0,points:points)],points:points)
}
@main struct CoreTests {
static func main() async throws {
let a=PlacePoint(name:"上海 A+B&口",lng:121,lat:31,poiID:"POI123")
let b=PlacePoint(name:"终点",lng:121.2,lat:31)
let via=PlacePoint(name:"中间点|1",lng:121.1,lat:31)
check(RoadClassifier.classify("G312国道",tollDistance:0)=="national","G312 national")
check(RoadClassifier.classify("G1503",tollDistance:0)=="highway","G1503 expressway")
check(RoadClassifier.classify("S203",tollDistance:0)=="provincial","S203 provincial")
check(RoadClassifier.classify("X105",tollDistance:0)=="county","X105 county")
check(RoadClassifier.classify("收费桥",tollDistance:500)=="other","toll not highway")
check(RoadClassifier.classify("",tollDistance:0)=="unknown","unknown separate")
let p=path("G312",[[121,31],[121.05,31],[121.1,31]])
let q=path("G1503",[[121.1,31],[121.15,31],[121.2,31]])
let joined=HybridPlanner.combine(p,q)!
check(joined.distance==20000 && joined.points.count==5 && joined.policy==99,"join mixed roads")
check(!HybridPlanner.allowed(joined,avoid:true),"hard no highway")
var tiny=p; tiny.steps.append(AMapStep(instruction:"",road:"G1503",distance:1,duration:1,tolls:0,tollDistance:0,points:[[121.1,31]]))
check(!HybridPlanner.allowed(tiny,avoid:true),"1m highway not rounded away")
check(HybridPlanner.combine(p,path("G312",[[121.2,31],[121.3,31]]))==nil,"reject discontinuity")
check(!HybridPlanner.sameRoute(p,path("G312",[[121,31],[121.05,31.02],[121.1,31]])),"same distance different geometry")
check(RoadClassifier.analyze(joined.steps).shares.values.reduce(0,+)==100,"share total 100")
check(HybridPlanner.anchors(joined,mandatory:[via]).contains(via),"required waypoint retained")
let u=AMapLauncher.nativeURL(origin:a,destination:b,vias:[via])!
let params=Dictionary(uniqueKeysWithValues:URLComponents(url:u,resolvingAgainstBaseURL:false)!.queryItems!.map{($0.name,$0.value ?? "")})
check(params["sname"]==a.name && params["sid"]=="POI123" && params["dev"]=="0","native escaping and POI")
check(params["vian"]=="1" && params["vialons"]=="121.100000" && params["vianames"]=="中间点 1","via alignment")
check(AMapLauncher.webURL(origin:a,destination:b,vias:[via,via],policy:13)==nil,"no silent multi-via web fallback")
check(AMapLauncher.nativeURL(origin:a,destination:b,vias:Array(repeating:via,count:9))==nil,"limit no truncation")
let normalized=DoubaoClient.normalizeParse(["mixedPlan":[["place":"巩义","policy":19,"roadKind":"highway"]],"initialPolicy":13,"initialRoadKind":"national","avoidHighway":false])
check(normalized["initialPolicy"] as? Int==13 && normalized["initialRoadKind"] as? String=="national","initial segment retained")
check((normalized["mixedPlan"] as? [[String:Any]])?.first?["roadKind"] as? String=="highway","mixed preference retained")
check(HybridPlanner.visits(joined,stops:[a,via,b]),"waypoint geometry verified")
check(!HybridPlanner.visits(joined,stops:[a,PlacePoint(name:"off route",lng:121.1,lat:31.3),b]),"reject missing waypoint")
let hybrid = try await HybridPlanner.search(stops:[a,via,b],segmentPolicies:[[13],[19]],segmentKinds:["national","highway"],preferences:[:],avoid:false,baseline:20000,rankingPolicies:[10],fetch:{ _,_,policy in policy == 13 ? [p] : [q] })
check(hybrid.count==1 && HybridPlanner.roadMeters(hybrid[0])["national"]==10000 && HybridPlanner.roadMeters(hybrid[0])["highway"]==10000,"mock explicit mixed search")
let impossible = try await HybridPlanner.search(stops:[a,via,b],segmentPolicies:[[13],[19]],preferences:[:],avoid:true,baseline:20000,rankingPolicies:[13],fetch:{ _,_,policy in policy == 13 ? [p] : [q] })
check(impossible.isEmpty,"no fallback to forbidden highway")
print("All core checks passed (no network; platform APIs stubbed).")
}
}
