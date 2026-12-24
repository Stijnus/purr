import Foundation

/// Numeric activity readings kept on this Mac. No process names, file paths,
/// browser data or credentials are stored here.
///
/// Stored as append-only JSON Lines (`health-history.jsonl`) so each 60-second
/// reading appends one line instead of rewriting up to 10,080 samples. Legacy
/// JSON-array files (`health-history.json`) are migrated automatically on load.
@MainActor
final class HealthHistoryStore: ObservableObject {
    @Published private(set) var samples: [HealthHistorySample] = []
    private let fileURL: URL
    private let legacyJSONURL: URL?
    private let retention: TimeInterval = 7 * 24 * 60 * 60
    private let limit = 10_080
    private static let ioQueue = DispatchQueue(label: "com.purr.health-history", qos: .utility)

    init(fileURL: URL = AppPaths.healthHistoryJSONLFile, legacyJSONURL: URL? = AppPaths.healthHistoryFile) {
        self.fileURL = fileURL
        self.legacyJSONURL = (fileURL.standardizedFileURL == legacyJSONURL?.standardizedFileURL) ? nil : legacyJSONURL
        load()
    }

    func load() {
        let url = fileURL
        let legacy = legacyJSONURL
        let (loaded, needsRewrite): ([HealthHistorySample], Bool) = Self.ioQueue.sync {
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                let parsed = Self.decodeSamples(from: data)
                return (parsed.samples, parsed.wasLegacyArray)
            }
            if let legacy, let data = try? Data(contentsOf: legacy), !data.isEmpty {
                let parsed = Self.decodeSamples(from: data)
                return (parsed.samples, !parsed.samples.isEmpty)
            }
            return ([], false)
        }
        let cutoff = Date().addingTimeInterval(-retention)
        let filtered = loaded.filter { $0.date >= cutoff }.sorted { $0.date < $1.date }
        let pruned = filtered.count != loaded.count
        samples = filtered.count > limit ? Array(filtered.suffix(limit)) : filtered
        if needsRewrite || pruned {
            compactToDisk()
        }
    }

    nonisolated static func decodeSamples(from data: Data) -> (samples: [HealthHistorySample], wasLegacyArray: Bool) {
        let decoder = JSONDecoder()
        if let trimmedStart = data.first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }),
           trimmedStart == UInt8(ascii: "[") {
            if let decoded = try? decoder.decode([HealthHistorySample].self, from: data) {
                return (decoded, true)
            }
        }
        var results: [HealthHistorySample] = []
        guard let text = String(data: data, encoding: .utf8) else { return ([], false) }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if let lineData = line.data(using: .utf8),
               let sample = try? decoder.decode(HealthHistorySample.self, from: lineData) {
                results.append(sample)
            }
        }
        return (results, false)
    }

    func append(_ sample: HealthHistorySample) {
        if let last = samples.last, sample.date.timeIntervalSince(last.date) < 1 {
            return
        }
        samples.append(sample)
        let didPrune = prune()
        if didPrune {
            compactToDisk()
        } else {
            appendLineToDisk(sample)
        }
    }

    func append(snapshot: HealthSnapshot) {
        let root = snapshot.rootVolume
        let battery = snapshot.battery
        append(HealthHistorySample(
            date: snapshot.readAt,
            cpuPercent: snapshot.cpu.usagePercent,
            gpuPercent: snapshot.gpu.hasUtilization ? snapshot.gpu.usagePercent : nil,
            memoryUsedBytes: snapshot.memory.usedBytes,
            memoryTotalBytes: snapshot.memory.totalBytes,
            memoryPressure: snapshot.memory.pressure,
            diskFreeBytes: root?.availableBytes ?? 0,
            diskTotalBytes: root?.totalBytes ?? 0,
            networkInBytesPerSecond: snapshot.network.receiveRate,
            networkOutBytesPerSecond: snapshot.network.sendRate,
            batteryPercent: battery.isPresent ? battery.percent : nil,
            thermalState: snapshot.thermalState
        ))
    }

    func samples(since date: Date) -> [HealthHistorySample] {
        samples.filter { $0.date >= date }
    }

    func latest(_ count: Int = 20) -> [HealthHistorySample] {
        Array(samples.suffix(max(0, count))).reversed()
    }

    func clear() {
        samples = []
        compactToDisk()
    }

    func exportCSV() -> String {
        Self.formatCSV(samples)
    }

    func flush() {
        Self.ioQueue.sync {}
    }

    nonisolated static func formatCSV(_ samples: [HealthHistorySample]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = [
            "timestamp,cpu_percent,gpu_percent,memory_used_bytes,memory_total_bytes,memory_pressure,disk_free_bytes,disk_total_bytes,network_in_bps,network_out_bps,battery_percent,thermal_state"
        ]
        lines.reserveCapacity(samples.count + 1)
        for sample in samples {
            let gpu = sample.gpuPercent.map { String(format: "%.1f", $0) } ?? ""
            let battery = sample.batteryPercent.map(String.init) ?? ""
            let thermal = sample.thermalState.replacingOccurrences(of: ",", with: ";")
            lines.append([
                iso.string(from: sample.date),
                String(format: "%.1f", sample.cpuPercent),
                gpu,
                String(sample.memoryUsedBytes),
                String(sample.memoryTotalBytes),
                sample.memoryPressure.rawValue,
                String(sample.diskFreeBytes),
                String(sample.diskTotalBytes),
                String(format: "%.0f", sample.networkInBytesPerSecond),
                String(format: "%.0f", sample.networkOutBytesPerSecond),
                battery,
                thermal
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    @discardableResult
    private func prune() -> Bool {
        let beforeCount = samples.count
        let cutoff = Date().addingTimeInterval(-retention)
        samples.removeAll { $0.date < cutoff }
        if samples.count > limit {
            samples = Array(samples.suffix(limit))
        }
        return samples.count != beforeCount
    }

    private func appendLineToDisk(_ sample: HealthHistorySample) {
        let url = fileURL
        Self.ioQueue.async {
            try? AppPaths.ensureSupportDirectory()
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            guard var data = try? encoder.encode(sample) else { return }
            data.append(0x0A)
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func compactToDisk() {
        let snapshot = samples
        let url = fileURL
        Self.ioQueue.async {
            try? AppPaths.ensureSupportDirectory()
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            var output = Data()
            for sample in snapshot {
                if let encoded = try? encoder.encode(sample) {
                    output.append(encoded)
                    output.append(0x0A)
                }
            }
            try? output.write(to: url, options: .atomic)
        }
    }
}
