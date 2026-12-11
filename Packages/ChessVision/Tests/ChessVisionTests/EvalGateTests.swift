import Foundation
import Testing

// The regression gate of chessvision-eval: what makes it fail. A gate that passes for something it
// did not check is worse than no gate, so the first three tests are about coverage, not limits.

@Suite("Eval gate")
struct EvalGateTests {
    static let twoSets = """
    {"sets": {"synthetic": {"minImages": 2, "min": {"placementExactRate": 0.9}, "max": {"silentlyWrongRate": 0.1}},
              "real": {"minImages": 2, "min": {"placementExactRate": 0.9}}}}
    """

    /// Summaries for a set of `images` images, all read correctly unless `silent` or `wrong` say
    /// otherwise.
    static func summary(_ set: String, images: Int = 4, wrong: Int = 0, silent: Int = 0) -> Summary {
        var results = (0..<images).map { evalResult(set: set, file: "\($0).png") }
        for i in 0..<wrong { results[i] = evalResult(set: set, file: "\(i).png", placementExact: false, lowConfidence: ["doubt"]) }
        for i in wrong..<(wrong + silent) { results[i] = evalResult(set: set, file: "\(i).png", placementExact: false) }
        return summarize(set, results, excludedLabels: 0)
    }

    @Test func allGatedSetsPresentAndWithinLimitsPasses() throws {
        let gate = try loadGate(Self.twoSets)
        let outcome = try gate.check([Self.summary("synthetic"), Self.summary("real")])
        #expect(outcome.passed)
        #expect(outcome.violations.isEmpty)
        #expect(outcome.checkedSets == ["real", "synthetic"])
        #expect(outcome.missingSets.isEmpty)
    }

    @Test func aGatedSetMissingFromTheRunFails() throws {
        let gate = try loadGate(Self.twoSets)
        let outcome = try gate.check([Self.summary("synthetic")])
        #expect(!outcome.passed, "a gate that did not check half its sets must not report a pass")
        #expect(outcome.missingSets == ["real"])
        #expect(outcome.violations.contains { $0.contains("[real]") && $0.contains("not evaluated") })
    }

    @Test func noGatedSetEvaluatedFails() throws {
        let gate = try loadGate(Self.twoSets)
        let outcome = try gate.check([])
        #expect(!outcome.passed)
        #expect(outcome.checkedSets.isEmpty)
        #expect(outcome.missingSets == ["real", "synthetic"])
    }

    @Test func anEvaluatedSetWithNoEntryFails() throws {
        let gate = try loadGate(Self.twoSets)
        let outcome = try gate.check([Self.summary("synthetic"), Self.summary("real"), Self.summary("covered")])
        #expect(!outcome.passed, "a set can only be evaluated and ignored on purpose, by giving it an entry")
        #expect(outcome.ungatedSets == ["covered"])
        #expect(outcome.violations.contains { $0.contains("[covered]") && $0.contains("no entry") })
    }

    @Test func aSetListedWithoutLimitsIsAllowedButStillCounted() throws {
        let gate = try loadGate("""
        {"sets": {"synthetic": {"minImages": 2}, "real": {"minImages": 2}}}
        """)
        let outcome = try gate.check([Self.summary("synthetic", wrong: 4), Self.summary("real")])
        #expect(outcome.passed)
        #expect(outcome.checkedSets == ["real", "synthetic"])
    }

    @Test func aMetricBelowItsMinimumFails() throws {
        let gate = try loadGate(Self.twoSets)
        let outcome = try gate.check([Self.summary("synthetic", images: 4, wrong: 1), Self.summary("real")])
        #expect(!outcome.passed)
        #expect(outcome.violations.count == 1)
        #expect(outcome.violations[0].contains("[synthetic] placementExactRate 0.7500 < min 0.9000"), "\(outcome.violations)")
    }

