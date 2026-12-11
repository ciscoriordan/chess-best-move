import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

/// The running-clock reader on drawn player bars and on labeled screenshots.
@Suite("Side to move: running clock")
struct SideToMoveClockTests {
    static let cell: CGFloat = 130
    static let origin = CGPoint(x: 0, y: 420)
    static let bar = RGB(hex: 0x312E2B)

    enum Marker { case clock, pause, none }

    /// A phone screen: the board with a clock box at the right end of each bar.
    ///
    /// `cell` is the square size and `boxHeight` the height of the clock box, which is interface
    /// chrome and on real layouts does not follow the board: passing both separately is how the
    /// tests reach the small-icon layouts (a desktop browser window, a landscape tablet).
    func screen(top: (box: RGB, ink: RGB, marker: Marker), bottom: (box: RGB, ink: RGB, marker: Marker),
                topBoxed: Bool = true, cell: CGFloat = SideToMoveClockTests.cell,
                boxHeight boxHeightOverride: CGFloat? = nil) -> (RGBAImage, BoardDetection) {
        let origin = CGPoint(x: Self.origin.x, y: cell * 3.2)
        let canvas = OrientationCanvas(width: Int(8 * cell), height: Int(origin.y + 8 * cell + 3.2 * cell), background: Self.bar)
        canvas.board(origin: origin, cell: cell)
        for (isTop, style) in [(true, top), (false, bottom)] {
            // Everything in the box is sized from the box, so that only `cell` changes the icon's
            // size relative to a square. With the default box height these are the same figures as
            // before: 2.4, 0.2, 0.45, 0.08 and 0.15 of a square.
            let boxHeight = boxHeightOverride ?? cell * 0.9
            let y = isTop ? origin.y - boxHeight / 3 - boxHeight : origin.y + 8 * cell + boxHeight / 3
            let box = CGRect(x: 8 * cell - boxHeight * (2.6 / 0.9), y: y, width: boxHeight * (2.4 / 0.9), height: boxHeight)
            if isTop ? topBoxed : true {
                canvas.fill(box, style.box, cornerRadius: boxHeight * (0.08 / 0.9))
            }
            let radius = boxHeight * 0.2
            let center = CGPoint(x: box.minX + boxHeight * 0.5, y: box.midY)
            switch style.marker {
            case .clock: canvas.clockIcon(center: center, radius: radius, color: style.ink)
            case .pause: canvas.pauseIcon(center: center, radius: radius, color: style.ink)
            case .none: break
            }
            let time = "3:09"
            let size = OrientationCanvas.textSize(time, size: boxHeight * 0.45)
            canvas.text(time, at: CGPoint(x: box.maxX - boxHeight * (0.15 / 0.9) - size.width, y: box.midY - size.height / 2),
                        size: boxHeight * 0.45, color: style.ink)
        }
        return (canvas.image, .flatGreen(origin: origin, cell: cell))
    }

    let white = RGB(255, 255, 255), black = RGB(0, 0, 0), dark = RGB(29, 28, 26), gray = RGB(150, 150, 148)

    @Test func iconMarksTheRunningClockInEitherPolarity() throws {
        // App style: Black's running box is black with a white icon.
        let (image, detection) = screen(top: (gray, dark, .none), bottom: (black, white, .clock))
        let clock = try #require(RunningClockReader.read(image, detection: detection))
        #expect(!clock.isTop)
        // White's running box is light with a dark icon.
        let (image2, detection2) = screen(top: (white, dark, .clock), bottom: (dark, gray, .none))
        #expect(RunningClockReader.read(image2, detection: detection2)?.isTop == true)
    }

    @Test func noIconOrAPauseIconIsNoEvidence() {
        let (finished, detection) = screen(top: (gray, dark, .none), bottom: (black, white, .none))
        #expect(RunningClockReader.read(finished, detection: detection) == nil)
        let (vacation, detection2) = screen(top: (black, white, .pause), bottom: (gray, dark, .none))
        #expect(RunningClockReader.read(vacation, detection: detection2) == nil)
    }

    @Test func contradictoryIconsReportNothing() {
        let (image, detection) = screen(top: (white, dark, .clock), bottom: (black, white, .clock))
        #expect(RunningClockReader.read(image, detection: detection) == nil)
    }

    /// The clock box is sized by the interface, not by the board, so on a desktop browser window
    /// or a landscape tablet the icon is only about a tenth of a square across. The size window
    /// used to be stated as a share of the square (14% to 60%) and lost every one of those
    /// layouts; it is now carried by an absolute floor in samples.
    @Test func smallIconNextToALargeBoardIsFound() throws {
        // 90 px squares with a 28 px clock box: an 11 px icon, 0.124 of a square, inside the
        // 0.103-to-0.139 range the desktop and landscape-tablet layouts draw.
        let (image, detection) = screen(top: (white, dark, .clock), bottom: (dark, gray, .none), cell: 90, boxHeight: 28)
        let clock = try #require(RunningClockReader.read(image, detection: detection), "icon 0.124 of a square")
        #expect(clock.isTop)
    }

