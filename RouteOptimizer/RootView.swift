import SwiftUI

/// 根视图：地图在最底层，设置面板浮在地图上方，上拉显示/下拉隐藏。
struct RootView: View {

    @StateObject private var vm = RouteViewModel()

    var body: some View {
        ZStack(alignment: .bottom) {
            // 1. 地图（最底层）
            AMapView(showOverlays: $vm.isPanelVisible)
                .ignoresSafeArea()

            // 2. 顶部状态栏
            VStack {
                topBar
                Spacer()
            }

            // 3. 底部设置浮层（上拉显示/下拉隐藏）
            if vm.isPanelVisible {
                settingsPanel
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: vm.isPanelVisible)
        .onAppear {
            vm.speechController.onResult = { text in
                vm.description = text
            }
        }
    }

    // MARK: - 顶部栏

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("路线选优").font(.headline)
                Text("道路占比 · 路线策略 · AI 智能规划").font(.caption2).foregroundColor(.secondary)
            }
            Spacer()
            if !vm.statusMessage.isEmpty {
                Text(vm.statusMessage)
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.9))
                    .cornerRadius(8)
                    .lineLimit(1)
            }
            Button {
                withAnimation { vm.isPanelVisible.toggle() }
            } label: {
                Image(systemName: vm.isPanelVisible ? "chevron.down" : "chevron.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.9))
                    .clipShape(Circle())
                    .shadow(radius: 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    // MARK: - 底部设置浮层

    private var settingsPanel: some View {
        ScrollView {
            VStack(spacing: 16) {
                // 拖动指示条
                Capsule()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(width: 40, height: 5)
                    .padding(.top, 8)

                // 描述 + AI 智能规划 + 语音
                descriptionSection

                // 起终点
                placeSection

                // 路线策略（放在 AI 智能规划下方）
                policySection

                // 道路占比（结果展示）
                roadShareSection

                // 算路按钮
                Button(action: vm.calculate) {
                    Text(vm.isCalculating ? "算路中…" : "开始算路")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
                .disabled(vm.isCalculating)

                // 路线结果列表（若有）
                if !vm.candidates.isEmpty {
                    resultSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .frame(maxHeight: UIScreen.main.bounds.height * 0.72)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.systemBackground))
                .shadow(radius: 10)
        )
        .ignoresSafeArea(edges: .bottom)
    }

    // MARK: - 描述 + AI 智能规划 + 语音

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
                Button(action: { vm.speechController.toggle() }) {
                    HStack(spacing: 6) {
                        Image(systemName: vm.speechController.isListening ? "waveform" : "mic.fill")
                        Text(vm.speechController.isListening ? "正在听…" : "语音输入")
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

    // MARK: - 起终点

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

            HStack {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                TextField("终点（厂区、乡镇或地址）", text: $vm.destinationText)
            }
            .padding(10)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(8)
        }
    }

    // MARK: - 路线策略

    private var policySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("路线策略").font(.subheadline.weight(.bold))
            Text("多选，AI 智能规划会参考所选策略").font(.caption).foregroundColor(.secondary)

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
                            .background(vm.policies[i].isOn ? Color.blue : Color(.secondarySystemBackground))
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
                Text("AI 规划结果").font(.caption).foregroundColor(.secondary)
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

    // MARK: - 结果列表

    private var resultSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("路线方案").font(.subheadline.weight(.bold))
            ForEach(vm.candidates) { c in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(c.label).font(.subheadline.weight(.bold))
                        Text("\(c.distanceKm, specifier: "%.1f") km · \(c.durationMin) 分钟 · ¥\(c.tolls, specifier: "%.0f")")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    if c.isAIChoice {
                        Text("✦ AI 推荐").font(.caption).foregroundColor(.purple)
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground))
                .cornerRadius(10)
            }
        }
    }
}

// MARK: - 颜色十六进制扩展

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
