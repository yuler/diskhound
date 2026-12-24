import Foundation

/// Minimal, dependency-free TOML parser & encoder for diskhound's config.toml and cleanup.toml.
/// Supports:
/// - Top-level key = value
/// - [section] tables
/// - [[array_of_tables]] arrays
/// - Strings (with \n, \t, \", \\ escapes), Int, Double, Bool, and String arrays ["a", "b"]
/// - Full-line and trailing `#` comments outside quoted strings
public struct TOMLDocument: Sendable, Equatable {
    public var root: [String: TOMLValue] = [:]
    public var tables: [String: [String: TOMLValue]] = [:]
    public var arrayTables: [String: [[String: TOMLValue]]] = [:]

    public init() {}
}

public enum TOMLValue: Sendable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case stringArray([String])

    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int(v)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var stringArrayValue: [String]? {
        if case .stringArray(let v) = self { return v }
        return nil
    }
}

public enum TOMLCodec {
    public static func parse(_ text: String) -> TOMLDocument {
        var doc = TOMLDocument()

        enum Context {
            case root
            case table(String)
            case arrayTable(String, Int)
        }
        var ctx: Context = .root

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = stripComment(String(rawLine)).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("[[") && line.hasSuffix("]]") {
                let name = String(line.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                var list = doc.arrayTables[name] ?? []
                list.append([:])
                doc.arrayTables[name] = list
                ctx = .arrayTable(name, list.count - 1)
                continue
            }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                let name = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if doc.tables[name] == nil {
                    doc.tables[name] = [:]
                }
                ctx = .table(name)
                continue
            }

            guard let eqIdx = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces)
            let rawVal = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, let value = parseValue(rawVal) else { continue }

            switch ctx {
            case .root:
                doc.root[key] = value
            case .table(let name):
                doc.tables[name, default: [:]][key] = value
            case .arrayTable(let name, let idx):
                doc.arrayTables[name]?[idx][key] = value
            }
        }

        return doc
    }

    public static func quote(_ s: String) -> String {
        var out = "\""
        for ch in s {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.append(ch)
            }
        }
        out += "\""
        return out
    }

    public static func encodeStringArray(_ items: [String]) -> String {
        "[" + items.map { quote($0) }.joined(separator: ", ") + "]"
    }

    private static func stripComment(_ line: String) -> String {
        var inQuotes = false
        var escaped = false
        var result = ""
        for ch in line {
            if escaped {
                result.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inQuotes {
                result.append(ch)
                escaped = true
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                result.append(ch)
                continue
            }
            if ch == "#" && !inQuotes {
                break
            }
            result.append(ch)
        }
        return result
    }

    private static func parseValue(_ raw: String) -> TOMLValue? {
        if raw.hasPrefix("\"") && raw.hasSuffix("\"") && raw.count >= 2 {
            return .string(unescape(String(raw.dropFirst().dropLast())))
        }
        if raw.hasPrefix("'") && raw.hasSuffix("'") && raw.count >= 2 {
            return .string(String(raw.dropFirst().dropLast()))
        }
        if raw == "true" { return .bool(true) }
        if raw == "false" { return .bool(false) }
        if raw.hasPrefix("[") && raw.hasSuffix("]") {
            return .stringArray(parseStringArray(String(raw.dropFirst().dropLast())))
        }
        if let i = Int(raw) { return .int(i) }
        if let d = Double(raw) { return .double(d) }
        return nil
    }

    private static func unescape(_ s: String) -> String {
        var out = ""
        var iter = s.makeIterator()
        while let ch = iter.next() {
            if ch == "\\" {
                guard let next = iter.next() else { break }
                switch next {
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                default:
                    out.append("\\")
                    out.append(next)
                }
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func parseStringArray(_ inner: String) -> [String] {
        var items: [String] = []
        var current = ""
        var inQuotes = false
        var quoteChar: Character = "\""
        var escaped = false

        for ch in inner {
            if inQuotes {
                if escaped {
                    current.append(ch)
                    escaped = false
                } else if ch == "\\" && quoteChar == "\"" {
                    current.append(ch)
                    escaped = true
                } else if ch == quoteChar {
                    items.append(quoteChar == "\"" ? unescape(current) : current)
                    current = ""
                    inQuotes = false
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                inQuotes = true
                quoteChar = ch
                current = ""
            }
        }
        return items
    }
}
