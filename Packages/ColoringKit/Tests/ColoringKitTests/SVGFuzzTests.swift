import CoreGraphics
import Foundation
import Testing

@testable import ColoringKit

/// Throws random SVG at the parser: any input may be rejected, but only with an
/// `SVGError`, and none may crash. The seed is fixed, so every run tries the same
/// documents in the same order; set `SPLOTCH_FUZZ_SECONDS` to keep going past the
/// default count.
///
/// A crash takes the test process with it, so each document is copied to a file
/// first. That file is the one that crashed: `pagetool validate <file>` replays it.
@Suite("SVG fuzzing")
struct SVGFuzzTests {
    static let minimumInputs = 20_000

    @Test func randomDocumentsParseOrThrow() throws {
        let seconds = ProcessInfo.processInfo.environment["SPLOTCH_FUZZ_SECONDS"].flatMap(Double.init) ?? 0
        let deadline = Date(timeIntervalSinceNow: seconds)
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("splotch-fuzz-\(ProcessInfo.processInfo.processIdentifier).svg")
        let lastInput = try LastInputFile(at: file)
        // stderr, because buffered stdout would be lost in a crash.
        FileHandle.standardError.write(Data("SVG fuzzing: if this crashes, the input is in \(file.path)\n".utf8))

        var fuzzer = SVGFuzzer(seed: 2)
        var inputs = 0, parsed = 0, rasterized = 0, unexpected = 0
        while inputs < Self.minimumInputs || Date() < deadline {
            let document = fuzzer.document()
            inputs += 1
            lastInput.store(document)
            // XMLParser autoreleases; without a pool a long run keeps every document.
            autoreleasepool {
                do {
                    let art = try SVGLineArt.parse(data: document)
                    parsed += 1
                    if parsed.isMultiple(of: 50) {
                        rasterized += 1
                        _ = PreparedPage.lineArt(art, size: 32)
                    }
                } catch is SVGError {
                    // Rejecting a document is fine.
                } catch {
                    unexpected += 1
                    Issue.record("input \(inputs) threw \(error): \(String(decoding: document, as: UTF8.self))")
                }
            }
            if unexpected >= 5 { break }
        }
        try FileManager.default.removeItem(at: file)
        print("SVG fuzzing: \(inputs) inputs, \(parsed) parsed, \(rasterized) rasterized")

        // Guard against a generator that only makes garbage, or never does.
        #expect(parsed > inputs / 4)
        #expect(parsed < inputs)
    }
}

/// A file holding one document at a time, padded with newlines. It is memory-mapped
/// because that survives a crash like a write would, without system calls per input
/// (they took a quarter of the test's time).
private final class LastInputFile {
    private static let capacity = 16_384
    private let bytes: UnsafeMutableRawPointer
    private var used = 0

    init(at url: URL) throws {
        try Data(repeating: 0x0A, count: Self.capacity).write(to: url)
        let descriptor = open(url.path, O_RDWR)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(descriptor) }
        guard let map = mmap(nil, Self.capacity, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0), map != MAP_FAILED else {
            throw CocoaError(.fileWriteUnknown)
        }
        bytes = map
    }

    deinit {
        munmap(bytes, Self.capacity)
    }

    func store(_ document: Data) {
        precondition(document.count <= Self.capacity, "document too long for the file")
        memset(bytes, 0x0A, used)
        document.copyBytes(to: UnsafeMutableRawBufferPointer(start: bytes, count: Self.capacity))
        used = document.count
    }
}

/// Builds small SVG documents from the tokens the parser knows, with extreme and
/// malformed numbers mixed in rarely enough that most documents get past them.
private struct SVGFuzzer {
    private var random: SeededRandom

    init(seed: UInt64) {
        random = SeededRandom(seed: seed)
    }

    mutating func document() -> Data {
        var text = "<svg"
        if chance(95) { text += attribute("viewBox", chance(90) ? "0 0 1000 1000" : numbers(4)) }
        if chance(10) { text += attribute("width", number()) + attribute("height", number()) }
        text += ">"
        for _ in 0..<random.int(1...3) {
            let grouped = chance(25)
            if grouped { text += "<g" + style() + ">" }
            text += element()
            if grouped { text += "</g>" }
        }
        text += "</svg>"

        var bytes = Array(text.utf8)
        if chance(5) { bytes.removeLast(random.int(1...bytes.count)) }
        if chance(5), !bytes.isEmpty { bytes[random.int(0...(bytes.count - 1))] = UInt8(random.int(0...255)) }
        return Data(bytes)
    }

    private mutating func chance(_ percent: Int) -> Bool {
        random.int(1...100) <= percent
    }

