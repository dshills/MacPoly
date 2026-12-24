import Foundation

extension String {
    /// Whether every word of a search is somewhere in this text, in any order. An empty search finds everything.
    public func hasWords(of search: String) -> Bool {
        search.split(whereSeparator: \.isWhitespace).allSatisfy { localizedStandardContains($0) }
    }
}