    @Test func aMetricAboveItsMaximumFails() throws {
        let gate = try loadGate("""
        {"sets": {"synthetic": {"max": {"silentlyWrongRate": 0.1}}}}
        """)
        let outcome = try gate.check([Self.summary("synthetic", images: 4, silent: 1)])
        #expect(!outcome.passed)
        #expect(outcome.violations[0].contains("silentlyWrongRate 0.2500 > max 0.1000"), "\(outcome.violations)")
    }

    @Test func fewerImagesThanMinImagesFails() throws {
        let gate = try loadGate("""
        {"sets": {"synthetic": {"minImages": 300}}}
        """)
        let outcome = try gate.check([Self.summary("synthetic", images: 4)])
        #expect(!outcome.passed)
        #expect(outcome.violations[0].contains("images 4 < minImages 300"))
    }

    @Test func aMissingOrNonFiniteMetricFails() throws {
        // castlingAccuracy is null when no label of the set carries a FEN.
        let gate = try loadGate("""
        {"sets": {"synthetic": {"min": {"castlingAccuracy": 0.9, "notAMetric": 0.5}}}}
        """)
        let outcome = try gate.check([Self.summary("synthetic")])
        #expect(!outcome.passed)
        #expect(outcome.violations.count == 2)
        #expect(outcome.violations.allSatisfy { $0.contains("is missing or not a finite number") }, "\(outcome.violations)")
    }

