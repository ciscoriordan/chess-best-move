import Foundation

// --gate: compares per-set summaries with thresholds from a JSON file
// (Packages/ChessVision/eval-gates.json) and reports every metric beyond its threshold.
//
// File format:
//   {"sets": {"<set name>": {"minImages": 300,
//                            "min": {"<summary key path>": value, ...},
//                            "max": {"<summary key path>": value, ...}}}}
// Key paths name fields of the set's summary in latest.json, with dots for nested values
// (for example "sideToMoveBySource.lastMoveHighlight.accuracy"). Keys starting with "_" are
// comments. The file is read and checked before any image is evaluated.
//
// The gate fails, rather than passing quietly, in each of these cases:
//   - a gated set is missing from the run (it is not silently skipped);
//   - a set was evaluated but has no entry in the gate file (a new set cannot slip in ungated);
//   - a gated metric is missing from the summary or is not a finite number;
//   - a set has fewer images than its minImages.
//
// "all sets" is the summary over everything the run evaluated, and it is gated like a set. It is
// what catches a regression spread thinly: one or two images lost in each of sixteen sets stays
// inside every per-set limit, while the aggregate, whose denominators are thousands of images,
// crosses at the third image. It exists only when a run evaluates more than one set, so a run
// that gates one set on its own fails on the missing entry, as the documented run is the full one.
// A set may be listed with `minImages` and no `min`/`max` to say "evaluated on purpose, no limits
// yet"; that is a deliberate line in the file rather than an omission nobody notices.

struct GateOutcome: Codable {
    var file: String
    /// Gated sets that were evaluated and checked.
    var checkedSets: [String]
    /// Gated sets that were not part of this run. Each one is also a violation.
    var missingSets: [String]
    /// Evaluated sets with no entry in the gate file. Each one is also a violation.
    var ungatedSets: [String]
    var violations: [String]
    /// No violation, and at least one gated set was checked.
    var passed: Bool
}

struct Gate {
    struct SetRules {
        var minImages: Int?
        var minimums: [(path: String, limit: Double)]
        var maximums: [(path: String, limit: Double)]
    }

    struct FileError: Error, CustomStringConvertible {
        var description: String
    }

    var file: String
    var sets: [(name: String, rules: SetRules)]

    static func load(_ url: URL) throws -> Gate {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw FileError(description: "cannot read the gate file \(url.path): \(error.localizedDescription)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sets = json["sets"] as? [String: Any] else {
            throw FileError(description: "\(url.path): expected a JSON object with a \"sets\" object")
        }
        var gate = Gate(file: url.path, sets: [])
        for (name, value) in sets.sorted(by: { $0.key < $1.key }) where !name.hasPrefix("_") {
            guard let object = value as? [String: Any] else {
                throw FileError(description: "\(url.path): sets.\(name) must be an object")
            }
            var rules = SetRules(minImages: nil, minimums: [], maximums: [])
            if let minImages = object["minImages"] {
                guard let number = minImages as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
                    throw FileError(description: "\(url.path): sets.\(name).minImages must be a number")
                }
                rules.minImages = number.intValue
            }
            for key in object.keys where !key.hasPrefix("_") && !["minImages", "min", "max"].contains(key) {
                throw FileError(description: "\(url.path): sets.\(name).\(key) is not minImages, min or max")
            }
            for bound in ["min", "max"] {
                guard let limits = object[bound] else { continue }
                guard let limits = limits as? [String: Any] else {
                    throw FileError(description: "\(url.path): sets.\(name).\(bound) must be an object")
                }
                for (path, limitValue) in limits.sorted(by: { $0.key < $1.key }) where !path.hasPrefix("_") {
                    guard let number = limitValue as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                          number.doubleValue.isFinite else {
                        throw FileError(description: "\(url.path): sets.\(name).\(bound).\(path) must be a number")
                    }
                    if bound == "min" {
                        rules.minimums.append((path, number.doubleValue))
                    } else {
                        rules.maximums.append((path, number.doubleValue))
                    }
                }
            }
            gate.sets.append((name, rules))
        }
        if gate.sets.isEmpty { throw FileError(description: "\(url.path): no set is gated") }
        return gate
    }

    func check(_ summaries: [Summary]) throws -> GateOutcome {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        var outcome = GateOutcome(file: file, checkedSets: [], missingSets: [], ungatedSets: [], violations: [],
                                  passed: false)
        // A set that was evaluated but is not in the gate file is a hole in the gate, so it fails
        // here instead of being measured and ignored.
        for summary in summaries where !sets.contains(where: { $0.name == summary.set }) {
            outcome.ungatedSets.append(summary.set)
            outcome.violations.append("[\(summary.set)] was evaluated but has no entry in \(file)")
        }
        for (name, rules) in sets {
            guard let summary = summaries.first(where: { $0.set == name }) else {
                // Not evaluated is not the same as within limits.
                outcome.missingSets.append(name)
                outcome.violations.append("[\(name)] is gated but was not evaluated by this run")
                continue
            }
            outcome.checkedSets.append(name)
            let values = try JSONSerialization.jsonObject(with: encoder.encode(summary)) as? [String: Any] ?? [:]
            if let required = rules.minImages, summary.images < required {
                outcome.violations.append("[\(name)] images \(summary.images) < minImages \(required)")
            }
            // Summary rates are exact fractions and the limits decimal; the tolerance only absorbs
            // floating-point noise.
            let tolerance = 1e-9
            for (path, limit) in rules.minimums {
                guard let actual = Gate.lookup(values, path: path) else {
                    outcome.violations.append("[\(name)] \(path) is missing or not a finite number (min \(Gate.format(limit)))")
                    continue
                }
                if actual < limit - tolerance {
                    outcome.violations.append("[\(name)] \(path) \(Gate.format(actual)) < min \(Gate.format(limit))")
                }
            }
            for (path, limit) in rules.maximums {
                guard let actual = Gate.lookup(values, path: path) else {
                    outcome.violations.append("[\(name)] \(path) is missing or not a finite number (max \(Gate.format(limit)))")
                    continue
                }
                if actual > limit + tolerance {
                    outcome.violations.append("[\(name)] \(path) \(Gate.format(actual)) > max \(Gate.format(limit))")
                }
            }
        }
        outcome.passed = outcome.violations.isEmpty && !outcome.checkedSets.isEmpty
        return outcome
    }

    static func lookup(_ object: [String: Any], path: String) -> Double? {
        var current: Any = object
        for key in path.split(separator: ".").map(String.init) {
            guard let dictionary = current as? [String: Any], let next = dictionary[key] else { return nil }
            current = next
        }
        guard let number = current as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        return value.isFinite ? value : nil
    }

    static func format(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(format: "%.4f", value)
    }

    static func printOutcome(_ outcome: GateOutcome) {
        if outcome.checkedSets.isEmpty {
            print("gate \(outcome.file): FAILED, none of the gated sets (\(outcome.missingSets.joined(separator: ", "))) was evaluated")
            return
        }
        if outcome.violations.isEmpty {
            print("gate \(outcome.file): passed for \(outcome.checkedSets.joined(separator: ", "))")
        } else {
            print("gate \(outcome.file): FAILED, \(outcome.violations.count) violations "
                  + "(checked \(outcome.checkedSets.count) of \(outcome.checkedSets.count + outcome.missingSets.count) gated sets)")
            for violation in outcome.violations { print("  \(violation)") }
            if !outcome.missingSets.isEmpty {
                print("  run every gated set, for example: chessvision-eval --sets synthetic,real "
                      + "--stress uniform,transformed,ready --gate \(outcome.file)")
            }
        }
    }
}
