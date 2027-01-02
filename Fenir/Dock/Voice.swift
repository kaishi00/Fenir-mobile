import AVFAudio
import Foundation

/// The phone's own microphone. What it hears goes into a file right away, so that it is still there if the app breaks off.
@MainActor final class Voice: Microphone {
    private let live: Live
    /// Those that someone is deciding about, or has.
    private var taken: Set<String> = []
    private weak var current: Recorded?

    init(live: Live) { self.live = live }

    var isAllowed: Bool? {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .denied: false
        default: nil
        }
    }

    func ask() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    func record(for chat: String) -> any Recording {
        let spoken = Spoken(id: Live.newID(), chat: chat, started: Live.now())
        taken.insert(spoken.id)
        let recording = Recorded(spoken, saves: live.recordings, listens: true)
        recording.undecided = { [weak self] in self?.taken.remove(spoken.id) }
        current = recording
        return recording
    }

    func left() -> [(spoken: Spoken, recording: any Recording)] {
        live.leftSpoken().filter { !taken.contains($0.id) }.map { spoken in
            let recording = Recorded(spoken, saves: live.recordings, listens: false)
            recording.decided = { [weak self] in self?.taken.insert(spoken.id) }
            return (spoken, recording)
        }
    }

    func end(keeps: Bool) {
        guard let current else { return }
        if keeps { Task { _ = await current.end() } } else { current.drop() }
    }
}

/// One recording. The system can take a moment to start and stop it, so that happens beside the screen.
@MainActor private final class Recorded: Recording {
    let heard: AsyncStream<Caught>
    let isSound = true
    /// Someone has sent it, or thrown it away.
    var decided: () -> Void = {}
    /// It is for the person to decide after all.
    var undecided: () -> Void = {}
    private(set) var wasCut = false
    private var spoken: Spoken
    private let saves: Saves
    private let recorder: Recorder?
    private var isDropped = false

    init(_ spoken: Spoken, saves: Saves, listens: Bool) {
        self.spoken = spoken
        self.saves = saves
        let (heard, into) = AsyncStream.makeStream(of: Caught.self)
        self.heard = heard
        guard listens else {
            recorder = nil
            into.finish()
            return
        }
        let recorder = Recorder(into)
        self.recorder = recorder
        recorder.begin(at: saves.sound(spoken.id)) { try saves.write(spoken) }
    }

    func end() async -> Spoken? {
        decided()
        guard !isDropped else { return nil }
        guard let recorder else { return spoken }
        let (seconds, wasCut) = await recorder.end()
        self.wasCut = wasCut
        guard !isDropped else { return nil }
        guard let seconds, seconds > 0, saves.size(of: spoken.id) > 0 else {
            drop()
            return nil
        }
        spoken.seconds = seconds
        return spoken
    }

    func keep() {
        guard !isDropped else { return }
        // With its length, which wasn't known before.
        try? saves.write(spoken)
        undecided()
    }

    func drop() {
        decided()
        guard !isDropped else { return }
        isDropped = true
        let id = spoken.id, saves = saves
        guard let recorder else { return saves.forget(spoken: id, sound: true) }
        Task {
            _ = await recorder.end()
            saves.forget(spoken: id, sound: true)
        }
    }
}

/// Everything of it happens on one queue, in the order in which it was asked for.
private final class Recorder: NSObject, AVAudioRecorderDelegate, @unchecked Sendable {
    private static let line = DispatchQueue(label: "fenir.voice", qos: .userInteractive)
    private let into: AsyncStream<Caught>.Continuation
    private var recorder: AVAudioRecorder?
    private var timer: (any DispatchSourceTimer)?
    private var seconds: Double?
    private var isOver = false
    private var wasCut = false
    private var hadSomething = false

    init(_ into: AsyncStream<Caught>.Continuation) { self.into = into }

    func begin(at file: URL, first: @escaping @Sendable () throws -> Void) {
        Self.line.async { [self] in
            if isOver { return }
            do {
                try first()
                let session = AVAudioSession.sharedInstance()
                // A phone refuses a mode that isn't meant for recording, such as the one for spoken audio. A simulator takes any.
                try session.setCategory(.record, mode: .default)
                try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                try session.setActive(true)
                // Pieces that stand alone, without a list at the end that would be missing if the app broke off.
                let recorder = try AVAudioRecorder(url: file, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000,
                ])
                recorder.delegate = self
                recorder.isMeteringEnabled = true
                guard recorder.record() else { throw CocoaError(.featureUnsupported) }
                self.recorder = recorder
                let timer = DispatchSource.makeTimerSource(queue: Self.line)
                timer.schedule(deadline: .now(), repeating: 0.06)
                timer.setEventHandler { [weak self] in self?.look() }
                timer.activate()
                self.timer = timer
            } catch { stop(cut: true, failed: Self.isTaken(error) ? nil : (error as NSError).code) }
        }
    }

    /// Something else on the phone has the microphone, or goes first.
    private static func isTaken(_ error: any Error) -> Bool {
        let taken: [AVAudioSession.ErrorCode] = [.isBusy, .cannotInterruptOthers, .insufficientPriority, .siriIsRecording, .cannotStartRecording, .resourceNotAvailable]
        return taken.contains { $0.rawValue == (error as NSError).code }
    }

    private func look() {
        guard let recorder, recorder.isRecording else { return stop(cut: true) }
        seconds = recorder.currentTime
        recorder.updateMeters()
        into.yield(.loud(min(1, max(0, (Double(recorder.averagePower(forChannel: 0)) + 50) / 42))))
        // Shorter is a touch that wasn't meant.
        if !hadSomething, recorder.currentTime >= 0.5 {
            hadSomething = true
            into.yield(.something)
        }
    }

    private func stop(cut: Bool, failed: Int? = nil) {
        if isOver { return }
        isOver = true
        // It can have stopped since anyone last looked.
        wasCut = cut || recorder?.isRecording == false
        timer?.cancel()
        timer = nil
        if let recorder {
            if recorder.isRecording { seconds = recorder.currentTime }
            recorder.stop()
            // The system can end it before anyone looked how long it is. Then what is in the file counts.
            if (seconds ?? 0) <= 0, let file = try? AVAudioFile(forReading: recorder.url) { seconds = Double(file.length) / file.fileFormat.sampleRate }
        }
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if let failed { into.yield(.failed(failed)) } else if cut { into.yield(.cut) }
        into.finish()
    }

    /// How long it is, nil if nothing was recorded, and whether the system ended it.
    func end() async -> (seconds: Double?, wasCut: Bool) {
        await withCheckedContinuation { done in
            Self.line.async { [self] in
                stop(cut: false)
                done.resume(returning: (seconds, wasCut))
            }
        }
    }

    func audioRecorderEncodeErrorDidOccur(_: AVAudioRecorder, error _: (any Error)?) { Self.line.async { self.stop(cut: true) } }
}
