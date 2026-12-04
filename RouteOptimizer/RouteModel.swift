import Foundation
import UIKit
import SwiftUI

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
        RoutePolicy(id: 15, label: "不走高速、避免拥堵"),
        RoutePolicy(id: 16, label: "不走高速、避免收费"),
        RoutePolicy(id: 14, label: "避免收费"),
        RoutePolicy(id: 12, label: "避免拥堵")
    ]

    static func policyName(_ id: Int) -> String {
        id == 99 ? "智能混合" : (all.first(where: { $0.id == id })?.label ?? "策略 \(id)")
    }
}

// MARK: - 路线配色

/// 路线调色板：颜色按「路线序号」取，而不是按策略。
/// 同一种策略可能算出多条备选路线，若按策略取色它们会撞色，这就是之前地图上看不出区别的原因。
enum RoutePalette {
    /// 普通规划路线循环使用的前 8 色
    static let plannedHex = [
        "#2563eb", // 蓝
        "#ef4444", // 红
        "#16a34a", // 绿
        "#f97316", // 橙
        "#9333ea", // 紫
        "#0d9488", // 青
        "#db2777", // 粉
        "#ca8a04", // 琥珀
    ]
    static let plannedCount = plannedHex.count
    /// 手绘路线专用（白边 + 深色，和规划路线区分开）
    static let drawnHex = "#111827"

    static func hex(_ index: Int) -> String {
        let n = plannedCount
        return plannedHex[((index % n) + n) % n]
    }

    static func color(_ index: Int) -> Color { Color(hex: hex(index)) }
    static func uiColor(_ index: Int) -> UIColor { UIColor(hex: hex(index)) }

    static var drawnUIColor: UIColor { UIColor(hex: drawnHex) }
    static var drawnColor: Color { Color(hex: drawnHex) }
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
        RoadShare(key: "county", label: "县乡道路", colorHex: "#22c55e"),
        RoadShare(key: "other", label: "城市及其他道路", colorHex: "#64748b"),
        RoadShare(key: "unknown", label: "未识别道路", colorHex: "#94a3b8")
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
    var poiID: String = ""
}

// MARK: - 出行方式（手绘路线）

/// 手绘路线相邻节点之间沿道路连接时使用的出行方式
enum DrawTravel: String, CaseIterable, Identifiable {
    case driving = "驾车"
    case walking = "步行"
    case cycling = "骑行"

    var id: String { rawValue }

    /// 高德 URI API 的出行方式参数 t：0 驾车 / 2 步行 / 3 骑行
    var uriType: Int {
        switch self {
        case .driving: return 0
        case .walking: return 2
        case .cycling: return 3
        }
    }

    /// 高德网页版导航的 mode 参数
    var webMode: String {
        switch self {
        case .driving: return "car"
        case .walking: return "walk"
        case .cycling: return "ride"
        }
    }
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
    var segmentPreferencePenalty: Double = 0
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
    /// 调色板序号（每条路线不同，地图 / 卡片 / 底部条保持一致）
    var colorIndex: Int = 0
    /// 是否为用户在地图上手绘的路线
    var isUserDrawn: Bool = false
    /// 手绘路线的节点数
    var nodeCount: Int = 0
    var navigationStops: [PlacePoint] = []
    var navigationTravel: DrawTravel = .driving

    var shareList: [RoadShare] { RoadShare.list(from: shares) }
    var summary: String {
        let base = "约 \(String(format: "%.1f", distanceKm)) 公里 · \(durationMin) 分钟"
        if isUserDrawn {
            return "\(nodeCount) 个节点 · " + base
        }
        return base + (tolls > 0 ? " · 过路费约 ¥\(Int(tolls))" : " · 无过路费")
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
    case amap    // 高德原生 SDK（iOS Key，默认）
    case apple   // 苹果地图（MapKit 兜底：高德地图加载失败时自动降级）
}

// MARK: - 颜色转换

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: s).scanHexInt64(&int)
        let r, g, b: UInt64
        switch s.count {
        case 6:
            (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (0, 0, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }
}

extension UIColor {
    convenience init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: s).scanHexInt64(&int)
        self.init(
            red: CGFloat((int >> 16) & 0xFF) / 255,
            green: CGFloat((int >> 8) & 0xFF) / 255,
            blue: CGFloat(int & 0xFF) / 255,
            alpha: 1
        )
    }
}
