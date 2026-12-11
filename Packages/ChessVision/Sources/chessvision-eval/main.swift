import ChessCore
import CoreGraphics
import Foundation
import Vision
@_spi(Testing) import ChessVision

// chessvision-eval: runs BoardRecognizer over the labeled test sets and reports accuracy.

let usage = """
Usage: chessvision-eval [options]

Runs the ChessVision recognizer over TestData/synthetic/labels.json and TestData/real/labels.json
(and any stress sets or other labels given), prints metrics per set and over all sets, and writes
<out>/latest.json (summaries + per-image results) and <out>/failures.json.

Options:
  --repo <path>        repository root (default: found from the current directory or this file)
  --sets <list>        comma-separated: synthetic,real (default: both, or none when --labels or
                       --stress is given)
  --labels <path>      also evaluate another labels.json in the synthetic format (render.py output);
                       the set is named after its folder; repeatable
  --stress <list>      also evaluate stress sets <stress root>/<name>/labels.json, named after their
                       folder: comma-separated names, "ready" (every set with a READY-<name> marker)
                       or "all" (every folder with a labels.json); repeatable
  --stress-root <path> folder holding the stress sets (default: <repo>/build/stress)
  --gate <path>        check the summaries against the thresholds in this JSON file (for example
                       Packages/ChessVision/eval-gates.json) and exit 1 when a metric is beyond its
                       threshold, when a gated set is missing from the run, or when an evaluated
                       set has no entry in the file. The summary over all sets is checked too,
                       under the name "all sets", so the gated run is the full one
  --model <path>       compiled PieceClassifier.mlmodelc (default: the package bundle's model)
  --oracle             use the labeled pieces instead of the classifier; tests detection,
                       highlights, orientation and side to move without a model
  --no-text            skip Vision text recognition of coordinate labels
  --only <files>       comma-separated file names to evaluate (e.g. synth_00012.png,raw/real_003.jpg)
  --limit <n>          evaluate at most n images per set
  --dump               write debug overlays of failed images to <out>/debug/ (detected rect red, labeled
                       rect green, tinted cells cyan, per-cell label and probability, * = repaired)
  --out <path>         output directory (default: <repo>/training/runs/eval)
  --quiet              print only the summaries (and images that cannot be loaded)
  --tints              include per-cell tint measurements in latest.json
  --benchmark <n>      timing only: print model load, first prediction and first recognition times,
                       then run each selected image n times and print per-stage min/median/p90
  --devices <list>     comma-separated device names; keeps only synthetic-format images rendered for
                       them (e.g. iphone_17_pro_max) and drops the real set

Exit status: 0 success; 1 an image could not be loaded or the gate failed; 2 bad options, labels
or gate file.
"""

struct Options {
    var repo: URL?
    var sets = ["synthetic", "real"]
    var setsGiven = false
    var extraLabels: [URL] = []
    var stress: [String] = []
    var stressRoot: URL?
    var gate: URL?
    var model: URL?
    var oracle = false
    var readText = true
    var only: Set<String> = []
    var limit = Int.max
    var dump = false
    var out: URL?
    var quiet = false
    var tints = false
    var benchmark = 0
    var devices: Set<String> = []
}

func fail(_ message: String, status: Int32 = 2) -> Never {
    fflush(stdout)
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(status)
}

