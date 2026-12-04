import pathlib, tempfile, subprocess
root=pathlib.Path(__file__).resolve().parents[1]
src=root/'RouteOptimizer'
with tempfile.TemporaryDirectory() as tmp:
    tmp=pathlib.Path(tmp)
    model=(src/'RouteModel.swift').read_text().replace('import UIKit\n','').replace('import SwiftUI\n','')
    model=model[:model.index('// MARK: - 颜色转换')]
    a=model.index('// MARK: - 路线配色'); b=model.index('// MARK: - 道路占比'); model=model[:a]+model[b:]
    (tmp/'RouteModel.swift').write_text(model)
    for f in ['AMapService.swift','HybridPlanner.swift','SketchJunctionPlanner.swift','SketchFinalOptimizer.swift','NearbyRoadRepair.swift','URLSessionCompat.swift','DoubaoClient.swift','AIOrchestrator.swift','AMapLauncher.swift','RouteViewModel.swift']:
        s=(src/f).read_text().replace('import UIKit','import Foundation').replace('import SwiftUI','').replace('import CoreLocation','')
        if f in ['AMapService.swift','URLSessionCompat.swift','DoubaoClient.swift','AIOrchestrator.swift']:
            s=s.replace('import Foundation','import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif',1)
        (tmp/f).write_text(s)
    (tmp/'Platform.swift').write_text('''import Foundation
    enum RuntimeCredentials { static func value(_ key: String) -> String { "" } }
    enum AMapConfig { static let jsKey=""; static let securityJsCode=""; static let nativeMapAvailable=false }
    enum RoutePalette { static let plannedCount=8 }
    protocol ObservableObject {}
    @propertyWrapper struct Published<T> { var wrappedValue:T }
    struct CLLocationCoordinate2D { var latitude:Double; var longitude:Double }
    func withAnimation(_ work: () -> Void) { work() }
    final class UIApplication {
        static let shared=UIApplication()
        func canOpenURL(_ u:URL)->Bool { true }
        func open(_ u:URL,options:[String:Any],completionHandler:((Bool)->Void)?) { completionHandler?(true) }
    }
    ''')
    (tmp/'CoreTests.swift').write_text((root/'Tests'/'CoreTests.swift').read_text())
    subprocess.run(['swiftc','-swift-version','5',*map(str,tmp.glob('*.swift')),'-o',str(tmp/'test')],check=True)
    subprocess.run([str(tmp/'test')],check=True)
