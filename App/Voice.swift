import AVFoundation
import CoreML
import CryptoKit
import os
import SwiftUI

@MainActor @Observable
final class Voice {
    enum Model: Equatable {
        case none
        case loading(Double)
        case preparing
        case ready
        case failed(String)
    }

    struct Rec: Identifiable, Equatable {
        var url: URL
        var seconds: Double
        var id: String { url.lastPathComponent }
        var clock: String { "\(Int(seconds) / 60):" + String(format: "%02d", Int(seconds) % 60) }
    }

    private(set) var model = Model.none
    private(set) var kept: [Rec] = []
    @ObservationIgnored private let api: API
    @ObservationIgnored private let log: (String) -> Void
    @ObservationIgnored private let ears = Ears()
    @ObservationIgnored private var loader: Loader?
    @ObservationIgnored private var idle: Task<Void, Never>?

    static let sureMin = 0.83

    static let needMemory = 400 << 20

    init(api: API, log: @escaping (String) -> Void) {
        self.api = api; self.log = log
        try? FileManager.default.createDirectory(at: Self.recs, withIntermediateDirectories: true)
        loadKept()
        for n in [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [ears] _ in Task { await ears.drop() } }
        }
    }

    nonisolated private static let source = "https://huggingface.co/smkrv/gigaam-v4-e2e-rnnt-coreml/resolve/bf15fb5fa968c9ebcb02f443707ae8e4209868b6/"
    nonisolated static let files: [(path: String, size: Int64, sha: String)] = [
        ("tokens.json", 9038, "378b4f20614bff4a70560d1b2b434a78a4d2e38dca24b4a80d8765149acf061d"),
        ("GigaAMv4DecoderStep.mlpackage/Manifest.json", 617, "17318ef018cd07c2f0e3846df372cb71ffb26428e3900a011372ab292b843395"),
        ("GigaAMv4DecoderStep.mlpackage/Data/com.apple.CoreML/model.mlmodel", 4952, "6c38066ce00c07e8f7b09204b62dfd0a7a377d59d1c98b8a8bba3791951c9e4b"),
        ("GigaAMv4DecoderStep.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 4_594_240, "b31da45fb56c79e1b9cb2d39ff63ef907e8eb8d554f21f5506e9bf8ed8f24b46"),
        ("GigaAMv4JointStep.mlpackage/Manifest.json", 617, "1ae2246d802402d8edff4c3e9c0afe697f3b8e24c54d1c90287ecd7bd84c1cf0"),
        ("GigaAMv4JointStep.mlpackage/Data/com.apple.CoreML/model.mlmodel", 2133, "37ba1347756fa1c3f248b8eb8490ac05f7b07b1c3852aa4d5ba6d859867054a2"),
        ("GigaAMv4JointStep.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 2_711_808, "504e10d0822ad73a34702686a08dca7851a3cced785a986521377a12042846dd"),
        ("GigaAMv4Encoder.mlpackage/Manifest.json", 617, "0630272118ee26be7fcdc12f25ee31ad03b9ed736fccef2ace635fb176894a00"),
        ("GigaAMv4Encoder.mlpackage/Data/com.apple.CoreML/model.mlmodel", 1_192_895, "8a7ccad1d408d7bd0abf1cb33ea4230cb42e5907792f63e1a82f87f5f2dcc695"),
        ("GigaAMv4Encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 474_624_576, "4b603bf7fd65eb51f271b4104afcf6345ec6f3c46fc559cb4551a9cd4e9fd6f8"),
    ]
    static let total = files.reduce(Int64(0)) { $0 + $1.size }
    nonisolated private static let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("giga-v4", isDirectory: true)
    nonisolated private static let draft = home.appendingPathComponent("draft", isDirectory: true)
    nonisolated static let dir = home.appendingPathComponent("model", isDirectory: true)

    func prepare() {
        switch model { case .none, .failed: break; default: return }
        if FileManager.default.fileExists(atPath: Self.dir.path) { model = .ready; return }
        var home = Self.home
        try? FileManager.default.createDirectory(at: Self.draft, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true; try? home.setResourceValues(v)
        let missing = Self.files.filter { Self.sizeOf(Self.draft.appendingPathComponent($0.path)) != $0.size }
        guard !missing.isEmpty else { build(); return }
        for f in missing { try? FileManager.default.removeItem(at: Self.draft.appendingPathComponent(f.path)) }
        let have = Self.total - missing.reduce(0) { $0 + $1.size }
        model = .loading(Double(have) / Double(Self.total))
        let l = loader ?? Loader(draft: Self.draft)
        loader = l
        l.onProgress = { [weak self] got in
            guard let self, case .loading = self.model else { return }
            self.model = .loading(min(1, Double(have + got) / Double(Self.total)))
        }
        l.onEnd = { [weak self] err in
            guard let self, case .loading = self.model else { return }
            if let err { self.model = .failed(err); self.log("голос: модель не скачалась: \(err)") } else { self.build() }
        }
        l.start(missing.map { ($0.path, URL(string: Self.source + $0.path)!) })
    }

    nonisolated private static func sizeOf(_ u: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? -1
    }

    private func build() {
        model = .preparing
        let t0 = Date.now
        Task {
            do {
                try await Self.assemble()
                try await ears.warm()
                await ears.drop()
                model = .ready
                log("голос: модель готова за \(Int(Date.now.timeIntervalSince(t0))) с")
            } catch {
                model = .failed(error.localizedDescription)
                log("голос: модель не собралась: \(error.localizedDescription)")
            }
        }
    }

    nonisolated private static func assemble() async throws {
        let fm = FileManager.default
        for f in files {
            let u = draft.appendingPathComponent(f.path)
            guard try sha(u) == f.sha else { try? fm.removeItem(at: u); throw APIError(message: "файл модели повреждён, скачаю заново") }
        }
        let made = home.appendingPathComponent("made", isDirectory: true)
        try? fm.removeItem(at: made)
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        for p in Giga.parts {
            let c = try await MLModel.compileModel(at: draft.appendingPathComponent(p + ".mlpackage"))
            try fm.moveItem(at: c, to: made.appendingPathComponent(p + ".mlmodelc"))
            try? fm.removeItem(at: draft.appendingPathComponent(p + ".mlpackage"))
        }
        try fm.copyItem(at: draft.appendingPathComponent("tokens.json"), to: made.appendingPathComponent("tokens.json"))
        try fm.moveItem(at: made, to: dir)
        try? fm.removeItem(at: draft)
    }

    nonisolated private static func sha(_ u: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }
        var s = SHA256()
        while let d = try autoreleasepool(invoking: { try h.read(upToCount: 4 << 20) }), !d.isEmpty { s.update(data: d) }
        return s.finalize().map { String(format: "%02x", $0) }.joined()
    }

    var modelText: String {
        switch model {
        case .none: "Модель ещё не скачана. Пока голос распознаёт Мак."
        case .loading(let p): "Скачиваю модель по Wi-Fi: \(Int(p * 100)) % из \(Self.total / 1_000_000) МБ. Пока голос распознаёт Мак."
        case .preparing: "Модель скачана, готовлю её. Пока голос распознаёт Мак."
        case .ready: "Готово: голос распознаёт сам iPhone"
        case .failed(let e): "Модель не скачалась: \(e). Пока голос распознаёт Мак."
        }
    }

    func warm() {
        idle?.cancel()
        guard model == .ready else { return }
        Task { if await fits() { try? await ears.warm() } }
    }

    func text(_ url: URL, patient: Bool = true) async throws -> String {
        let bg = UIApplication.shared.beginBackgroundTask(withName: "голос")
        defer { UIApplication.shared.endBackgroundTask(bg); rest() }
        if let t = await here(url) { return t }
        let t0 = Date.now, data = try Data(contentsOf: url)
        let r = patient ? try await api.again { try await self.api.postBlob("/api/transcribe", data, type: "audio/mp4") } : try await api.postBlob("/api/transcribe", data, type: "audio/mp4")
        log("голос: Мак, \(Int(Date.now.timeIntervalSince(t0) * 1000)) мс")
        guard let t = r.s("text"), !t.isEmpty else { throw APIError(message: "речи не слышно") }
        return t
    }

    private func here(_ url: URL) async -> String? {
        guard model == .ready else { log("голос: на Мак, модель не готова"); return nil }
        guard await fits() else { log("голос: на Мак, мало памяти"); return nil }
        do {
            let r = try await ears.hear(url)
            let ok = !r.text.isEmpty && r.sure >= Self.sureMin
            log(String(format: "голос: iPhone, %.1f с записи за %.2f с, уверенность %.2f, память %d МБ", r.audio, r.took, r.sure, Self.memory() >> 20)
                + (ok ? "" : ", отдаю Маку"))
            if ok { compare(url, r) }
            return ok ? r.text : nil
        } catch {
            log("голос: на Мак, \(error.localizedDescription)")
            return nil
        }
    }

    private func compare(_ url: URL, _ r: Giga.Out) {
        let n = UserDefaults.standard.integer(forKey: "voiceCompared")
        guard n < 10, let audio = try? Data(contentsOf: url) else { return }
        #if targetEnvironment(macCatalyst)
        let free = 0
        #else
        let free = Int(os_proc_available_memory() >> 20)
        #endif
        let head: JSON = ["text": r.text, "audio": r.audio, "took": r.took, "sure": r.sure, "memory_mb": Int(Self.memory() >> 20), "free_mb": free,
                          "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""]
        guard var body = try? JSONSerialization.data(withJSONObject: head) else { return }
        body.append(0x0A); body.append(audio)
        Task { [api] in
            guard (try? await api.postBlob("/api/voicecheck", body, type: "application/octet-stream")) != nil else { return }
            UserDefaults.standard.set(n + 1, forKey: "voiceCompared")
        }
    }

    private func rest() {
        idle?.cancel()
        idle = Task { [ears] in
            try? await Task.sleep(for: .seconds(120))
            if !Task.isCancelled { await ears.drop() }
        }
    }

    private func fits() async -> Bool { if await ears.loaded { return true }; return Self.room() }
    private static func room() -> Bool {
        #if targetEnvironment(macCatalyst)
        true
        #else
        os_proc_available_memory() > needMemory
        #endif
    }
    static func memory() -> UInt64 {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        let k = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return k == KERN_SUCCESS ? UInt64(i.phys_footprint) : 0
    }

    private static let recs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("voice", isDirectory: true)

    static func file(for key: String) -> URL { recs.appendingPathComponent("\(key)~\(Int(Date.now.timeIntervalSince1970 * 1000)).m4a") }

    func kept(_ key: String) -> [Rec] { kept.filter { $0.id.hasPrefix(key + "~") } }
    func keep(_ url: URL) {
        guard !kept.contains(where: { $0.url == url }), let s = Self.seconds(url) else { return }
        kept.append(Rec(url: url, seconds: s))
    }

    func release(_ url: URL) { kept.removeAll { $0.url == url } }
    func forget(_ url: URL) {
        release(url)
        try? FileManager.default.removeItem(at: url)
    }
    private func loadKept() {
        let all = (try? FileManager.default.contentsOfDirectory(at: Self.recs, includingPropertiesForKeys: nil)) ?? []
        for u in all.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if let s = Self.seconds(u) { kept.append(Rec(url: u, seconds: s)) }
            else { try? FileManager.default.removeItem(at: u) }
        }
    }
    private static func seconds(_ u: URL) -> Double? {
        guard let f = try? AVAudioFile(forReading: u), f.length > 0 else { return nil }
        return Double(f.length) / f.processingFormat.sampleRate
    }

    func check() async {
        let fm = FileManager.default
        let from = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("voicecheck")
        let list = ((try? fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
        while model != .ready { if case .failed = model { return }; try? await Task.sleep(for: .seconds(1)) }
        var out: [[String: Any]] = []
        for (name, units) in [("ne", MLComputeUnits.cpuAndNeuralEngine), ("gpu", .cpuAndGPU), ("cpu", .cpuOnly)] {
            let e = Ears(units: units), t = Date.now
            do { try await e.warm() } catch { out.append(["unit": name, "error": error.localizedDescription]); continue }
            out.append(["unit": name, "load": Date.now.timeIntervalSince(t), "memory_mb": Int(Self.memory() >> 20)])
            for u in list {
                guard let r = try? await e.hear(u) else { out.append(["unit": name, "file": u.lastPathComponent, "error": "не вышло"]); continue }
                out.append(["unit": name, "file": u.lastPathComponent, "text": r.text, "sure": r.sure, "audio": r.audio, "took": r.took, "memory_mb": Int(Self.memory() >> 20)])
            }
        }
        let f = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("voicecheck.json")
        try? JSONSerialization.data(withJSONObject: out, options: .prettyPrinted).write(to: f)
        log("голос: замер окончен")
    }
}

actor Ears {
    private let units: MLComputeUnits
    private var giga: Giga?
    init(units: MLComputeUnits = .cpuAndNeuralEngine) { self.units = units }
    var loaded: Bool { giga != nil }

    func warm() throws { if giga == nil { giga = try Giga(dir: Voice.dir, units: units) } }
    func hear(_ url: URL) throws -> Giga.Out { try warm(); return try giga!.transcribe(url) }
    func drop() { giga = nil }
}

final class Loader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    @MainActor var onProgress: (Int64) -> Void = { _ in }
    @MainActor var onEnd: (String?) -> Void = { _ in }
    private let draft: URL
    private var got: [String: Int64] = [:]
    private var left = Set<String>()
    private var shown = Date.distantPast
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: "giga-v4")
        c.allowsExpensiveNetworkAccess = false
        c.allowsConstrainedNetworkAccess = false
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = false
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1
        return URLSession(configuration: c, delegate: self, delegateQueue: q)
    }()

    init(draft: URL) { self.draft = draft }

    func start(_ want: [(String, URL)]) {
        let s = session
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [self] in
            s.getAllTasks { [self] running in
                s.delegateQueue.addOperation { [self] in
                    let need = want.filter { !FileManager.default.fileExists(atPath: draft.appendingPathComponent($0.0).path) }
                    left = Set(need.map(\.0)); got = [:]
                    if left.isEmpty { end(nil); return }
                    let on = Set(running.compactMap(\.taskDescription))
                    for (path, url) in need where !on.contains(path) {
                        let t = s.downloadTask(with: url); t.taskDescription = path; t.resume()
                    }
                }
            }
        }
    }
    private func end(_ why: String?) {
        if why == nil { session.getAllTasks { $0.forEach { $0.cancel() } } }
        Task { @MainActor in onEnd(why) }
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite: Int64) {
        got[t.taskDescription ?? ""] = n
        guard Date.now.timeIntervalSince(shown) > 0.5 else { return }
        shown = .now
        tell()
    }
    private func tell() { let n = got.values.reduce(0, +); Task { @MainActor in onProgress(n) } }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo tmp: URL) {
        guard let path = t.taskDescription, (t.response as? HTTPURLResponse)?.statusCode == 200 || (t.response as? HTTPURLResponse)?.statusCode == 206 else { return }
        let to = draft.appendingPathComponent(path), fm = FileManager.default
        try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: to)
        try? fm.moveItem(at: tmp, to: to)
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard let path = t.taskDescription else { return }
        let ok = e == nil && FileManager.default.fileExists(atPath: draft.appendingPathComponent(path).path)
        if ok {
            left.remove(path); tell()
            if left.isEmpty { end(nil) }
            return
        }
        if let d = (e as? URLError)?.downloadTaskResumeData {
            let n = s.downloadTask(withResumeData: d); n.taskDescription = path; n.resume()
            return
        }
        let why = e?.localizedDescription ?? "ответ \((t.response as? HTTPURLResponse)?.statusCode ?? 0)"
        end(why)
    }
}
