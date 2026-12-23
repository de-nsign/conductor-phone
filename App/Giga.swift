import Accelerate
import AVFoundation
import CoreML

final class Giga {
    struct Out {
        var text: String
        var sure: Double
        var audio: Double
        var took: Double
    }
    enum Fail: LocalizedError {
        case audio, model(String)
        var errorDescription: String? { switch self { case .audio: "запись не читается"; case .model(let s): "модель: \(s)" } }
    }

    static let rate = 16000
    static let parts = ["GigaAMv4Encoder", "GigaAMv4DecoderStep", "GigaAMv4JointStep"]
    private static let mels = 64, frames = 2999, width = 768, hidden = 320, blank = 1024
    private static let longest = 28 * rate

    private let encoder, decoder, joint: MLModel
    private let tokens: [String]
    private let front = Front()

    init(dir: URL, units: MLComputeUnits) throws {
        func open(_ name: String, _ u: MLComputeUnits) throws -> MLModel {
            let c = MLModelConfiguration(); c.computeUnits = u
            return try MLModel(contentsOf: dir.appendingPathComponent(name + ".mlmodelc"), configuration: c)
        }
        encoder = try open(Self.parts[0], units)
        decoder = try open(Self.parts[1], .cpuOnly)
        joint = try open(Self.parts[2], .cpuOnly)
        tokens = try JSONDecoder().decode([String].self, from: Data(contentsOf: dir.appendingPathComponent("tokens.json")))
        guard tokens.count == Self.blank else { throw Fail.model("словарь \(tokens.count)") }
    }

    func transcribe(_ url: URL) throws -> Out {
        let t0 = Date()
        let audio = try Self.samples(url)
        var text: [String] = [], sum = 0.0, n = 0
        for part in Self.split(audio) {
            try Task.checkCancellation()
            try autoreleasepool {
                let r = try window(part)
                if !r.text.isEmpty { text.append(r.text) }
                sum += r.sum; n += r.n
            }
        }
        return Out(text: text.joined(separator: " "), sure: n > 0 ? sum / Double(n) : 0,
                   audio: Double(audio.count) / Double(Self.rate), took: Date().timeIntervalSince(t0))
    }

