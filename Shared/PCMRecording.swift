import Foundation

/// 16 kHz mono Int16 PCM that streams to a temporary file while you talk (so a long recording never fills the
/// keyboard's small memory), with a loudness envelope used to cut long recordings at a pause.
final class PCMRecording {
    let rate = AudioChunker.rate
    let url: URL
    private let dir: URL
    private var handle: FileHandle?
    private let lock = NSLock()
    private(set) var sampleCount = 0
    private(set) var envelope: [UInt8] = []
    private var winSum = 0.0
    private var winCount = 0

    init(directory: URL = FileManager.default.temporaryDirectory) {
        dir = directory
        url = directory.appendingPathComponent("hh-rec-\(UUID().uuidString).pcm")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
    }

    var seconds: Double { Double(sampleCount) / Double(rate) }
    var byteCount: Int { sampleCount * 2 }

    func append(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        guard let h = handle, data.count >= 2 else { return }
        try? h.write(contentsOf: data)
        let n = data.count / 2
        sampleCount += n
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Int16.self)
            for i in 0..<n {
                let v = Double(p[i]) / 32768
                winSum += v * v
                winCount += 1
                if winCount == AudioChunker.window {
                    envelope.append(UInt8(min(255, Int((winSum / Double(winCount)).squareRoot() * 1500))))
                    winSum = 0; winCount = 0
                }
            }
        }
    }

    func finish() {
        lock.lock(); defer { lock.unlock() }
        try? handle?.close()
        handle = nil
    }

    /// One WAV file for the sample range.
    func writeWAV(_ range: Range<Int>, to out: URL) throws {
        finish()
        let count = max(0, min(range.upperBound, sampleCount) - range.lowerBound)
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let w = try FileHandle(forWritingTo: out)
        defer { try? w.close() }
        try w.write(contentsOf: WAVFile.header(dataBytes: count * 2, rate: rate))
        let r = try FileHandle(forReadingFrom: url)
        defer { try? r.close() }
        try r.seek(toOffset: UInt64(range.lowerBound * 2))
        var left = count * 2
        while left > 0, let block = try r.read(upToCount: min(left, 1 << 20)), !block.isEmpty {
            try w.write(contentsOf: block)
            left -= block.count
        }
    }

    /// WAV files for the recording, cut into pieces if it is over the single-request limit.
    func chunkFiles() throws -> [URL] {
        finish()
        var urls: [URL] = []
        for (i, r) in AudioChunker.plan(totalSamples: sampleCount, envelope: envelope).enumerated() {
            let u = dir.appendingPathComponent("hh-chunk-\(UUID().uuidString)-\(i).wav")
            try writeWAV(r, to: u)
            urls.append(u)
        }
        return urls
    }

    func remove() {
        finish()
        try? FileManager.default.removeItem(at: url)
    }
}
