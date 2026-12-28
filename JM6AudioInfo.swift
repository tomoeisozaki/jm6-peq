import Foundation
import CoreAudio

struct JM6AudioInfo: Sendable {
    var rate: Double?
    var bits: UInt32?
    var rates: [Double] = []
    var format192Bits: [UInt32] = []
    var format192: Bool { format192Bits.contains { $0 >= 24 } }
    var detected = false

    static func read() -> JM6AudioInfo {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let devices: [AudioDeviceID] = list(system, kAudioHardwarePropertyDevices)
        for device in devices {
            var address = property(kAudioObjectPropertyName)
            var name: CFString?
            var size = UInt32(MemoryLayout<CFString?>.size)
            let status = withUnsafeMutablePointer(to: &name) {
                AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
            }
            guard status == noErr, let name,
                  (name as String).uppercased().replacingOccurrences(of: " ", with: "").contains("JM6PRO") else { continue }
            var info = JM6AudioInfo(detected: true)
            var rate: Double = 0
            size = UInt32(MemoryLayout<Double>.size)
            address = property(kAudioDevicePropertyNominalSampleRate)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr {
                info.rate = rate
            }
            let ranges: [AudioValueRange] = list(device, kAudioDevicePropertyAvailableNominalSampleRates)
            let standard = [44100.0, 48000, 88200, 96000, 176400, 192000, 352800, 384000]
            info.rates = standard.filter { rate in ranges.contains { $0.mMinimum <= rate && rate <= $0.mMaximum } }
            let streams: [AudioStreamID] = list(device, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
            for stream in streams {
                var format = AudioStreamBasicDescription()
                size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
                address = property(kAudioStreamPropertyPhysicalFormat)
                if AudioObjectGetPropertyData(stream, &address, 0, nil, &size, &format) == noErr,
                   format.mBitsPerChannel > 0 {
                    info.bits = format.mBitsPerChannel
                }
                let formats: [AudioStreamRangedDescription] = list(stream, kAudioStreamPropertyAvailablePhysicalFormats)
                let bitsAt192 = formats.filter {
                    $0.mSampleRateRange.mMinimum <= 192000 &&
                    $0.mSampleRateRange.mMaximum >= 192000
                }.map { $0.mFormat.mBitsPerChannel }
                info.format192Bits = Array(Set(info.format192Bits + bitsAt192)).sorted()
            }
            return info
        }
        return JM6AudioInfo()
    }

    private static func property(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func list<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [T] {
        var address = property(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr,
              size > 0, Int(size) % MemoryLayout<T>.stride == 0 else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        let ptr = UnsafeMutablePointer<T>.allocate(capacity: count)
        defer { ptr.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, ptr) == noErr else { return [] }
        return Array(UnsafeBufferPointer(start: ptr, count: Int(size) / MemoryLayout<T>.stride))
    }
}