    @Test func nestedKeyPathsAreRead() throws {
        let gate = try loadGate("""
        {"sets": {"synthetic": {"min": {"sideToMoveBySource.lastMoveHighlight.accuracy": 0.99}}}}
        """)
        var results = (0..<4).map { evalResult(set: "synthetic", file: "\($0).png") }
        results[0] = evalResult(set: "synthetic", file: "0.png", sideToMoveCorrect: false)
        let outcome = try gate.check([summarize("synthetic", results, excludedLabels: 0)])
        #expect(!outcome.passed)
        #expect(outcome.violations[0].contains("sideToMoveBySource.lastMoveHighlight.accuracy 0.7500 < min 0.9900"),
                "\(outcome.violations)")
    }

    @Test func commentKeysAreIgnored() throws {
        let gate = try loadGate("""
        {"_about": ["a note"], "sets": {"_note": "ignored", "synthetic": {"_baseline": {"images": 4},
         "min": {"_why": 1, "placementExactRate": 0.9}}}}
        """)
        #expect(gate.sets.map(\.name) == ["synthetic"])
        let outcome = try gate.check([Self.summary("synthetic")])
        #expect(outcome.passed)
    }

    @Test func aBrokenGateFileIsRejected() throws {
        #expect(throws: Gate.FileError.self) { try loadGate("[]") }
        #expect(throws: Gate.FileError.self) { try loadGate("{\"sets\": {}}") }
        #expect(throws: Gate.FileError.self) { try loadGate("{\"sets\": {\"real\": {\"limits\": {}}}}") }
        #expect(throws: Gate.FileError.self) { try loadGate("{\"sets\": {\"real\": {\"min\": {\"x\": true}}}}") }
        #expect(throws: Gate.FileError.self) { try loadGate("{\"sets\": {\"real\": {\"minImages\": \"300\"}}}") }
    }

    /// The shipped gate file must parse, must cover the four sets a clone can evaluate without
    /// regenerating anything, and must give every set it lists real limits. New stress sets are
    /// added to it by `Scripts/make_eval_gates.py`, and the gate itself fails on any evaluated set
    /// that is missing from the file, so this test does not pin the full list of names.
    @Test func theShippedGateFileCoversTheStandardSetsAndLimitsEverySetItLists() throws {
        let url = TestData.repo.appendingPathComponent("Packages/ChessVision/eval-gates.json")
        let gate = try Gate.load(url)
        let names = Set(gate.sets.map(\.name))
        for required in ["synthetic", "real", "uniform", "transformed"] {
            #expect(names.contains(required), "the gate file has no entry for \(required)")
        }
        #expect(names.count >= 15, "the gate file covers only \(names.count) sets")
        for (name, rules) in gate.sets {
            #expect(rules.minImages != nil, "\(name) has no minImages")
            #expect(!rules.minimums.isEmpty, "\(name) has no minimum")
            for (path, limit) in rules.minimums + rules.maximums {
                #expect(limit.isFinite, "\(name).\(path) is not a finite limit")
            }
        }
    }

    /// Every set of the shipped file limits the two safety metrics, so no set can get less safe
    /// without the gate saying so.
    @Test func everyShippedSetLimitsTheSafetyMetrics() throws {
        let url = TestData.repo.appendingPathComponent("Packages/ChessVision/eval-gates.json")
        let gate = try Gate.load(url)
        for (name, rules) in gate.sets {
            let maximums = rules.maximums.map(\.path)
            #expect(maximums.contains("silentlyWrongRate"), "\(name) does not limit silentlyWrongRate")
            #expect(maximums.contains("hiddenSquaresWithoutDoubt"), "\(name) does not limit hiddenSquaresWithoutDoubt")
            #expect(maximums.contains("unloadable"), "\(name) does not limit unloadable")
        }
    }

    /// Over-flagging is limited by the floor on the readings that need no confirmation, in every
    /// set. A ceiling on `flaggedButCorrectRate` used to stand here and was removed on purpose: it
    /// counted an image the recognizer started reading correctly, while still doubting it, as a
    /// regression.
    @Test func everyShippedSetLimitsTheReadingsThatNeedNoConfirmation() throws {
        let url = TestData.repo.appendingPathComponent("Packages/ChessVision/eval-gates.json")
        let gate = try Gate.load(url)
        for (name, rules) in gate.sets {
            #expect(rules.minimums.map(\.path).contains("confidentlyCorrectRate"),
                    "\(name) does not limit confidentlyCorrectRate")
            #expect(!rules.maximums.map(\.path).contains("flaggedButCorrectRate"),
                    "\(name) still limits flaggedButCorrectRate, which fails a recognizer for reading more boards correctly")
        }
    }

    /// Where the remaining silent failures are: every set limits the last move on its own, as a
    /// floor on the accuracy and as a ceiling on the number of images. A round that made the last
    /// move worse and nothing else has to cross one of them.
    @Test func everyShippedSetLimitsTheLastMoveOnItsOwn() throws {
        let url = TestData.repo.appendingPathComponent("Packages/ChessVision/eval-gates.json")
        let gate = try Gate.load(url)
        for (name, rules) in gate.sets {
            #expect(rules.minimums.map(\.path).contains("lastMoveAccuracy"), "\(name) does not limit lastMoveAccuracy")
            let maximums = rules.maximums.map(\.path)
            #expect(maximums.contains("lastMoveWrong"), "\(name) does not limit lastMoveWrong")
            #expect(maximums.contains("highlightWrong"), "\(name) does not limit highlightWrong")
        }
    }

    /// The aggregate entry is the one that catches a regression spread thinly, so the file must
    /// carry it and it must be limited like a set.
    @Test func theShippedFileGatesTheSummaryOverAllSets() throws {
        let url = TestData.repo.appendingPathComponent("Packages/ChessVision/eval-gates.json")
        let gate = try Gate.load(url)
        let all = try #require(gate.sets.first { $0.name == "all sets" }?.rules,
                               "the gate file has no \"all sets\" entry")
        #expect((all.minImages ?? 0) >= 3000, "the aggregate entry must require the whole run")
        #expect(all.maximums.map(\.path).contains("lastMoveWrong"))
        #expect(all.minimums.map(\.path).contains("lastMoveAccuracy"))
    }
}

// The aggregate entry, and what it is for: three images lost anywhere in a 3,500-image run fails,
// where the same three spread over three sets stay inside every per-set limit.

