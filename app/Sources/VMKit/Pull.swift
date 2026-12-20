import Compression
import CryptoKit
import Foundation

/// An image name: "ghcr.io/cirruslabs/macos-golden-gate-xcode:27.2".
public struct Reference: Equatable, Sendable, CustomStringConvertible {
    public let host: String
    public let repository: String
    public let tag: String

    /// A reference has a registry host (a dot in its first part) and a tag; a plain name is a local VM.
    public init?(_ text: String) {
        guard let slash = text.firstIndex(of: "/") else { return nil }
        let host = String(text[..<slash])
        guard host.contains("."), let colon = text.lastIndex(of: ":"), colon > slash else { return nil }
        let repository = String(text[text.index(after: slash)..<colon])
        let tag = String(text[text.index(after: colon)...])
        guard !repository.isEmpty, !tag.isEmpty, !tag.contains("/"),
              repository.split(separator: "/").allSatisfy({ Store.isValidName(String($0)) }),
              Store.isValidName(tag) else { return nil }
        self.host = host; self.repository = repository; self.tag = tag
    }

    public var description: String { "\(host)/\(repository):\(tag)" }
}

/// One entry of an image manifest.
public struct Layer: Codable, Equatable, Sendable {
    public var mediaType: String
    public var size: Int
    public var digest: String
    public var annotations: [String: String]?

    public var uncompressedSize: UInt64? { annotations?["org.cirruslabs.tart.uncompressed-size"].flatMap { UInt64($0) } }
    public var uncompressedDigest: String? { annotations?["org.cirruslabs.tart.uncompressed-content-digest"] }
}

public struct Manifest: Codable, Sendable {
    public var layers: [Layer]

    static let configType = "application/vnd.cirruslabs.tart.config.v1"
    static let diskType = "application/vnd.cirruslabs.tart.disk.v2"
    static let nvramType = "application/vnd.cirruslabs.tart.nvram.v1"

    /// The image as a config, the disk in order, and the NVRAM. Disk layers are LZ4 streams of up to
    /// 512 MiB of disk.img each, laid end to end.
    public func parts() throws -> (config: Layer, disk: [Layer], nvram: Layer) {
        guard let config = layers.first(where: { $0.mediaType == Self.configType }),
              let nvram = layers.first(where: { $0.mediaType == Self.nvramType }) else {
            throw VMError.registry("the image has no VM config or NVRAM: not a macOS VM image")
        }
        let disk = layers.filter { $0.mediaType == Self.diskType }
        let other = layers.filter { ![Self.configType, Self.diskType, Self.nvramType].contains($0.mediaType) }
        guard other.isEmpty else { throw VMError.unsupported("the image has layers this tool cannot read: \(other[0].mediaType)") }
        guard !disk.isEmpty, disk.allSatisfy({ $0.uncompressedSize != nil && $0.uncompressedDigest != nil }) else {
            throw VMError.registry("the image's disk layers lack their sizes or digests")
        }
        return (config, disk, nvram)
    }
}

/// Pulls a VM image from an OCI registry into the image store. A pull that stops (no network, the Mac
/// slept, the app quit) resumes at the first disk layer it had not finished; each layer is checked
/// against its digest before it counts as done.
public final class Puller: @unchecked Sendable {
    let ref: Reference
    let session: URLSession
    private var token: String?
    private let lock = NSLock()

    public init(_ ref: Reference) {
        self.ref = ref
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 3600
        config.httpMaximumConnectionsPerHost = 16
        session = URLSession(configuration: config)
    }

    /// Pulls the image unless it is here already. `progress` gets the share done, 0…1, as it grows.
    public func pull(concurrency: Int = 8, progress: @escaping @Sendable (Double) -> Void) async throws -> VMDir {
        let target = Store.image(ref)
        if target.exists { return target }
        let fm = FileManager.default
        let partial = VMDir(url: target.url.deletingLastPathComponent().appendingPathComponent(".\(ref.tag).partial"))
        try fm.createDirectory(at: partial.url, withIntermediateDirectories: true)

        let manifestData = try await get("/v2/\(ref.repository)/manifests/\(ref.tag)",
                                         accept: "application/vnd.oci.image.manifest.v1+json")
        let manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)
        let (configLayer, diskLayers, nvramLayer) = try manifest.parts()

