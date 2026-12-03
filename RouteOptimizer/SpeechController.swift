import Foundation
import AVFoundation
import Speech

/// 苹果原生语音识别：中文语音转文字。
/// 首次调用会触发麦克风 + 语音识别权限弹窗。
final class SpeechController: NSObject, ObservableObject, SFSpeechRecognizerDelegate {

    @Published var isListening = false
    @Published var recognizedText = ""

    var onResult: ((String) -> Void)?

    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))

    override init() {
        super.init()
        speechRecognizer?.delegate = self
    }

    /// 开始/停止语音识别（切换）
    func toggle() {
        isListening ? stop() : start()
    }

    func start() {
        recognizedText = ""
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            onResult?("语音识别不可用")
            return
        }

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self?.onResult?("请在系统设置中允许语音识别权限")
                    return
                }
                self?.beginListening()
            }
        }
    }

    private func beginListening() {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
            guard let recognitionRequest = recognitionRequest else { return }
            recognitionRequest.shouldReportPartialResults = true

            let inputNode = audioEngine.inputNode
            recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
                guard let self = self else { return }
                if let result = result {
                    self.recognizedText = result.bestTranscription.formattedString
                }
                if error != nil || (result?.isFinal ?? false) {
                    self.stop()
                }
            }

            let format = inputNode.outputFormat(forBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                recognitionRequest.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
        } catch {
            stop()
            onResult?("语音启动失败：\(error.localizedDescription)")
        }
    }

    func stop() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false

        if !recognizedText.isEmpty {
            onResult?(recognizedText)
        }
    }
}