@Suite("Eval gate over all sets")
struct EvalAggregateGateTests {
    /// A run of two sets of 100 images each, with `wrongLastMoves` last moves misread in total,
    /// split between them. Nothing else is wrong, so only the last-move limits can catch it.
    static func run(wrongLastMoves: Int) -> [Summary] {
        var summaries: [Summary] = []
        var everything: [ImageResult] = []
        // Split as evenly as the number allows, so an odd total puts the extra image in the
        // first set.
        let shares = ["a": (wrongLastMoves + 1) / 2, "b": wrongLastMoves / 2]
        for set in ["a", "b"] {
            let share = shares[set] ?? 0
            let results = (0..<100).map { index -> ImageResult in
                let wrong = index < share
                return evalResult(set: set, file: "\(set)-\(index).png", lastMoveCorrect: !wrong,
                                  lastMoveCause: wrong ? ReadingCause.premoveChosen : nil,
                                  highlightCorrect: !wrong,
                                  highlightCause: wrong ? ReadingCause.premoveChosen : nil)
            }
            summaries.append(summarize(set, results, excludedLabels: 0))
            everything += results
        }
        summaries.append(summarize("all sets", everything, excludedLabels: 0, qualifyVariants: true))
        return summaries
    }

    /// Limits from a clean run with two images of headroom, as `make_eval_gates.py` writes them:
    /// each set may lose 2 last moves, and the whole run may lose 2.
    static let gateFile = """
    {"sets": {"a": {"minImages": 100, "min": {"lastMoveAccuracy": 0.98}, "max": {"lastMoveWrong": 2}},
              "b": {"minImages": 100, "min": {"lastMoveAccuracy": 0.98}, "max": {"lastMoveWrong": 2}},
              "all sets": {"minImages": 200, "min": {"lastMoveAccuracy": 0.99}, "max": {"lastMoveWrong": 2}}}}
    """

    @Test func aRunWithinTheHeadroomPasses() throws {
        let outcome = try loadGate(Self.gateFile).check(Self.run(wrongLastMoves: 2))
        #expect(outcome.passed, "\(outcome.violations)")
        #expect(outcome.checkedSets.contains("all sets"))
    }

    /// Two images lost in each set: every per-set limit holds, and the aggregate is what fails.
    @Test func aRegressionSpreadOverTheSetsFailsOnTheAggregate() throws {
        let outcome = try loadGate(Self.gateFile).check(Self.run(wrongLastMoves: 4))
        #expect(!outcome.passed)
        #expect(outcome.violations.allSatisfy { $0.contains("[all sets]") },
                "the per-set limits all hold, so only the aggregate fails: \(outcome.violations)")
        #expect(outcome.violations.contains { $0.contains("lastMoveWrong 4 > max 2") }, "\(outcome.violations)")
    }

    /// A regression in the last move alone, with the position, the orientation and the side to
    /// move all still right, must fail. That is where what is left of the silent errors lives.
    @Test func aLastMoveOnlyRegressionFails() throws {
        let summaries = Self.run(wrongLastMoves: 6)
        let all = try #require(summaries.first { $0.set == "all sets" })
        #expect(all.positionCorrectRate == 1, "nothing but the last move moved")
        #expect(all.silentlyWrong == 6, "a wrong last move with no doubt is a silent failure")
        let outcome = try loadGate(Self.gateFile).check(summaries)
        #expect(!outcome.passed)
    }

    /// A run that evaluated one set cannot satisfy an aggregate entry, and says so rather than
    /// passing: the gated run is the full one.
    @Test func aRunWithoutTheAggregateSummaryFails() throws {
        let outcome = try loadGate(Self.gateFile).check(Self.run(wrongLastMoves: 0).filter { $0.set != "all sets" })
        #expect(!outcome.passed)
        #expect(outcome.missingSets == ["all sets"])
    }
}
