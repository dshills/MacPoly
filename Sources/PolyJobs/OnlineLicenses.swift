import Foundation
import PolyCore

/// Only recognize licenses with known terms. A label containing "BY" alone
/// could also describe the noncommercial or no-derivatives variants.
public enum OnlineLicenseFilter: String, CaseIterable, Sendable {
    case all, commercial, cc0, attribution

    public var label: String {
        switch self {
        case .all: "All Licenses"
        case .commercial: "Commercial Use"
        case .cc0: "CC0 Only"
        case .attribution: "CC BY Only"
        }
    }

    public func allows(_ asset: OnlineAsset) -> Bool {
        if self == .all { return true }
        let url = asset.licenseURL
        guard url.scheme == "https", url.host == "creativecommons.org" else { return false }
        let path = url.pathComponents.dropFirst().joined(separator: "/")
        switch path {
        case "publicdomain/zero/1.0": return self == .cc0 || self == .commercial
        case "licenses/by/4.0", "licenses/by/3.0", "licenses/by/2.5", "licenses/by/2.0", "licenses/by/1.0":
            return self == .attribution || self == .commercial
        default: return false
        }
    }
}

public enum ModelCredits {
    /// Read the same notes used by export, even when the source cache has gone away.
    public static func inScene(_ snapshot: DocumentSnapshot) -> [String] {
        Set(snapshot.objects.values.compactMap { $0.importSource?.credit }.filter { !$0.isEmpty }).sorted()
    }
}
