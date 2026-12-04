import SwiftUI

struct APISettingsView: View {
    @ObservedObject var vm: RouteViewModel
    @Environment(\.presentationMode) private var presentationMode
    @State private var iosKey = RuntimeCredentials.value("amapIOSKey")
    @State private var webKey = RuntimeCredentials.value("amapWebServiceKey")
    @State private var jsKey = RuntimeCredentials.value("amapJSKey")
    @State private var securityCode = RuntimeCredentials.value("amapSecurityCode")
    @State private var doubaoKey = RuntimeCredentials.value("doubaoAPIKey")
    @State private var openAIKey = RuntimeCredentials.value("openAIKey")
    @State private var openAIModel = RuntimeCredentials.value("openAIModel").isEmpty ? "gpt-4.1-mini" : RuntimeCredentials.value("openAIModel")
    @State private var error = ""
    @State private var confirmNative = false

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("高德地图")) {
                    field("iOS 地图 Key", text: $iosKey)
                    Text("Bundle ID: com.routeoptimizer.app").font(.caption)
                    field("Web 服务 Key（优先，可选）", text: $webKey)
                    field("JS API Key", text: $jsKey)
                    field("JS 安全密钥", text: $securityCode)
                }
                Section(header: Text("豆包 AI")) {
                    field("豆包 API Key", text: $doubaoKey)
                }
                Section(header: Text("GPT（可选，与豆包协作）")) {
                    field("OpenAI API Key", text: $openAIKey)
                    TextField("GPT 模型名称", text: $openAIModel).autocapitalization(.none).disableAutocorrection(true)
                    Text("启用后会向 OpenAI 发送路线描述与候选路线摘要；API 独立计费。豆包不可用时 GPT 作为解析备用。").font(.caption)
                }
                Section(header: Text("地图与保存")) {
                    Text(AMapConfig.nativeSDKIncluded ? "完整版：默认安全启动，手动启用高德底图。" : "轻量兼容版：使用苹果底图，高德算路不受影响。")
                        .font(.caption)
                    Button("保存并使用苹果地图") { save(native: false) }
                    if AMapConfig.nativeSDKIncluded {
                        Button("保存并启用高德原生地图") { confirmNative = true }
                            .disabled(iosKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if !error.isEmpty { Text(error).foregroundColor(.red).font(.caption) }
                    Text("密钥仅保存在本机应用私有目录。高德底图初始化若导致闪退，重新打开默认回到苹果地图。")
                        .font(.caption)
                }
            }
            .navigationTitle("API 与地图设置")
            .navigationBarItems(trailing: Button("关闭") { presentationMode.wrappedValue.dismiss() })
            .alert(isPresented: $confirmNative) {
                Alert(title: Text("启用高德原生地图"),
                      message: Text("启用后将调用高德地图 SDK，并按照其隐私政策处理地图服务相关数据。是否同意并启用？"),
                      primaryButton: .default(Text("同意并启用")) { save(native: true) },
                      secondaryButton: .cancel())
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        SecureField(title, text: text)
            .autocapitalization(.none)
            .disableAutocorrection(true)
    }

    private func save(native: Bool) {
        do {
            try RuntimeCredentials.save([
                "amapIOSKey": iosKey, "amapWebServiceKey": webKey,
                "amapJSKey": jsKey, "amapSecurityCode": securityCode, "doubaoAPIKey": doubaoKey,
                "openAIKey": openAIKey, "openAIModel": openAIModel
            ])
            if native && AMapConfig.nativeMapAvailable {
                AMapConfig.setupNativeSDK()
                vm.mapMode = .amap
            } else {
                vm.mapMode = .apple
            }
            vm.statusMessage = "API 设置已保存在本机"
            presentationMode.wrappedValue.dismiss()
        } catch {
            self.error = "保存失败，请确认手机已解锁并重试。"
        }
    }
}
