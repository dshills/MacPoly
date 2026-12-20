import Foundation
import os

public enum ResourcePriority: Sendable { case foreground, background }
public enum ResourcePressure: Sendable { case normal, warning, critical }

public enum ResourceKind: String, CaseIterable, Sendable {
    case cpuScratchBytes, gpuResidencyBytes, cacheBytes, cacheFileBytes, backgroundJobs
}

/// Process policy is supplied by the host. Documents can request capacity but cannot set ceilings.
public struct ResourceRequest: Sendable, Equatable {
    public var cpuScratchBytes: Int
    public var gpuResidencyBytes: Int
    public var cacheBytes: Int
    public var cacheFileBytes: Int
    public var backgroundJobs: Int

    public init(cpuScratchBytes: Int = 0, gpuResidencyBytes: Int = 0, cacheBytes: Int = 0,
                cacheFileBytes: Int = 0, backgroundJobs: Int = 0) {
        self.cpuScratchBytes = cpuScratchBytes
        self.gpuResidencyBytes = gpuResidencyBytes
        self.cacheBytes = cacheBytes
        self.cacheFileBytes = cacheFileBytes
        self.backgroundJobs = backgroundJobs
    }

    public subscript(_ kind: ResourceKind) -> Int {
        get {
            switch kind {
            case .cpuScratchBytes: cpuScratchBytes
            case .gpuResidencyBytes: gpuResidencyBytes
            case .cacheBytes: cacheBytes
            case .cacheFileBytes: cacheFileBytes
            case .backgroundJobs: backgroundJobs
            }
        }
        set {
            switch kind {
            case .cpuScratchBytes: cpuScratchBytes = newValue
            case .gpuResidencyBytes: gpuResidencyBytes = newValue
            case .cacheBytes: cacheBytes = newValue
            case .cacheFileBytes: cacheFileBytes = newValue
            case .backgroundJobs: backgroundJobs = newValue
            }
        }
    }

    public static var systemLimits: Self {
        let host = ProcessInfo.processInfo
        let bytes = Int(clamping: host.physicalMemory)
        return Self(cpuScratchBytes: bytes / 4, gpuResidencyBytes: bytes / 4,
                    cacheBytes: bytes / 8, cacheFileBytes: min(32 << 30, bytes),
                    backgroundJobs: max(1, host.activeProcessorCount / 4))
    }
}

public struct ResourceRefusal: LocalizedError, Sendable {
    public let kind: ResourceKind
    public let requested: Int
    public let available: Int
    public let pressure: ResourcePressure
    public let documentID: DocumentID?

    public var errorDescription: String? {
        let scope = documentID == nil ? "process" : "document"
        return "Cannot reserve \(requested) \(kind.rawValue). The \(scope) has \(available) available " +
               "under \(pressure) memory pressure. Reduce the workload or wait for other work to finish."
    }
}

public struct ResourceSnapshot: Sendable {
    public let usage: ResourceRequest
    public let highWater: ResourceRequest
    public let activeLeases: Int
    public let refusals: Int
    public let pressure: ResourcePressure
}

/// Releasing from cancellation and completion callbacks concurrently is safe.
public final class ResourceLease: Sendable {
    private let owner: OSAllocatedUnfairLock<ResourceBroker?>
    fileprivate let request: ResourceRequest
    fileprivate let documentID: DocumentID?

    fileprivate init(owner: ResourceBroker, request: ResourceRequest, documentID: DocumentID?) {
        self.owner = OSAllocatedUnfairLock(initialState: owner)
        self.request = request
        self.documentID = documentID
    }

    public func release() {
        let broker = owner.withLock { value in
            defer { value = nil }
            return value
        }
        broker?.release(self)
    }

    deinit { release() }
}

/// Nonblocking all-or-nothing admission. Active work retains its claim when pressure rises.
/// Only new admissions use the lower ceiling. Cache owners can evict unused leases and retry.
public final class ResourceBroker: Sendable {
    public static let shared = ResourceBroker(limits: .systemLimits, monitorPressure: true)

    private struct State: Sendable {
        var usage = ResourceRequest()
        var documents: [DocumentID: ResourceRequest] = [:]
        var highWater = ResourceRequest()
        var activeLeases = 0
        var refusals = 0
        var pressure = ResourcePressure.normal
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    public let limits: ResourceRequest
    public let documentLimits: ResourceRequest
    private let monitor: PressureMonitor?

