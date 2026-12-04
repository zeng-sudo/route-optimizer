import SwiftUI
import MapKit

/// 苹果地图兜底：顶部按钮可手动切换。功能与高德原生地图保持一致（多色路线 / 点线切换 / 手绘）。
/// 高德返回的是 GCJ-02 坐标，苹果地图在中国大陆同样使用 GCJ-02，可直接叠加。
struct AppleMapView: UIViewRepresentable {

    let routes: [CandidateRoute]
    let selectedId: String?
    let fitToken: Int
    let startName: String
    let endName: String
    let waypoints: [PlacePoint]
    let drawPoints: [PlacePoint]
    let drawGaps: [[PlacePoint]]
    let drawMode: Bool
    let onTap: (String) -> Void
    let onTapMap: (CLLocationCoordinate2D) -> Void

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.mapType = .standard
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = false
        map.isPitchEnabled = false

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        let sig = routes.map { "\($0.id)#\($0.points.hashValue)" }.joined(separator: ",")
            + "|\(drawPoints.map { [$0.lng,$0.lat] }.hashValue)#\(drawGaps.map { $0.map { [$0.lng,$0.lat] } }.hashValue)"
        if sig != c.routeSig || selectedId != c.selectedId {
            c.routeSig = sig
            c.selectedId = selectedId
            c.routes = routes
            c.drawPoints = drawPoints
            c.drawGaps = drawGaps
            c.render(map, selectedId: selectedId)
        }
        c.drawMode = drawMode
        if fitToken != c.fitToken {
            c.fitToken = fitToken
            c.fit(map)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap, onTapMap: onTapMap, startName: startName, endName: endName)
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        let onTap: (String) -> Void
        let onTapMap: (CLLocationCoordinate2D) -> Void
        let startName: String
        let endName: String
        var routes: [CandidateRoute] = []
        var drawPoints: [PlacePoint] = []
        var drawGaps: [[PlacePoint]] = []
        var drawMode = false
        var routeSig = ""
        var selectedId: String?
        var fitToken = -1

        private var lineStyle: [ObjectIdentifier: UIColor] = [:]
        private var lineWidth: [ObjectIdentifier: CGFloat] = [:]
        private var pinStyle: [ObjectIdentifier: (glyph: String, color: UIColor)] = [:]

        init(onTap: @escaping (String) -> Void, onTapMap: @escaping (CLLocationCoordinate2D) -> Void,
             startName: String, endName: String) {
            self.onTap = onTap
            self.onTapMap = onTapMap
            self.startName = startName
            self.endName = endName
        }

        // MARK: 渲染

        func render(_ map: MKMapView, selectedId: String?) {
            if !map.annotations.isEmpty { map.removeAnnotations(map.annotations) }
            if !map.overlays.isEmpty { map.removeOverlays(map.overlays) }
            lineStyle.removeAll()
            lineWidth.removeAll()
            pinStyle.removeAll()

            let ordered = routes.filter { $0.points.count >= 2 }
                .sorted { ($0.id == selectedId ? 1 : 0) < ($1.id == selectedId ? 1 : 0) }
            for r in ordered {
                let selected = r.id == selectedId
                if r.isUserDrawn {
                    addLine(map, r.points, color: .white, width: selected ? 13 : 11)
                    addLine(map, r.points, color: RoutePalette.drawnUIColor, width: selected ? 8 : 6)
                } else {
                    addLine(map, r.points, color: RoutePalette.uiColor(r.colorIndex), width: selected ? 9 : 6)
                }
            }
            for gap in drawGaps where gap.count == 2 {
                addLine(map, [[gap[0].lng, gap[0].lat], [gap[1].lng, gap[1].lat]],
                        color: UIColor(hex: "#9ca3af"), width: 3)
            }

            if let o = routes.first(where: { !$0.isUserDrawn }), let s = o.points.first, o.points.count >= 2,
               let e = o.points.last {
                addPin(map, lng: s[0], lat: s[1], title: startName, glyph: "起", color: UIColor(hex: "#16a34a"))
                addPin(map, lng: e[0], lat: e[1], title: endName, glyph: "终", color: UIColor(hex: "#ef4444"))
            }
            for (i, p) in drawPoints.enumerated() {
                let color: UIColor
                if i == 0 { color = UIColor(hex: "#16a34a") }
                else if i == drawPoints.count - 1 { color = UIColor(hex: "#ef4444") }
                else { color = UIColor(hex: "#2563eb") }
                addPin(map, lng: p.lng, lat: p.lat, title: "节点 \(i + 1)", glyph: "\(i + 1)", color: color)
            }
        }

        private func addLine(_ map: MKMapView, _ pts: [[Double]], color: UIColor, width: CGFloat) {
            guard pts.count >= 2 else { return }
            var coords = pts.map { CLLocationCoordinate2D(latitude: $0.count > 1 ? $0[1] : 0, longitude: $0[0]) }
            let line = MKPolyline(coordinates: &coords, count: coords.count)
            let key = ObjectIdentifier(line)
            lineStyle[key] = color
            lineWidth[key] = width
            map.addOverlay(line, level: .aboveRoads)
        }

        private func addPin(_ map: MKMapView, lng: Double, lat: Double, title: String, glyph: String, color: UIColor) {
            let a = MKPointAnnotation()
            a.coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            a.title = title
            pinStyle[ObjectIdentifier(a)] = (glyph, color)
            map.addAnnotation(a)
        }

        func fit(_ map: MKMapView) {
            var rect = MKMapRect.null
            var has = false
            func union(_ lng: Double, _ lat: Double) {
                let p = MKMapPoint(CLLocationCoordinate2D(latitude: lat, longitude: lng))
                let r = MKMapRect(x: p.x, y: p.y, width: 1, height: 1)
                rect = has ? rect.union(r) : r
                has = true
            }
            for r in routes where r.points.count >= 2 {
                let stride = max(1, r.points.count / 200)
                for (i, pt) in r.points.enumerated() where i % stride == 0 || i == r.points.count - 1 {
                    union(pt[0], pt[1])
                }
            }
            for p in drawPoints { union(p.lng, p.lat) }
            guard has else { return }
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 120, left: 48, bottom: 170, right: 48), animated: true)
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            let key = ObjectIdentifier(line)
            if let color = lineStyle[key] {
                r.strokeColor = color
                r.lineWidth = lineWidth[key] ?? 5
                r.lineCap = .round
                r.lineJoin = .round
            }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is MKPointAnnotation else { return nil }
            let id = "pin"
            let v = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: id)
            v.annotation = annotation
            v.canShowCallout = true
            if let s = pinStyle[ObjectIdentifier(annotation as AnyObject)] {
                v.markerTintColor = s.color
                v.glyphText = s.glyph
            }
            return v
        }

        // MARK: 点击

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let map = g.view as? MKMapView else { return }
            let p = g.location(in: map)
            if drawMode {
                onTapMap(map.convert(p, toCoordinateFrom: map))
                return
            }
            var bestId: String?
            var bestD = CGFloat.greatestFiniteMagnitude
            for r in routes where r.points.count >= 2 {
                let stride = max(1, r.points.count / 400)
                var i = 0
                while i < r.points.count {
                    let pt = r.points[i]
                    let sp = map.convert(CLLocationCoordinate2D(latitude: pt[1], longitude: pt[0]), toPointTo: map)
                    let dx = sp.x - p.x
                    let dy = sp.y - p.y
                    let d = (dx * dx + dy * dy).squareRoot()
                    if d < bestD { bestD = d; bestId = r.id }
                    i += stride
                }
            }
            if let id = bestId, bestD < 30 { onTap(id) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
