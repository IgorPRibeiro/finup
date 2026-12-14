import AVFoundation
import Foundation
import os

enum MicrophonePermissionState: Equatable, Sendable {
    case undetermined
    case granted
    case denied
}

enum VoiceRecorderError: Error, Equatable, Sendable {
    case permissionDenied
    case alreadyRecording
    case notRecording
    case encodingFailed
    case emptyRecording
}

@MainActor
protocol VoiceAudioRecording: AnyObject {
    var isRecording: Bool { get }
    func permissionState() -> MicrophonePermissionState
    func requestPermission() async -> Bool
    func startRecording(onAutoStop: @escaping @MainActor (Result<Data, Error>) -> Void) throws
    func stopRecording() async throws -> Data
    func cancelRecording()
}

@MainActor
final class AVVoiceAudioRecorder: NSObject, VoiceAudioRecording {
    private static let filePrefix = "finup-voice-"
    private static let fileExtension = "m4a"

    private struct EmergencyCleanupState: Sendable {
        var fileURL: URL?
        var continuation: CheckedContinuation<Data, any Error>?
    }

    private let temporaryDirectory: URL
    private nonisolated let emergencyCleanup = OSAllocatedUnfairLock(initialState: EmergencyCleanupState())
    private var activeRecorder: AVAudioRecorder?
    private var activeFileURL: URL? {
        didSet {
            let url = activeFileURL
            emergencyCleanup.withLock { $0.fileURL = url }
        }
    }
    private var onAutoStopCallback: (@MainActor (Result<Data, Error>) -> Void)?
    private var stopContinuation: CheckedContinuation<Data, any Error>? {
        didSet {
            let continuation = stopContinuation
            emergencyCleanup.withLock { $0.continuation = continuation }
        }
    }
    private var isStoppingManually = false
    var stopRecorderAction: (AVAudioRecorder) -> Void = { $0.stop() }

    private(set) var isRecording = false

    init(temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.temporaryDirectory = temporaryDirectory
        super.init()
    }

    deinit {
        let pending = emergencyCleanup.withLock { state -> EmergencyCleanupState in
            let snapshot = state
            state.fileURL = nil
            state.continuation = nil
            return snapshot
        }
        if let fileURL = pending.fileURL {
            Self.deleteFileIfPresent(at: fileURL)
        }
        pending.continuation?.resume(throwing: CancellationError())
    }

    func permissionState() -> MicrophonePermissionState {
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined:
            return .undetermined
        case .granted:
            return .granted
        case .denied:
            return .denied
        @unknown default:
            return .denied
        }
    }

    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func startRecording(onAutoStop: @escaping @MainActor (Result<Data, Error>) -> Void) throws {
        guard !isRecording else {
            throw VoiceRecorderError.alreadyRecording
        }
        guard permissionState() == .granted else {
            throw VoiceRecorderError.permissionDenied
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            throw VoiceRecorderError.encodingFailed
        }

        let fileName = "\(Self.filePrefix)\(UUID().uuidString.lowercased()).\(Self.fileExtension)"
        let fileURL = temporaryDirectory.appendingPathComponent(fileName)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: VoiceRecordingLimits.sampleRate,
            AVNumberOfChannelsKey: VoiceRecordingLimits.channels,
            AVEncoderBitRateKey: VoiceRecordingLimits.bitRate,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        let recorder: AVAudioRecorder
        do {
            recorder = try AVAudioRecorder(url: fileURL, settings: settings)
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw VoiceRecorderError.encodingFailed
        }

        recorder.delegate = self
        guard recorder.prepareToRecord() else {
            Self.deleteFileIfPresent(at: fileURL)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw VoiceRecorderError.encodingFailed
        }

        Self.protectTemporaryFile(at: fileURL)

        guard recorder.record(forDuration: VoiceRecordingLimits.maxDurationSeconds) else {
            Self.deleteFileIfPresent(at: fileURL)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw VoiceRecorderError.encodingFailed
        }

        Self.protectTemporaryFile(at: fileURL)
        activeRecorder = recorder
        activeFileURL = fileURL
        onAutoStopCallback = onAutoStop
        isStoppingManually = false
        isRecording = true
    }

    func stopRecording() async throws -> Data {
        guard isRecording,
              !isStoppingManually,
              stopContinuation == nil,
              let recorder = activeRecorder else {
            throw VoiceRecorderError.notRecording
        }
        isStoppingManually = true
        let stopAction = stopRecorderAction
        return try await withCheckedThrowingContinuation { continuation in
            self.stopContinuation = continuation
            stopAction(recorder)
        }
    }

    func cancelRecording() {
        let recorder = activeRecorder
        let fileURL = activeFileURL
        let pendingContinuation = stopContinuation

        activeRecorder?.delegate = nil
        activeRecorder = nil
        activeFileURL = nil
        onAutoStopCallback = nil
        stopContinuation = nil
        isStoppingManually = false
        isRecording = false

        if let recorder {
            stopRecorderAction(recorder)
        }
        if let fileURL {
            Self.deleteFileIfPresent(at: fileURL)
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        pendingContinuation?.resume(throwing: CancellationError())
    }

    nonisolated static func removeStaleRecordings(in directory: URL = FileManager.default.temporaryDirectory) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in urls {
            let name = url.lastPathComponent
            if name.hasPrefix(filePrefix), url.pathExtension.lowercased() == fileExtension {
                deleteFileIfPresent(at: url)
            }
        }
    }

    func completeRecording(from recorder: AVAudioRecorder, successfully flag: Bool) {
        guard let current = activeRecorder,
              recorder === current,
              let fileURL = activeFileURL else {
            return
        }
        let pendingContinuation = stopContinuation
        let autoStop = onAutoStopCallback
        let wasManualStop = isStoppingManually

        activeRecorder?.delegate = nil
        activeRecorder = nil
        activeFileURL = nil
        onAutoStopCallback = nil
        stopContinuation = nil
        isStoppingManually = false
        isRecording = false

        defer {
            Self.deleteFileIfPresent(at: fileURL)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }

        let result: Result<Data, Error>
        if !flag {
            result = .failure(VoiceRecorderError.encodingFailed)
        } else if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
            result = .success(data)
        } else {
            result = .failure(VoiceRecorderError.emptyRecording)
        }

        if let pendingContinuation {
            pendingContinuation.resume(with: result)
        } else if !wasManualStop, let autoStop {
            autoStop(result)
        }
    }

    #if DEBUG
    func simulateActiveRecordingForTesting(
        recorder: AVAudioRecorder,
        fileURL: URL,
        onAutoStop: @escaping @MainActor (Result<Data, Error>) -> Void = { _ in }
    ) {
        activeRecorder = recorder
        activeFileURL = fileURL
        onAutoStopCallback = onAutoStop
        isStoppingManually = false
        isRecording = true
    }
    #endif

    private nonisolated static func protectTemporaryFile(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
    }

    private nonisolated static func deleteFileIfPresent(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

private struct UncheckedRecorderBox: @unchecked Sendable {
    let recorder: AVAudioRecorder
}

extension AVVoiceAudioRecorder: AVAudioRecorderDelegate {
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let box = UncheckedRecorderBox(recorder: recorder)
        Task { @MainActor [weak self] in
            self?.completeRecording(from: box.recorder, successfully: flag)
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        let box = UncheckedRecorderBox(recorder: recorder)
        Task { @MainActor [weak self] in
            self?.completeRecording(from: box.recorder, successfully: false)
        }
    }
}
