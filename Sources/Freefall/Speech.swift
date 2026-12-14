#if os(macOS)
import AVFoundation
import Speech
import Foundation

@MainActor final class LocalSpeech {
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-GB"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var generation = UUID()

    func start(onText: @escaping (String, Bool) -> Void, onError: @escaping (String) -> Void) async throws {
        stop()
        let token = generation
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard token == generation else { throw CancellationError() }
        guard permission == .authorized else { throw SpeechFailure("Allow Speech Recognition in System Settings.") }
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        guard token == generation else { throw CancellationError() }
        guard mic else { throw SpeechFailure("Allow microphone access in System Settings.") }
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw SpeechFailure("On-device English speech recognition unavailable. Use typing instead.") }
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = true
        next.shouldReportPartialResults = true
        request = next
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechFailure("No microphone input.") }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in next.append(buffer) }
        tapInstalled = true
        task = recognizer.recognitionTask(with: next) { [weak self] result, error in
            DispatchQueue.main.async {
                guard self?.generation == token else { return }
                if let result { onText(result.bestTranscription.formattedString, result.isFinal) }
                if let error { self?.stop(); onError(error.localizedDescription) }
            }
        }
        do { engine.prepare(); try engine.start() } catch { stop(); throw error }
    }
    func stop() {
        generation = UUID()
        engine.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        request?.endAudio(); task?.cancel(); request = nil; task = nil
    }
}
struct SpeechFailure: LocalizedError { let message: String; init(_ message: String) { self.message = message }; var errorDescription: String? { message } }
#endif
