import Foundation
import AVFoundation
import Speech

/// 苹果原生语音识别：中文语音转文字。
/// 首次调用会依次弹出「麦克风」和「语音识别」两个权限弹窗。
///
/// 相比旧版修复：
///  - 先显式申请麦克风权限，再申请语音识别权限，任一被拒都会给出明确提示（走 onStatus，不再覆盖描述框）；
///  - 所有状态更新回到主线程；
///  - 实时（部分）识别结果也回传，说话时描述框同步出现文字；
///  - 停止后释放音频会话，避免影响其它 App。
final class SpeechController: NSObject, ObservableObject, SFSpeechRecognizerDelegate {

    @Published private(set) var isListening = false
    @Published private(set) var recognizedText = ""

    /// 识别文本（含实时部分结果）
    var onResult: ((String) -> Void)?
    /// 状态 / 错误提示
    var onStatus: ((String) -> Void)?

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var tapInstalled = false
    private var lastEmitted = ""

    override init() {
        super.init()
        speechRecognizer?.delegate = self
    }

    /// 开始/停止语音识别（切换）
    func toggle() {
        isListening ? stop() : start()
    }

    func start() {
        guard !isListening else { return }
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            onStatus?("语音识别不可用：请在 iPhone 设置中开启 Siri 与听写")
            return
        }
        onStatus?("正在请求麦克风与语音识别权限…")

        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] micOK in
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    guard micOK else {
                        self.onStatus?("未获得麦克风权限，请到 设置 → 路线选优 中开启")
                        return
                    }
                    guard status == .authorized else {
                        self.onStatus?("未获得语音识别权限，请到 设置 → 路线选优 中开启")
                        return
                    }
                    self.beginListening()
                }
            }
        }
    }

    private func beginListening() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if #available(iOS 13.0, *) { request.requiresOnDeviceRecognition = false }
            recognitionRequest = request

            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { throw AppError("音频输入格式异常（sampleRate = 0）") }

            recognizedText = ""
            lastEmitted = ""

            recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let result = result {
                        let text = result.bestTranscription.formattedString
                        self.recognizedText = text
                        if text != self.lastEmitted {
                            self.lastEmitted = text
                            self.onResult?(text)
                        }
                        if result.isFinal { self.finish() }
                    }
                    if let error = error {
                        self.finish()
                        if self.lastEmitted.isEmpty {
                            self.onStatus?("语音识别失败：\(error.localizedDescription)")
                        }
                    }
                }
            }

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            tapInstalled = true

            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
            onStatus?("正在听，请说话…（再点一次「结束」）")
        } catch {
            teardown()
            onStatus?("语音启动失败：\(error.localizedDescription)")
        }
    }

    func stop() {
        guard isListening else { return }
        recognitionRequest?.endAudio()
        teardown()
        if !lastEmitted.isEmpty { onStatus?("语音识别完成，已填入描述") }
    }

    private func finish() {
        recognitionRequest?.endAudio()
        teardown()
    }

    private func teardown() {
        audioEngine.stop()
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
