// Share Metal's exact FP16 studio lookup with the portable renderer.
import Foundation
import PolyMetal

let dome = HDRILoader.generateProceduralHDRI(preset: .studio, width: 256, height: 128)
dome.float16RGBA.withUnsafeBytes {
    FileHandle.standardOutput.write(Data($0))
}
