import SwiftUI

/// 根视图：地图在最底层，设置面板浮在地图上方，上拉显示/下拉隐藏。
struct RootView: View {

    @StateObject private var vm = RouteViewModel()
    @State private var showAPISettings = false
    /// 主题：light / dark（持久化）
    @AppStorage("appTheme") private var theme = "light"

    private var isDark: Bool { theme == "dark" }

    var body: some View {
        ZStack(alignment: .bottom) {
            // 1. 地图（最底层）：高德原生 SDK / 苹果地图兜底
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

            // 3. 底部：手绘工具条 / 设置浮层 / 路线摘要条
            if vm.drawMode {
                drawToolbar
                    .transition(.move(edge: .bottom))
            } else if vm.isPanelVisible {
                settingsPanel
                    .transition(.move(edge: .bottom))
            } else if let c = vm.selectedRoute {
                compactBar(c)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: vm.isPanelVisible)
        .animation(.easeInOut(duration: 0.25), value: vm.drawMode)
        .preferredColorScheme(isDark ? .dark : .light)
        .sheet(isPresented: $showAPISettings) { APISettingsView(vm: vm) }
    }

    // MARK: - 顶部栏

    private var topBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("路线选优").font(.headline)
                Text("道路占比 · 路线策略 · AI 智能规划").font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            Button { showAPISettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Color(.systemBackground).opacity(0.92))
                    .clipShape(Circle())
            }
            .accessibilityLabel("API 与地图设置")
            // 手绘路线开关
            Button {
                if vm.drawMode { vm.endDraw() } else { vm.beginDraw() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "scribble.variable")
                    Text(vm.drawMode ? "手绘中" : "手绘")
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(vm.drawMode ? .white : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(vm.drawMode ? Color(hex: "#111827") : Color(.systemBackground).opacity(0.92))
                .clipShape(Capsule())
                .shadow(radius: 2)
            }
            Button {
                theme = isDark ? "light" : "dark"
            } label: {
                Image(systemName: isDark ? "sun.max.fill" : "moon.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(width: 34, height: 34)
                    .background(Color(.systemBackground).opacity(0.92))
                    .clipShape(Circle())
                    .shadow(radius: 2)
            }
            if !vm.drawMode {
                Button {
                    withAnimation { vm.isPanelVisible.toggle() }
                } label: {
                    Image(systemName: vm.isPanelVisible ? "chevron.down" : "chevron.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.primary)
                        .frame(width: 36, height: 36)
                        .background(Color(.systemBackground).opacity(0.92))
                        .clipShape(Circle())
                        .shadow(radius: 2)
                }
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
        .background(Color(.systemBackground).opacity(0.94))
        .cornerRadius(10)
        .shadow(radius: 3)
        .padding(.horizontal, 12)
    }

    // MARK: - 手绘工具条

    private var drawToolbar: some View {
        VStack(spacing: 10) {
            Capsule()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 40, height: 5)
                .padding(.top, 8)

            HStack {
                Text("手绘路线").font(.subheadline.weight(.bold))
                Spacer()
                Text(drawStatus)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Picker("出行方式", selection: Binding(get: { vm.drawTravel }, set: { vm.setDrawTravel($0) })) {
                ForEach(DrawTravel.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(SegmentedPickerStyle())

            Text("点击地图添加节点，相邻节点之间自动沿\(vm.drawTravel.rawValue)道路连接；可加任意多个节点，最后点「完成」")
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Button { vm.undoDrawPoint() } label: {
                    Label("撤销", systemImage: "arrow.uturn.backward")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(10)
                }
                .disabled(vm.drawPoints.isEmpty)

                Button { vm.clearDraw() } label: {
                    Label("清空", systemImage: "trash")
                        .font(.subheadline)
                        .foregroundColor(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.red.opacity(0.1))
                        .cornerRadius(10)
                }
                .disabled(vm.drawPoints.isEmpty)

                Button { vm.endDraw() } label: {
                    Text("完成")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color(hex: "#111827"))
                        .cornerRadius(10)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemBackground))
                .shadow(radius: 8)
        )
        .padding(.horizontal, 8)
    }

    private var drawStatus: String {
        if vm.drawPending > 0 { return "匹配道路中…（\(vm.drawPending) 段）" }
        return "已点 \(vm.drawPoints.count) 处"
    }

    // MARK: - 底部路线摘要条（面板收起时显示）

    private func compactBar(_ c: CandidateRoute) -> some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 40, height: 5)
                .padding(.top, 8)

            HStack(spacing: 10) {
                Circle().fill(routeColor(c)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(c.label).font(.subheadline.weight(.bold)).lineLimit(1)
                        if c.isAIChoice {
                            Text("✦ 综合推荐").font(.caption2).foregroundColor(.purple)
                        }
                    }
                    Text(c.summary).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                navigationMenu(c, compact: true)
            }

            HStack {
                if c.isUserDrawn {
                    Text("手绘路线：点右上角「手绘」可继续添加节点")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                } else {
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
                drawEntry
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
                .disabled(vm.isCalculating || vm.isPlanning || vm.drawMode)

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
                .disabled(vm.isPlanning || vm.isCalculating || vm.drawMode)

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

            if vm.waypoints.count < 8 {
                Button {
                    vm.waypoints.append("")
                } label: {
                    Label("添加途经点", systemImage: "plus.circle")
                        .font(.caption)
                }
            }
        }
    }

    // MARK: - 手绘入口

    private var drawEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("手绘路线").font(.subheadline.weight(.bold))
            Button(action: vm.beginDraw) {
                HStack(spacing: 8) {
                    Image(systemName: "scribble.variable")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.drawPoints.isEmpty ? "在地图上点选节点" : "继续手绘（已有 \(vm.drawPoints.count) 个节点）")
                            .font(.subheadline.weight(.semibold))
                        Text("点起点、点终点……可分无数段，每段自动沿道路匹配")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                }
                .foregroundColor(.primary)
                .padding(12)
                .background(Color(hex: "#111827").opacity(0.06))
                .cornerRadius(10)
            }
        }
    }

    // MARK: - 路线策略

    private var policySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("收费策略").font(.subheadline.weight(.bold))
            Text("收费与道路独立；已有路线时自动重新算路").font(.caption).foregroundColor(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(vm.policies.indices, id: \.self) { i in
                    Button {
                        vm.choosePolicy(vm.policies[i].id)
                    } label: {
                        Text(vm.policies[i].label)
                            .font(.footnote)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity)
                            .background(vm.policies[i].isOn ? Color.blue : Color(.secondarySystemBackground))
                            .foregroundColor(vm.policies[i].isOn ? .white : .primary)
                            .cornerRadius(18)
                    }
                    .disabled(vm.isPlanning || vm.isCalculating || vm.drawMode)
                }
            }
            Text("道路策略（多选）").font(.subheadline.weight(.bold)).padding(.top,4)
            Text("优先所选道路；取消高速则禁用已识别高速。县乡道含城市和其他道路。").font(.caption).foregroundColor(.secondary)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:75),spacing:8)],spacing:8) {
                ForEach(RoadStrategy.keys.indices,id:\.self) { i in
                    let key = RoadStrategy.keys[i]
                    Button { vm.toggleRoad(key) } label: {
                        Text(RoadStrategy.labels[i])
                            .font(.footnote).padding(.vertical,7).frame(maxWidth:.infinity)
                            .background(vm.selectedRoads.contains(key) ? Color.blue : Color(.secondarySystemBackground))
                            .foregroundColor(vm.selectedRoads.contains(key) ? .white : .primary).cornerRadius(18)
                    }.disabled(vm.isPlanning || vm.isCalculating || vm.drawMode)
                }
            }
            Button { vm.toggleCongestion() } label: {
                Label("避免拥堵",systemImage:vm.avoidCongestion ? "checkmark.square.fill" : "square")
                    .font(.footnote)
            }.disabled(vm.isPlanning || vm.isCalculating || vm.drawMode)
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
                Text("规划后显示四类道路占比；城市及未识别道路合并至县乡道")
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
                Text("每条路线一个颜色，点卡片选中").font(.caption2).foregroundColor(.secondary)
            }
            ForEach(vm.candidates) { c in
                routeCard(c)
            }
        }
    }

    private func routeColor(_ c: CandidateRoute) -> Color {
        c.isUserDrawn ? RoutePalette.drawnColor : RoutePalette.color(c.colorIndex)
    }

    private func routeCard(_ c: CandidateRoute) -> some View {
        let selected = c.id == vm.selectedId
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(routeColor(c)).frame(width: 10, height: 10)
                Text(c.label).font(.subheadline.weight(.bold))
                if c.isAIChoice {
                    Text("✦ 综合推荐").font(.caption).foregroundColor(.purple)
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

            Text("高德会根据控制点重新算路，不保证完全复现。")
                .font(.caption2).foregroundColor(.secondary)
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

                navigationMenu(c, compact: false)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Color.blue.opacity(0.06) : Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selected ? routeColor(c) : Color.clear, lineWidth: 1.5)
        )
        .onTapGesture { vm.select(c.id) }
    }

    private func navigationMenu(_ c: CandidateRoute, compact: Bool) -> some View {
        Menu {
            if c.canSendWhole {
                Button(c.isUserDrawn ? "按全部手绘节点重新算路" : "发送整条路线") { vm.sendToAMap(c) }
                if c.navigationStops.count <= (c.navigationTravel == .driving ? 3 : 2) {
                    Button("备用：网页入口重新算路") { vm.sendToAMap(c,web:true) }
                }
            }
            if c.navigationBatches.count > 1 {
                ForEach(c.navigationBatches.indices,id:\.self) { i in
                    Button("第 \(i+1) 批（保留全部节点）") { vm.sendToAMap(c,batch:i) }
                }
            }
            if c.navigationStops.count > 2 {
                ForEach(0..<(c.navigationStops.count-1),id:\.self) { i in
                    Button("第 \(i+1) 段：\(c.navigationStops[i].name) → \(c.navigationStops[i+1].name)") {
                        vm.sendToAMap(c,segment:i)
                    }
                }
            }
        } label: {
            sendLabel(compact ? "去高德" : "发送到高德")
        }.disabled(c.navigationStops.count < 2)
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