        // A changed manifest (the tag moved) starts over.
        let manifestFile = partial.url.appendingPathComponent("manifest.json")
        if let old = try? Data(contentsOf: manifestFile), old != manifestData {
            try? fm.removeItem(at: partial.disk)
            try? fm.removeItem(at: partial.url.appendingPathComponent("done.json"))
        }
        try manifestData.write(to: manifestFile)

        let config = try await blob(configLayer)
        _ = try VMConfig(data: config)
        try config.write(to: partial.config)
        try await blob(nvramLayer).write(to: partial.nvram)

        // The disk: sized first (sparse), then each layer written at its offset.
        let total = diskLayers.reduce(UInt64(0)) { $0 + $1.uncompressedSize! }
        if !fm.fileExists(atPath: partial.disk.path) { fm.createFile(atPath: partial.disk.path, contents: nil) }
        let sizer = try FileHandle(forWritingTo: partial.disk)
        try sizer.truncate(atOffset: total)
        try sizer.close()

        let doneFile = partial.url.appendingPathComponent("done.json")
        var done = Set((try? JSONDecoder().decode([Int].self, from: Data(contentsOf: doneFile))) ?? [])
        var offsets: [UInt64] = []
        var at: UInt64 = 0
        for layer in diskLayers { offsets.append(at); at += layer.uncompressedSize! }
        let weights = diskLayers.map { Double($0.size) }
        let all = weights.reduce(0, +)
        var finished = done.reduce(0.0) { $0 + weights[$1] }
        progress(finished / all)

        try await withThrowingTaskGroup(of: Int.self) { group in
            var next = 0
            func startNext() {
                while next < diskLayers.count, done.contains(next) { next += 1 }
                guard next < diskLayers.count else { return }
                let i = next
                next += 1
                group.addTask { [self] in
                    try await self.writeDiskLayer(diskLayers[i], at: offsets[i], into: partial.disk)
                    return i
                }
            }
            for _ in 0..<concurrency { startNext() }
            while let i = try await group.next() {
                done.insert(i)
                try JSONEncoder().encode(done.sorted()).write(to: doneFile)
                finished += weights[i]
                progress(finished / all)
                startNext()
            }
        }

