import XCTest
@testable import VMKit

final class LeasesTests: XCTestCase {
    let text = """
    {
    \tname=admins-Virtual-Machine
    \tip_address=192.168.64.5
    \thw_address=1,a2:f4:9b:b0:a0:68
    \tidentifier=1,a2:f4:9b:b0:a0:68
    \tlease=0x7fffffff
    }
    {
    \tname=admins-Virtual-Machine
    \tip_address=192.168.64.9
    \thw_address=1,a:2:3b:0:0:1
    \tidentifier=1,a:2:3b:0:0:1
    \tlease=0x7ffffff0
    }
    {
    \tname=old
    \tip_address=192.168.64.3
    \thw_address=1,a2:f4:9b:b0:a0:68
    \tlease=0x10
    }
    """

    func testFindsTheLiveLeaseByMAC() {
        XCTAssertEqual(Leases.address(for: "a2:f4:9b:b0:a0:68", in: text), "192.168.64.5")
        XCTAssertEqual(Leases.address(for: "0a:02:3b:00:00:01", in: text), "192.168.64.9")
        XCTAssertNil(Leases.address(for: "a2:f4:9b:b0:a0:69", in: text))
    }

    func testExpiredLeasesDoNotCount() {
        let later = Date(timeIntervalSince1970: 0x7ffffff8)
        XCTAssertEqual(Leases.address(for: "a2:f4:9b:b0:a0:68", in: text, now: later), "192.168.64.5")
        XCTAssertNil(Leases.address(for: "0a:02:3b:00:00:01", in: text, now: later))
    }
}