    /// The size window follows the square at every board size. Squares under the target sampling
    /// density are sampled one pixel at a time, so the window has to be stated in the density the
    /// step actually reaches; stated against the fixed target it turned into an absolute 12.6 px
    /// floor, and the same screen resampled smaller lost its clock although the icon still covers
    /// the same share of a square.
    @Test func theSameScreenIsReadAtEverySize() throws {
        for cell in [Self.cell, 65, 30] as [CGFloat] {
            let (image, detection) = screen(top: (dark, gray, .none), bottom: (white, dark, .clock), cell: cell)
            let clock = try #require(RunningClockReader.read(image, detection: detection), "\(cell) px squares")
            #expect(!clock.isTop, "\(cell) px squares")
        }
    }

    /// A puzzle timer: the icon and time drawn straight on the background, with no box.
    @Test func iconWithoutABoxIsNotAClock() {
        let (image, detection) = screen(top: (Self.bar, gray, .clock), bottom: (gray, dark, .none), topBoxed: false)
        #expect(RunningClockReader.read(image, detection: detection) == nil)
    }

    /// Real screenshots: the icon found agrees with the labeled side to move, except where the
    /// highlight shows a stepped-back game viewer (the clock follows the live game); no icon is
    /// invented on daily games on vacation (pause icon) or the puzzle timer.
    @Test(.enabled(if: TestData.runs(RealLabel.available)))
    func realScreenshots() throws {
        try TestData.require(RealLabel.available, "TestData/real/labels.json")
        let labels = Dictionary(uniqueKeysWithValues: try RealLabel.load().map { ($0.file, $0) })
        func clock(_ file: String) throws -> (RunningClock?, RealLabel) {
            let label = try #require(labels[file])
            let rgba = try #require(RGBAImage(cgImage: try TestData.loadImage(label.url)))
            let detection = try #require(BoardDetector.detect(rgba), "\(file): no board")
            return (RunningClockReader.read(rgba, detection: detection), label)
        }
        let withIcon = ["raw/real_003.jpg", "raw/real_022.png", "raw/real_024.jpg", "raw/real_027.jpg", "raw/real_028.png",
                        "raw/real_092.jpeg", "raw/real_103.jpeg", "raw/real_110.jpeg", "raw/real_113.jpeg", "raw/real_115.png"]
        for file in withIcon {
            let (found, label) = try clock(file)
            let side = try #require(label.sideToMove)
            let topColor: PieceColor = label.whiteAtBottom ? .black : .white
            #expect(found?.isTop == (side == topColor), "\(file): \(String(describing: found))")
        }
        for file in ["raw/real_062.jpg", "raw/real_070.png", "raw/real_076.jpg", "raw/real_077.jpeg", "raw/real_012.png"] {
            let (found, _) = try clock(file)
            #expect(found == nil, "\(file): \(String(describing: found))")
        }
    }

    /// Rendered screenshots record which clock shows the icon.
    @Test(.enabled(if: TestData.runs(TestData.hasSynthetic)))
    func syntheticScreenshots() throws {
        try TestData.require(TestData.hasSynthetic, "TestData/synthetic/labels.json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: TestData.syntheticLabels)) as? [String: Any])
        let entries = try #require(json["images"] as? [[String: Any]])
        var withIcon = 0, found = 0, invented = 0, wrongBar = 0
        for entry in entries.prefix(120) {
            guard let clocks = entry["clocks"] as? [String: [String: Any]] else { continue }
            let file = try #require(entry["file"] as? String)
            let url = TestData.syntheticLabels.deletingLastPathComponent().appendingPathComponent(file)
            let rgba = try #require(RGBAImage(cgImage: try TestData.loadImage(url)))
            guard let detection = BoardDetector.detect(rgba) else { continue }
            let truth: Bool? = (clocks["top"]?["icon"] as? Bool) == true ? true : (clocks["bottom"]?["icon"] as? Bool) == true ? false : nil
            let reading = RunningClockReader.read(rgba, detection: detection)
            switch (truth, reading) {
            case (let top?, let clock?): withIcon += 1; if clock.isTop == top { found += 1 } else { wrongBar += 1 }
            case (.some, nil): withIcon += 1
            case (nil, .some): invented += 1
            case (nil, nil): break
            }
        }
        #expect(withIcon > 50)
        #expect(Double(found) >= 0.95 * Double(withIcon), "found \(found) of \(withIcon)")
        #expect(invented == 0 && wrongBar == 0, "invented \(invented), wrong bar \(wrongBar)")
    }
}
