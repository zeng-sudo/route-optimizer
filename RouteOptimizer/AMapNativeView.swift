import SwiftUI
import UIKit
import CoreLocation
#if canImport(MAMapKit) && canImport(AMapFoundationKit)
import MAMapKit

// MARK: - 通过 IMP 直接调用的 SDK 方法
//
// 下面几个 MAMapView 方法经 Swift 导入后名称有歧义（例如 convertPoint:toPointToView:
// 可能变成 convert(_:toPointTo:) 也可能是 convertPoint(_:toPointTo:)），而本工程在 Windows 上
// 无法本地编译。统一通过 ObjC 选择子取 IMP 调用，与直接调用完全等价，且不受命名影响。

private typealias ConvPointIMP = @convention(c) (AnyObject, Selector, CGPoint, UIView?) -> CLLocationCoordinate2D
private typealias ConvCoordIMP = @convention(c) (AnyObject, Selector, CLLocationCoordinate2D, UIView?) -> CGPoint
private typealias SetRectIMP = @convention(c) (AnyObject, Selector, MAMapRect, UIEdgeInsets, Bool) -> Void
private typealias AddOverlayIMP = @convention(c) (AnyObject, Selector, AnyObject, Int) -> Void

private extension MAMapView {
    /// 屏幕坐标 → 经纬度
    func coordinate(at point: CGPoint) -> CLLocationCoordinate2D? {
        let name = "convertPoint:toCoordinateFromView:"
        guard let fn = ObjCCall.imp(self, name, as: ConvPointIMP.self) else { return nil }
        return fn(self, NSSelectorFromString(name), point, self)
    }

    /// 经纬度 → 屏幕坐标
    func screenPoint(for coord: CLLocationCoordinate2D) -> CGPoint? {
        let name = "convertCoordinate:toPointToView:"
        guard let fn = ObjCCall.imp(self, name, as: ConvCoordIMP.self) else { return nil }
        return fn(self, NSSelectorFromString(name), coord, self)
    }

    /// 把折线加到地图上（标注层之上）
    func addLine(_ line: MAPolyline) {
        let name = "addOverlay:level:"
        guard let fn = ObjCCall.imp(self, name, as: AddOverlayIMP.self) else { return }
        fn(self, NSSelectorFromString(name), line, MAOverlayLevel.aboveLabels.rawValue)
    }

    /// 适配视野，让整条路线完整可见
    func showRect(_ rect: MAMapRect, insets: UIEdgeInsets) {
        let name = "setVisibleMapRect:edgePadding:animated:"
        guard let fn = ObjCCall.imp(self, name, as: SetRectIMP.self) else { return }
        fn(self, NSSelectorFromString(name), rect, insets, true)
    }
}

// MARK: - 高德原生地图（MAMapKit）

struct AMapNativeView: UIViewRepresentable {

    @ObservedObject var vm: RouteViewModel

    func makeCoordinator() -> Coordinator {
        let model = vm
        return Coordinator(
            onTapRoute: { [weak model] id in model?.select(id) },
            onTapMap: { [weak model] coord in model?.addDrawPoint(coord) },
            onMapFailure: { [weak model] in model?.mapFailed() }
        )
    }