    static func samples(_ url: URL) throws -> [Float] {
        let f = try AVAudioFile(forReading: url)
        guard f.length > 0, let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: f.processingFormat, to: to) else { throw Fail.audio }
        var out: [Float] = []
        out.reserveCapacity(Int(Double(f.length) * Double(rate) / f.processingFormat.sampleRate) + rate)
        var readError: Error?
        while true {
            guard let buf = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 16384) else { throw Fail.audio }
            var err: NSError?
            let st = conv.convert(to: buf, error: &err) { want, state in
                guard f.framePosition < f.length, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: max(want, 4096)) else { state.pointee = .endOfStream; return nil }
                do { try f.read(into: b) } catch { readError = error; state.pointee = .endOfStream; return nil }
                state.pointee = b.frameLength > 0 ? .haveData : .endOfStream
                return b.frameLength > 0 ? b : nil
            }
            if let e = err ?? readError as NSError? { throw e }
            if let p = buf.floatChannelData?[0] { out.append(contentsOf: UnsafeBufferPointer(start: p, count: Int(buf.frameLength))) }
            if st == .endOfStream || (st == .inputRanDry && buf.frameLength == 0) { break }
        }
        guard !out.isEmpty else { throw Fail.audio }
        return out
    }

    static func split(_ a: [Float]) -> [ArraySlice<Float>] {
        var out: [ArraySlice<Float>] = [], start = 0
        let quiet = rate * 3 / 10
        while start < a.count {
            var end = min(start + longest, a.count)
            if end < a.count {
                let from = start + longest / 2
                var sum: Float = 0
                for i in from..<(from + quiet) { sum += abs(a[i]) }
                var best = sum, at = from
                for i in from..<(end - quiet) {
                    sum += abs(a[i + quiet]) - abs(a[i])
                    if sum < best { best = sum; at = i + 1 }
                }
                end = at + quiet / 2
            }
            out.append(a[start..<end])
            start = end
        }
        return out
    }

    private func window(_ audio: ArraySlice<Float>) throws -> (text: String, sum: Double, n: Int) {
        let n = min(Self.frames, (audio.count - Front.size) / Front.hop + 1)
        guard audio.count >= Front.size, n > 0 else { return ("", 0, 0) }
        let features = try MLMultiArray(shape: [1, NSNumber(value: Self.mels), NSNumber(value: Self.frames)], dataType: .float32)
        features.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in
            p.update(repeating: 0)
            front.fill(audio, frames: n, into: p, stride: Self.frames)
        }
        let length = try MLMultiArray(shape: [1], dataType: .int32); length[0] = NSNumber(value: n)
        let o = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["features": features, "length": length]))
        guard let enc = o.featureValue(for: "encoded")?.multiArrayValue, let len = o.featureValue(for: "encoded_len")?.multiArrayValue?[0].intValue,
              enc.shape.map(\.intValue) == [1, Self.width, 750], (0...750).contains(len) else { throw Fail.model("неожиданный ответ") }
        let e = MLShapedArray<Float>(converting: enc).scalars
        return try decode(e, len)
    }

    private func decode(_ e: [Float], _ len: Int) throws -> (text: String, sum: Double, n: Int) {
        let token = try MLMultiArray(shape: [1, 1], dataType: .int32)
        let frame = try MLMultiArray(shape: [1, NSNumber(value: Self.width)], dataType: .float32)
        var h = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.hidden)], dataType: .float32)
        var c = try MLMultiArray(shape: [1, 1, NSNumber(value: Self.hidden)], dataType: .float32)
        for x in [h, c] { x.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in p.update(repeating: 0) } }
        func step(_ t: Int) throws -> (MLMultiArray, MLMultiArray, MLMultiArray) {
            token[0] = NSNumber(value: t)
            let r = try decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["token": token, "h_in": h, "c_in": c]))
            guard let d = r.featureValue(for: "dec_out")?.multiArrayValue, let h1 = r.featureValue(for: "h_out")?.multiArrayValue,
                  let c1 = r.featureValue(for: "c_out")?.multiArrayValue else { throw Fail.model("декодер") }
            return (d, h1, c1)
        }
        var dec: MLMultiArray
        (dec, h, c) = try step(Self.blank)
        var text = "", sum = 0.0, count = 0
        for t in 0..<len {
            frame.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in for i in 0..<Self.width { p[i] = e[i * 750 + t] } }
            for _ in 0..<10 {
                let r = try joint.prediction(from: MLDictionaryFeatureProvider(dictionary: ["enc_t": frame, "dec_t": dec]))
                guard let l = r.featureValue(for: "logits")?.multiArrayValue else { throw Fail.model("выход") }
                let (k, p) = Self.best(l)
                guard p.isFinite else { throw Fail.model("не число") }
                if k == Self.blank { break }
                text += tokens[k]; sum += p; count += 1
                (dec, h, c) = try step(k)
            }
        }
        return (text.replacingOccurrences(of: "▁", with: " ").trimmingCharacters(in: .whitespaces), sum, count)
    }

    private static func best(_ l: MLMultiArray) -> (Int, Double) {
        l.withUnsafeBufferPointer(ofType: Float.self) { p in
            var top: Float = 0, at: vDSP_Length = 0
            vDSP_maxvi(p.baseAddress!, 1, &top, &at, vDSP_Length(p.count))
            var sum = 0.0
            for x in p { sum += Double(exp(x - top)) }
            return (Int(at), 1 / sum)
        }
    }

    final class Front {
        static let size = 320, hop = 160, bins = 161
        private let window: [Float], filters: [Float]
        private let dft: vDSP_DFT_Setup

        init() {
            window = (0..<Self.size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(Self.size))) }
            let top = 2595 * log10(1 + 8000.0 / 700)
            let hz = (0..<66).map { 700 * (pow(10, top * Double($0) / 65 / 2595) - 1) }
            var f = [Float](repeating: 0, count: Self.bins * Giga.mels)
            for b in 0..<Self.bins {
                let x = Double(b) * 50
                for m in 0..<Giga.mels {
                    f[b * Giga.mels + m] = Float(max(0, min((x - hz[m]) / (hz[m + 1] - hz[m]), (hz[m + 2] - x) / (hz[m + 2] - hz[m + 1]))))
                }
            }
            filters = f
            dft = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(Self.size), .FORWARD)!
        }
        deinit { vDSP_DFT_DestroySetup(dft) }

        func fill(_ audio: ArraySlice<Float>, frames n: Int, into out: UnsafeMutableBufferPointer<Float>, stride: Int) {
            var power = [Float](repeating: 0, count: n * Self.bins)
            let zero = [Float](repeating: 0, count: Self.size)
            var re = zero, outRe = zero, outIm = zero
            audio.withUnsafeBufferPointer { a in
                for t in 0..<n {
                    vDSP_vmul(a.baseAddress! + t * Self.hop, 1, window, 1, &re, 1, vDSP_Length(Self.size))
                    vDSP_DFT_Execute(dft, re, zero, &outRe, &outIm)
                    for b in 0..<Self.bins { power[t * Self.bins + b] = outRe[b] * outRe[b] + outIm[b] * outIm[b] }
                }
            }
            var mel = [Float](repeating: 0, count: n * Giga.mels)
            vDSP_mmul(power, 1, filters, 1, &mel, 1, vDSP_Length(n), vDSP_Length(Giga.mels), vDSP_Length(Self.bins))
            for t in 0..<n { for m in 0..<Giga.mels { out[m * stride + t] = log(min(1e9, max(1e-9, mel[t * Giga.mels + m]))) } }
        }
    }
}