    private func attribute(_ name: String, _ value: String) -> String {
        " \(name)=\"\(value)\""
    }

    private mutating func number() -> String {
        switch random.int(1...200) {
        case 1: return random.pick(["", "-", ".", "+-1", "1e", "1e+", "nan", "inf", "0x1F", "1.2.3", "%"])
        case 2...8: return random.pick(["1e200", "-1e200", "1e999", "-1e999", "1.7e308", "1e77", "1e19", "-1e10"])
        case 9...15: return random.pick(["1e-200", "-1e-200", "5e-324", "1e-999", "1e-9", ".000001"])
        case 16...35: return random.pick(["0", "-0", "+0", "0.0"])
        case 36...100: return String(random.int(-1000...1000))
        case 101...110: return "\(random.int(-99...99))e\(random.int(-3...3))"
        default: return String(Double(random.int(-100_000...100_000)) / 100)
        }
    }

    private mutating func numbers(_ count: Int) -> String {
        var text = ""
        for index in 0..<count {
            if index > 0 { text += random.pick([" ", ",", ", ", "\n"]) }
            text += number()
        }
        return text
    }

    private mutating func pathData() -> String {
        var text = chance(98) ? "M" + numbers(2) : ""
        for _ in 0..<random.int(0...8) {
            let command = random.pick(["M", "L", "H", "V", "C", "S", "Q", "T", "A", "A", "A", "Z"])
            text += chance(50) ? command : command.lowercased()
            let repeats = chance(15) ? 2 : 1
            for _ in 0..<repeats {
                switch command {
                case "H", "V": text += numbers(1)
                case "M", "L", "T": text += numbers(2)
                case "S", "Q": text += numbers(4)
                case "C": text += numbers(6)
                case "A":
                    let flags = chance(99) ? random.pick(["0 0", "0,1", "10", "11"]) : random.pick(["2 0", "", "1"])
                    text += numbers(3) + " " + flags + " " + numbers(2)
                default: break
                }
                text += " "
            }
        }
        if chance(1) { text += random.pick(["X", "5", "M", "é", "#"]) }
        return text
    }

    private mutating func transform() -> String {
        var text = ""
        for _ in 0..<random.int(1...3) {
            let name = random.pick(["matrix", "translate", "scale", "rotate", "skewX", "skewY"])
            var count = 1
            if name == "matrix" { count = 6 }
            if name == "translate" || name == "scale" { count = random.int(1...2) }
            if name == "rotate" { count = random.pick([1, 3]) }
            if chance(1) { count += 1 }
            text += name + "(" + numbers(count) + ")" + random.pick([" ", ",", ""])
        }
        if chance(1) { text += random.pick(["spin(1)", "scale(", ")", "scale"]) }
        return text
    }

    private mutating func color() -> String {
        switch random.int(1...8) {
        case 1: return "rgb(" + numbers(3) + ")"
        case 2: return random.pick(["#", "#12", "#ggg", "rgb(", "rgb(1%,2%,3%)", "url(#a)", ""])
        default: return random.pick(["none", "black", "white", "inherit", "#fff", "#1a2b3c", "currentColor"])
        }
    }

    private mutating func style() -> String {
        var text = ""
        if chance(60) { text += attribute("fill", color()) }
        if chance(60) { text += attribute("stroke", color()) }
        if chance(40) { text += attribute("stroke-width", number() + random.pick(["", "px"])) }
        if chance(20) { text += attribute("stroke-linecap", random.pick(["round", "square", "butt"])) }
        if chance(20) { text += attribute("stroke-linejoin", random.pick(["round", "bevel", "miter"])) }
        if chance(20) { text += attribute("fill-rule", random.pick(["evenodd", "nonzero"])) }
        if chance(20) { text += attribute("style", "fill:" + color() + ";stroke-width:" + number() + random.pick(["", ";", ";:"])) }
        if chance(30) { text += attribute("transform", transform()) }
        return text
    }

    private mutating func element() -> String {
        let name = random.pick(["path", "path", "path", "path", "circle", "ellipse", "rect", "line", "polyline", "polygon", "defs"])
        var text = "<" + name + style()
        var names: [String] = []
        switch name {
        case "path": text += attribute("d", pathData())
        case "polyline", "polygon": text += attribute("points", numbers(random.int(0...12)))
        case "circle": names = ["cx", "cy", "r"]
        case "ellipse": names = ["cx", "cy", "rx", "ry"]
        case "rect": names = ["x", "y", "width", "height", "rx", "ry"]
        case "line": names = ["x1", "y1", "x2", "y2"]
        default: break
        }
        for key in names where chance(90) { text += attribute(key, number()) }
        return text + "/>"
    }
}
