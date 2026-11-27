import Foundation
import Observation

/// Keeps a device's logcat stream and buffer alive while the user visits other panels,
/// so switching to Overview and back does not lose the log.
@Observable
@MainActor
final class LogcatSession {
    let serial: String
    private(set) var entries: [ADBLogcatEntry] = []
    private(set) var isStreaming = false
    private(set) var lastError: String?

    /// While paused, new lines are held back (not dropped) and appended on resume.
    var isPaused = false {
        didSet {
            guard !isPaused, !pausedBuffer.isEmpty else { return }
            append(pausedBuffer)
            pausedBuffer.removeAll()
        }
    }

    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var pausedBuffer: [ADBLogcatEntry] = []
    @ObservationIgnored private var sequenceCounter = 0
    @ObservationIgnored private var streamGeneration = 0
    @ObservationIgnored private let maxBufferedLines = 5000

    init(serial: String) {
        self.serial = serial
    }

    func start(adbPath: String, client: ADBClient) {
        guard streamTask == nil else { return }
        isStreaming = true
        lastError = nil
        let serial = serial
        streamGeneration += 1
        let generation = streamGeneration
        streamTask = Task { [weak self] in
            let stream = client.streamLogcat(adbPath: adbPath, deviceSerial: serial)
            var pendingBatch: [ADBLogcatEntry] = []
            var lastFlush = ContinuousClock.now
            do {
                for try await line in stream {
                    guard let self, !Task.isCancelled else { break }
                    if let parsed = self.parse(line) {
                        pendingBatch.append(parsed)
                    }
                    let now = ContinuousClock.now
                    if pendingBatch.count >= 25 || now - lastFlush > .milliseconds(120) {
                        self.receive(pendingBatch)
                        pendingBatch.removeAll(keepingCapacity: true)
                        lastFlush = now
                    }
                }
                self?.receive(pendingBatch)
            } catch {
                self?.lastError = error.localizedDescription
            }
            // After stop() + start() a newer stream owns the state; only the current one may reset it.
            guard let self, self.streamGeneration == generation else { return }
            self.isStreaming = false
            self.streamTask = nil
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
    }

    func clear() {
        entries.removeAll()
        pausedBuffer.removeAll()
    }

    private func parse(_ line: String) -> ADBLogcatEntry? {
        sequenceCounter += 1
        return ADBLogcatEntry.parse(line: line, sequenceID: sequenceCounter)
    }

    private func receive(_ batch: [ADBLogcatEntry]) {
        guard !batch.isEmpty else { return }
        if isPaused {
            pausedBuffer.append(contentsOf: batch)
            if pausedBuffer.count > maxBufferedLines {
                pausedBuffer.removeFirst(pausedBuffer.count - maxBufferedLines)
            }
        } else {
            append(batch)
        }
    }

    private func append(_ batch: [ADBLogcatEntry]) {
        entries.append(contentsOf: batch)
        if entries.count > maxBufferedLines {
            entries.removeFirst(entries.count - maxBufferedLines)
        }
    }
}
