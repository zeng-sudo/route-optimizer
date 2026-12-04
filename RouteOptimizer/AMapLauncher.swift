import UIKit

/// iOS 高德官方路径规划 URI。现代高德不接受第三方驾车策略覆盖，
/// 传递的是有序控制点，而不是可锁定的完整导航轨迹。
enum AMapLauncher {
    static func launch(origin: PlacePoint, destination: PlacePoint, vias: [PlacePoint], policy: Int,
                       travel: DrawTravel = .driving, preferWeb: Bool = false, completion: @escaping (String) -> Void) {
        let app = UIApplication.shared
        guard let url = nativeURL(origin:origin,destination:destination,vias:vias,travel:travel) else {
            completion("高德链接参数无效，请逐段发送"); return
        }
        func webFallback() {
            guard let web = webURL(origin:origin,destination:destination,vias:vias,policy:policy,travel:travel) else {
                completion("高德 App 未成功打开；网页接口仅支持一个驾车途经点，请逐段发送"); return
            }
            app.open(web,options:[:]) { success in
                completion(success ? "已打开高德网页规划入口；高德会重新算路" : "高德 App 和网页均未能打开")
            }
        }
        if preferWeb { webFallback(); return }
        // open 的回调仅代表系统是否成功交给高德，不能证明对方接收了全部参数。
        if app.canOpenURL(url) {
            app.open(url,options:[:]) { success in
                if success { completion("已打开高德，传入 \(vias.count) 个控制点；请核对高德重算路线") }
                else { webFallback() }
            }
        } else { webFallback() }
    }

    private static func coord(_ x: Double) -> String { String(format:"%.6f",locale:Locale(identifier:"en_US_POSIX"),x) }
    private static func valid(_ p: PlacePoint) -> Bool { p.lng.isFinite && p.lat.isFinite && abs(p.lng) <= 180 && abs(p.lat) <= 90 }
    private static func name(_ p: PlacePoint) -> String { p.name.replacingOccurrences(of:"|",with:" ").replacingOccurrences(of:",",with:" ") }
    static func nativeURL(origin:PlacePoint,destination:PlacePoint,vias:[PlacePoint],travel:DrawTravel = .driving) -> URL? {
        guard vias.count <= 8, vias.isEmpty || travel == .driving, ([origin]+vias+[destination]).allSatisfy(valid), var c = URLComponents(string:"iosamap://path") else { return nil }
        var items = [URLQueryItem(name:"sourceApplication",value:"RouteOptimizer"),URLQueryItem(name:"sid",value:origin.poiID),URLQueryItem(name:"slat",value:coord(origin.lat)),URLQueryItem(name:"slon",value:coord(origin.lng)),URLQueryItem(name:"sname",value:name(origin)),URLQueryItem(name:"did",value:destination.poiID),URLQueryItem(name:"dlat",value:coord(destination.lat)),URLQueryItem(name:"dlon",value:coord(destination.lng)),URLQueryItem(name:"dname",value:name(destination)),URLQueryItem(name:"dev",value:"0"),URLQueryItem(name:"t",value:String(travel.uriType))]
        if !vias.isEmpty {
            items += [URLQueryItem(name:"vian",value:String(vias.count)),URLQueryItem(name:"vialons",value:vias.map { coord($0.lng) }.joined(separator:"|")),URLQueryItem(name:"vialats",value:vias.map { coord($0.lat) }.joined(separator:"|")),URLQueryItem(name:"vianames",value:vias.map { name($0).isEmpty ? "途经点" : name($0) }.joined(separator:"|"))]
        }
        c.queryItems = items
        // URLComponents 默认可能保留 +，防止接收方以表单编码解码为半角空格。
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return c.url
    }
    static func webURL(origin:PlacePoint,destination:PlacePoint,vias:[PlacePoint],policy:Int,travel:DrawTravel = .driving) -> URL? {
        guard vias.count <= 1, vias.isEmpty || travel == .driving, ([origin]+vias+[destination]).allSatisfy(valid), var c = URLComponents(string:"https://uri.amap.com/navigation") else { return nil }
        func seg(_ p: PlacePoint) -> String { "\(coord(p.lng)),\(coord(p.lat)),\(name(p))" }
        let pref: String
        switch policy { case 12: pref = "1"; case 1,14,17: pref = "2"; case 13,15,16,18: pref = "3"; default: pref = "0" }
        var q = [URLQueryItem(name:"from",value:seg(origin)),URLQueryItem(name:"to",value:seg(destination)),URLQueryItem(name:"mode",value:travel.webMode),URLQueryItem(name:"policy",value:pref),URLQueryItem(name:"src",value:"RouteOptimizer"),URLQueryItem(name:"callnative",value:"1")]
        if let v = vias.first { q.append(URLQueryItem(name:"via",value:seg(v))) }
        c.queryItems = q
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return c.url
    }
}
