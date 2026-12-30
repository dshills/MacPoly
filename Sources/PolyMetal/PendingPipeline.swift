import Foundation
import Metal

// Specializing each function can invoke Metal's compiler. Submit the entire
// requested set before waiting, including independent vertex and fragment work.
final class PendingFunction: @unchecked Sendable {
    private let finished = DispatchGroup()
    private var result: Result<any MTLFunction, any Error>?

    init(_ library: any MTLLibrary, _ name: String, _ constants: MTLFunctionConstantValues) {
        finished.enter()
        library.makeFunction(name: name, constantValues: constants) { function, error in
            if let function {
                self.result = .success(function)
            } else {
                self.result = .failure(error ?? PolyMetalError.pipelineCreationFailed(name))
            }
            self.finished.leave()
        }
    }

    func value() throws -> any MTLFunction {
        finished.wait()
        return try result!.get()
    }
}

/// A render pipeline that Metal compiles on the side. The surface shader takes over a second for each of its versions the first time a
/// Mac sees them, so MacPoly starts them all and then waits. Metal itself limits how many it compiles at once on a small Mac.
final class PendingPipeline: @unchecked Sendable {
    private let finished = DispatchGroup()
    // Written once before `finished` is left, read only after it.
    private var made: Result<any MTLRenderPipelineState, any Error>?

    init(_ device: any MTLDevice, _ descriptor: MTLRenderPipelineDescriptor) {
        let label = descriptor.label ?? "Pipeline"
        finished.enter()
        device.makeRenderPipelineState(descriptor: descriptor) { state, error in
            self.made = state.map { .success($0) }
                ?? .failure(PolyMetalError.pipelineCreationFailed("\(label): \(error?.localizedDescription ?? "no reason given")"))
            self.finished.leave()
        }
    }

    func value() throws -> any MTLRenderPipelineState {
        finished.wait()
        return try made!.get()
    }
}

/// A compute pipeline compiled asynchronously on Metal's background compiler threads.
final class PendingComputePipeline: @unchecked Sendable {
    private let finished = DispatchGroup()
    private var made: Result<any MTLComputePipelineState, any Error>?

    init(_ device: any MTLDevice, _ function: any MTLFunction, label: String) {
        finished.enter()
        device.makeComputePipelineState(function: function) { state, error in
            self.made = state.map { .success($0) }
                ?? .failure(PolyMetalError.pipelineCreationFailed("\(label): \(error?.localizedDescription ?? "no reason given")"))
            self.finished.leave()
        }
    }

    func value() throws -> any MTLComputePipelineState {
        finished.wait()
        return try made!.get()
    }
}
