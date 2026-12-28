import AVFoundation
import Speech
import SwiftUI

/// Records and transcribes; the keyboard picks the text up when the user goes back.
final class Dictation: ObservableObject {
    @Published var text = ""
    @Published var level: CGFloat = 0
    @Published var problem: String?
    @Published var running = false
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var fixed = ""

    func start(_ locale: String) {
        problem = nil
        SFSpeechRecognizer.requestAuthorization { st in
            AVAudioSession.sharedInstance().requestRecordPermission { mic in
                DispatchQueue.main.async {
                    guard st == .authorized, mic else { self.problem = T("Consenti microfono e riconoscimento vocale in Impostazioni → Expressive.", "Allow the microphone and speech recognition in Settings → Expressive."); return }
                    self.begin(locale)
                }
            }
        }
    }

    private func begin(_ locale: String) {
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)) ?? SFSpeechRecognizer(), rec.isAvailable else { problem = T("Dettatura non disponibile per questa lingua", "Dictation is not available for this language"); return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .measurement, options: .duckOthers)
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.shouldReportPartialResults = true
            r.addsPunctuation = true
            if rec.supportsOnDeviceRecognition { r.requiresOnDeviceRecognition = true }
            request = r
            let node = engine.inputNode
            node.removeTap(onBus: 0)
            node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { [weak self] b, _ in
                r.append(b)
                guard let d = b.floatChannelData?[0], b.frameLength > 0 else { return }
                var sum: Float = 0
                for i in 0..<Int(b.frameLength) { sum += d[i] * d[i] }
                let v = CGFloat(min(1, sqrt(sum / Float(b.frameLength)) * 9))
                DispatchQueue.main.async { self?.level = v }
            }
            engine.prepare()
            try engine.start()
            running = true
            fixed = text.isEmpty ? "" : text + " "
            task = rec.recognitionTask(with: r) { [weak self] res, err in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let t = res?.bestTranscription.formattedString, !t.isEmpty { self.text = self.fixed + t }
                    if err != nil || res?.isFinal == true { self.stop() }
                }
            }
        } catch { problem = error.localizedDescription }
    }

    func stop() {
        guard running else { return }
        running = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct VoiceView: View {
    let request: VoiceRequest
    @EnvironmentObject var store: SettingsStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var mode
    @StateObject private var d = Dictation()
    @State private var busy = false
    @State private var done = false

    var body: some View {
        let p = AppPalette(store.value, mode).scheme
        VStack(spacing: 24) {
            HStack { Spacer(); Button { d.stop(); dismiss() } label: { Image(systemName: "xmark").font(.title3.bold()).padding(12) }.accessibilityLabel(T("Chiudi", "Close")) }
            ScrollView { Text(d.problem ?? (d.text.isEmpty ? T("Parla pure…", "Go ahead, speak…") : d.text)).font(.system(.title2, design: .rounded).weight(.semibold)).foregroundColor(p.onSurface.color).frame(maxWidth: .infinity, alignment: .leading) }
            if done { Text(T("Fatto! Torna all'app con «◀︎» in alto a sinistra: il testo si inserisce da solo.", "Done! Go back with “◀︎” at the top left: the text is inserted for you.")).multilineTextAlignment(.center).foregroundColor(p.primary.color).bold() }
            Button { d.running ? finish() : restart() } label: {
                ZStack {
                    ExpressiveShape(id: d.running ? "COOKIE_12" : "CIRCLE").fill(p.primaryContainer.color).frame(width: 150, height: 150).scaleEffect(1 + d.level * 0.35).animation(.easeOut(duration: 0.12), value: d.level)
                    ExpressiveShape(id: store.value.shape).fill(p.primary.color).frame(width: 112, height: 112)
                    if busy { ProgressView().tint(p.onPrimary.color) } else { Image(systemName: d.running ? "checkmark" : "mic.fill").font(.system(size: 40, weight: .bold)).foregroundColor(p.onPrimary.color) }
                }
            }.disabled(busy).accessibilityLabel(d.running ? T("Fine", "Finish") : T("Registra", "Record"))
            Toggle(T("Pulisci il testo con l'IA", "Clean the text up with AI"), isOn: $store.value.voiceCleanup).tint(p.primary.color)
        }
        .padding(24)
        .background(p.background.color.ignoresSafeArea())
        .onAppear { d.start(locale) }
        .onDisappear { d.stop() }
    }
    private var locale: String { store.value.voiceLanguage == "AUTO" ? request.language : store.value.voiceLanguage }
    private func restart() { done = false; d.start(locale) }

    private func finish() {
        d.stop()
        busy = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)     // the last words arrive just after the microphone stops
            var out = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if store.value.voiceCleanup, !out.isEmpty, AI.hasModel(store.value), let clean = try? await AI.run(.dictation, text: out, settings: store.value, language: String(locale.prefix(2))).0 { out = clean; d.text = clean }
            busy = false
            guard !out.isEmpty else { return }
            AppGroup.defaults.set(out, forKey: "voice.text")
            AppGroup.defaults.set(Date().timeIntervalSince1970, forKey: "voice.time")
            done = true
        }
    }
}
