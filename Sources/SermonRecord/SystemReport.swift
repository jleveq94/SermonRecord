import AppKit
import AVFoundation
import CoreMedia
import CaptureBridge
import Foundation
import SermonMedia
import VideoToolbox

/// Facts about this Mac for the troubleshooting log.
@MainActor
enum SystemReport {
    static func summary() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?", build = info?["CFBundleVersion"] as? String ?? "?"
        return "SermonRecord \(version) (build \(build)), macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(sysctl("hw.model")), \(sysctl("machdep.cpu.brand_string")), \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB memory"
    }

    static func full(recordingsFolder: String) -> String {
        var lines = [summary(), "Saved: \(Date().formatted(.iso8601)), time zone \(TimeZone.current.identifier)", "Load: \(load())"]
        var encoders: CFArray?
        VTCopyVideoEncoderList(nil, &encoders)
        for encoder in (encoders as? [[String: Any]]) ?? [] {
            guard let codec = encoder[kVTVideoEncoderList_CodecType as String] as? UInt32, codec == kCMVideoCodecType_HEVC || codec == kCMVideoCodecType_H264 else { continue }
            lines.append("Encoder: \(encoder[kVTVideoEncoderList_EncoderID as String] ?? "?"), hardware: \(encoder[kVTVideoEncoderList_IsHardwareAccelerated as String] as? Bool ?? false)")
        }
        let driver = NSDictionary(contentsOfFile: "/Library/Frameworks/DeckLinkAPI.framework/Resources/Info.plist")?["CFBundleShortVersionString"]
        let driverText = (driver as? String) ?? (DeckLinkSource.isDriverInstalled ? "installed" : "not installed")
        lines.append("Blackmagic driver: \(driverText), devices: \(DeckLinkSource.deviceNames())")
        lines.append("NDI installed: \(NDISource.isRuntimeInstalled), sources: \(NDISource.sourceNames())")
        for device in AudioDevice.inputs() { lines.append("Sound device: \(device.name), \(device.channels) channels, \(Int(device.sampleRate)) Hz") }
        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        lines.append("Microphone permission: \(permission == .authorized ? "allowed" : permission == .notDetermined ? "not asked" : "refused")")
        let keys: Set<URLResourceKey> = [.volumeLocalizedFormatDescriptionKey, .volumeIsLocalKey, .volumeIsInternalKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]
        if let v = try? URL(fileURLWithPath: recordingsFolder).resourceValues(forKeys: keys) {
            lines.append("Recordings disk: \(v.volumeLocalizedFormatDescription ?? "?"), local: \(v.volumeIsLocal ?? false), internal: \(v.volumeIsInternal ?? false), free \(v.volumeAvailableCapacity ?? 0) of \(v.volumeTotalCapacity ?? 0) bytes")
        } else { lines.append("Recordings disk: the folder doesn't exist") }
        for screen in NSScreen.screens { lines.append("Screen: \(Int(screen.frame.width))x\(Int(screen.frame.height)) at \(screen.backingScaleFactor)x") }
        return lines.joined(separator: "\n")
    }

    static func load() -> String {
        var averages = [Double](repeating: 0, count: 3)
        getloadavg(&averages, 3)
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        let heat: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: heat = "normal"
        case .fair: heat = "warm"
        case .serious: heat = "hot"
        case .critical: heat = "critical"
        @unknown default: heat = "?"
        }
        let megabytes = result == 0 ? usage.ri_phys_footprint / 1_048_576 : 0
        let power = ProcessInfo.processInfo.isLowPowerModeEnabled ? ", low power mode" : ""
        return "load " + String(format: "%.1f", averages[0]) + ", memory \(megabytes) MB, temperature \(heat)\(power)"
    }

    /// The newest reports macOS wrote when the app crashed or hung.
    static func crashReports() -> String {
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/DiagnosticReports")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("SermonRecord") }
            .sorted { modified($0) > modified($1) }
        if files.isEmpty { return "None" }
        return files.prefix(3).map { file in
            let text = (try? Data(contentsOf: file)).map { String(decoding: $0.prefix(150_000), as: UTF8.self) } ?? "unreadable"
            return "--- \(file.lastPathComponent)\n\(text)"
        }.joined(separator: "\n")
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private static func sysctl(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var value = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &value, &size, nil, 0)
        return String(cString: value)
    }
}
