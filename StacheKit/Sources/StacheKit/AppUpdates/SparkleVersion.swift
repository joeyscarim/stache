import Foundation

/// Compares version strings the way Sparkle 2's `SUStandardVersionComparator` does (ported
/// from Sparkle, MIT), so an update counts as newer here exactly when the app's own updater
/// would think so.
///
/// A version is split into runs of digits, runs of letters, and single separators:
/// "1.10b2" is `1`, `.`, `10`, `b`, `2`. Anything from the first "-" on is ignored. Leading
/// numbers are padded so "1.0" equals "1.0.0". Parts are compared in order: numbers by value,
/// words alphabetically, a number beats a word, and separators all count as equal. When one
/// version runs out, the longer one is newer if it goes on with a number ("1.0.1" > "1.0")
/// and older if it goes on with a word ("1.0b1" < "1.0").
public enum SparkleVersion {
    enum Kind { case number, word, dash, period, whitespace, punctuation }

    static func kind(of character: Character) -> Kind {
        if character == "." { return .period }
        if character == "-" { return .dash }
        guard let scalar = character.unicodeScalars.first else { return .word }
        if CharacterSet.decimalDigits.contains(scalar) { return .number }
        if CharacterSet.whitespacesAndNewlines.contains(scalar) { return .whitespace }
        if CharacterSet.punctuationCharacters.contains(scalar) { return .punctuation }
        return .word
    }

    static func isSeparator(_ kind: Kind) -> Bool {
        kind == .period || kind == .whitespace || kind == .punctuation
    }

    static func kind(of part: String) -> Kind { part.first.map(kind(of:)) ?? .word }

    /// "1.10b2" → ["1", ".", "10", "b", "2"]. Stops at the first "-" after the first character.
    static func parts(_ version: String) -> [String] {
        guard let first = version.first else { return [] }
        var parts: [String] = []
        var current = String(first)
        var currentKind = kind(of: first)
        for character in version.dropFirst() {
            let kind = kind(of: character)
            if kind == .dash { break }
            if kind != currentKind || isSeparator(currentKind) {
                parts.append(current)
                current = String(character)
            } else {
                current.append(character)
            }
            currentKind = kind
        }
        parts.append(current)
        return parts
    }

    /// How many parts at the start are numbers or periods.
    private static func leadingNumberCount(_ parts: [String]) -> Int {
        parts.prefix { kind(of: $0) == .number || kind(of: $0) == .period }.count
    }

    /// Pads the shorter run of leading numbers so "1.1" compares against "1.0.0" as "1.1.0".
    private static func balance(_ a: inout [String], _ b: inout [String]) {
        let countA = leadingNumberCount(a), countB = leadingNumberCount(b)
        if countA > countB {
            for index in countB..<countA { b.insert(kind(of: a[index]) == .period ? "." : "0", at: index) }
        } else if countB > countA {
            for index in countA..<countB { a.insert(kind(of: b[index]) == .period ? "." : "0", at: index) }
        }
    }

    public static func compare(_ versionA: String, _ versionB: String) -> ComparisonResult {
        var partsA = parts(versionA), partsB = parts(versionB)
        balance(&partsA, &partsB)

        for (partA, partB) in zip(partsA, partsB) {
            let kindA = kind(of: partA), kindB = kind(of: partB)
            let sameClass = kindA == kindB || (isSeparator(kindA) && isSeparator(kindB))
            if sameClass {
                if kindA == .number {
                    let valueA = Int64(partA) ?? .max, valueB = Int64(partB) ?? .max
                    if valueA != valueB { return valueA < valueB ? .orderedAscending : .orderedDescending }
                } else if kindA == .word {
                    let order = partA.compare(partB)
                    if order != .orderedSame { return order }
                }
            } else if kindA != .word && kindB == .word {
                return .orderedDescending
            } else if kindA == .word && kindB != .word {
                return .orderedAscending
            } else {
                // A number against a separator: the separator is invalid there.
                return kindA == .number ? .orderedDescending : .orderedAscending
            }
        }

        guard partsA.count != partsB.count else { return .orderedSame }
        let aIsLonger = partsA.count > partsB.count
        let next = aIsLonger ? partsA[partsB.count] : partsB[partsA.count]
        // "1.0b1" is older than "1.0", but "1.0.1" is newer.
        if kind(of: next) == .word { return aIsLonger ? .orderedAscending : .orderedDescending }
        return aIsLonger ? .orderedDescending : .orderedAscending
    }

    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(candidate, installed) == .orderedDescending
    }
}
