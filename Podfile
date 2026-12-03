platform :ios, '14.0'
use_frameworks!
inhibit_all_warnings!

target 'RouteOptimizer' do
  # 高德地图 3D SDK（含 MAMapKit，依赖 AMapFoundation）。
  # 用途：原生底图 + 路线绘制（iOS Key，绑定 Bundle ID com.routeoptimizer.app）。
  # 算路 / 搜索 / 地理编码不用 SDK，走 REST（JS Key + 安全密钥，见 AMapService.swift）。
  pod 'AMap3DMap', '~> 11.3'
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |config|
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '14.0'
    end
  end
end
