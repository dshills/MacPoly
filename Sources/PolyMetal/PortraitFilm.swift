import Foundation
import PolyCore
import PolyEvaluation

/// Optional, per-picture choices. No changes to the saved scene or the
/// denoiser, view transform or checkpoint format of other render paths.
public enum PortraitFinish: String, CaseIterable, Sendable {
    case oidn, agx, oidnAgx

    var denoise: Bool { self != .agx }
    var display: Bool { self != .oidn }

    public var label: String {
        switch self {
        case .oidn: "OIDN"
        case .agx: "AgX"
        case .oidnAgx: "OIDN + AgX"
        }
    }

    public static func validate(width: Int, height: Int, settings: PathTracerSettings) throws {
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(width),
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(height),
              width * height <= 2_500_000, !settings.enableAOVExport, settings.motionBlurShutter == 0,
              settings.enableDenoiser, (2...4096).contains(settings.samplesPerPixel) else {
            throw PolyMetalError.unsupportedFeature("Portrait finishing needs a full still up to 2.5 MP with denoising, at least two samples, no shutter and no pass export.")
        }
    }

    func prepare(_ packet: RenderPacket) throws {
        guard !packet.hasBlockingErrors, packet.environment.preset != .transparent else {
            throw PolyMetalError.unsupportedFeature("Use a valid portrait with an opaque background.")
        }
        let effects = packet.environment.postProcess
        if display {
            guard packet.filmColor == nil, effects.anamorphicGlare == 0, effects.chromaticAberration == 0,
                  effects.vignetteIntensity == 0, effects.colorLook == .neutral, effects.filmGrain == 0 else {
                throw PolyMetalError.unsupportedFeature("AgX replaces tone mapping. Disable custom film color, lens effects, grading and grain first.")
            }
        }
        try PortraitFilm.requireRuntime()
    }
}

/// Isolate the two native libraries from MacPoly's process and Swift ABI.
/// Use only a known local runtime, never a path, script or config from a
/// project. The inputs are raw floats in a private temporary directory.
enum PortraitFilm {
    private static let resources = URL(fileURLWithPath: "/Applications/Blender.app/Contents/Resources", isDirectory: true)
    private static let python = resources.appendingPathComponent("5.3/python/bin/python3.13")

