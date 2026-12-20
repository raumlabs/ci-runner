import Foundation

/// Running commands in a VM over SSH, as its `admin` user.
///
/// Cirrus Labs' images let `admin` in with the password `admin` on the VM's private network, which only
/// this Mac reaches. The runner image also holds this Mac's ci-runner key (see prepare-image.sh), which
/// is tried first; the password is the way in to a fresh Cirrus image that does not have the key yet.
public enum Remote {
    public static let user = "admin"
    static let password = "admin"

    public static var privateKey: URL { Store.ssh.appendingPathComponent("id_ed25519") }
    public static var publicKey: URL { Store.ssh.appendingPathComponent("id_ed25519.pub") }
    static var askpass: URL { Store.ssh.appendingPathComponent("askpass") }

    /// Makes the key pair and the password helper on first use.
    public static func prepare() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Store.ssh, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !fm.fileExists(atPath: privateKey.path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            p.arguments = ["-q", "-t", "ed25519", "-N", "", "-C", "ci-runner", "-f", privateKey.path]
            p.standardOutput = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw VMError.unsupported("ssh-keygen failed") }
        }
        let helper = "#!/bin/sh\necho \(password)\n"
        if (try? String(contentsOf: askpass, encoding: .utf8)) != helper {
            try helper.write(to: askpass, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: askpass.path)
        }
    }

    /// `ssh` arguments that run `command` at `address`. With `stdin` false the command reads nothing.
    /// With `keyOnly`, the password is not tried (prepare-image checks the key works this way).
    public static func sshArguments(address: String, command: [String], stdin: Bool, keyOnly: Bool) -> [String] {
        var args = [
            "-q", "-T",
            "-i", privateKey.path,
            "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=no",
            "-o", "UserKnownHostsFile=/dev/null",
            "-o", "LogLevel=ERROR",
            "-o", "ConnectTimeout=5",
            "-o", "ServerAliveInterval=30",
            "-o", "ServerAliveCountMax=6",
            "-o", keyOnly ? "PreferredAuthentications=publickey" : "PreferredAuthentications=publickey,password",
            "-o", "NumberOfPasswordPrompts=1",
        ]
        if !stdin { args.append("-n") }
        args += ["\(user)@\(address)", "--", command.map(quote).joined(separator: " ")]
        return args
    }

    /// The environment that lets ssh take the password from the helper instead of a terminal.
    public static func sshEnvironment(keyOnly: Bool) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        if !keyOnly {
            env["SSH_ASKPASS"] = askpass.path
            env["SSH_ASKPASS_REQUIRE"] = "force"
        }
        return env
    }

    /// One word for the VM's shell: as it is when it holds nothing the shell would read, else in single
    /// quotes.
    public static func quote(_ word: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./=:,+@%")
        if !word.isEmpty, word.unicodeScalars.allSatisfy(plain.contains) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
