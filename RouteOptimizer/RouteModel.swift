import Foundation
import CoreLocation

// MARK: - 路线策略

/// 路线策略（用户可多选）。已按需求合并：
/// - 时间优先 + 高速优先 → 合并为「高速优先」
/// - 少走高速（不走高速+少收费）→ 改为「少走高速、避免拥堵」
struct RoutePolicy: Identifiable, Equatable {
    let id: Int          // 对应高德策略值
    let label: String
    var isOn: Bool = false

    static let all: [RoutePolicy] = [
        RoutePolicy(id: 10, label: "高德默认"),
        RoutePolicy(id: 19, label: "高速优先"),
        RoutePolicy(id: 13, label: "不走高速"),
        RoutePolicy(id: 16, label: "少走高速、避免拥堵"),
        RoutePolicy(id: 12, label: "避免拥堵")
    ]
}

// MARK: - 道路占比

/// 道路占比：AI 规划后的**结果**展示（不再是输入偏好）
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
}

// MARK: - 地点

struct PlacePoint: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var coordinate: CLLocationCoordinate2D?

    static func == (lhs: PlacePoint, rhs: PlacePoint) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - 候选路线

struct CandidateRoute: Identifiable {
    let id: String
    var label: String
    var distanceKm: Double
    var durationMin: Int
    var tolls: Double
    var policy: Int
    var shares: [String: Int]        // key -> 百分比
    var roadNames: [String]
    var isAIChoice: Bool = false

    var shareList: [RoadShare] {
        RoadShare.categories.map { c in
            var s = c
            s.percent = shares[c.key] ?? 0
            return s
        }
    }
}

// MARK: - AI 规划结果

struct AIPlanResult {
    var interpretation: String
    var origin: String?
    var destination: String?
    var waypoints: [String]
    var policies: [Int]          // AI 选定的策略
    var roadShares: [RoadShare]  // 结果展示的道路占比
    var recommendation: String?  // AI 推荐理由
    var tips: [String]
    var caveats: [String]
}
