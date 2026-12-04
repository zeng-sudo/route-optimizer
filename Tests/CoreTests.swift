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
check(RoutePolicy.all.map(\.id)==[10,14,1],"three independent fee choices")
check(RoutePolicy.selection(1).filter(\.isOn).map(\.id)==[1],"exclusive strategy")
check(RoutePolicy.explicit("从荣润湖畔玲珑府到张江科学家公寓，不走高速")==13,"Chinese no-highway intent")
let local=RoutePolicy.endpoints("从荣润湖畔玲珑府到张江科学家公寓，不走高速")
check(local?.0=="荣润湖畔玲珑府" && local?.1=="张江科学家公寓","Chinese endpoints")
check(RoutePolicy.requests(13,avoid:true,free:true)==[16,18,13,1],"free no-highway request set")
check(RoutePolicy.requests(19,avoid:false,free:false)==[19,20],"highway request set")
check(RoadClassifier.classify("S2",tollDistance:0)=="highway","Shanghai S2 expressway")
var unnamed=p
unnamed.steps[0].road=""
unnamed.steps[0].assistantAction="进入高速"
check(!HybridPlanner.allowed(unnamed,avoid:true),"assistant action prohibits unnamed highway")
var paid=p; paid.tolls=1
check(!HybridPlanner.allowed(paid,avoid:true,free:true),"reject paid ordinary road")
var paidStep=p; paidStep.steps[0].tollDistance=20
check(!HybridPlanner.allowed(paidStep,avoid:true,free:true),"reject paid segment")
check(HybridPlanner.allowed(p,avoid:true,free:true),"allow free ordinary road")
var unreported=p; unreported.tollReported=false
check(!HybridPlanner.allowed(unreported,avoid:true,free:true),"missing toll evidence cannot pass free constraint")
let noFeeMixed=try await HybridPlanner.search(stops:[a,via,b],segmentPolicies:[[13],[19]],preferences:[:],avoid:true,baseline:20000,rankingPolicies:[13],free:true,fetch:{ _,_,policy in policy==13 ? [p] : [q] })
check(noFeeMixed.isEmpty,"no forbidden mixed fallback")
check(RoadShare.list(from:["county":10,"other":20,"unknown":30]).first(where:{$0.key=="county"})?.percent==60,"county display merges other and unknown")
check(RoutePolicy.requests(1,avoid:false,free:true).contains(19),"free strategy does not prohibit highway")
check(RoadStrategy.penalty(["national":10000,"other":1000],selected:Set(["national"]))==2.5,"independent road preference")
check(AMapTransfer.batches(count:12,travel:.driving)==[0..<10,9..<12],"multi-node driving batches preserve all stops")
check(AMapTransfer.batches(count:4,travel:.walking)==[0..<2,1..<3,2..<4],"walking segments preserve all stops")
let alt = path("G312",[[121,31],[121.05,31.03],[121.1,31]])
let aa = HybridPlanner.distinctAnchors(p,mandatory:[],alternatives:[alt])
let ab = HybridPlanner.distinctAnchors(alt,mandatory:[],alternatives:[p])
check(!aa.isEmpty && !ab.isEmpty && aa != ab,"alternative routes get different actual anchors")
check(AMapLauncher.nativeURL(origin:a,destination:b,vias:aa) != AMapLauncher.nativeURL(origin:a,destination:b,vias:ab),"different routes produce different URI")
let vm=RouteViewModel()
vm.originText="起点"; vm.destinationText="终点"
vm.choosePolicy(1); vm.toggleRoad("highway"); vm.toggleCongestion()
check(!vm.isPlanning && !vm.isCalculating && vm.candidates.isEmpty,"strategy changes do not start routing")
let firstMatch=try await SketchJunctionPlanner.extend(nodes:[a,via],travel:.driving,previous:nil,earlier:nil,fetch:{ _,_,_,_ in [p] })
let direct=path("G312",[[121,31],[121.1,31],[121.2,31]],20000)
let backtrack=path("G312",[[121.1,31],[121.05,31],[121.2,31]],30000)
check(SketchJunctionPlanner.reversal(p,backtrack)>0.9,"junction U-turn penalty")
let nextMatch=try await SketchJunctionPlanner.extend(nodes:[a,via,b],travel:.driving,previous:firstMatch,earlier:nil,fetch:{ _,_,v,_ in v.isEmpty ? [backtrack] : [direct] })
check(nextMatch.path.points==direct.points && nextMatch.stops.count==3,"joint last two legs beat backtracking")
check(SketchJunctionPlanner.join(p,path("G312",[[121.101,31],[121.2,31]]))==nil,"reject disconnected junction")
let c=PlacePoint(name:"第四点",lng:121.3,lat:31)
let tail=path("G312",[[121.1,31],[121.2,31],[121.3,31]],20000)
let extended=try await SketchJunctionPlanner.extend(nodes:[a,via,b,c],travel:.driving,previous:nextMatch,earlier:firstMatch,fetch:{ _,_,v,_ in v.isEmpty ? [] : [tail] })
check(extended.path.points.prefix(p.points.count).elementsEqual(p.points) && extended.stops.count==4,"preserve earlier road and all nodes")
var nearLimit=p; nearLimit.distance=14999
var atLimit=p; atLimit.distance=15000
var tooLong=p; tooLong.distance=20000
check(HybridPlanner.distanceFilter([tooLong,atLimit,nearLimit,p]).map(\.distance)==[14999,10000],"distance filter rejects equal or above 1.5x before ranking")
check(HybridPlanner.distanceFilter([]).isEmpty && HybridPlanner.distanceFilter([p]).count==1,"distance filter handles empty and single routes")
var hardRoad=direct
hardRoad.steps[0].road="施工便道"
hardRoad.steps[0].instruction="掉头进入匝道"
check(SketchFinalOptimizer.difficulty(hardRoad,travel:.driving)>SketchFinalOptimizer.difficulty(direct,travel:.driving),"difficulty penalty for explicit rough road and U-turn")
var longer=direct; longer.distance=31000; longer.duration=1800
longer.points=[[121,31],[121.05,31.02],[121.1,31],[121.2,31]]
longer.steps[0].points=longer.points
let longMatch=SketchJunctionPlanner.Match(path:longer,stops:[a,via,b])
let optimized=try await SketchFinalOptimizer.optimize(nodes:[a,via,b],original:longMatch,travel:.driving,fee:10,roads:Set(RoadStrategy.keys),congestion:false,fetch:{ _,_,v,_,_ in
    guard v == [via] else { throw AppError("node omitted") }
    return [direct]
})
check(optimized.changed && optimized.match.path.distance==20000 && optimized.match.stops.count==3,"finish optimization removes excessive detour and keeps all nodes")
let unchanged=try await SketchFinalOptimizer.optimize(nodes:[a,via,b],original:longMatch,travel:.driving,fee:10,roads:Set(RoadStrategy.keys),congestion:false,fetch:{ _,_,_,_,_ in [] })
check(!unchanged.changed && !unchanged.fetched,"preserve original when no alternative is returned")
var tolled=direct; tolled.tolls=5
let freeOptimized=try await SketchFinalOptimizer.optimize(nodes:[a,via,b],original:longMatch,travel:.driving,fee:1,roads:Set(RoadStrategy.keys),congestion:false,fetch:{ _,_,_,_,_ in [tolled] })
check(freeOptimized.match.path.tolls==0 && !freeOptimized.changed,"do not trade free route for toll road")
var displaced=nextMatch; displaced.stops[1].lat += 0.003
check(!SketchFinalOptimizer.preserves(displaced,nodes:[a,via,b],original:nextMatch),"do not move the drawn node far from original")
let easy=try await SketchFinalOptimizer.optimize(nodes:[a,via,b],original:SketchJunctionPlanner.Match(path:hardRoad,stops:[a,via,b]),travel:.driving,fee:10,roads:Set(RoadStrategy.keys),congestion:false,fetch:{ _,_,_,_,_ in [direct] })
check(SketchFinalOptimizer.difficulty(easy.match.path,travel:.driving)<SketchFinalOptimizer.difficulty(hardRoad,travel:.driving),"prefer easier route at comparable distance")
let rawStart=PlacePoint(name:"偏离起点",lng:121,lat:31.0003)
let rawEnd=PlacePoint(name:"偏离终点",lng:121.2,lat:31.0004)
let corrected=NearbyRoadRepair.correctedEndpoints(nodes:[rawStart,via,rawEnd],matched:nextMatch)
check(corrected[0].lat==31 && corrected[2].lat==31 && corrected[1]==via,"snap only endpoints to actual road geometry")
check(NearbyRoadRepair.hasWarning("前方会车困难") && !NearbyRoadRepair.hasWarning("正常通行"),"explicit passing-difficulty warning")
let parsedWarning=AMapService.roadWarnings(["warnings":[["description":"会车困难"]]])
check(parsedWarning.contains("会车困难"),"nested warning payload preserved")
var warned=direct
warned.steps[0].roadWarning="会车困难"
check(NearbyRoadRepair.warningCount(warned)==1,"road warning recognized")
let warningOnly=AMapPath(policy:10,index:0,distance:10000,duration:600,tolls:0,restriction:0,steps:p.steps,points:p.points,routeWarning:"会车困难")
check(NearbyRoadRepair.warningCount(warningOnly)==1,"route-level warning retained")
let la=PlacePoint(name:"起",lng:121,lat:31)
let lb=PlacePoint(name:"终",lng:121.01,lat:31)
let lp1=[121.0,31.0], lp2=[121.003,31.0], lp3=[121.004,31.0], lp4=[121.005,31.0], lp5=[121.007,31.0], lp6=[121.01,31.0]
let s1=AMapStep(instruction:"直行",road:"主路",distance:300,duration:30,tolls:0,tollDistance:0,points:[lp1,lp2])
let s2=AMapStep(instruction:"会车困难",road:"支路",distance:200,duration:60,tolls:0,tollDistance:0,points:[lp2,lp3,lp4])
let s3=AMapStep(instruction:"直行",road:"主路",distance:500,duration:50,tolls:0,tollDistance:0,points:[lp4,lp5,lp6])
let riskPath=AMapPath(policy:10,index:0,distance:1000,duration:140,tolls:0,restriction:0,steps:[s1,s2,s3],points:[lp1,lp2,lp3,lp4,lp5,lp6])
let safePoints=[lp1,lp2,[121.003,31.001],[121.005,31.001],lp4,lp5,lp6]
let safePath=AMapPath(policy:10,index:0,distance:1150,duration:120,tolls:0,restriction:0,steps:[AMapStep(instruction:"直行",road:"主路",distance:1150,duration:120,tolls:0,tollDistance:0,points:safePoints)],points:safePoints)
let riskMatch=SketchJunctionPlanner.Match(path:riskPath,stops:[la,lb])
let zones=NearbyRoadRepair.zones(riskPath)
check(zones.count==1 && zones[0].touches(riskPath) && !zones[0].touches(safePath),"local avoidance checks actual geometry")
let repaired=try await NearbyRoadRepair.repair(match:riskMatch,nodes:[la,lb],original:riskMatch,fee:10,roads:Set(RoadStrategy.keys),congestion:false,minimumDistance:1000,fetch:{ _,_,_,_,polygon in
    guard !polygon.isEmpty else { throw AppError("avoidance missing") }
    return [safePath]
})
check(repaired.path.points==safePoints && NearbyRoadRepair.warningCount(repaired.path)==0,"targeted local reroute reduces passing difficulty")
let notRepaired=try await NearbyRoadRepair.repair(match:riskMatch,nodes:[la,lb],original:riskMatch,fee:10,roads:Set(RoadStrategy.keys),congestion:false,minimumDistance:1000,fetch:{ _,_,_,_,_ in [riskPath] })
check(notRepaired.path==riskPath,"reject candidate which still crosses avoidance zone")
print("All core checks passed (no network; platform APIs stubbed).")
}
}
