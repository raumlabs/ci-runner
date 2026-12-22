import Foundation
import Virtualization

/// Runs one VM, macOS or arm64 Linux, with Apple's Virtualization framework, without a window, until
/// the guest shuts down or this process is told to stop it.
///
/// SIGTERM asks the guest to shut down and turns the VM off if it has not within `grace` seconds;
/// SIGINT turns it off at once. Either way the process exits once the VM is off.
@MainActor
public final class Machine: NSObject, VZVirtualMachineDelegate {
    let dir: VMDir
    private var vm: VZVirtualMachine?
    private var signals: [DispatchSourceSignal] = []
    private let grace: TimeInterval

    public init(_ dir: VMDir, grace: TimeInterval = 30) {
        self.dir = dir
        self.grace = grace
    }

    public static func configuration(for dir: VMDir) throws -> VZVirtualMachineConfiguration {
        let config = try dir.readConfig()
        let c = VZVirtualMachineConfiguration()
        if config.isLinux {
            // Linux boots from the disk's EFI partition; nvram.bin is the EFI variable store. The devices
            // are the ones Tart gives Linux VMs, so Cirrus Labs' Linux images boot as they do there.
            let loader = VZEFIBootLoader()
            loader.variableStore = VZEFIVariableStore(url: dir.nvram)
            c.bootLoader = loader
            c.platform = VZGenericPlatformConfiguration()
            let graphics = VZVirtioGraphicsDeviceConfiguration()
            graphics.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: config.displayWidth,
                                                                      heightInPixels: config.displayHeight)]
            c.graphicsDevices = [graphics]
            c.keyboards = [VZUSBKeyboardConfiguration()]
            c.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        } else {
            guard let ecidData = config.ecid, let ecid = VZMacMachineIdentifier(dataRepresentation: ecidData),
                  let modelData = config.hardwareModel, let model = VZMacHardwareModel(dataRepresentation: modelData) else {
                throw VMError.badConfig("unreadable machine identity")
            }
            guard model.isSupported else { throw VMError.unsupported("this Mac's macOS cannot run this VM: update macOS") }

            let platform = VZMacPlatformConfiguration()
            platform.machineIdentifier = ecid
            platform.hardwareModel = model
            platform.auxiliaryStorage = VZMacAuxiliaryStorage(url: dir.nvram)
            c.bootLoader = VZMacOSBootLoader()
            c.platform = platform

            let graphics = VZMacGraphicsDeviceConfiguration()
            graphics.displays = [VZMacGraphicsDisplayConfiguration(widthInPixels: config.displayWidth,
                                                                   heightInPixels: config.displayHeight, pixelsPerInch: 72)]
            c.graphicsDevices = [graphics]
            c.keyboards = [VZMacKeyboardConfiguration()]
            c.pointingDevices = [VZMacTrackpadConfiguration()]
        }
        c.cpuCount = config.cpuCount
        c.memorySize = config.memorySize

        let network = VZVirtioNetworkDeviceConfiguration()
        network.attachment = VZNATNetworkDeviceAttachment()
        guard let mac = VZMACAddress(string: config.macAddress) else { throw VMError.badConfig("bad MAC address") }
        network.macAddress = mac
        c.networkDevices = [network]

        // A Linux guest's disk is cached by the host and flushed with fsync: with the automatic mode, heavy
        // writes while the Mac was short of memory came back corrupted (programs died of SIGILL, ext4 went
        // read-only; two VMs at once on 2026-12-22), the Virtualization bug Lima, UTM and vfkit work around
        // the same way. macOS guests keep the mode they have run with.
        let disk = try VZDiskImageStorageDeviceAttachment(url: dir.disk, readOnly: false,
                                                          cachingMode: config.isLinux ? .cached : .automatic,
                                                          synchronizationMode: config.isLinux ? .fsync : .full)
        c.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: disk)]
        c.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        c.socketDevices = [VZVirtioSocketDeviceConfiguration()]
        c.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]
        try c.validate()
        return c
    }

    /// Starts the VM and returns; the process should then run the main thread's run loop, and exits
    /// when the VM is off.
    public func start() throws {
        if let pid = dir.runningPID, pid != getpid() { throw VMError.running(dir.name) }
        let vm = VZVirtualMachine(configuration: try Self.configuration(for: dir))
        vm.delegate = self
        self.vm = vm
        try "\(getpid())\n".write(to: dir.pidFile, atomically: true, encoding: .utf8)

        for (sig, force) in [(SIGTERM, false), (SIGINT, true)] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.stop(force: force) } } }
            source.resume()
            signals.append(source)
        }

        vm.start { [weak self] result in
            guard case .failure(let error) = result else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finish("could not start: \(error.localizedDescription)", code: 1) }
            }
        }
    }

    private var stopping = false

    func stop(force: Bool) {
        guard let vm else { finish(nil, code: 0); return }
        if force || stopping || !vm.canRequestStop {
            vm.stop { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(nil, code: 0) } } }
            return
        }
        stopping = true
        try? vm.requestStop()
        DispatchQueue.main.asyncAfter(deadline: .now() + grace) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let vm = self.vm, vm.state != .stopped else { return }
                vm.stop { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(nil, code: 0) } } }
            }
        }
    }

    nonisolated public func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(nil, code: 0) } }
    }

    nonisolated public func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.finish("stopped: \(error.localizedDescription)", code: 1) } }
    }

    private func finish(_ message: String?, code: Int32) {
        if let message { FileHandle.standardError.write(Data("\(dir.name) \(message)\n".utf8)) }
        if (try? String(contentsOf: dir.pidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == "\(getpid())" {
            try? FileManager.default.removeItem(at: dir.pidFile)
        }
        exit(code)
    }
}
