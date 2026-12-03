platform :ios, '14.0'
use_frameworks!
inhibit_all_warnings!

target 'RouteOptimizer' do
  # 高德地图 3D SDK（含 MAMapKit）
  pod 'AMap3DMap'
  # 高德搜索 SDK（POI 搜索、路径规划）
  pod 'AMapSearch'
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |config|
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '14.0'
    end
  end
end
