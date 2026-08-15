import Foundation
import SystemConfiguration

struct NetworkUsage {
    var interface: String = "—"
    var interfaceKind: String = "—"
    var localAddress: String?
    var downloadRate: Double = 0   // bytes/sec
    var uploadRate: Double = 0
    var totalDownloaded: UInt64 = 0
    var totalUploaded: UInt64 = 0
    var sessionDownloaded: UInt64 = 0
    var sessionUploaded: UInt64 = 0
    var isConnected: Bool = false
}

/// Throughput on the primary interface, from the kernel's interface counters.
final class NetworkMonitor {
    private var previousIn: UInt64 = 0
    private var previousOut: UInt64 = 0
    private var previousTime: CFAbsoluteTime = 0
    private var baselineIn: UInt64 = 0
    private var baselineOut: UInt64 = 0
    private var hasBaseline = false

    func sample() -> NetworkUsage {
        var usage = NetworkUsage()
        let primary = Self.primaryInterface()
        usage.interface = primary ?? "—"
        usage.interfaceKind = primary.map(Self.describeInterface) ?? "Not connected"
        usage.isConnected = primary != nil

        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return usage }
        defer { freeifaddrs(head) }

        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0

        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let name = String(cString: pointer.pointee.ifa_name)
            let family = pointer.pointee.ifa_addr?.pointee.sa_family

            if family == UInt8(AF_LINK), name == primary, let data = pointer.pointee.ifa_data {
                let stats = data.assumingMemoryBound(to: if_data.self).pointee
                bytesIn &+= UInt64(stats.ifi_ibytes)
                bytesOut &+= UInt64(stats.ifi_obytes)
            }

            if family == UInt8(AF_INET), name == primary, usage.localAddress == nil, let address = pointer.pointee.ifa_addr {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    usage.localAddress = String(cString: host)
                }
            }
        }

        usage.totalDownloaded = bytesIn
        usage.totalUploaded = bytesOut

        if !hasBaseline {
            baselineIn = bytesIn
            baselineOut = bytesOut
            hasBaseline = true
        }
        usage.sessionDownloaded = bytesIn &- min(bytesIn, baselineIn)
        usage.sessionUploaded = bytesOut &- min(bytesOut, baselineOut)

        let now = CFAbsoluteTimeGetCurrent()
        if previousTime > 0, now > previousTime, bytesIn >= previousIn, bytesOut >= previousOut {
            let elapsed = now - previousTime
            usage.downloadRate = Double(bytesIn - previousIn) / elapsed
            usage.uploadRate = Double(bytesOut - previousOut) / elapsed
        }
        previousIn = bytesIn
        previousOut = bytesOut
        previousTime = now

        return usage
    }

    /// The BSD name of the interface carrying the default route.
    private static func primaryInterface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "iStatus" as CFString, nil, nil),
              let info = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else { return nil }
        return info["PrimaryInterface"] as? String
    }

    private static func describeInterface(_ name: String) -> String {
        if name.hasPrefix("en") {
            // Wi-Fi is whichever en* device the Airport service claims.
            if let store = SCDynamicStoreCreate(nil, "iStatus" as CFString, nil, nil),
               let airport = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(name)/AirPort" as CFString) as? [String: Any],
               !airport.isEmpty {
                // SSID is withheld unless the app holds location permission.
                if let ssid = airport["SSID_STR"] as? String, !ssid.isEmpty {
                    return "Wi-Fi · \(ssid)"
                }
                return "Wi-Fi"
            }
            return "Ethernet"
        }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") { return "VPN" }
        if name.hasPrefix("bridge") { return "Bridge" }
        if name.hasPrefix("awdl") { return "AirDrop" }
        return name
    }
}