        try? fm.removeItem(at: doneFile)
        try fm.moveItem(at: partial.url, to: target.url)
        return target
    }

    /// Fetches one disk layer, unpacks it at `offset` and checks the unpacked bytes' digest. Runs of
    /// zeros are skipped, so the disk stays sparse. Tried up to five times.
    func writeDiskLayer(_ layer: Layer, at offset: UInt64, into disk: URL) async throws {
        var lastError: Error = VMError.registry("could not fetch \(layer.digest)")
        for attempt in 1...5 {
            do {
                let file = try await download(layer)
                defer { try? FileManager.default.removeItem(at: file) }
                let digest = try Self.unpack(file, to: disk, at: offset)
                guard digest == layer.uncompressedDigest else {
                    throw VMError.registry("layer \(layer.digest) unpacked to the wrong bytes")
                }
                return
            } catch {
                lastError = error
                if attempt < 5 { try await Task.sleep(nanoseconds: UInt64(attempt) * 3_000_000_000) }
            }
        }
        throw lastError
    }

    /// Unpacks an LZ4 file (Apple's framing, as NSData.compressed(using: .lz4) writes it) into `disk` at
    /// `offset`; returns the unpacked bytes' "sha256:…" digest.
    static func unpack(_ file: URL, to disk: URL, at offset: UInt64) throws -> String {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: disk)
        defer { try? output.close() }
        var hasher = SHA256()
        var position = offset
        let zero = Data(count: 1 << 22)
        var writeError: Error?
        let filter = try OutputFilter(.decompress, using: .lz4, bufferCapacity: 1 << 22) { chunk in
            guard let chunk, writeError == nil else { return }
            hasher.update(data: chunk)
            if chunk.count == zero.count ? chunk != zero : chunk.contains(where: { $0 != 0 }) {
                do {
                    try output.seek(toOffset: position)
                    try output.write(contentsOf: chunk)
                } catch { writeError = error }
            }
            position += UInt64(chunk.count)
        }
        while let data = try input.read(upToCount: 1 << 22), !data.isEmpty {
            try filter.write(data)
            if let writeError { throw writeError }
        }
        try filter.finalize()
        if let writeError { throw writeError }
        return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Registry calls

    func blob(_ layer: Layer) async throws -> Data {
        let data = try await get("/v2/\(ref.repository)/blobs/\(layer.digest)", accept: "*/*")
        guard "sha256:" + SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == layer.digest else {
            throw VMError.registry("\(layer.digest) arrived damaged")
        }
        return data
    }

    func download(_ layer: Layer) async throws -> URL {
        let (file, response) = try await send("/v2/\(ref.repository)/blobs/\(layer.digest)", accept: "*/*") { request in
            try await self.session.download(for: request)
        }
        guard response.statusCode == 200 else { throw VMError.registry("\(ref.host) answered \(response.statusCode) for \(layer.digest)") }
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("civm-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: file, to: kept)
        return kept
    }

    func get(_ path: String, accept: String) async throws -> Data {
        let (data, response) = try await send(path, accept: accept) { request in
            try await self.session.data(for: request)
        }
        guard response.statusCode == 200 else { throw VMError.registry("\(ref.host) answered \(response.statusCode) for \(path)") }
        return data
    }

    /// Sends a request with the current token; on 401, gets a token as the registry's challenge says
    /// (anonymous pull access, as ghcr.io gives for public images) and sends it once more.
    func send<T>(_ path: String, accept: String,
                 _ perform: @escaping (URLRequest) async throws -> (T, URLResponse)) async throws -> (T, HTTPURLResponse) {
        for round in 0..<2 {
            var request = URLRequest(url: URL(string: "https://\(ref.host)\(path)")!)
            request.setValue(accept, forHTTPHeaderField: "Accept")
            if let token = currentToken { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            let (value, response) = try await perform(request)
            guard let http = response as? HTTPURLResponse else { throw VMError.registry("no HTTP answer from \(ref.host)") }
            if http.statusCode == 401, round == 0,
               let challenge = http.value(forHTTPHeaderField: "WWW-Authenticate") {
                try await authenticate(challenge)
                continue
            }
            return (value, http)
        }
        throw VMError.registry("\(ref.host) refused access to \(ref.repository)")
    }

    private var currentToken: String? { lock.withLock { token } }

    func authenticate(_ challenge: String) async throws {
        let params = Self.challengeParameters(challenge)
        guard let realm = params["realm"], var components = URLComponents(string: realm) else {
            throw VMError.registry("\(ref.host) asked for a login this tool cannot give")
        }
        components.queryItems = [URLQueryItem(name: "service", value: params["service"] ?? ref.host),
                                 URLQueryItem(name: "scope", value: params["scope"] ?? "repository:\(ref.repository):pull")]
        let (data, response) = try await session.data(from: components.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = (json["token"] ?? json["access_token"]) as? String else {
            throw VMError.registry("\(ref.host) gave no pull token for \(ref.repository)")
        }
        lock.withLock { token = value }
    }

    /// `Bearer realm="https://ghcr.io/token",service="ghcr.io",scope="repository:x:pull"` as a dictionary.
    static func challengeParameters(_ header: String) -> [String: String] {
        var out: [String: String] = [:]
        let body = header.hasPrefix("Bearer ") ? String(header.dropFirst(7)) : header
        for match in body.matches(of: #/(\w+)="([^"]*)"/#) { out[String(match.1)] = String(match.2) }
        return out
    }
}
