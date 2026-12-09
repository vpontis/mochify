import AVFoundation
import Foundation

final class AudioStore: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    private let settings: SettingsStore
    private let cacheDir: URL
    private let session: URLSession
    private var player: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()

    var onPlaybackStateChanged: ((Bool) -> Void)?

    init(settings: SettingsStore, session: URLSession = .shared) {
        self.settings = settings
        self.session = session

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.cacheDir = caches.appendingPathComponent("MochifyAudio", isDirectory: true)
        super.init()

        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        synthesizer.delegate = self
    }

    private func configureAudioSession() {
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? audioSession.setActive(true)
    }

    func localURL(for key: String) -> URL {
        cacheDir.appendingPathComponent(key)
    }

    func isCached(key: String) -> Bool {
        FileManager.default.fileExists(atPath: localURL(for: key).path)
    }

    func clearCache() throws {
        if FileManager.default.fileExists(atPath: cacheDir.path) {
            try FileManager.default.removeItem(at: cacheDir)
        }
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    func cacheSizeBytes() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return files.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    func prefetch(keys: [String]) async {
        guard settings.isConfigured else { return }
        for key in keys where !isCached(key: key) {
            _ = try? await downloadAudio(key: key)
        }
    }

    @discardableResult
    func downloadAudio(key: String) async throws -> URL {
        let destination = localURL(for: key)
        if FileManager.default.fileExists(atPath: destination.path) {
            return destination
        }

        let base = settings.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/audio/\(key)") else {
            throw SyncError.invalidURL
        }

        var req = URLRequest(url: url)
        req.setValue("Bearer \(settings.apiToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SyncError.serverError(http.statusCode, "Audio fetch failed")
        }

        try data.write(to: destination, options: .atomic)
        return destination
    }

    func play(audioKey: String?, fallbackText: String?) {
        stop()
        configureAudioSession()

        if let key = audioKey, !key.isEmpty {
            if isCached(key: key) {
                playLocalFile(url: localURL(for: key))
            } else {
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        let url = try await self.downloadAudio(key: key)
                        await MainActor.run {
                            self.playLocalFile(url: url)
                        }
                    } catch {
                        if let fallbackText, !fallbackText.isEmpty {
                            await MainActor.run {
                                self.speakFallback(text: fallbackText)
                            }
                        }
                    }
                }
            }
            return
        }

        if let fallbackText, !fallbackText.isEmpty {
            speakFallback(text: fallbackText)
        }
    }

    private func playLocalFile(url: URL) {
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.delegate = self
            audioPlayer.enableRate = true
            audioPlayer.rate = 0.88
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            player = audioPlayer
            onPlaybackStateChanged?(true)
        } catch {
            onPlaybackStateChanged?(false)
        }
    }

    private func speakFallback(text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "sv-SE")
        utterance.rate = 0.44
        synthesizer.speak(utterance)
        onPlaybackStateChanged?(true)
    }

    func stop() {
        player?.stop()
        player = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        onPlaybackStateChanged?(false)
    }

    var isPlaying: Bool {
        (player?.isPlaying ?? false) || synthesizer.isSpeaking
    }

    // MARK: - Delegates

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onPlaybackStateChanged?(false)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            self?.onPlaybackStateChanged?(false)
        }
    }
}
