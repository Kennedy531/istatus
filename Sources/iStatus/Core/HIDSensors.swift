import Foundation
import IOKit

/// Reads Apple silicon temperature sensors through the HID event system.
///
/// Used as a fallback and as a supplement to `SMC` — some machines expose
/// human-readable sensor names here that have no SMC equivalent.
final class HIDSensors {
    static let shared = HIDSensors()

    private typealias ClientCreate = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias ClientSetMatching = @convention(c) (AnyObject?, CFDictionary?) -> Int32
    private typealias ClientCopyServices = @convention(c) (AnyObject?) -> Unmanaged<CFArray>?
    private typealias ServiceCopyProperty = @convention(c) (AnyObject?, CFString) -> Unmanaged<AnyObject>?
    private typealias ServiceCopyEvent = @convention(c) (AnyObject?, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias EventGetFloatValue = @convention(c) (AnyObject?, Int32) -> Double

    private let clientCreate: ClientCreate?
    private let setMatching: ClientSetMatching?
    private let copyServices: ClientCopyServices?
    private let copyProperty: ServiceCopyProperty?
    private let copyEvent: ServiceCopyEvent?
    private let floatValue: EventGetFloatValue?

    private var client: AnyObject?
    private var services: [AnyObject] = []
    private var names: [String] = []
    private let lock = NSLock()

    private static let temperatureEventType: Int64 = 15
    private static let appleVendorPage = 0xff00
    private static let temperatureUsage = 5

    private init() {
        let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        func symbol<T>(_ name: String) -> T? {
            guard let handle, let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }
        clientCreate = symbol("IOHIDEventSystemClientCreate")
        setMatching = symbol("IOHIDEventSystemClientSetMatching")
        copyServices = symbol("IOHIDEventSystemClientCopyServices")
        copyProperty = symbol("IOHIDServiceClientCopyProperty")
        copyEvent = symbol("IOHIDServiceClientCopyEvent")
        floatValue = symbol("IOHIDEventGetFloatValue")
        connect()
    }

    private func connect() {
        guard let clientCreate, let setMatching, let copyServices, let copyProperty,
              let created = clientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        client = created

        let matching: [String: Int] = [
            "PrimaryUsagePage": Self.appleVendorPage,
            "PrimaryUsage": Self.temperatureUsage,
        ]
        _ = setMatching(created, matching as CFDictionary)

        guard let found = copyServices(created)?.takeRetainedValue() as? [AnyObject] else { return }
        // Only keep services that actually report a name; the rest are unusable.
        for service in found {
            guard let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                  !name.isEmpty else { continue }
            services.append(service)
            names.append(name)
        }
    }

    var isAvailable: Bool { !services.isEmpty }

    /// Current temperature for every named sensor, collapsed by name.
    ///
    /// Several services frequently share one product name (one per die or
    /// channel), so same-named readings are averaged into a single entry.
    func temperatures() -> [(name: String, celsius: Double)] {
        lock.lock(); defer { lock.unlock() }
        guard let copyEvent, let floatValue else { return [] }

        var sums: [String: (total: Double, count: Int)] = [:]
        var order: [String] = []
        for (index, service) in services.enumerated() {
            guard let event = copyEvent(service, Self.temperatureEventType, 0, 0)?.takeRetainedValue() else { continue }
            let value = floatValue(event, Int32(Self.temperatureEventType << 16))
            guard value.isFinite, value > 0, value < 150 else { continue }
            let name = names[index]
            if sums[name] == nil { order.append(name) }
            sums[name, default: (0, 0)].total += value
            sums[name, default: (0, 0)].count += 1
        }
        return order.compactMap { name in
            guard let entry = sums[name], entry.count > 0 else { return nil }
            return (name, entry.total / Double(entry.count))
        }
    }
}