final class RemoteTests: XCTestCase {
    func testQuotingKeepsEachWordWhole() {
        XCTAssertEqual(Remote.quote("/bin/bash"), "/bin/bash")
        XCTAssertEqual(Remote.quote("-c"), "-c")
        XCTAssertEqual(Remote.quote("read -r j; cd ~/x && exec ./run.sh \"$j\""), #"'read -r j; cd ~/x && exec ./run.sh "$j"'"#)
        XCTAssertEqual(Remote.quote("it's"), #"'it'\''s'"#)
        XCTAssertEqual(Remote.quote(""), "''")
    }

    func testSSHArguments() {
        let args = Remote.sshArguments(address: "192.168.64.5", command: ["/bin/bash", "-c", "echo hi"], stdin: false, keyOnly: true)
        XCTAssertEqual(args.suffix(3), ["admin@192.168.64.5", "--", "/bin/bash -c 'echo hi'"])
        XCTAssertTrue(args.contains("-n"))
        XCTAssertTrue(args.contains("PreferredAuthentications=publickey"))
        let withInput = Remote.sshArguments(address: "h", command: ["true"], stdin: true, keyOnly: false)
        XCTAssertFalse(withInput.contains("-n"))
        XCTAssertTrue(withInput.contains("PreferredAuthentications=publickey,password"))
    }
}

final class ConfigTests: XCTestCase {
    let json = #"{"arch":"arm64","cpuCount":4,"cpuCountMin":2,"diskFormat":"asif","display":{"height":768,"width":1024},"ecid":"AAAA","hardwareModel":"AAAA","macAddress":"a2:f4:9b:b0:a0:68","memorySize":8589934592,"memorySizeMin":4294967296,"os":"darwin","version":1}"#

    func testChangesKeepOtherFields() throws {
        var c = try VMConfig(data: Data(json.utf8))
        try c.setCPU(8)
        try c.setMemory(megabytes: 16384)
        XCTAssertThrowsError(try c.setCPU(1))
        XCTAssertThrowsError(try c.setMemory(megabytes: 1024))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("civm-config-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try c.write(to: url)
        let back = try VMConfig(contentsOf: url)
        XCTAssertEqual(back.cpuCount, 8)
        XCTAssertEqual(back.memorySize, 16 << 30)
        XCTAssertEqual(back.fields["diskFormat"] as? String, "asif")
        XCTAssertEqual(back.displayWidth, 1024)
    }

    /// Cirrus Labs' ubuntu:24.04 config.json as published: no hardware identity, which a Linux VM doesn't have.
    func testLinuxConfig() throws {
        let linux = #"{"cpuCount":4,"memorySize":4294967296,"os":"linux","arch":"arm64","version":1,"memorySizeMin":4294967296,"macAddress":"0e:3f:74:f9:92:75","display":{"width":1024,"height":768},"diskFormat":"raw","cpuCountMin":4}"#
        let c = try VMConfig(data: Data(linux.utf8))
        XCTAssertTrue(c.isLinux)
        XCTAssertNil(c.ecid)
        XCTAssertThrowsError(try VMConfig(data: Data(linux.replacingOccurrences(of: #""arch":"arm64""#, with: #""arch":"amd64""#).utf8)))
        XCTAssertThrowsError(try VMConfig(data: Data(linux.replacingOccurrences(of: #""os":"linux""#, with: #""os":"windows""#).utf8)))
        // A macOS VM still needs its identity.
        XCTAssertThrowsError(try VMConfig(data: Data(json.replacingOccurrences(of: #""ecid":"AAAA","#, with: "").utf8)))
        XCTAssertFalse(try VMConfig(data: Data(json.utf8)).isLinux)
    }

    func testDiskOnlyGrows() throws {
        let dir = VMDir(url: FileManager.default.temporaryDirectory.appendingPathComponent("civm-disk-\(UUID())"))
        try FileManager.default.createDirectory(at: dir.url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir.url) }
        try Data(json.utf8).write(to: dir.config)
        FileManager.default.createFile(atPath: dir.disk.path, contents: nil)
        let size = { (try FileManager.default.attributesOfItem(atPath: dir.disk.path)[.size] as? NSNumber)?.uint64Value }
        try Ops.set(dir, cpu: nil, memoryMB: nil, diskGB: 2)
        XCTAssertEqual(try size(), 2_000_000_000)
        try Ops.set(dir, cpu: nil, memoryMB: nil, diskGB: 2)
        XCTAssertThrowsError(try Ops.set(dir, cpu: nil, memoryMB: nil, diskGB: 1))
        XCTAssertEqual(try size(), 2_000_000_000)
    }

    func testRandomMACIsLocalUnicast() {
        for _ in 0..<50 {
            let mac = VMConfig.randomMACAddress()
            let first = UInt8(mac.prefix(2), radix: 16)!
            XCTAssertEqual(first & 0b11, 0b10, mac)
            XCTAssertEqual(mac.split(separator: ":").count, 6)
        }
    }
}

final class ImageTests: XCTestCase {
    func testReferences() {
        let r = Reference("ghcr.io/cirruslabs/macos-golden-gate-xcode:27.2")
        XCTAssertEqual(r?.host, "ghcr.io")
        XCTAssertEqual(r?.repository, "cirruslabs/macos-golden-gate-xcode")
        XCTAssertEqual(r?.tag, "27.2")
        XCTAssertNil(Reference("raum-runner"))
        XCTAssertNil(Reference("raum-mac-1-20261219-170620"))
        XCTAssertNil(Reference("ghcr.io/../x:1"))
    }

    func testChallenge() {
        let p = Puller.challengeParameters(#"Bearer realm="https://ghcr.io/token",service="ghcr.io",scope="repository:cirruslabs/x:pull""#)
        XCTAssertEqual(p["realm"], "https://ghcr.io/token")
        XCTAssertEqual(p["scope"], "repository:cirruslabs/x:pull")
    }

    func testManifestParts() throws {
        let disk = { (i: Int) in Layer(mediaType: "application/vnd.cirruslabs.tart.disk.v2", size: 10, digest: "sha256:\(i)",
                                       annotations: ["org.cirruslabs.tart.uncompressed-size": "536870912",
                                                     "org.cirruslabs.tart.uncompressed-content-digest": "sha256:u\(i)"]) }
        let m = Manifest(layers: [Layer(mediaType: "application/vnd.cirruslabs.tart.config.v1", size: 1, digest: "sha256:c"),
                                  disk(1), disk(2),
                                  Layer(mediaType: "application/vnd.cirruslabs.tart.nvram.v1", size: 1, digest: "sha256:n")])
        let parts = try m.parts()
        XCTAssertEqual(parts.disk.map(\.digest), ["sha256:1", "sha256:2"])
        var overlay = m
        overlay.layers.insert(Layer(mediaType: "application/vnd.cirruslabs.tart.disk.asif.overlay.v1", size: 1, digest: "sha256:o"), at: 2)
        XCTAssertThrowsError(try overlay.parts())
    }

    /// An LZ4 layer unpacks at its offset, skips zeros and reports the unpacked digest.
    func testUnpack() throws {
        var raw = Data(count: 1 << 23)                     // 8 MiB: 4 MiB zeros, then data
        for i in (1 << 22)..<(1 << 22) + 4096 { raw[i] = UInt8(i & 0xff) }
        let packed = try (raw as NSData).compressed(using: .lz4) as Data
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("civm-unpack-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let layer = dir.appendingPathComponent("layer"), disk = dir.appendingPathComponent("disk")
        try packed.write(to: layer)
        FileManager.default.createFile(atPath: disk.path, contents: nil)
        let h = try FileHandle(forWritingTo: disk); try h.truncate(atOffset: 3 << 22); try h.close()
        let digest = try Puller.unpack(layer, to: disk, at: 1 << 22)
        XCTAssertEqual(digest, "sha256:" + SHA256Hex(raw))
        let written = try Data(contentsOf: disk)
        XCTAssertEqual(written.subdata(in: (1 << 22)..<(3 << 22)), raw)
    }
}

import CryptoKit
func SHA256Hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
