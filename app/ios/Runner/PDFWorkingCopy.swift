import CoreGraphics
import Foundation
import PDFKit

// PDFKit drops application-defined entries in /Info on write. Extend its freshly
// generated xref table with an updated Info dictionary before publishing the file.
// Existing objects, the document ID and standard metadata retain their original bytes.
enum PDFWorkingCopy {
    static func value(_ document: PDFDocument, key: String) -> String? {
        guard let info = document.documentRef?.info else { return nil }
        var string: CGPDFStringRef?
        guard CGPDFDictionaryGetString(info, key, &string), let string else { return nil }
        return CGPDFStringCopyTextString(string) as String?
    }

    static func stamp(_ file: URL, origin: String, margin: Int) throws {
        let bad = NativeFailure.invalid("无法写入 PDF 工作副本标识")
        guard origin.utf8.count == 64, origin.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              [0,25,50].contains(margin) else { throw bad }
        let stream = try FileHandle(forUpdating: file)
        defer { try? stream.close() }
        let length = try stream.seekToEnd()
        func read(_ offset: UInt64, _ count: Int) throws -> Data {
            try stream.seek(toOffset: offset)
            return try stream.read(upToCount: count) ?? Data()
        }
        func captures(_ pattern: String, in text: String) throws -> [String] {
            let regex = try NSRegularExpression(pattern: pattern)
            let ns = text as NSString
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { throw bad }
            return (1..<match.numberOfRanges).map { ns.substring(with: match.range(at: $0)) }
        }
        let tailLength = Int(min(length, 32768))
        let tail = String(decoding: try read(length - UInt64(tailLength), tailLength), as: UTF8.self)
        let fields = try captures(#"(?s)trailer\s*(<<(?:(?!trailer).)*?>>)\s*startxref\s*(\d+)\s*%%EOF\s*$"#, in: tail)
        let trailer = fields[0]
        guard !trailer.contains("/Prev"), !trailer.contains("/Encrypt"),
              let xref = UInt64(fields[1]), xref < length, length - xref <= 32 << 20 else { throw bad }
        let info = try captures(#"/Info\s+(\d+)\s+(\d+)\s+R\b"#, in: trailer)
        guard let id = Int(info[0]), let gen = Int(info[1]) else { throw bad }
        let table = String(decoding: try read(xref, Int(length - xref)), as: UTF8.self)
        var lines = table.split(whereSeparator: \.isNewline).makeIterator()
        guard lines.next() == "xref" else { throw bad }
        var offsets = [UInt64]()
        var offset: UInt64?
        while let line = lines.next(), line != "trailer" {
            let section = line.split(whereSeparator: \.isWhitespace)
            guard section.count == 2, let first = Int(section[0]), let count = Int(section[1]), count >= 0, count < 2_000_000 else { throw bad }
            for i in 0..<count {
                guard let entry = lines.next() else { throw bad }
                let parts = entry.split(whereSeparator: \.isWhitespace)
                guard parts.count == 3, let address = UInt64(parts[0]) else { throw bad }
                if parts[2] == "n" {
                    offsets.append(address)
                    if first+i == id && Int(parts[1]) == gen { offset = address }
                }
            }
        }
        guard let offset, offset < xref else { throw bad }
        let next = offsets.filter { $0 > offset }.min() ?? xref
        guard next > offset, next - offset <= 2 << 20 else { throw bad }
        var object = try read(offset, Int(next - offset))
        let suffix = Data(">>".utf8)
        guard let end = object.range(of: suffix, options: .backwards),
              String(decoding: object[end.upperBound...], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "endobj" else { throw bad }
        object.replaceSubrange(end, with: Data("\n/CoursiveSourceSHA256 (\(origin)) /CoursiveRightMargin (\(margin)) >>".utf8))
        try stream.seekToEnd()
        try stream.write(contentsOf: Data("\n".utf8))
        try stream.write(contentsOf: object)
        let newXref = try stream.offset()
        let entry = String(format: "%010llu %05d n \n", length+1, gen)
        let newTrailer = trailer.dropLast(2) + " /Prev \(xref) >>"
        let revision = "\nxref\n\(id) 1\n\(entry)trailer\n\(newTrailer)\nstartxref\n\(newXref+1)\n%%EOF\n"
        try stream.write(contentsOf: Data(revision.utf8))
    }
}