func parseOptions() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    func value(_ option: String) -> String {
        guard !args.isEmpty else { fail("missing value for \(option)\n\(usage)") }
        return args.removeFirst()
    }
    func number(_ option: String) -> Int {
        let text = value(option)
        guard let n = Int(text), n >= 0 else { fail("\(option) needs a non-negative whole number, not \"\(text)\"") }
        return n
    }
    func list(_ option: String) -> [String] {
        value(option).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    while !args.isEmpty {
        let arg = args.removeFirst()
        switch arg {
        case "--repo": options.repo = URL(fileURLWithPath: value(arg))
        case "--sets": options.sets = list(arg); options.setsGiven = true
        case "--labels": options.extraLabels.append(URL(fileURLWithPath: value(arg)))
        case "--stress": options.stress += list(arg)
        case "--stress-root": options.stressRoot = URL(fileURLWithPath: value(arg))
        case "--gate": options.gate = URL(fileURLWithPath: value(arg))
        case "--model": options.model = URL(fileURLWithPath: value(arg))
        case "--oracle": options.oracle = true
        case "--no-text": options.readText = false
        case "--only": options.only = Set(list(arg))
        case "--limit": options.limit = number(arg)
        case "--dump": options.dump = true
        case "--out": options.out = URL(fileURLWithPath: value(arg))
        case "--quiet": options.quiet = true
        case "--tints": options.tints = true
        case "--benchmark": options.benchmark = max(1, number(arg))
        case "--devices": options.devices = Set(list(arg))
        case "-h", "--help": print(usage); exit(0)
        default: fail("unknown option \(arg)\n\(usage)")
        }
    }
    if (!options.extraLabels.isEmpty || !options.stress.isEmpty) && !options.setsGiven { options.sets = [] }
    for set in options.sets where set != "synthetic" && set != "real" {
        fail("--sets accepts synthetic and real, not \"\(set)\"; use --labels or --stress for other sets")
    }
    return options
}

func findRepo() -> URL? {
    let candidates = [URL(fileURLWithPath: FileManager.default.currentDirectoryPath), URL(fileURLWithPath: #filePath)]
    for start in candidates {
        var url = start
        for _ in 0..<8 {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("TestData").path),
               FileManager.default.fileExists(atPath: url.appendingPathComponent("docs/ARCHITECTURE.md").path) {
                return url
            }
            url.deleteLastPathComponent()
        }
    }
    return nil
}

/// Stress sets named by `spec` under `root`: names, "ready" or "all".
func stressSets(_ specs: [String], root: URL) -> [URL] {
    let fm = FileManager.default
    func hasLabels(_ name: String) -> Bool {
        fm.fileExists(atPath: root.appendingPathComponent(name).appendingPathComponent("labels.json").path)
    }
    func isReady(_ name: String) -> Bool {
        [root.appendingPathComponent("READY-\(name)"), root.appendingPathComponent(name).appendingPathComponent("READY-\(name)"),
         root.appendingPathComponent(name).appendingPathComponent("READY")].contains { fm.fileExists(atPath: $0.path) }
    }
    let folders = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { name in
        var isDirectory: ObjCBool = false
        return fm.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isDirectory) && isDirectory.boolValue
    }.sorted()
    var names: [String] = []
    for spec in specs {
        switch spec {
        case "all":
            names += folders.filter(hasLabels)
        case "ready":
            names += folders.filter { hasLabels($0) && isReady($0) }
        default:
            guard hasLabels(spec) else { fail("stress set \(spec): \(root.appendingPathComponent(spec).path)/labels.json does not exist") }
            if !isReady(spec) { print("note: stress set \(spec) has no READY-\(spec) marker in \(root.path)") }
            names.append(spec)
        }
    }
    if names.isEmpty { fail("--stress \(specs.joined(separator: ",")): no stress set found in \(root.path)") }
    var seen: Set<String> = []
    return names.filter { seen.insert($0).inserted }.map { root.appendingPathComponent($0).appendingPathComponent("labels.json") }
}

/// Returns labeled pieces as a one-hot classifier for one image (unknown squares read as empty).
struct OracleClassifier: SquareClassifier {
    let displayPieces: [Piece?]
    let inputSize = 64
    func classify(crops: [Float]) throws -> [CellPrediction] {
        displayPieces.map { CellPrediction.certain($0) }
    }
}

/// The version in PieceClassifier.json next to a compiled model, when there is one.
/// The installed or staged model's version. `PieceClassifier.json` sits next to a staged export
/// (training/runs/export_staging/...), while the installed model's metadata lives outside the
/// package target, in Packages/ChessVision/ModelSource (it records the training sources and local
/// paths, so it must not ship).
func modelVersion(_ modelURL: URL?, repo: URL?) -> String? {
    var candidates: [URL] = []
    if let modelURL {
        candidates.append(modelURL.deletingLastPathComponent().appendingPathComponent("PieceClassifier.json"))
    }
    if let repo {
        candidates.append(repo.appendingPathComponent("Packages/ChessVision/ModelSource/PieceClassifier.json"))
    }
    for url in candidates {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = json["version"] as? String else { continue }
        return version
    }
    return nil
}