    func makeUIView(context: Context) -> MAMapView {
        let map = MAMapView(frame: UIScreen.main.bounds)
        map.delegate = context.coordinator
        map.zoomLevel = 5
        map.setCenter(CLLocationCoordinate2D(latitude: 34.8, longitude: 113.0), animated: false)
        map.isRotateEnabled = false
        map.touchPOIEnabled = false
        map.showsCompass = false
        map.showsScale = false
        // Logo 放在底部左侧、路线摘要条上方，避免被浮层挡住
        map.logoCenter = CGPoint(x: 70, y: UIScreen.main.bounds.height - 170)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)

        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: MAMapView, context: Context) {
        context.coordinator.update(
            routes: vm.candidates,
            selectedId: vm.selectedId,
            startName: vm.resolvedOrigin?.name ?? "起点",
            endName: vm.resolvedDestination?.name ?? "终点",
            waypoints: vm.resolvedWaypoints,
            drawPoints: vm.displayDrawPoints,
            drawGaps: vm.drawGaps,
            drawMode: vm.drawMode,
            fitToken: vm.fitToken
        )
    }

    final class Coordinator: NSObject, MAMapViewDelegate, UIGestureRecognizerDelegate {

        let onTapRoute: (String) -> Void
        let onTapMap: (CLLocationCoordinate2D) -> Void
        let onMapFailure: () -> Void

        private weak var map: MAMapView?
        private var routes: [CandidateRoute] = []
        private var drawMode = false
        private var startName = "起点"
        private var endName = "终点"
        private var drawPoints: [PlacePoint] = []
        private var drawGaps: [[PlacePoint]] = []
        private var contentSig = ""
        private var selectedId: String?
        private var fitToken = -1

        /// 当前地图上的折线、标注及其样式
        private var lines: [MAPolyline] = []
        private var lineStyle: [ObjectIdentifier: LineStyle] = [:]
        private var pins: [MAPointAnnotation] = []
        private var pinImage: [ObjectIdentifier: UIImage] = [:]

        private struct LineStyle {
            let color: UIColor
            let width: CGFloat
        }

        init(onTapRoute: @escaping (String) -> Void, onTapMap: @escaping (CLLocationCoordinate2D) -> Void,
             onMapFailure: @escaping () -> Void) {
            self.onTapRoute = onTapRoute
            self.onTapMap = onTapMap
            self.onMapFailure = onMapFailure
        }

        func attach(_ map: MAMapView) { self.map = map }

        // MARK: 状态同步

        func update(routes: [CandidateRoute], selectedId: String?, startName: String, endName: String,
                    waypoints: [PlacePoint], drawPoints: [PlacePoint], drawGaps: [[PlacePoint]],
                    drawMode: Bool, fitToken: Int) {
            self.routes = routes
            self.drawMode = drawMode
            self.startName = startName
            self.endName = endName
            self.drawPoints = drawPoints
            self.drawGaps = drawGaps

            let content = routes.map { "\($0.id)#\($0.points.hashValue)" }.joined(separator: ",")
                + "|\(startName)#\(endName)#\(waypoints.count)"
                + "|\(drawPoints.map { [$0.lng,$0.lat] }.hashValue)#\(drawGaps.map { $0.map { [$0.lng,$0.lat] } }.hashValue)"
            let contentChanged = content != contentSig
            let selectionChanged = selectedId != self.selectedId

            if contentChanged || selectionChanged {
                contentSig = content
                self.selectedId = selectedId
                // 重绘会同时应用选中高亮；不缩放地图，避免每次点击路线都跳动
                render()
            }

            // 只有算路完成 / 手绘结束等时刻才会变（VM 里 fitToken += 1）
            if fitToken != self.fitToken {
                self.fitToken = fitToken
                fit()
            }
        }

        // MARK: 渲染

        private func render() {
            guard let map = map else { return }
            if !lines.isEmpty { map.removeOverlays(lines) }
            if !pins.isEmpty { map.removeAnnotations(pins) }
            lines.removeAll()
            lineStyle.removeAll()
            pins.removeAll()
            pinImage.removeAll()

            // 1. 路线：每条一个颜色（按序号取调色板），选中的更粗、最后添加压在最上面
            let ordered = routes
                .filter { $0.points.count >= 2 }
                .sorted { ($0.id == selectedId ? 1 : 0) < ($1.id == selectedId ? 1 : 0) }
            for r in ordered {
                let selected = r.id == selectedId
                if r.isUserDrawn {
                    // 手绘路线：白色套边 + 深色实线，和规划路线一眼区分
                    addLine(r.points, style: LineStyle(color: .white, width: selected ? 13 : 11))
                    addLine(r.points, style: LineStyle(color: RoutePalette.drawnUIColor, width: selected ? 8 : 6))
                } else {
                    addLine(r.points, style: LineStyle(color: RoutePalette.uiColor(r.colorIndex), width: selected ? 9 : 6))
                }
            }

            // 2. 手绘预览：还没匹配到道路的相邻节点之间先画细直线
            for gap in drawGaps where gap.count == 2 {
                addLine([[gap[0].lng, gap[0].lat], [gap[1].lng, gap[1].lat]],
                        style: LineStyle(color: UIColor(hex: "#9ca3af"), width: 3))
            }

            // 3. 规划路线的起终点 / 途经点
            if let o = routes.first(where: { !$0.isUserDrawn }), let s = o.points.first, o.points.count >= 2,
               let e = o.points.last {
                addPin(lng: s[0], lat: s[1], title: startName, text: "起", color: UIColor(hex: "#16a34a"))
                addPin(lng: e[0], lat: e[1], title: endName, text: "终", color: UIColor(hex: "#ef4444"))
            }
            // 4. 手绘节点：按顺序编号，首尾用绿 / 红
            for (i, p) in drawPoints.enumerated() {
                let color: UIColor
                if drawPoints.count == 1 { color = UIColor(hex: "#16a34a") }
                else if i == 0 { color = UIColor(hex: "#16a34a") }
                else if i == drawPoints.count - 1 { color = UIColor(hex: "#ef4444") }
                else { color = UIColor(hex: "#2563eb") }
                addPin(lng: p.lng, lat: p.lat, title: "节点 \(i + 1)", text: "\(i + 1)", color: color, diameter: 26)
            }
        }

        private func addLine(_ pts: [[Double]], style: LineStyle) {
            guard let map = map, pts.count >= 2 else { return }
            var coords = pts.map { CLLocationCoordinate2D(latitude: $0.count > 1 ? $0[1] : 0, longitude: $0[0]) }
            guard let line = MAPolyline(coordinates: &coords, count: UInt(coords.count)) else { return }
            lines.append(line)
            lineStyle[ObjectIdentifier(line)] = style
            map.addLine(line)
        }

        private func addPin(lng: Double, lat: Double, title: String, text: String, color: UIColor, diameter: CGFloat = 32) {
            guard let map = map else { return }
            let a = MAPointAnnotation()
            a.coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            a.title = title
            pins.append(a)
            pinImage[ObjectIdentifier(a)] = Self.badge(text, color: color, diameter: diameter)
            map.addAnnotation(a)
        }

        /// 圆形带文字的标注图片
        private static func badge(_ text: String, color: UIColor, diameter: CGFloat) -> UIImage {
            let size = CGSize(width: diameter, height: diameter)
            return UIGraphicsImageRenderer(size: size).image { _ in
                let rect = CGRect(origin: .zero, size: size)
                color.setFill()
                UIBezierPath(ovalIn: rect).fill()
                UIColor.white.setStroke()
                let ring = UIBezierPath(ovalIn: rect.insetBy(dx: 1.25, dy: 1.25))
                ring.lineWidth = 2.5
                ring.stroke()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: diameter * 0.42),
                    .foregroundColor: UIColor.white
                ]
                let s = text as NSString
                let bs = s.size(withAttributes: attrs)
                s.draw(at: CGPoint(x: (diameter - bs.width) / 2, y: (diameter - bs.height) / 2), withAttributes: attrs)
            }
        }

        private func fit() {
            guard let map = map else { return }
            var rect = MAMapRectZero
            var hasPoint = false
            func union(_ lng: Double, _ lat: Double) {
                let p = MAMapPointForCoordinate(CLLocationCoordinate2D(latitude: lat, longitude: lng))
                let r = MAMapRectMake(p.x, p.y, 0, 0)
                rect = hasPoint ? MAMapRectUnion(rect, r) : r
                hasPoint = true
            }
            for r in routes where r.points.count >= 2 {
                let stride = max(1, r.points.count / 300)
                for (i, pt) in r.points.enumerated() where i % stride == 0 || i == r.points.count - 1 {
                    union(pt[0], pt[1])
                }
            }
            for p in drawPoints { union(p.lng, p.lat) }
            guard hasPoint else { return }
            map.showRect(rect, insets: UIEdgeInsets(top: 120, left: 48, bottom: 170, right: 48))
        }

        // MARK: MAMapViewDelegate

        func mapViewDidFailLoadingMap(_ mapView: MAMapView!, withError error: Error!) {
            // 高德原生地图加载失败（最常见是 iOS Key 的 Bundle ID 没配好导致鉴权失败），
            // 自动切到苹果地图兜底，避免「要点一下才显示地图」的空白体验。
            onMapFailure()
        }

        func mapView(_ mapView: MAMapView!, rendererFor overlay: MAOverlay!) -> MAOverlayRenderer! {
            guard let line = overlay as? MAPolyline,
                  let r = MAPolylineRenderer(polyline: line) else { return nil }
            if let s = lineStyle[ObjectIdentifier(line)] {
                r.strokeColor = s.color
                r.lineWidth = s.width
            }
            return r
        }

        func mapView(_ mapView: MAMapView!, viewFor annotation: MAAnnotation!) -> MAAnnotationView! {
            guard let point = annotation as? MAPointAnnotation, let img = pinImage[ObjectIdentifier(point)] else { return nil }
            let id = "RoutePin"
            // SDK 这两个方法在 Swift 里都是可失败构造 / 可选返回，统一解包
            let v = mapView.dequeueReusableAnnotationView(withIdentifier: id)
                ?? MAAnnotationView(annotation: annotation, reuseIdentifier: id)
            guard let v = v else { return nil }
            v.annotation = annotation
            v.image = img
            v.canShowCallout = true
            v.centerOffset = CGPoint.zero
            return v
        }

        // MARK: 点击

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let map = map else { return }
            let p = g.location(in: map)

            // 手绘模式：点哪里就在哪里加节点
            if drawMode {
                if let c = map.coordinate(at: p) { onTapMap(c) }
                return
            }

            // 普通模式：点在线条附近 → 切换选中路线
            var bestId: String?
            var bestD = CGFloat.greatestFiniteMagnitude
            for r in routes where r.points.count >= 2 {
                let stride = max(1, r.points.count / 400)
                var i = 0
                while i < r.points.count {
                    let pt = r.points[i]
                    if let sp = map.screenPoint(for: CLLocationCoordinate2D(latitude: pt[1], longitude: pt[0])) {
                        let dx = sp.x - p.x
                        let dy = sp.y - p.y
                        let d = (dx * dx + dy * dy).squareRoot()
                        if d < bestD { bestD = d; bestId = r.id }
                    }
                    i += stride
                }
            }
            if let id = bestId, bestD < 30 { onTapRoute(id) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

#endif

// MARK: - 地图容器：兼容版不链接高德原生 SDK

struct MapContainerView: View {
    @ObservedObject var vm: RouteViewModel

    var body: some View {
        #if canImport(MAMapKit) && canImport(AMapFoundationKit)
        if vm.mapMode == .amap && AMapConfig.nativeMapAvailable {
            AMapNativeView(vm: vm)
        } else {
            appleMap
        }
        #else
        appleMap
        #endif
    }

    private var appleMap: some View {
        AppleMapView(
            routes: vm.candidates,
            selectedId: vm.selectedId,
            fitToken: vm.fitToken,
            startName: vm.resolvedOrigin?.name ?? "起点",
            endName: vm.resolvedDestination?.name ?? "终点",
            waypoints: vm.resolvedWaypoints,
            drawPoints: vm.displayDrawPoints,
            drawGaps: vm.drawGaps,
            drawMode: vm.drawMode,
            onTap: { id in vm.select(id) },
            onTapMap: { vm.addDrawPoint($0) }
        )
    }
}
