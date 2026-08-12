@preconcurrency import CoreAudio
import Foundation

/// Enumerates Core Audio input devices by stable device UID.
public enum AudioSourceDiscovery {
    public static func inputDevices() -> [AudioSourceDescriptor] {
        guard let deviceIDs = try? CoreAudioHAL.objectIDList(
            object: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDevices
        ) else { return [] }

        return deviceIDs.compactMap { deviceID in
            guard CoreAudioHAL.inputChannelCount(for: deviceID) > 0,
                  let uid = CoreAudioHAL.string(
                    object: deviceID,
                    selector: kAudioDevicePropertyDeviceUID
                  ),
                  !uid.isEmpty,
                  let name = CoreAudioHAL.string(
                    object: deviceID,
                    selector: kAudioObjectPropertyName
                  ),
                  !name.isEmpty
            else { return nil }

            let manufacturer = CoreAudioHAL.string(
                object: deviceID,
                selector: kAudioObjectPropertyManufacturer
            )?.trimmingCharacters(in: .whitespacesAndNewlines)
            return AudioSourceDescriptor(
                id: uid,
                name: name,
                detail: manufacturer.flatMap { $0.isEmpty ? nil : $0 }
            )
        }
        .sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    public static func defaultInputDeviceUID() -> String? {
        guard let deviceID: AudioObjectID = try? CoreAudioHAL.value(
            object: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDefaultInputDevice
        ), deviceID != kAudioObjectUnknown else { return nil }
        return CoreAudioHAL.string(
            object: deviceID,
            selector: kAudioDevicePropertyDeviceUID
        )
    }

    /// Resolves the numeric object ID at start; it is never persisted.
    public static func deviceID(forUID uid: String) -> AudioObjectID? {
        guard !uid.isEmpty,
              let deviceIDs = try? CoreAudioHAL.objectIDList(
                object: AudioObjectID(kAudioObjectSystemObject),
                selector: kAudioHardwarePropertyDevices
              )
        else { return nil }
        return deviceIDs.first {
            CoreAudioHAL.inputChannelCount(for: $0) > 0
                && CoreAudioHAL.string(
                    object: $0,
                    selector: kAudioDevicePropertyDeviceUID
                ) == uid
        }
    }

    public static func observeChanges(
        queue: DispatchQueue = .main,
        handler: @escaping @Sendable () -> Void
    ) -> AudioSourceObservation {
        AudioSourceObservation(queue: queue, handler: handler)
    }
}

public final class AudioSourceObservation: @unchecked Sendable {
    private let queue: DispatchQueue
    private let handler: @Sendable () -> Void
    private let lock = NSLock()
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var stopped = false

    fileprivate init(queue: DispatchQueue, handler: @escaping @Sendable () -> Void) {
        self.queue = queue
        self.handler = handler
        for selector in [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultInputDevice,
        ] {
            var address = CoreAudioHAL.address(selector)
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.notify()
            }
            if AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                queue,
                listener
            ) == noErr {
                listeners.append((address, listener))
            }
        }
    }

    deinit { stop() }

    public func stop() {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        let activeListeners = listeners
        listeners.removeAll()
        lock.unlock()
        for (storedAddress, listener) in activeListeners {
            var address = storedAddress
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                queue,
                listener
            )
        }
    }

    private func notify() {
        lock.lock()
        let active = !stopped
        lock.unlock()
        guard active else { return }
        queue.async(execute: handler)
    }
}

enum CoreAudioHAL {
    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    static func objectIDList(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> [AudioObjectID] {
        var propertyAddress = address(selector, scope: scope)
        var size: UInt32 = 0
        try check(
            AudioObjectGetPropertyDataSize(object, &propertyAddress, 0, nil, &size),
            operation: "read Core Audio device-list size"
        )
        guard size > 0 else { return [] }
        var values = [AudioObjectID](
            repeating: kAudioObjectUnknown,
            count: Int(size) / MemoryLayout<AudioObjectID>.stride
        )
        try values.withUnsafeMutableBytes { bytes in
            try check(
                AudioObjectGetPropertyData(
                    object,
                    &propertyAddress,
                    0,
                    nil,
                    &size,
                    bytes.baseAddress!
                ),
                operation: "read Core Audio device list"
            )
        }
        return Array(values.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride))
    }

    static func value<T>(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        as _: T.Type = T.self
    ) throws -> T {
        var propertyAddress = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: MemoryLayout<T>.size,
            alignment: MemoryLayout<T>.alignment
        )
        storage.initializeMemory(as: UInt8.self, repeating: 0, count: MemoryLayout<T>.size)
        defer { storage.deallocate() }
        try check(
            AudioObjectGetPropertyData(object, &propertyAddress, 0, nil, &size, storage),
            operation: "read Core Audio property"
        )
        guard size == MemoryLayout<T>.size else {
            throw LiveTranscriptionError.capture("Core Audio returned an unexpected property size.")
        }
        return storage.load(as: T.self)
    }

    static func string(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> String? {
        var propertyAddress = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: CFString?
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(object, &propertyAddress, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value as String
    }

    static func inputChannelCount(for deviceID: AudioObjectID) -> Int {
        var propertyAddress = address(
            kAudioDevicePropertyStreamConfiguration,
            scope: kAudioDevicePropertyScopeInput
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &size
        ) == noErr, size >= MemoryLayout<AudioBufferList>.size else { return 0 }
        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &size,
            storage
        ) == noErr else { return 0 }
        let list = storage.assumingMemoryBound(to: AudioBufferList.self)
        return UnsafeMutableAudioBufferListPointer(list).reduce(0) {
            $0 + Int($1.mNumberChannels)
        }
    }

    static func check(_ status: OSStatus, operation: String) throws {
        guard status != noErr else { return }
        throw LiveTranscriptionError.capture(
            "\(operation) failed: \(AudioBufferUtilities.statusDescription(status))."
        )
    }
}