    public init(limits: ResourceRequest = .systemLimits, documentLimits: ResourceRequest? = nil,
                monitorPressure: Bool = false) {
        self.limits = limits
        self.documentLimits = documentLimits ?? limits
        let lock = state
        self.monitor = monitorPressure ? PressureMonitor { pressure in
            lock.withLock { $0.pressure = pressure }
        } : nil
    }

    public func setPressure(_ pressure: ResourcePressure) {
        state.withLock { $0.pressure = pressure }
    }

    public var snapshot: ResourceSnapshot {
        state.withLock {
            ResourceSnapshot(usage: $0.usage, highWater: $0.highWater, activeLeases: $0.activeLeases,
                             refusals: $0.refusals, pressure: $0.pressure)
        }
    }

    public func usage(for documentID: DocumentID) -> ResourceRequest {
        state.withLock { $0.documents[documentID] ?? ResourceRequest() }
    }

    /// Check whether a queued request can ever fit the current ceilings. Only acquire
    /// reserves space, so execution must acquire again after waiting in a queue.
    public func checkCapacity(_ request: ResourceRequest, priority: ResourcePriority = .foreground,
                              documentID: DocumentID? = nil) throws {
        try admit(request, priority: priority, documentID: documentID, reserve: false)
    }

    public func acquire(_ request: ResourceRequest, priority: ResourcePriority = .foreground,
                        documentID: DocumentID? = nil) throws -> ResourceLease {
        try admit(request, priority: priority, documentID: documentID, reserve: true)
        return ResourceLease(owner: self, request: request, documentID: documentID)
    }

    private func admit(_ request: ResourceRequest, priority: ResourcePriority, documentID: DocumentID?,
                       reserve: Bool) throws {
        try state.withLock { state in
            var document = documentID.flatMap { state.documents[$0] } ?? ResourceRequest()
            // Validate every dimension before committing any. Subtraction avoids overflowing even
            // when the caller supplies Int.max or current usage exceeds a reduced ceiling.
            for key in ResourceKind.allCases where request[key] != 0 {
                let ceiling = Self.ceiling(for: key, limit: limits[key], pressure: state.pressure, priority: priority)
                let processFree = max(0, ceiling - (reserve ? state.usage[key] : 0))
                let documentFree = max(0, max(documentLimits[key], 0) - (reserve ? document[key] : 0))
                let local = documentID != nil && documentFree < processFree
                let available = local ? documentFree : processFree
                guard request[key] >= 0 && request[key] <= available else {
                    state.refusals += 1
                    throw ResourceRefusal(kind: key, requested: request[key], available: available,
                                          pressure: state.pressure, documentID: local ? documentID : nil)
                }
            }
            guard reserve else { return }
            for key in ResourceKind.allCases {
                state.usage[key] += request[key]
                document[key] += request[key]
                state.highWater[key] = max(state.highWater[key], state.usage[key])
            }
            if let documentID { state.documents[documentID] = document }
            state.activeLeases += 1
        }
    }

    fileprivate func release(_ lease: ResourceLease) {
        state.withLock { state in
            var document = lease.documentID.flatMap { state.documents[$0] }
            for key in ResourceKind.allCases {
                state.usage[key] -= lease.request[key]
                document?[key] -= lease.request[key]
            }
            if let id = lease.documentID {
                state.documents[id] = document == ResourceRequest() ? nil : document
            }
            state.activeLeases -= 1
        }
    }

    private static func ceiling(for key: ResourceKind, limit: Int, pressure: ResourcePressure,
                                priority: ResourcePriority) -> Int {
        if pressure == .critical && priority == .background { return 0 }
        var capacity = max(0, limit)
        if key == .backgroundJobs || key == .cacheFileBytes { return capacity }
        switch pressure {
        case .normal: break
        case .warning: capacity -= capacity / 4
        case .critical: capacity /= 2
        }
        // Keep one quarter of the effective memory envelope available for interaction.
        if priority == .background { capacity -= capacity / 4 }
        return capacity
    }
}

// The dispatch source is configured once, then only read by its own handler or cancelled on teardown.
private final class PressureMonitor: @unchecked Sendable {
    private let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical],
                                                                  queue: .global(qos: .userInitiated))
    init(update: @escaping @Sendable (ResourcePressure) -> Void) {
        source.setEventHandler { [weak self] in
            guard let events = self?.source.data else { return }
            update(events.contains(.critical) ? .critical : events.contains(.warning) ? .warning : .normal)
        }
        source.activate()
    }
    deinit { source.cancel() }
}
