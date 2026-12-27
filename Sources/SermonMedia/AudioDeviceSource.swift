import CaptureBridge
import CoreAudio
import Foundation
import SermonCore

/// A sound device macOS knows about: an audio interface, a microphone or a virtual device such as Dante Virtual Soundcard.
public struct AudioDevice: Identifiable, Hashable, Sendable {
    /// Stays the same when the device is unplugged and connected again.
    public let uid: String
    public let name: String
    public let channels: Int
    public let sampleRate: Double
    public var id: String { uid }

    public static func inputs() -> [AudioDevice] {
        allIDs().compactMap { describe($0, kAudioObjectPropertyScopeInput) }
    }

    /// Places to listen, such as headphones. Virtual devices are left out: they lead to other apps, and could send the sound round in circles.
    public static func outputs() -> [AudioDevice] {
        allIDs().filter { AudioProperty.value($0, kAudioDevicePropertyTransportType, UInt32(0)) != kAudioDeviceTransportTypeVirtual }
            .compactMap { describe($0, kAudioObjectPropertyScopeOutput) }
    }

    static func find(_ uid: String) -> AudioObjectID? {
        allIDs().first { AudioProperty.string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    private static func allIDs() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioProperty.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func describe(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> AudioDevice? {
        let channels = AudioProperty.channels(id, scope)
        guard channels > 0, AudioProperty.value(id, kAudioDevicePropertyIsHidden, UInt32(0)) != 1,
              let uid = AudioProperty.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let name = AudioProperty.string(id, kAudioObjectPropertyName) ?? uid
        return AudioDevice(uid: uid, name: name, channels: channels, sampleRate: AudioProperty.value(id, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? 0)
    }
}

enum AudioProperty {
    static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// For plain values such as numbers and structures.
    static func value<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var address = address(selector, scope)
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr ? result : nil
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }

    static func channels(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { memory.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, memory) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

struct AudioDeviceError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Receives two channels from a sound device.
public final class AudioDeviceSource: NSObject, CaptureSource, @unchecked Sendable {
    private let uid: String
    private let left: Int
    private let right: Int
    private let queue = DispatchQueue(label: "SermonRecord.sound", qos: .userInteractive)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var procedure: AudioDeviceIOProcID?
    private var rateListener: AudioObjectPropertyListenerBlock?

    // Used only on `queue`.
    private var rate = 48_000.0
    private var batcher = StereoBatcher(minimumFrames: 480)
    private var expected = 0.0

    /// Channels are numbered from 1. Use the same one twice for a mono feed.
    public init(uid: String, left: Int, right: Int) {
        self.uid = uid; self.left = left; self.right = right
    }

    public func start(with sink: CaptureSink) throws {
        guard let id = AudioDevice.find(uid) else { throw AudioDeviceError("It isn't connected or isn't running.") }
        let channels = AudioProperty.channels(id, kAudioObjectPropertyScopeInput)
        guard max(left, right) <= channels else { throw AudioDeviceError("It has only \(channels) channels. Choose the channels again in Settings.") }
        guard let format = AudioProperty.value(id, kAudioDevicePropertyStreamFormat, AudioStreamBasicDescription(), scope: kAudioObjectPropertyScopeInput),
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
            throw AudioDeviceError("Its sound format isn't supported.")
        }
        device = id
        let firstRate = AudioProperty.value(id, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? format.mSampleRate
        queue.sync { rate = firstRate > 0 ? firstRate : 48_000; batcher.reset() }

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rateChanged(sink) }
        var address = AudioProperty.address(kAudioDevicePropertyNominalSampleRate)
        if AudioObjectAddPropertyListenerBlock(id, &address, queue, listener) == noErr { rateListener = listener }

        var status = AudioDeviceCreateIOProcIDWithBlock(&procedure, id, queue) { [weak self] _, input, time, _, _ in
            self?.receive(input, time.pointee, sink)
        }
        if status == noErr { status = AudioDeviceStart(id, procedure) }
        guard status == noErr else {
            stop()
            throw AudioDeviceError("macOS couldn't start it (error \(status)).")
        }
    }

    public func stop() {
        if let procedure {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
        }
        procedure = nil
        if let rateListener {
            var address = AudioProperty.address(kAudioDevicePropertyNominalSampleRate)
            AudioObjectRemovePropertyListenerBlock(device, &address, queue, rateListener)
        }
        rateListener = nil
        queue.sync {}
    }

    private func rateChanged(_ sink: CaptureSink) {
        guard let new = AudioProperty.value(device, kAudioDevicePropertyNominalSampleRate, Float64(0)), new > 0, new != rate else { return }
        rate = new
        batcher.reset()
        sink.clockDidRestart()
    }

    private func receive(_ input: UnsafePointer<AudioBufferList>, _ time: AudioTimeStamp, _ sink: CaptureSink) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let counts = buffers.map { Int($0.mNumberChannels) }
        guard let l = StereoBatcher.locate(channel: left, in: counts), let r = StereoBatcher.locate(channel: right, in: counts),
              let leftData = buffers[l.buffer].mData, let rightData = buffers[r.buffer].mData else { return }
        func frames(_ index: Int) -> Int { Int(buffers[index].mDataByteSize) / MemoryLayout<Float>.size / counts[index] }
        let count = min(frames(l.buffer), frames(r.buffer))
        guard count > 0 else { return }
        let position = time.mFlags.contains(.sampleTimeValid) ? time.mSampleTime : expected
        expected = position + Double(count)
        let packets = batcher.add(position: position, frames: count,
                                  left: leftData.assumingMemoryBound(to: Float.self) + l.offset, leftStride: counts[l.buffer],
                                  right: rightData.assumingMemoryBound(to: Float.self) + r.offset, rightStride: counts[r.buffer])
        for packet in packets {
            sink.didReceiveAudio(packet.samples, frames: packet.samples.count / 2, sampleRate: rate, time: packet.position / rate)
        }
    }
}
