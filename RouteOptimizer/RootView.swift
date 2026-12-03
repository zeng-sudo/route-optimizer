import SwiftUI

/// 根视图：地图在最底层，设置面板浮在地图上方，上拉显示/下拉隐藏。
struct RootView: View {

    @StateObject private var vm = RouteViewModel()

    var body: some View {
        ZStack(alignment: .bottom) {
            // 1. 地图（最底层）：高德 JS API / 苹果地图兜底
            MapContainerView(vm: vm)
                .ignoresSafeArea()

            // 2. 顶部栏 + 状态提示
            VStack(spacing: 6) {
                topBar
                if !vm.statusMessage.isEmpty {
                    statusPill(vm.statusMessage) { vm.statusMessage = "" }
                }
                if !vm.mapNote.isEmpty {
                    Text(vm.mapNote)
                        .font(.caption2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.55))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                        .lineLimit(2)
                }
                Spacer()
            }

            // 3. 底部：设置浮层（上拉显示/下拉隐藏）或 路线摘要条
            if vm.isPanelVisible {
                settingsPanel
                    .transition(.move(edge: .bottom))
            } else if let c = vm.selectedRoute {
                compactBar(c)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: vm.isPanelVisible)
    }

    // MARK: - 顶部栏

    private var topBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("路线选优").font(.headline)
                Text("道路占比 · 路线策略 · AI 智能规划").font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            Button { vm.toggleMapMode() } label: {
                Text(vm.mapMode == .amap ? "地图 · 高德" : "地图 · 苹果")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.92))
                    .clipShape(Capsule())
                    .shadow(radius: 2)
            }
            Button {
                withAnimation { vm.isPanelVisible.toggle() }
            } label: {
                Image(systemName: vm.isPanelVisible ? "chevron.down" : "chevron.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.92))
                    .clipShape(Circle())
                    .shadow(radius: 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func statusPill(_ text: String, onClose: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text)
                .font(.caption)
                .foregroundColor(.primary)
                .lineLimit(4)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.94))
        .cornerRadius(10)
        .shadow(radius: 3)
        .padding(.horizontal, 12)
    }

    // MARK: - 底部路线摘要条（面板收起时显示）

    private func compactBar(_ c: CandidateRoute) -> some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 40, height: 5)
                .padding(.top, 8)

            HStack(spacing: 10) {
                Circle().fill(policyColor(c.policy)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(c.label).font(.subheadline.weight(.bold)).lineLimit(1)
                        if c.isAIChoice {
                            Text("✦ AI 推荐").font(.caption2).foregroundColor(.purple)
                        }
                    }
                    Text(c.summary).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { vm.sendToAMap(c) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "location.fill")
                        Text("去高德导航")
                    }
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(10)
                }
            }

            HStack {
                Button("展开选择其他路线") {
                    withAnimation { vm.isPanelVisible = true }
                }
                .font(.caption)
                .foregroundColor(.blue)
                Spacer()
                Text("共 \(vm.candidates.count) 条 · 点地图线条可切换")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemBackground))
                .shadow(radius: 8)
        )
        .padding(.horizontal, 8)
    }

    // MARK: - 底部设置浮层

    private var settingsPanel: some View {
        ScrollView {
            VStack(spacing: 16) {
                Capsule()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(width: 40, height: 5)
                    .padding(.top, 8)

                descriptionSection
                placeSection
                policySection

                Button(action: vm.calculate) {
                    Text(calcButtonText)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
                .disabled(vm.isCalculating)

                roadShareSection

                if !vm.candidates.isEmpty {
                    resultSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .frame(maxHeight: UIScreen.main.bounds.height * 0.75)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.systemBackground))
                .shadow(radius: 10)
        )
        .ignoresSafeArea(edges: .bottom)
    }

    private var calcButtonText: String {
        if vm.isCalculating { return "算路中…" }
        if vm.isRecommending { return "AI 择优中…" }
        return vm.candidates.isEmpty ? "开始算路" : "重新算路"
    }

    // MARK: - 描述 + 语音 + AI 智能规划

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("说出你想走的路").font(.subheadline.weight(.bold))
            TextEditor(text: $vm.description)
                .frame(height: 70)
                .padding(6)
                .background(Color(.secondarySystemBackground))
                .cornerRadius(8)
                .overlay(
                    Group {
                        if vm.description.isEmpty {
                            Text("例如：从郑州去洛阳，尽量走国道省道别上高速…")
                                .foregroundColor(.secondary)
                                .padding(10)
                                .allowsHitTesting(false)
                        }
                    }, alignment: .topLeading
                )

            HStack(spacing: 10) {
                // 语音按钮
                Button(action: vm.toggleSpeech) {
                    HStack(spacing: 6) {
                        Image(systemName: vm.speechController.isListening ? "waveform" : "mic.fill")
                        Text(vm.speechController.isListening ? "结束" : "语音输入")
                    }
                    .font(.subheadline)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .background(vm.speechController.isListening ? Color.red : Color.gray.opacity(0.15))
                    .foregroundColor(vm.speechController.isListening ? .white : .primary)
                    .cornerRadius(10)
                }

                // AI 智能规划
                Button(action: vm.smartPlan) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text(vm.isPlanning ? "规划中…" : "AI 智能规划")
                    }
                    .font(.subheadline.weight(.bold))
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .background(Color.purple)
                    .foregroundColor(.white)
                    .cornerRadius(10)
                }
                .disabled(vm.isPlanning)

                Spacer(minLength: 0)
            }

            // AI 解析结果说明
            if let interp = vm.aiPlan?.interpretation, !interp.isEmpty {
                Text(interp)
                    .font(.caption)
                    .foregroundColor(.purple)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.08))
                    .cornerRadius(8)
            }
        }
    }

    // MARK: - 起终点 + 途经点

    private var placeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("起终点").font(.subheadline.weight(.bold))
            HStack {
                Circle().fill(Color.green).frame(width: 8, height: 8)
                TextField("起点（厂区、乡镇或地址）", text: $vm.originText)
            }
            .padding(10)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(8)

            ForEach(vm.waypoints.indices, id: \.self) { i in
                HStack {
                    Circle().fill(Color.orange).frame(width: 8, height: 8)
                    TextField("途经点 \(i + 1)", text: $vm.waypoints[i])
                    Button {
                        vm.waypoints.remove(at: i)
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundColor(.secondary)
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground))
                .cornerRadius(8)
            }

            HStack {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                TextField("终点（厂区、乡镇或地址）", text: $vm.destinationText)
            }
            .padding(10)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(8)

            if vm.waypoints.count < 3 {
                Button {
                    vm.waypoints.append("")
                } label: {
                    Label("添加途经点", systemImage: "plus.circle")
                        .font(.caption)
                }
            }
        }
    }

    // MARK: - 路线策略

    private var policySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("路线策略").font(.subheadline.weight(.bold))
            Text("多选，AI 智能规划会参考所选策略；算路时每种策略各算一条").font(.caption).foregroundColor(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(vm.policies.indices, id: \.self) { i in
                    Button {
                        vm.policies[i].isOn.toggle()
                    } label: {
                        Text(vm.policies[i].label)
                            .font(.footnote)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity)
                            .background(vm.policies[i].isOn ? policyColor(vm.policies[i].id) : Color(.secondarySystemBackground))
                            .foregroundColor(vm.policies[i].isOn ? .white : .primary)
                            .cornerRadius(18)
                    }
                }
            }
        }
    }

    // MARK: - 道路占比（结果展示）

    private var roadShareSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("道路占比").font(.subheadline.weight(.bold))
                Spacer()
                Text(vm.roadSharesSource.isEmpty ? "AI 智能规划后显示" : vm.roadSharesSource)
                    .font(.caption).foregroundColor(.secondary)
            }

            if vm.roadShares.allSatisfy({ $0.percent == 0 }) {
                Text("AI 智能规划后，这里会显示四类道路的占比结果")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ForEach(vm.roadShares) { share in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(Color(hex: share.colorHex))
                            .frame(width: 10, height: 10)
                        Text(share.label).font(.caption).frame(width: 64, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color(.secondarySystemBackground))
                                Capsule()
                                    .fill(Color(hex: share.colorHex))
                                    .frame(width: geo.size.width * CGFloat(share.percent) / 100)
                            }
                        }
                        .frame(height: 8)
                        Text("\(share.percent)%").font(.caption).frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
    }

    // MARK: - 路线结果列表

    private var resultSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("路线方案").font(.subheadline.weight(.bold))
                Spacer()
                Text("点卡片选中，再发送到高德").font(.caption2).foregroundColor(.secondary)
            }
            ForEach(vm.candidates) { c in
                routeCard(c)
            }
        }
    }

    private func routeCard(_ c: CandidateRoute) -> some View {
        let selected = c.id == vm.selectedId
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(policyColor(c.policy)).frame(width: 10, height: 10)
                Text(c.label).font(.subheadline.weight(.bold))
                if c.isAIChoice {
                    Text("✦ AI 推荐").font(.caption).foregroundColor(.purple)
                }
                if selected {
                    Text("当前")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(6)
                }
                Spacer(minLength: 0)
            }

            Text(c.summary).font(.caption).foregroundColor(.secondary)

            if !c.aiReason.isEmpty {
                Text(c.aiReason).font(.caption).foregroundColor(.purple)
            }

            miniShares(c)

            if !c.roadNames.isEmpty {
                Text("主要道路：" + c.roadNames.prefix(10).joined(separator: "、"))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Button {
                    vm.select(c.id)
                    withAnimation { vm.isPanelVisible = false }
                } label: {
                    Text(selected ? "在地图上查看" : "选择这条")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(8)
                }

                if vm.resolvedWaypoints.count > 1 {
                    Menu {
                        ForEach(0...vm.resolvedWaypoints.count, id: \.self) { i in
                            Button(i == 0
                                   ? "整条路线（含 \(vm.resolvedWaypoints.count) 个途经点）"
                                   : "第 \(i) 段：\(vm.stopName(i - 1)) → \(vm.stopName(i))") {
                                vm.sendToAMap(c, segment: i == 0 ? nil : i - 1)
                            }
                        }
                    } label: {
                        sendLabel("发送到高德")
                    }
                } else {
                    Button { vm.sendToAMap(c) } label: {
                        sendLabel("发送到高德导航")
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Color.blue.opacity(0.06) : Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selected ? Color.blue : Color.clear, lineWidth: 1)
        )
        .onTapGesture { vm.select(c.id) }
    }

    private func sendLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "square.and.arrow.up")
            Text(text)
        }
        .font(.subheadline.weight(.bold))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(Color.blue)
        .foregroundColor(.white)
        .cornerRadius(8)
    }

    private func miniShares(_ c: CandidateRoute) -> some View {
        HStack(spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(c.shareList) { s in
                        Rectangle()
                            .fill(Color(hex: s.colorHex))
                            .frame(width: max(0, geo.size.width * CGFloat(s.percent) / 100))
                    }
                }
                .cornerRadius(3)
            }
            .frame(height: 8)
            Text(c.shareList.map { "\($0.label) \($0.percent)%" }.joined(separator: " · "))
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: - 颜色

func policyColor(_ policy: Int) -> Color {
    switch policy {
    case 19: return Color(hex: "#ef4444")
    case 13: return Color(hex: "#16a34a")
    case 16: return Color(hex: "#0ea5e9")
    case 12: return Color(hex: "#d946ef")
    case 0:  return Color(hex: "#f59e0b")
    default: return Color(hex: "#2563eb")
    }
}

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
