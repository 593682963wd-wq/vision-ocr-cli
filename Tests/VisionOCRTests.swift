import AppKit
import ImageIO
import XCTest
@testable import VisionOCR

final class VisionOCRTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    // Render a synthetic, high-contrast card. Drawing coordinates start at the bottom left.
    private func card(blank: Bool = false, rotated: Bool = false) throws -> URL {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: rotated ? 1200 : 1800, pixelsHigh: rotated ? 1800 : 1200,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        if rotated {
            context.cgContext.translateBy(x: 1200, y: 0)
            context.cgContext.rotate(by: .pi / 2)
        }
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1800, height: 1200).fill()
        if !blank {
            func label(_ text: String, _ x: CGFloat, _ y: CGFloat) {
                (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 64, weight: .medium),
                    .foregroundColor: NSColor.black
                ])
            }
            label("SAMPLE", 80, 1020)
            label("SAMPLE", 1410, 1020)
            label("中文测试", 740, 630)
            label("LOCAL TEXT", 690, 480)
            label("LEFT", 80, 80)
            label("FOOTER", 770, 80)
            label("RIGHT", 1450, 80)
        }
        NSGraphicsContext.restoreGraphicsState()

        let file = directory.appendingPathComponent(rotated ? "rotated.tiff" : "test card.png")
        let type = rotated ? "public.tiff" : "public.png"
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, type as CFString, 1, nil))
        let metadata = [kCGImagePropertyOrientation: rotated ? 6 : 1] as CFDictionary
        CGImageDestinationAddImage(destination, try XCTUnwrap(bitmap.cgImage), metadata)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return file
    }

    struct Output: Decodable {
        let status: String
        let lines: [Line]
    }

    func testFullImageText() throws {
        let file = try card()
        let text = String(decoding: try Command.run([file.path]), as: UTF8.self)
        XCTAssertTrue(text.contains("LOCAL TEXT"), text)
        XCTAssertTrue(text.replacingOccurrences(of: " ", with: "").contains("中文测试"), text)
        XCTAssertFalse(text.contains(file.path))
    }

    func testBottomAndCorners() throws {
        let file = try card()
        var sizes = [CGSize]()
        let data = try Command.run(["--bottom", "--corners", "--json", file.path]) { crop in
            sizes.append(CGSize(width: crop.width, height: crop.height))
            return try detect(crop)
        }
        XCTAssertEqual(sizes, [CGSize(width: 1800, height: 1200), CGSize(width: 1800, height: 400)]
                       + Array(repeating: CGSize(width: 720, height: 400), count: 4))
        let output = try JSONDecoder().decode(Output.self, from: data)
        XCTAssertEqual(output.status, "ok")
        let names = output.lines.map(\.text)
        XCTAssertEqual(names.filter { $0 == "SAMPLE" }.count, 2, "\(names)")
        XCTAssertEqual(names.suffix(3), ["LEFT", "FOOTER", "RIGHT"])
        for name in ["LEFT", "FOOTER", "RIGHT"] {
            let matches = output.lines.filter { $0.text == name }
            XCTAssertEqual(matches.count, 1)
            XCTAssertGreaterThan(try XCTUnwrap(matches.first).y, 0.8)
        }
    }

    func testOrientationBeforeCropping() throws {
        let file = try card(rotated: true)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        let original = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(original.width, 1200)
        let data = try Command.run(["--bottom", "--json", file.path])
        let output = try JSONDecoder().decode(Output.self, from: data)
        let footer = try XCTUnwrap(output.lines.first { $0.text == "FOOTER" })
        XCTAssertGreaterThan(footer.y, 0.8)
        XCTAssertEqual(footer.x, 0.43, accuracy: 0.04)
    }

    func testSupplementalHitsUseFullImageCoordinates() throws {
        let file = try card(blank: true)
        var pass = 0
        let data = try Command.run(["--bottom", "--corners", "--json", file.path]) { _ in
            pass += 1
            switch pass {
            case 2:
                return [Hit(text: "LOW RIGHT", confidence: 0.5,
                            box: CGRect(x: 0.7, y: 0.3, width: 0.2, height: 0.3))]
            case 6:
                return [Hit(text: "LOWRIGHT", confidence: 0.9,
                            box: CGRect(x: 0.25, y: 0.3, width: 0.5, height: 0.3))]
            default:
                return []
            }
        }
        let output = try JSONDecoder().decode(Output.self, from: data)
        XCTAssertEqual(output.lines.count, 1)
        let line = try XCTUnwrap(output.lines.first)
        XCTAssertEqual(line.text, "LOWRIGHT")
        XCTAssertEqual(line.x, 0.7, accuracy: 0.001)
        XCTAssertEqual(line.y, 0.8, accuracy: 0.001)
        XCTAssertEqual(line.width, 0.2, accuracy: 0.001)
        XCTAssertEqual(line.height, 0.1, accuracy: 0.001)
    }

    func testBlankIsSuccessful() throws {
        let file = try card(blank: true)
        XCTAssertTrue(try Command.run([file.path]).isEmpty)
        let data = try Command.run(["--json", "--corners", file.path])
        let output = try JSONDecoder().decode(Output.self, from: data)
        XCTAssertEqual(output.status, "no_text")
        XCTAssertTrue(output.lines.isEmpty)
    }

    func testFailureDiscardsPartialResult() throws {
        let file = try card()
        for failureAt in [1, 2, 6] {
            var calls = 0
            XCTAssertThrowsError(try Command.run(["--bottom", "--corners", "--json", file.path]) { _ in
                calls += 1
                if calls == failureAt { throw CocoaError(.featureUnsupported) }
                return [Hit(text: "OK", confidence: 1, box: CGRect(x: 0, y: 0, width: 1, height: 1))]
            }) { error in
                XCTAssertEqual(error as? Failure, .recognition)
            }
            XCTAssertEqual(calls, failureAt)
        }
    }

    func testNoLineLimit() throws {
        let file = try card(blank: true)
        let data = try Command.run(["--json", file.path]) { _ in
            (0..<1200).map { i in
                let box = CGRect(x: 0, y: CGFloat(i) / 1200, width: 0.5, height: 1.0 / 1200)
                return Hit(text: "ROW \(i)", confidence: 1, box: box)
            }
        }
        let output = try JSONDecoder().decode(Output.self, from: data)
        XCTAssertEqual(output.lines.count, 1200)
        XCTAssertEqual(output.lines.first?.text, "ROW 1199")
        XCTAssertEqual(output.lines.last?.text, "ROW 0")
    }

    func testParametersAndInputFiles() throws {
        let invalid = directory.appendingPathComponent("unreadable.png")
        try Data("No image here".utf8).write(to: invalid)
        let cases: [([String], Failure)] = [
            ([], .usage), (["--unknown"], .usage), (["a", "b"], .usage), (["--json"], .usage),
            ([directory.path], .input), ([directory.appendingPathComponent("absent").path], .input),
            ([invalid.path], .image)
        ]
        for (arguments, failure) in cases {
            XCTAssertThrowsError(try Command.run(arguments)) { error in
                XCTAssertEqual(error as? Failure, failure)
            }
        }
        XCTAssertEqual(try Options(["--", "-photo.png"]).path, "-photo.png")
    }
}
