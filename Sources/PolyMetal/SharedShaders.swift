import Foundation
import Metal
import os

/// Compiled shaders shared by every window, thumbnail and render on a device.
/// Metal compiles MacPoly's source text at run time. macOS caches the result per app, so
/// the long wait comes after an update, when several windows would otherwise each pay it.
///
/// Requests for shaders that are still compiling wait for that one result.
/// Failures are not kept, so a later request tries again.
public enum SharedShaders {
    private final class Slot<Value>: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock<Value?>(uncheckedState: nil)

        /// False while it compiles, without waiting for it.
        var readyValue: Value? { lock.withLockIfAvailableUnchecked { $0 } ?? nil }
        var isReady: Bool { readyValue != nil }

        func value(_ make: () throws -> Value) rethrows -> Value {
            try lock.withLockUnchecked { stored in
                if let stored { return stored }
                let made = try make()
                stored = made
                return made
            }
        }
    }

    private struct State {
        var raster: [String: Slot<PipelineCatalog>] = [:]
        var tracer: [UInt64: Slot<TracerPipelines>] = [:]
        var paint: [UInt64: Slot<any MTLComputePipelineState>] = [:]
        var film: [UInt64: Slot<FilmPipelines>] = [:]
        var volumes: [UInt64: Slot<VolumePipelines>] = [:]
        var volumeTracer: [UInt64: Slot<TracingKernel>] = [:]
        var weather: [UInt64: Slot<WeatherPipelines>] = [:]
        /// Compiled on the side for a live view, one entry for each device and kind.
        var asked: Set<String> = []
        var waiting: [String: [@Sendable (String?) -> Void]] = [:]
    }
    private static let state = OSAllocatedUnfairLock(uncheckedState: State())

    static func raster(device: any MTLDevice, bundle: Bundle, warmStage: Bool = false) throws -> PipelineCatalog {
        let key = "\(device.registryID):\(bundle.bundlePath)"
        let slot = state.withLockUnchecked { state in
            if let slot = state.raster[key] { return slot }
            let slot = Slot<PipelineCatalog>()
            state.raster[key] = slot
            return slot
        }
        let catalog = try slot.value {
            #if DEBUG
            // Lets a check see the first start after an update again and again.
            if let wait = ProcessInfo.processInfo.environment["MACPOLY_SLOW_SHADERS"].flatMap(Double.init) { Thread.sleep(forTimeInterval: wait) }
            #endif
            return try PipelineCatalog(device: device, bundle: bundle, warmStage: warmStage)
        }
        // A thumbnail or export may have won the race and prepared only the scene shaders.
        // Warm the same catalog outside the slot lock so exports need not wait for the stage.
        if warmStage { _ = try catalog.stagePipelines() }
        return catalog
    }

    /// The ordinary catalog used by Quick Render. This excludes stage and scene-specific variants.
    static func offscreenIsReady(device: any MTLDevice, bundle: Bundle = .main) -> Bool {
        state.withLockUnchecked { $0.raster["\(device.registryID):\(bundle.bundlePath)"]?.isReady == true }
    }

    /// Whether the shaders of the window are there now, without waiting for them.
    static func rasterIsReady(device: any MTLDevice, bundle: Bundle) -> Bool {
        state.withLockUnchecked { $0.raster["\(device.registryID):\(bundle.bundlePath)"]?.readyValue?.stageIsReady == true }
    }

    static func tracer(device: any MTLDevice) throws -> TracerPipelines {
        let slot = state.withLockUnchecked { state in
            if let slot = state.tracer[device.registryID] { return slot }
            let slot = Slot<TracerPipelines>()
            state.tracer[device.registryID] = slot
            return slot
        }
        return try slot.value { try TracerPipelines(device: device, library: nil) }
    }

    static func paint(device: any MTLDevice) throws -> any MTLComputePipelineState {
        let slot = state.withLockUnchecked { state in
            if let slot = state.paint[device.registryID] { return slot }
            let slot = Slot<any MTLComputePipelineState>()
            state.paint[device.registryID] = slot
            return slot
        }
        return try slot.value {
            let library = try ShaderLibraryLoader.loadLibrary(device: device).library
            guard let function = library.makeFunction(name: "paint_preview_kernel") else {
                throw PolyMetalError.shaderFunctionNotFound("paint_preview_kernel")
            }
            return try device.makeComputePipelineState(function: function)
        }
    }

    /// The noise filter for final pictures.
    static func film(device: any MTLDevice) throws -> FilmPipelines {
        let slot = state.withLockUnchecked { state in
            if let slot = state.film[device.registryID] { return slot }
            let slot = Slot<FilmPipelines>()
            state.film[device.registryID] = slot
            return slot
        }
        return try slot.value { try FilmPipelines(device: device) }
    }

    /// Only pictures with smoke, fire or fog ask for these two.
    static func volumes(device: any MTLDevice) throws -> VolumePipelines {
        let slot = state.withLockUnchecked { state in
            if let slot = state.volumes[device.registryID] { return slot }
            let slot = Slot<VolumePipelines>()
            state.volumes[device.registryID] = slot
            return slot
        }
        return try slot.value { try VolumePipelines(device: device) }
    }

    /// Only pictures with rain or snow ask for it.
    static func weather(device: any MTLDevice) throws -> WeatherPipelines {
        let slot = state.withLockUnchecked { state in
            if let slot = state.weather[device.registryID] { return slot }
            let slot = Slot<WeatherPipelines>()
            state.weather[device.registryID] = slot
            return slot
        }
        return try slot.value { try WeatherPipelines(device: device) }
    }

    static func volumeTracer(device: any MTLDevice) throws -> TracingKernel {
        let slot = state.withLockUnchecked { state in
            if let slot = state.volumeTracer[device.registryID] { return slot }
            let slot = Slot<TracingKernel>()
            state.volumeTracer[device.registryID] = slot
            return slot
        }
        return try slot.value { try TracerPipelines.volumes(device: device) }
    }

    /// Whether a live view can draw smoke, fire and fog now. The first time it cannot: the shaders compile on the side, so the view
    /// goes on without a pause, and `done` is called with the reason if they failed. They are not tried again by themselves.
    static func volumesAreReady(device: any MTLDevice, traced: Bool, done: @escaping @Sendable (_ problem: String?) -> Void) -> Bool {
        let key = "\(device.registryID):\(traced)"
        let (ready, starts) = state.withLockUnchecked { state in
            if traced ? state.volumeTracer[device.registryID]?.isReady == true : state.volumes[device.registryID]?.isReady == true { return (true, false) }
            let starts = state.asked.insert(key).inserted
            if starts { state.waiting[key] = [done] } else { state.waiting[key]?.append(done) }
            return (false, starts)
        }
        guard starts else { return ready }
        nonisolated(unsafe) let device = device
        DispatchQueue.global(qos: .userInitiated).async {
            var problem: String?
            do { if traced { _ = try volumeTracer(device: device) } else { _ = try volumes(device: device) } } catch { problem = error.localizedDescription }
            let found = problem
            let calls = state.withLockUnchecked { $0.waiting.removeValue(forKey: key) ?? [] }
            for call in calls { call(found) }
        }
        return false
    }

    /// Whether any picture with volumes was drawn since the start.
    static var compiledVolumes: Bool { state.withLockUnchecked { !$0.volumes.isEmpty || !$0.volumeTracer.isEmpty } }

    /// Drops everything after a GPU disappears, so recovery starts from clean state.
    static func discard() {
        state.withLockUnchecked { $0 = State() }
    }

    /// Starts compiling while the app is still building its first window. The path
    /// tracer follows at low priority, because most sessions reach it later.
    public static func prepare(bundle: Bundle = .main) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let device = MTLCreateSystemDefaultDevice() else { return }
            _ = try? raster(device: device, bundle: bundle)
            guard MetalPathTracer.isSupported(device: device) else { return }
            DispatchQueue.global(qos: .utility).async {
                _ = try? tracer(device: device)
                _ = try? film(device: device)
            }
        }
    }
}
