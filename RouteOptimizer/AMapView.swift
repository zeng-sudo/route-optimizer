import SwiftUI
import CoreLocation
import MAMapKit

/// 高德地图的 SwiftUI 封装（UIViewRepresentable）。
/// 地图处于最底层，上面的控件浮在其上方。
struct AMapView: UIViewRepresentable {

    @Binding var showOverlays: Bool

    func makeUIView(context: Context) -> MAMapView {
        let mapView = MAMapView(frame: .zero)
        mapView.zoomLevel = 9
        mapView.isShowsUserLocation = true
        mapView.userTrackingMode = .none
        mapView.setCenter(CLLocationCoordinate2D(latitude: 34.5, longitude: 113.5), animated: false)
        mapView.delegate = context.coordinator
        return mapView
    }

    func updateUIView(_ mapView: MAMapView, context: Context) {
        // 占位：后续根据状态更新路线叠加等
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, MAMapViewDelegate {
        // 后续处理点击、长按（自绘路线）等
    }
}
