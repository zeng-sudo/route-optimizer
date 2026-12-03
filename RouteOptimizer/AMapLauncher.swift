import UIKit

/// 调起高德地图 App 导航（把起终点 / 途经点 / 名称传给高德）。
///
/// iOS 官方 URI 格式（支持多途经点，| 分隔）：
///   iosamap://path?sourceApplication=appname&sid=&slat=&slon=&sname=&did=&dlat=&dlon=&dname=&dev=0&t=0
///             &vian=2&vialons=116.8|116.5&vialats=39.5|39.7&vianames=途径点1|途径点2
/// 备选：amapuri://route/plan/?（通用 scheme）→ https://uri.amap.com/navigation（网页版，callnative=1 会再尝试调起 App）
enum AMapLauncher {

    /// 返回 true 表示已交给高德 App；false 表示走了网页版兜底
    @discardableResult
    /// - travel: 出行方式（手绘路线按步行 / 骑行匹配时，导航也用同样方式）
    static func launch(origin: PlacePoint, destination: PlacePoint, vias: [PlacePoint], policy: Int,
                       travel: DrawTravel = .driving) -> Bool {
        let app = UIApplication.shared

        if let probe = URL(string: "iosamap://"), app.canOpenURL(probe),
           let url = nativeURL(scheme: "iosamap://path", origin: origin, destination: destination, vias: vias, travel: travel) {
            app.open(url, options: [:], completionHandler: nil)
            return true
        }
        if let probe = URL(string: "amapuri://"), app.canOpenURL(probe),
           let url = nativeURL(scheme: "amapuri://route/plan/", origin: origin, destination: destination, vias: vias, travel: travel) {
            app.open(url, options: [:], completionHandler: nil)
            return true
        }
        if let url = webURL(origin: origin, destination: destination, vias: vias, policy: policy, travel: travel) {
            app.open(url, options: [:], completionHandler: nil)
        }
        return false
    }

    // MARK: URI 构造

    private static func enc(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func coord(_ v: Double) -> String {
        String(format: "%.6f", v)
    }

    static func nativeURL(scheme: String, origin: PlacePoint, destination: PlacePoint, vias: [PlacePoint],
                          travel: DrawTravel = .driving) -> URL? {
        var q = "sourceApplication=RouteOptimizer"
        q += "&sid=&slat=\(coord(origin.lat))&slon=\(coord(origin.lng))&sname=\(enc(origin.name))"
        q += "&did=&dlat=\(coord(destination.lat))&dlon=\(coord(destination.lng))&dname=\(enc(destination.name))"
        q += "&dev=0&t=\(travel.uriType)"
        if !vias.isEmpty {
            q += "&vian=\(vias.count)"
            q += "&vialons=" + vias.map { coord($0.lng) }.joined(separator: "|")
            q += "&vialats=" + vias.map { coord($0.lat) }.joined(separator: "|")
            q += "&vianames=" + vias.map { enc($0.name.isEmpty ? "途经点" : $0.name) }.joined(separator: "|")
        }
        let s = scheme + "?" + q
        // iOS 16 及以下解析器接受原始 |；更严格的解析器下退化为 %7C
        if let u = URL(string: s) { return u }
        return URL(string: s.replacingOccurrences(of: "|", with: "%7C"))
    }

    static func webURL(origin: PlacePoint, destination: PlacePoint, vias: [PlacePoint], policy: Int,
                       travel: DrawTravel = .driving) -> URL? {
        func seg(_ p: PlacePoint) -> String {
            "\(coord(p.lng)),\(coord(p.lat)),\(enc(p.name))"
        }
        // 高德 URI policy：0 推荐 / 1 避堵 / 2 避收费 / 3 不走高速
        let uriPolicy: String
        switch policy {
        case 12: uriPolicy = "1"
        case 13, 16: uriPolicy = "3"
        default: uriPolicy = "0"
        }
        var s = "https://uri.amap.com/navigation"
            + "?from=\(seg(origin))&to=\(seg(destination))"
            + "&mode=\(travel.webMode)&policy=\(uriPolicy)&src=RouteOptimizer&callnative=1"
        if vias.count == 1 {
            s += "&via=\(seg(vias[0]))"
        } else if vias.count > 1 {
            // 网页版标准导航最多 1 个途经点，多个时走嵌入版（分号分隔）
            s = "https://www.amap.com/ssr/embed/dir?type=car"
                + "&from=\(seg(origin))&to=\(seg(destination))"
                + "&via=" + vias.map { seg($0) }.joined(separator: ";")
                + "&policy=\(uriPolicy)&src=RouteOptimizer&callnative=1"
        }
        return URL(string: s)
    }
}
