import Foundation
import ImageIO

enum Failure: Int32, Error {
    case usage = 2, input, image, recognition, output

    var message: String {
        switch self {
        case .usage: return "Invalid arguments. Run vision-ocr --help for usage."
        case .input: return "Cannot read the input. Check that it is a readable regular file."
        case .image: return "Cannot decode the image. Check the format and file integrity."
        case .recognition: return "Text recognition failed. Check the image and Vision language support."
        case .output: return "Cannot encode or write the result."
        }
    }
}

struct Options {
    let path: String
    var bottom = false
    var corners = false
    var json = false

    init(_ arguments: [String]) throws {
        var filename: String?
        var flags = true
        for argument in arguments {
            switch argument {
            case "--" where flags: flags = false
            case "--bottom" where flags: bottom = true
            case "--corners" where flags: corners = true
            case "--json" where flags: json = true
            default:
                guard filename == nil, !argument.isEmpty,
                      !flags || !argument.hasPrefix("-") else { throw Failure.usage }
                filename = argument
            }
        }
        guard let filename else { throw Failure.usage }
        path = filename
    }
}

struct Report: Encodable {
    let lines: [Line]
    let status: String

    init(_ lines: [Line]) {
        self.lines = lines
        status = lines.isEmpty ? "no_text" : "ok"
    }

    func encode(json: Bool) throws -> Data {
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(self) + Data([10])
        }
        return Data(lines.map { $0.text + "\n" }.joined().utf8)
    }
}

@main
enum Command {
    static let help = """
    Usage: vision-ocr [--bottom] [--corners] [--json] [--] IMAGE
    Recognize Simplified Chinese and English in one local image.
      --bottom    Also scan the bottom third
      --corners   Also scan all four corners
      --json      Emit status, lines, confidence and normalized bounds
      --          Treat the next argument as a filename
      -h, --help  Show this help

    """

    static func run(_ arguments: [String], recognize: (CGImage) throws -> [Hit] = detect) throws -> Data {
        if arguments == ["--help"] || arguments == ["-h"] { return Data(help.utf8) }
        let options = try Options(arguments)
        let image = try loadImage(options.path)
        let lines = try scan(image, options: options, recognize: recognize)
        return try Report(lines).encode(json: options.json)
    }

    static func main() {
        do {
            let result = try run(Array(CommandLine.arguments.dropFirst()))
            try FileHandle.standardOutput.write(contentsOf: result)
        } catch {
            let failure = error as? Failure ?? .output
            let message = "vision-ocr: \(failure.message)\n"
            try? FileHandle.standardError.write(contentsOf: Data(message.utf8))
            exit(failure.rawValue)
        }
    }
}
