import Foundation

// MARK: - 路线策略

/// 路线策略（用户可多选）。已按需求合并：
/// - 时间优先 + 高速优先 → 合并为「高速优先」
/// - 少走高速（不走高速+少收费）→ 改为「少走高速、避免拥堵」
struct RoutePolicy: Identifiable, Equatable {
    let id: Int          // 对应高德策略值
    let label: String
    var isOn: Bool = false

    static let all: [RoutePolicy] = [
        RoutePolicy(id: 10, label: "高德默认", isOn: true),
        RoutePolicy(id: 19, label: "高速优先"),
        RoutePolicy(id: 13, label: "不走高速"),
        RoutePolicy(id: 16, label: "少走高速、避免拥堵"),
        RoutePolicy(id: 12, label: "避免拥堵")
    ]

    static func policyName(_ id: Int) -> String {
        all.first(where: { $0.id == id })?.label ?? "策略 \(id)"
    }
}

// MARK: - 道路占比

/// 道路占比：AI 规划后 / 选中路线的**结果**展示（不再是输入偏好）
struct RoadShare: Identifiable {
    var id: String { key }
    let key: String
    let label: String
    let colorHex: String
    var percent: Int = 0   // 0-100

    static let categories: [RoadShare] = [
        RoadShare(key: "highway", label: "高速公路", colorHex: "#ef4444"),
        RoadShare(key: "national", label: "国道", colorHex: "#2563eb"),
        RoadShare(key: "provincial", label: "省道", colorHex: "#0ea5e9"),
        RoadShare(key: "county", label: "县乡道路", colorHex: "#22c55e")
    ]

    static func list(from shares: [String: Int]) -> [RoadShare] {
        categories.map { c in
            var s = c
            s.percent = shares[c.key] ?? 0
            return s
        }
    }
}

// MARK: - 地点

struct PlacePoint: Equatable {
    var name: String
    var lng: Double
    var lat: Double
    var district: String = ""
}

// MARK: - 高德算路原始结果

struct AMapStep: Equatable {
    var instruction: String
    var road: String
    var distance: Int      // 米
    var duration: Int      // 秒
    var tolls: Int         // 元
    var tollDistance: Int  // 收费路段里程（米）
    var points: [[Double]] // [lng, lat]
}

struct AMapPath: Equatable {
    var policy: Int
    var index: Int
    var distance: Int      // 米
    var duration: Int      // 秒
    var tolls: Int         // 元
    var restriction: Int   // 1 = 有限行
    var steps: [AMapStep]
    var points: [[Double]] // 全程 [lng, lat]
}

// MARK: - 候选路线

struct CandidateRoute: Identifiable {
    let id: String
    var label: String
    var policy: Int
    var distanceKm: Double
    var durationMin: Int
    var tolls: Double
    var restriction: Int
    var shares: [String: Int]        // key -> 百分比
    var roadNames: [String]
    var isAIChoice: Bool = false
    var aiReason: String = ""
    var points: [[Double]] = []
    var steps: [AMapStep] = []

    var shareList: [RoadShare] { RoadShare.list(from: shares) }
    var summary: String {
        "约 \(String(format: "%.1f", distanceKm)) 公里 · \(durationMin) 分钟" + (tolls > 0 ? " · 过路费约 ¥\(Int(tolls))" : " · 无过路费")
    }
}

// MARK: - AI 规划结果

struct AIPlanResult {
    var interpretation: String
    var origin: String?
    var destination: String?
    var waypoints: [String]
    var policies: [Int]          // AI 选定的策略
    var roadShares: [RoadShare]  // AI 预测的道路占比
    var recommendation: String?  // AI 推荐理由
    var tips: [String]
    var caveats: [String]
}

// MARK: - 地图模式

enum MapMode {
    case amap    // 高德 JS API（WKWebView）
    case apple   // 苹果地图（MapKit 兜底）
}
