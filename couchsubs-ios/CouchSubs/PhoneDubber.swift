// SPDX-License-Identifier: AGPL-3.0-only

import AVFoundation
import CouchSubsCore
import Foundation

/// Telefonda Türkçe dublaj. "Doğal" seçiliyse ve sesler indirildiyse masaüstündeki Pocket TTS Turkish sesleri cihazda
/// okunur (`NaturalDubbing`); her karakterin gerçekten kendi sesi olur. Değilse (ya da doğal ses o cümlede okunamazsa)
/// iPhone'un kendi Türkçe sesi (AVSpeechSynthesizer, Windows'taki "Hızlı"): karakterler ton ve hızla ayrılır
/// (`DubbingVoice.systemTone`). Ses atamaları (`VoiceCast`) masaüstüyle aynı. Ses ya bu telefondan çalar ya da WAV olarak TV uygulamasına gider (`SubtitleServer.sendSpeech`).
/// Yeni altyazı gelince eski cümleler kesilir: dublaj hep ekrandaki altyazıyı söyler.
@MainActor
final class PhoneDubber {
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private let server: () -> SubtitleServer
    let natural: NaturalDubbing
    private var queue: [SpokenLine] = []
    private var worker: Task<Void, Never>?
    private var generation = 0

    var cast: VoiceCast
    var output: DubbingOutput
    var engine: DubbingEngine
    /// Yeni bir karaktere ses verildi; ayarlara kaydedilir.
    var onCastChanged: ((VoiceCast) -> Void)?

    /// Bekleyen en çok cümle (masaüstüyle aynı): fazlası eskiden başlayarak atlanır.
    static let backlog = 3

    init(server: @escaping () -> SubtitleServer, settings: DubbingSettings, natural: NaturalDubbing) {
        self.server = server
        self.natural = natural
        cast = settings.cast
        output = settings.output
        engine = settings.engine
    }

    /// Doğal ses bu cümlede kullanılsın mı (seçili, indirilmiş, bellek uyarısı beklemesinde değil).
    private var usesNatural: Bool { engine == .natural && natural.isUsable }

    /// Cihazda Türkçe ses var mı.
    static var hasTurkishVoice: Bool { SystemSpeech.hasTurkishVoice }

    func speak(_ lines: [SpokenLine]) {
        guard !lines.isEmpty else { return }
        stop()
        queue = Array(lines.suffix(Self.backlog))
        generation += 1
        let current = generation
        worker = Task { await run(current) }
    }

    /// Ayarlardaki "Dinle": deneme cümlesi her zaman bu telefondan çalar (kullanıcı o an telefonun başında).
    func preview(_ voice: DubbingVoice) {
        stop()
        guard usesNatural else {
            synthesizer.speak(SystemSpeech.utterance("Merhaba, oyundaki karakterleri Türkçe seslendireceğim.", voice: voice))
            return
        }
        generation += 1
        let current = generation
        worker = Task {
            guard let audio = try? await natural.preview(voice), current == generation, !Task.isCancelled else { return }
            playHere(audio)
        }
    }

    func stop() {
        queue.removeAll()
        worker?.cancel()
        worker = nil
        generation += 1
        synthesizer.stopSpeaking(at: .immediate)
        natural.cancel()
        player?.stop()
        player = nil
        server().stopSpeech()
    }

    private func run(_ number: Int) async {
        while !queue.isEmpty, number == generation, !Task.isCancelled {
            let line = queue.removeFirst()
            let before = cast
            let voice = cast.voice(for: line)
            if cast.assignments != before.assignments { onCastChanged?(cast) }
            if usesNatural {
                do {
                    let audio = try await natural.synthesize(line, voice: voice)
                    guard number == generation, !Task.isCancelled else { return }
                    await play(audio, number)
                    continue
                } catch {
                    guard number == generation, !Task.isCancelled else { return }
                    // Doğal ses okunamadı (bellek, model): bu cümle telefonun kendi sesiyle.
                }
            }
            let utterance = SystemSpeech.utterance(line.turkish, voice: voice)
            switch output {
            case .computer:
                synthesizer.speak(utterance)
                // Sıradaki cümle bu bitince başlar (konuşma başlayana kadar kısa bekleme).
                try? await Task.sleep(nanoseconds: 150_000_000)
                while synthesizer.isSpeaking, number == generation, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            case .tv:
                guard let audio = await SystemSpeech.render(utterance, with: synthesizer), number == generation, !Task.isCancelled else { return }
                let milliseconds = Int(audio.duration * 1000)
                server().sendSpeech(audio.wav, durationMs: milliseconds)
                // TV sesi ağdan alıp çalmaya biraz geç başlar; sıradaki cümle bunu kesmesin.
                try? await Task.sleep(nanoseconds: UInt64(milliseconds + 250) * 1_000_000)
            }
        }
    }

    /// Doğal sesle okunan cümleyi seçili yerde çalar ve bitmesini bekler.
    private func play(_ audio: SpeechAudio, _ number: Int) async {
        let milliseconds = Int(audio.duration * 1000)
        switch output {
        case .computer:
            playHere(audio)
            try? await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
            while player?.isPlaying == true, number == generation, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        case .tv:
            server().sendSpeech(audio.wav, durationMs: milliseconds)
            try? await Task.sleep(nanoseconds: UInt64(milliseconds + 250) * 1_000_000)
        }
    }

    private func playHere(_ audio: SpeechAudio) {
        player = try? AVAudioPlayer(data: audio.wav)
        player?.play()
    }
}