// MARK: - Main

let options = parseOptions()
guard let repo = options.repo ?? findRepo() else { fail("cannot find the repository root; pass --repo") }
var gate: Gate?
if let gateFile = options.gate {
    do {
        gate = try Gate.load(gateFile)
    } catch {
        fail("\(error)")
    }
}
let outDir = options.out ?? repo.appendingPathComponent("training/runs/eval")
do {
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
} catch {
    fail("cannot create \(outDir.path): \(error.localizedDescription)")
}
let debugDir = outDir.appendingPathComponent("debug")
if options.dump {
    try? FileManager.default.removeItem(at: debugDir)
    try? FileManager.default.createDirectory(at: debugDir, withIntermediateDirectories: true)
}

var modelClassifier: CoreMLSquareClassifier?
var classifierName = "oracle (labeled pieces)"
var classifierVersion: String?
var modelLoadMilliseconds = 0.0
if !options.oracle {
    let loadStarted = Date()
    do {
        if let url = options.model {
            modelClassifier = try CoreMLSquareClassifier(modelURL: url)
            classifierName = url.path
            classifierVersion = modelVersion(url, repo: repo)
        } else {
            modelClassifier = try CoreMLSquareClassifier()
            classifierName = CoreMLSquareClassifier.bundledModelURL?.path ?? "bundle"
            classifierVersion = modelVersion(CoreMLSquareClassifier.bundledModelURL, repo: repo)
        }
    } catch {
        fail("cannot load the piece classifier: \(error)\nrun with --oracle to evaluate without a model", status: 2)
    }
    modelLoadMilliseconds = Date().timeIntervalSince(loadStarted) * 1000
}
print("classifier: \(classifierName)\(classifierVersion.map { " (version \($0))" } ?? "")")

/// --only and --devices filters (a device filter drops images without a device, i.e. the real set).
func selected(_ image: LabeledImage) -> Bool {
    (options.only.isEmpty || options.only.contains(image.file))
        && (options.devices.isEmpty || image.device.map { options.devices.contains($0) } == true)
}

var labeled: [LabeledImage] = []
var setNames: [String] = []
var excludedBySet: [String: [ExcludedLabel]] = [:]
@MainActor func addSet(_ name: String, _ load: () throws -> (images: [LabeledImage], excluded: [ExcludedLabel])) {
    guard !setNames.contains(name) else { fail("two sets are named \(name); every set needs its own folder name") }
    do {
        let (images, excluded) = try load()
        labeled.append(contentsOf: images.filter(selected).prefix(options.limit))
        excludedBySet[name] = excluded
        setNames.append(name)
    } catch {
        fail("cannot read the labels of set \(name): \(error)")
    }
}
for set in options.sets {
    let url = repo.appendingPathComponent("TestData/\(set)/labels.json")
    addSet(set) { set == "synthetic" ? try LabelLoader.synthetic(url) : try LabelLoader.real(url) }
}
for url in options.extraLabels {
    let name = url.deletingLastPathComponent().lastPathComponent
    addSet(name) { try LabelLoader.synthetic(url, setName: name) }
}
if !options.stress.isEmpty {
    for url in stressSets(options.stress, root: options.stressRoot ?? repo.appendingPathComponent("build/stress")) {
        let name = url.deletingLastPathComponent().lastPathComponent
        addSet(name) { try LabelLoader.synthetic(url, setName: name) }
    }
}
for (set, excluded) in excludedBySet.sorted(by: { $0.key < $1.key }) where !excluded.isEmpty && !options.quiet {
    print("[\(set)] excluded labels: " + excluded.map { "\($0.file) (\($0.reason))" }.joined(separator: ", "))
}

@MainActor func makeRecognizer(for label: LabeledImage) -> BoardRecognizer {
    if let modelClassifier {
        return BoardRecognizer(classifier: modelClassifier, readsCoordinateText: options.readText)
    }
    let cells = DisplayGrid.toCells(label.board, whiteAtBottom: label.whiteAtBottom)
    return BoardRecognizer(classifier: OracleClassifier(displayPieces: cells), readsCoordinateText: options.readText)
}

