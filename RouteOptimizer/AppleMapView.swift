import SwiftUI
import MapKit

/// 苹果地图兜底：当高德 JS API 在 WebView 里加载失败时，用 MapKit 画同样的路线。
/// 高德返回的是 GCJ-02 坐标，苹果地图在中国大陆同样使用 GCJ-02，可直接叠加。
struct AppleMapView: UIViewRepresentable {

    let routes: [CandidateRoute]
    let selectedId: String?
    let fitToken: Int
    let startName: String
    let endName: String
    let onTap: (String) -> Void

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.mapType = .standard
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = false
        map.isPitchEnabled = false

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        let sig = routes.map { "\($0.id)#\($0.points.count)" }.joined(separator: ",")
        if sig != c.routeSig {
            // 路线集合变化：整体重绘 + 适配视野
            c.routeSig = sig
            c.selectedId = selectedId
            c.routes = routes
            c.render(map, routes: routes, selectedId: selectedId)
            c.fitToken = fitToken
        } else if selectedId != c.selectedId {
            // 仅选中项变化：只切换高亮和层级，不缩放
            c.selectedId = selectedId
            c.restyle(map, selectedId: selectedId)
        } else if fitToken != c.fitToken {
            c.fitToken = fitToken
            c.fit(map, routes: routes)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap, startName: startName, endName: endName)
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        let onTap: (String) -> Void
        let startName: String
        let endName: String
        var routes: [CandidateRoute] = []
        var routeSig = ""
        var selectedId: String?
        var fitToken = -1

        private var lineStyle: [ObjectIdentifier: (id: String, selected: Bool, color: UIColor)] = [:]
        /// 持有折线对象（移除后仍需保留，以便重新按层级添加）
        private var lineObjects: [ObjectIdentifier: MKPolyline] = [:]
        private var pinStyle: [ObjectIdentifier: (glyph: String, color: UIColor)] = [:]

        init(onTap: @escaping (String) -> Void, startName: String, endName: String) {
            self.onTap = onTap
            self.startName = startName
            self.endName = endName
        }

        // MARK: 渲染

        func render(_ map: MKMapView, routes: [CandidateRoute], selectedId: String?) {
            if !map.annotations.isEmpty { map.removeAnnotations(map.annotations) }
            if !map.overlays.isEmpty { map.removeOverlays(map.overlays) }
            lineStyle.removeAll()
            lineObjects.removeAll()
            pinStyle.removeAll()

            for r in routes {
                guard r.points.count >= 2 else { continue }
                var coords = r.points.map { CLLocationCoordinate2D(latitude: $0.count > 1 ? $0[1] : 0, longitude: $0[0]) }
                let line = MKPolyline(coordinates: &coords, count: coords.count)
                let key = ObjectIdentifier(line)
                lineStyle[key] = (r.id, r.id == selectedId, Self.color(r.policy))
                lineObjects[key] = line
            }
            addLines(map)

            guard let first = routes.first(where: { $0.points.count >= 2 }),
                  let s = first.points.first, let e = first.points.last else { return }
            addPin(map, lng: s[0], lat: s[1], title: startName, glyph: "起", color: Self.color(13))
            addPin(map, lng: e[0], lat: e[1], title: endName, glyph: "终", color: Self.color(19))

            fit(map, routes: routes)
        }

        /// 按选中状态把折线加到地图上（选中的最后加，压在最上面）
        private func addLines(_ map: MKMapView) {
            let ordered = lineStyle.sorted { ($0.value.selected ? 1 : 0) < ($1.value.selected ? 1 : 0) }
            for (key, _) in ordered {
                guard let line = lineObjects[key] else { continue }
                map.addOverlay(line, level: .aboveRoads)
            }
        }

        /// 仅切换高亮：更新样式表并重新按层级添加（不缩放）
        func restyle(_ map: MKMapView, selectedId: String?) {
            for (key, s) in lineStyle {
                lineStyle[key] = (s.id, s.id == selectedId, s.color)
            }
            if !map.overlays.isEmpty { map.removeOverlays(map.overlays) }
            addLines(map)
        }

        private func addPin(_ map: MKMapView, lng: Double, lat: Double, title: String, glyph: String, color: UIColor) {
            let a = MKPointAnnotation()
            a.coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            a.title = title
            pinStyle[ObjectIdentifier(a)] = (glyph, color)
            map.addAnnotation(a)
        }

        func fit(_ map: MKMapView, routes: [CandidateRoute]) {
            var rect = MKMapRect.null
            for r in routes where r.points.count >= 2 {
                let stride = max(1, r.points.count / 200)
                for (i, pt) in r.points.enumerated() where i % stride == 0 || i == r.points.count - 1 {
                    let p = MKMapPoint(CLLocationCoordinate2D(latitude: pt[1], longitude: pt[0]))
                    rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 1, height: 1))
                }
            }
            guard !rect.isNull else { return }
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 100, left: 40, bottom: 120, right: 40), animated: true)
        }

        static func color(_ policy: Int) -> UIColor {
            switch policy {
            case 19: return UIColor(red: 0.94, green: 0.28, blue: 0.28, alpha: 1)
            case 13: return UIColor(red: 0.09, green: 0.64, blue: 0.29, alpha: 1)
            case 16: return UIColor(red: 0.06, green: 0.65, blue: 0.91, alpha: 1)
            case 12: return UIColor(red: 0.85, green: 0.27, blue: 0.94, alpha: 1)
            case 0:  return UIColor(red: 0.96, green: 0.62, blue: 0.23, alpha: 1)
            default: return UIColor(red: 0.15, green: 0.39, blue: 0.93, alpha: 1)
            }
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            if let s = lineStyle[ObjectIdentifier(line)] {
                r.strokeColor = s.selected ? s.color : s.color.withAlphaComponent(0.55)
                r.lineWidth = s.selected ? 7 : 4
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

        // MARK: 点击路线切换

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let map = g.view as? MKMapView else { return }
            let p = g.location(in: map)
            var bestId: String?
            var bestD = CGFloat.greatestFiniteMagnitude
            for r in routes {
                guard r.points.count >= 2 else { continue }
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
            if let id = bestId, bestD < 36 { onTap(id) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
