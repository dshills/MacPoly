import Foundation
import PolyCore

public enum PolyStorageModule {
    public static let version = PolyCoreModule.version
    public static let packageFormatTag = "com.macpoly.scene"
    public static let currentSchemaMajor = 1
    public static let currentSchemaMinor = 0
    /// Package compatibility is independent of the app release number.
    public static let currentMinimumReaderVersion = "1.0.0"
    public static let currentReaderVersion = "1.11.0"
    public static let supportedRequiredFeatures = Set(PackageFeature.allCases.map(\.rawValue))
}