var results: [ImageResult] = []
var warmUpMilliseconds = 0.0
if let modelClassifier {
    // Warm up Core ML (the first prediction specializes the model for the device).
    let warmUpStarted = Date()
    _ = try? modelClassifier.classify(crops: [Float](repeating: 0.5, count: 64 * 3 * 64 * 64))
    warmUpMilliseconds = Date().timeIntervalSince(warmUpStarted) * 1000
}

if options.benchmark > 0 {
    // Timing only: each image `benchmark` times after one warm-up run; per-stage minimum and
    // median over all runs of all images.
    var stageTimes: [String: [Double]] = [:]
    var sizes: Set<String> = []
    var firstRecognition: Double?
    var unloadable: [String] = [], unrecognized: Set<String> = []
    for label in labeled {
        guard let image = ImageLoading.load(label.url) else { unloadable.append(label.file); continue }
        sizes.insert("\(image.width)x\(image.height)")
        let recognizer = makeRecognizer(for: label)
        let coldStarted = Date()
        _ = try? recognizer.analyze(image)
        if firstRecognition == nil { firstRecognition = Date().timeIntervalSince(coldStarted) * 1000 }
        for _ in 0..<options.benchmark {
            let started = Date()
            guard let analysis = try? recognizer.analyze(image) else { unrecognized.insert(label.file); continue }
            stageTimes["wall", default: []].append(Date().timeIntervalSince(started) * 1000)
            for (stage, seconds) in analysis.result.timings { stageTimes[stage, default: []].append(seconds * 1000) }
        }
    }
    print("benchmark: \(labeled.count) images (\(sizes.sorted().joined(separator: ", "))), \(options.benchmark) runs each, \(ProcessInfo.processInfo.activeProcessorCount) cores")
    if !unloadable.isEmpty { print("  not timed, cannot be loaded: \(unloadable.joined(separator: ", "))") }
    if !unrecognized.isEmpty { print("  not timed, recognition threw: \(unrecognized.sorted().joined(separator: ", "))") }
    if modelClassifier != nil {
        print(String(format: "  model load %.1f ms, first prediction (Core ML specialization) %.1f ms", modelLoadMilliseconds, warmUpMilliseconds))
    }
    // The first recognition in the process also pays for Vision's text model when coordinates
    // are read and for first-use allocations.
    print(String(format: "  first recognition (not in the statistics below) %.1f ms", firstRecognition ?? 0))
    for (stage, values) in stageTimes.sorted(by: { $0.key < $1.key }) {
        let sorted = values.sorted()
        print(String(format: "  %-12@ min %7.1f ms  median %7.1f ms  p90 %7.1f ms", stage as NSString, sorted[0],
                     sorted[sorted.count / 2], sorted[min(sorted.count - 1, sorted.count * 9 / 10)]))
    }
    exit(unloadable.isEmpty ? 0 : 1)
}

for label in labeled {
    guard let image = ImageLoading.load(label.url) else {
        print("\(label.set)/\(label.file): cannot be loaded (missing, unreadable or not an image)")
        results.append(missingResult(label, loaded: false,
                                     hidden: hiddenSquares(label, imageWidth: nil, imageHeight: nil), milliseconds: 0,
                                     failures: ["image could not be loaded (missing, unreadable or not an image)"]))
        continue
    }
    var (result, analysis) = evaluate(label, image: image, recognizer: makeRecognizer(for: label))
    if options.tints, let analysis {
        let labeledCells = Set((label.highlightedSquares ?? []).map { DisplayGrid.cell(of: $0, whiteAtBottom: label.whiteAtBottom) })
        result.tints = analysis.tints.map {
            [$0.deviation, $0.strength, $0.isShade ? 1 : 0, labeledCells.contains($0.cell) ? 1 : 0, $0.scale, $0.residual,
             $0.observed.r, $0.observed.g, $0.observed.b, $0.base.r, $0.base.g, $0.base.b,
             Double(analysis.predictions[$0.cell].highlightProbability ?? -1)]
        }
    }
    results.append(result)
    if !result.failures.isEmpty {
        if !options.quiet {
            print("\(label.set)/\(label.file): " + result.failures.joined(separator: " | "))
        }
        if options.dump {
            var caption = ["\(label.set)/\(label.file)  theme \(label.theme ?? "?")  pieces \(label.pieceSet ?? "?")"]
            caption += result.failures.map { String($0.prefix(140)) }
            if let e = result.orientationEvidence {
                caption.append(e.sorted { $0.key < $1.key }.map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: "  ")
                               + "  " + (result.coordinateTranscript ?? ""))
            }
            if let overlay = DebugOverlay.render(source: image, label: label, analysis: analysis, caption: caption) {
                let name = "\(label.set)_" + label.file.replacingOccurrences(of: "/", with: "_") + ".png"
                try? ImageLoading.writePNG(overlay, to: debugDir.appendingPathComponent(name))
            }
        }
    }
}

