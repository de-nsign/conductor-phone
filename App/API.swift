import Foundation

typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func s(_ k: String) -> String? { self[k] as? String }
    func i(_ k: String) -> Int? { (self[k] as? NSNumber)?.intValue }
    func d(_ k: String) -> Double? { (self[k] as? NSNumber)?.doubleValue }
    func b(_ k: String) -> Bool { (self[k] as? NSNumber)?.boolValue ?? false }
    func o(_ k: String) -> JSON? { self[k] as? JSON }
    func a(_ k: String) -> [JSON] { self[k] as? [JSON] ?? [] }
    func strings(_ k: String) -> [String] { (self[k] as? [Any])?.compactMap { $0 as? String } ?? [] }
}

struct APIError: LocalizedError {
    var message: String
    var status: Int? = nil
    var net = false
    var errorDescription: String? { message }
}

final class API: @unchecked Sendable {
    static let getTimeout: TimeInterval = 20, postTimeout: TimeInterval = 45, blobTimeout: TimeInterval = 300

    static let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0

    let lost: String
    init(lost: String = "нет связи с Маком") { self.lost = lost }

    private let lock = NSLock()
    private var _base: URL?
    var base: URL? {
        get { lock.withLock { _base } }
        set { lock.withLock { _base = newValue } }
    }

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.waitsForConnectivity = false
        c.requestCachePolicy = .useProtocolCachePolicy
        c.urlCache = URLCache(memoryCapacity: 40 << 20, diskCapacity: 300 << 20)
        return URLSession(configuration: c)
    }()

    static func newKey() -> String {
        String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + UUID().uuidString.prefix(8).lowercased()
    }

    static func candidates() -> [URL] {
        var out: [URL] = []
        if let own = UserDefaults.standard.string(forKey: "serverURL"), let u = normalize(own) { out.append(u) }
        let baked = (Bundle.main.object(forInfoDictionaryKey: "PhoneHosts") as? String) ?? ""
        for part in baked.split(separator: ",") {
            let p = String(part).trimmingCharacters(in: .whitespaces)
            if p.hasPrefix("s:"), let u = URL(string: "https://" + p.dropFirst(2)) { out.append(u) }
            if p.hasPrefix("p:"), let u = URL(string: "http://" + p.dropFirst(2)) { out.append(u) }
        }
        if let test = ProcessInfo.processInfo.environment["PHONE_BASE"], let u = normalize(test) { out.insert(u, at: 0) }
        var seen = Set<String>()
        return out.filter { seen.insert($0.absoluteString).inserted }
    }

    static func normalize(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty { return nil }
        if !s.contains("://") { s = (s.first?.isNumber == true ? "http://" : "https://") + s }
        guard let u = URL(string: s), u.host != nil else { return nil }
        return u
    }

    func url(_ path: String) -> URL? {
        guard let base else { return nil }
        return URL(string: base.absoluteString + path)
    }

    private func origin(_ u: URL) -> String {
        var s = "\(u.scheme ?? "http")://\(u.host ?? "")"
        if let p = u.port { s += ":\(p)" }
        return s
    }

    private func run(_ req: URLRequest) async throws -> JSON {
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw APIError(message: lost, net: true)
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? JSON
        if !(200..<300).contains(code) {
            guard let err = obj?.s("error") else { throw APIError(message: String(code), net: true) }
            if code == 403, err.hasPrefix("чужой адрес") { throw APIError(message: err, net: true) }
            throw APIError(message: err, status: code)
        }
        guard let obj else { throw APIError(message: "ответ оборвался", net: true) }
        return obj
    }

    private func request(_ path: String, on base: URL? = nil, timeout: TimeInterval) throws -> URLRequest {
        guard let b = base ?? self.base, let u = URL(string: b.absoluteString + path) else {
            throw APIError(message: lost, net: true)
        }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.setValue(origin(b), forHTTPHeaderField: "Origin")
        r.setValue(String(API.build), forHTTPHeaderField: "X-App-Build")
        r.cachePolicy = .reloadIgnoringLocalCacheData
        return r
    }

    func get(_ path: String, on base: URL? = nil, timeout: TimeInterval = API.getTimeout) async throws -> JSON {
        try await run(try request(path, on: base, timeout: timeout))
    }

    func postRequest(_ path: String, on base: URL) throws -> URLRequest {
        var r = try request(path, on: base, timeout: API.postTimeout)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return r
    }

    func post(_ path: String, _ body: JSON, timeout: TimeInterval = API.postTimeout) async throws -> JSON {
        var r = try request(path, timeout: timeout)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await run(r)
    }

    func postBlob(_ path: String, _ data: Data, type: String) async throws -> JSON {
        var r = try request(path, timeout: API.blobTimeout)
        r.httpMethod = "POST"
        r.setValue(type, forHTTPHeaderField: "Content-Type")
        r.httpBody = data
        return try await run(r)
    }

    func download(_ path: String, name: String, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let r = try request(path, timeout: 60)
        let tmp: URL, resp: URLResponse
        do { (tmp, resp) = try await session.download(for: r, delegate: DownloadWatch(progress)) } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw APIError(message: lost, net: true)
        }
        guard (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) else {
            let err = (try? Data(contentsOf: tmp)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? JSON }?.s("error")
            throw APIError(message: err ?? "Мак не отдал файл")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent(name.isEmpty ? "file" : name)
        try FileManager.default.moveItem(at: tmp, to: dst)
        return dst
    }

    func data(_ path: String) async throws -> Data {
        var r = try request(path, timeout: 60)
        r.cachePolicy = .useProtocolCachePolicy
        let (data, resp) = try await session.data(for: r)
        guard (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) else { throw APIError(message: "не открылось") }
        return data
    }

    func act(_ path: String, _ body: JSON, forever: Bool = false, timeout: TimeInterval = API.postTimeout, onRetry: (@Sendable () -> Void)? = nil) async throws -> JSON {
        var body = body
        if body["key"] == nil { body["key"] = API.newKey() }
        let sendable = body
        return try await again(forever: forever, onRetry: onRetry) { try await self.post(path, sendable, timeout: timeout) }
    }

    func again<T>(forever: Bool = false, onRetry: (@Sendable () -> Void)? = nil, _ fn: () async throws -> T) async throws -> T {
        var waited = 0.0
        while true {
            do { return try await fn() } catch let e as APIError where e.net {
                if !forever && waited > 120 { throw e }
                onRetry?()
                let s = waited < 10 ? 1.0 : waited < 120 ? 3.0 : 10.0
                try await Task.sleep(for: .seconds(s))
                waited += s
            }
        }
    }
}

final class DownloadWatch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let on: @Sendable (Double) -> Void
    private var watch: NSKeyValueObservation?
    private var last = -1
    init(_ on: @escaping @Sendable (Double) -> Void) { self.on = on }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watch = task.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            guard let self else { return }
            let now = Int(p.fractionCompleted * 100)
            if now > self.last { self.last = now; self.on(p.fractionCompleted) }
        }
    }
}

func q(_ s: String) -> String {
    var ok = CharacterSet.urlQueryAllowed
    ok.remove(charactersIn: "&+=?#/")
    return s.addingPercentEncoding(withAllowedCharacters: ok) ?? s
}
