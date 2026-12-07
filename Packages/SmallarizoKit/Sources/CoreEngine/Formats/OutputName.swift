import Foundation

public enum OutputName {
    public static let knownSuffixes = ["-klein", "-small"]

    public static func hasKnownSuffix(_ fileName: String) -> Bool {
        let base = (fileName as NSString).deletingPathExtension
        return knownSuffixes.contains { base.hasSuffix($0) } || knownSuffixes.contains { base.hasSuffix(withoutCounter: $0) }
    }
}

extension String {
    fileprivate func hasSuffix(withoutCounter suffix: String) -> Bool {
        guard let space = lastIndex(of: " ") else { return false }
        let counter = self[index(after: space)...]
        return !counter.isEmpty && counter.allSatisfy(\.isASCII) && counter.allSatisfy(\.isNumber)
            && self[..<space].hasSuffix(suffix)
    }
}