var summaries: [Summary] = []
for set in setNames {
    let summary = summarize(set, results.filter { $0.set == set }, excludedLabels: excludedBySet[set]?.count ?? 0)
    summaries.append(summary)
    printSummary(summary)
}
var overall: Summary?
if setNames.count > 1 {
    overall = summarize("all sets", results, excludedLabels: excludedBySet.values.map(\.count).reduce(0, +), qualifyVariants: true)
    printSummary(overall!)
}

var gateOutcome: GateOutcome?
if let gate {
    do {
        // The summary over all sets is gated too, under its own name: a regression of one or two
        // images in each of sixteen sets stays inside every per-set limit, and the aggregate is
        // where that shows up. Its denominators are thousands of images, so the same two images
        // of headroom is a much tighter limit there.
        gateOutcome = try gate.check(summaries + (overall.map { [$0] } ?? []))
    } catch {
        fail("gate check failed: \(error)")
    }
    Gate.printOutcome(gateOutcome!)
}

/// What the run depends on besides the sources: two machines can disagree by an image or two
/// because Vision and Core ML change with the operating system, so a gate crossing can be
/// attributed instead of guessed at.
struct RunEnvironment: Codable {
    var operatingSystem: String
    var processors: Int
    var textRecognitionRevision: Int
    var computeUnits: String
}

struct Report: Codable {
    var created: String
    var classifier: String
    var classifierVersion: String?
    var readsCoordinateText: Bool
    var environment: RunEnvironment
    var summaries: [Summary]
    /// All evaluated sets together (present when more than one set was evaluated).
    var overall: Summary?
    var excludedLabels: [String: [ExcludedLabel]]
    var gate: GateOutcome?
    var failures: [[String: String]]
    var images: [ImageResult]
}
let failures = results.filter { !$0.failures.isEmpty }.map {
    ["set": $0.set, "file": $0.file, "failures": $0.failures.joined(separator: " | ")]
}
let environment = RunEnvironment(
    operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
    processors: ProcessInfo.processInfo.activeProcessorCount,
    textRecognitionRevision: VNRecognizeTextRequest.currentRevision,
    // CoreMLSquareClassifier is created with its default compute units.
    computeUnits: "all")
let report = Report(created: ISO8601DateFormatter().string(from: Date()), classifier: classifierName,
                    classifierVersion: classifierVersion, readsCoordinateText: options.readText,
                    environment: environment, summaries: summaries,
                    overall: overall, excludedLabels: excludedBySet.filter { !$0.value.isEmpty }, gate: gateOutcome,
                    failures: failures, images: results)
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
// Tint distances can be infinite; never let one value lose the whole report.
encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
do {
    try encoder.encode(report).write(to: outDir.appendingPathComponent("latest.json"))
    try encoder.encode(failures).write(to: outDir.appendingPathComponent("failures.json"))
} catch {
    fail("cannot write the report to \(outDir.path): \(error)")
}
print("wrote \(outDir.appendingPathComponent("latest.json").path) and failures.json (\(failures.count) images with failures)")

let unloadableCount = results.filter { !$0.loaded }.count
if unloadableCount > 0 {
    fflush(stdout)
    FileHandle.standardError.write(Data("\(unloadableCount) images could not be loaded; they count as failures\n".utf8))
}
exit(unloadableCount > 0 || gateOutcome?.passed == false ? 1 : 0)
