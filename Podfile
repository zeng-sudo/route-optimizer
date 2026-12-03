platform :ios, '14.0'
use_frameworks!
inhibit_all_warnings!

# v2 起不再依赖高德 iOS 原生 SDK（改用 JS Key + 高德 REST + WKWebView 承载 JS API，MapKit 兜底）。
# 保留一个空的 Podfile 只为兼容原有编译流水线（pod install 会生成 xcworkspace）；新流水线已不再需要它。
target 'RouteOptimizer' do
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |config|
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '14.0'
    end
  end
end