    static func requireRuntime() throws {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: python.path),
              fm.isReadableFile(atPath: resources.appendingPathComponent("lib/libOpenImageDenoise.dylib").path),
              fm.isReadableFile(atPath: resources.appendingPathComponent("5.3/datafiles/colormanagement/config.ocio").path) else {
            throw PolyMetalError.unsupportedFeature("Portrait finishing requires the local Blender 5.3 libraries in /Applications. Select Native to use MacPoly alone.")
        }
    }

    static func denoised(_ a: FilmHalf, _ b: FilmHalf, share: Float, width: Int, height: Int,
                         cancelled: @Sendable () -> Bool) throws -> [SIMD4<Float>] {
        func mix(_ x: [SIMD4<Float>], _ y: [SIMD4<Float>]) -> [SIMD4<Float>] {
            zip(x, y).map { $0 + ($1 - $0) * share }
        }
        let data = try run(width, height, stops: nil,
                           inputs: [("color", mix(a.color, b.color)), ("normal", mix(a.normal, b.normal)),
                                    ("albedo", mix(a.albedo, b.albedo))], cancelled: cancelled)
        var result = [SIMD4<Float>](repeating: .zero, count: width * height)
        _ = result.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return result
    }

    static func agx(_ pixels: [SIMD4<Float>], width: Int, height: Int, stops: Double,
                    cancelled: @Sendable () -> Bool) throws -> [UInt8] {
        Array(try run(width, height, stops: stops, inputs: [("color", pixels)], cancelled: cancelled))
    }

    private static func run(_ w: Int, _ h: Int, stops: Double?, inputs: [(String, [SIMD4<Float>])],
                            cancelled: @Sendable () -> Bool) throws -> Data {
        guard !cancelled() else { throw CancellationError() }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("MacPoly-film-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        for (name, pixels) in inputs {
            guard pixels.count == w * h else { throw PolyMetalError.invalidDimensions(width: w, height: h) }
            try pixels.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent(name)) }
        }
        let task = Process()
        task.executableURL = python
        task.arguments = ["-I", "-B", "-c", worker, String(w), String(h), stops == nil ? "oidn" : "agx", String(stops ?? 0)]
        task.currentDirectoryURL = dir
        task.environment = ["HOME": dir.path, "TMPDIR": dir.path, "PATH": "/usr/bin:/bin", "OPENBLAS_NUM_THREADS": "1"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        let log = dir.appendingPathComponent("diagnostic")
        _ = fm.createFile(atPath: log.path, contents: nil)
        let diagnostic = try FileHandle(forWritingTo: log)
        defer { try? diagnostic.close() }
        task.standardError = diagnostic
        try task.run()
        let deadline = ProcessInfo.processInfo.systemUptime + 120
        while task.isRunning {
            if cancelled() || ProcessInfo.processInfo.systemUptime >= deadline {
                task.terminate()
                task.waitUntilExit()
                if cancelled() { throw CancellationError() }
                throw PolyMetalError.commandExecutionFailed("Portrait finishing timed out.")
            }
            Thread.sleep(forTimeInterval: 0.025)
        }
        task.waitUntilExit()
        guard !cancelled() else { throw CancellationError() }
        guard task.terminationStatus == 0 else {
            let last = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").last?.prefix(256) ?? ""
            throw PolyMetalError.commandExecutionFailed("Local \(stops == nil ? "Open Image Denoise" : "OpenColorIO") failed. \(last)")
        }
        let data = try Data(contentsOf: dir.appendingPathComponent("result"))
        guard data.count == w * h * (stops == nil ? 16 : 4) else {
            throw PolyMetalError.commandExecutionFailed("Incomplete portrait result.")
        }
        return data
    }

    private static let worker = #"""
    # Fixed worker. Only canonical float buffers and scalar arguments cross the boundary.
    import ctypes as c
    import sys
    import numpy as np
    from pathlib import Path
    resources = Path(sys.executable).parents[3]
    width, height = map(int, sys.argv[1:3])

    def plane(name):
        pixels = np.fromfile(name, dtype='<f4').reshape(height, width, 4)
        if not np.isfinite(pixels).all():
            raise ValueError("non-finite " + name + " samples")
        if name == 'color' and np.any(np.abs(pixels[:, :, 3] - 1) > 1e-4):
            raise ValueError('Expected opaque linear light')
        return np.ascontiguousarray(pixels[:, :, :3])

    def clean(image):
        # OIDN 2 C API. CPU host memory avoids sharing the tracer's Metal device.
        lib = c.CDLL(str(resources / 'lib/libOpenImageDenoise.dylib'))
        ptr, string, integer, size = c.c_void_p, c.c_char_p, c.c_int, c.c_size_t
        def function(name, result, *types):
            fn = getattr(lib, 'oidn' + name)
            fn.restype, fn.argtypes = result, types
            return fn
        new = function('NewDevice', ptr, integer)
        error = function('GetDeviceError', integer, ptr, c.POINTER(string))
        commit = function('CommitDevice', None, ptr)
        release = function('ReleaseDevice', None, ptr)
        make = function('NewFilter', ptr, ptr, string)
        bind = function('SetSharedFilterImage', None, ptr, string, ptr, integer, size, size, size, size, size)
        flag = function('SetFilterBool', None, ptr, string, c.c_bool)
        prepare = function('CommitFilter', None, ptr)
        execute = function('ExecuteFilter', None, ptr)
        free = function('ReleaseFilter', None, ptr)
        device = new(1)  # OIDN_DEVICE_TYPE_CPU
        def check():
            msg = string()
            if error(device, c.byref(msg)):
                raise RuntimeError((msg.value or b'OIDN error').decode(errors='replace'))
        if not device:
            check()
            raise RuntimeError('No OIDN CPU device')
        try:
            commit(device)
            check()
            filt = make(device, b'RT')
            if not filt:
                check()
                raise RuntimeError('Cannot create OIDN RT filter')
            try:
                out = np.empty_like(image)
                inputs = [(b'color', np.maximum(image, 0)), (b'albedo', plane('albedo').clip(0, 1)),
                          (b'normal', plane('normal').clip(-1, 1)), (b'output', out)]
                for name, pixels in inputs:
                    bind(filt, name, pixels.ctypes.data, 3, width, height, 0, 12, width * 12)  # FLOAT3
                flag(filt, b'hdr', True)
                flag(filt, b'cleanAux', False)
                prepare(filt)
                check()
                execute(filt)
                check()
                return out
            finally:
                free(filt)
        finally:
            release(device)

    def display(image):
        import PyOpenColorIO as ocio
        config = ocio.Config.CreateFromFile(str(resources / '5.3/datafiles/colormanagement/config.ocio'))
        if config.getColorSpace('scene_linear').getName() != 'Linear Rec.709':
            raise RuntimeError('Expected linear Rec.709 input')
        cpu = config.getProcessor('scene_linear', 'sRGB', 'AgX', ocio.TRANSFORM_DIR_FORWARD).getDefaultCPUProcessor()
        image *= 2 ** float(sys.argv[4])
        cpu.applyRGB(image)
        return image

    image = plane('color')
    if sys.argv[3] == 'oidn':
        image = clean(image)
        if not np.isfinite(image).all():
            raise ValueError('Non-finite OIDN output')
        output = np.ones((height, width, 4), dtype='<f4')
        output[:, :, :3] = image
    else:
        image = display(image)
        if not np.isfinite(image).all():
            raise ValueError('Non-finite AgX output')
        output = np.full((height, width, 4), 255, dtype=np.uint8)
        output[:, :, :3] = np.rint(image.clip(0, 1) * 255)
    output.tofile('result')
    """#
}
