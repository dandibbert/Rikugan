import Foundation

/// Line-based diff for showing two versions of a script side by side (sync conflicts).
public enum LineDiff {
    public enum Kind: Equatable { case same, removed, added }

    public struct Line: Equatable {
        public var kind: Kind
        /// Line number in the old text (same / removed) or the new text (added), from 1.
        public var number: Int
        public var text: String
    }

    public struct Hunk: Equatable {
        public var oldStart: Int
        public var lines: [Line]
    }

    public struct Result: Equatable {
        public var hunks: [Hunk]
        public var added: Int
        public var removed: Int
    }

    public static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    }

    /// Every line of both texts in order, unchanged lines once.
    public static func merged(old: String, new: String) -> [Line] {
        let a = lines(old), b = lines(new)
        let difference = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var out: [Line] = []
        out.reserveCapacity(a.count + inserted.count)
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                out.append(Line(kind: .removed, number: i + 1, text: a[i])); i += 1
            } else if j < b.count, inserted.contains(j) {
                out.append(Line(kind: .added, number: j + 1, text: b[j])); j += 1
            } else if i < a.count, j < b.count {
                out.append(Line(kind: .same, number: i + 1, text: a[i])); i += 1; j += 1
            } else if i < a.count {
                out.append(Line(kind: .removed, number: i + 1, text: a[i])); i += 1
            } else {
                out.append(Line(kind: .added, number: j + 1, text: b[j])); j += 1
            }
        }
        return out
    }

    /// Changed lines with `context` unchanged lines around them; nearby changes share a hunk.
    public static func diff(old: String, new: String, context: Int = 3) -> Result {
        let all = merged(old: old, new: new)
        let changed = all.indices.filter { all[$0].kind != .same }
        var hunks: [Hunk] = []
        var ranges: [ClosedRange<Int>] = []
        for index in changed {
            let range = max(0, index - context)...min(all.count - 1, index + context)
            if let last = ranges.last, range.lowerBound <= last.upperBound + 1 {
                ranges[ranges.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                ranges.append(range)
            }
        }
        for range in ranges {
            let lines = Array(all[range])
            let start = lines.first { $0.kind != .added }?.number ?? lines.first?.number ?? 1
            hunks.append(Hunk(oldStart: start, lines: lines))
        }
        return Result(hunks: hunks,
                      added: all.filter { $0.kind == .added }.count,
                      removed: all.filter { $0.kind == .removed }.count)
    }
}
