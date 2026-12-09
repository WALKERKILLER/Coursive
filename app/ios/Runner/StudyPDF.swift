import Foundation
import PDFKit
import UIKit

enum NativeFailure: LocalizedError {
    case invalid(String)
    case limit

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        case .limit: return "文档超出页数或像素限制"
        }
    }
}

enum StudyPDF {
    static func open(_ url: URL, maxPages: Int = 5000) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url), !doc.isLocked else {
            throw NativeFailure.invalid("PDF 无法打开，或需要密码")
        }
        guard (1...maxPages).contains(doc.pageCount) else { throw NativeFailure.limit }
        return doc
    }

    static func render(source: URL, output: URL, page requested: Int) throws {
        let doc = try open(source, maxPages: requested == 0 ? 100 : 5000)
        guard (0...doc.pageCount).contains(requested) else { throw NativeFailure.limit }
        let pages = requested == 0 ? 1...doc.pageCount : requested...requested
        var result = [[String: Any]]()
        for number in pages {
            let info = try autoreleasepool { () throws -> [String: Any] in
                guard let page = doc.page(at: number - 1), let ref = page.pageRef else {
                    throw NativeFailure.invalid("PDF 页面无法读取")
                }
                let bounds = ref.getBoxRect(.mediaBox)
                let rotated = page.rotation % 180 != 0
                let width = rotated ? bounds.height : bounds.width
                let height = rotated ? bounds.width : bounds.height
                guard width.isFinite, height.isFinite, width > 0, height > 0 else { throw NativeFailure.limit }
                let scale = min(2, sqrt(2_000_000 / (width * height)), 4096 / max(width, height))
                let size = CGSize(width: max(1, floor(width * scale)), height: max(1, floor(height * scale)))
                let rect = CGRect(origin: .zero, size: size)
                let transform = ref.getDrawingTransform(.mediaBox, rect: rect, rotate: 0, preserveAspectRatio: true)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let png = UIGraphicsImageRenderer(size: size, format: format).pngData { renderer in
                    UIColor.white.setFill()
                    renderer.fill(rect)
                    let g = renderer.cgContext
                    g.translateBy(x: 0, y: size.height)
                    g.scaleBy(x: 1, y: -1)
                    g.concatenate(transform)
                    g.drawPDFPage(ref)
                }
                guard png.count <= 8 << 20 else { throw NativeFailure.limit }
                let file = "page-\(number).png"
                try png.write(to: output.appendingPathComponent(file), options: .atomic)
                let text = String((page.string ?? "").prefix(100_000))
                var boxes = [[String: Any]]()
                text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { _, range, _, stop in
                    if boxes.count >= 20000 { stop = true; return }
                    let offsets = NSRange(range, in: text)
                    guard let selection = page.selection(for: offsets) else { return }
                    let box = selection.bounds(for: page).applying(transform).intersection(rect)
                    guard !box.isNull && !box.isEmpty else { return }
                    boxes.append(["start": offsets.location, "end": NSMaxRange(offsets),
                                  "x": box.minX / size.width, "y": 1 - box.maxY / size.height,
                                  "w": box.width / size.width, "h": box.height / size.height])
                }
                return ["file": file, "width": Int(size.width), "height": Int(size.height),
                        "text": text, "count": doc.pageCount, "boxes": boxes]
            }
            result.append(info)
        }
        let manifest: Any = requested == 0 ? result as Any : result[0] as Any
        let file = requested == 0 ? "pages.json" : "page.json"
        try JSONSerialization.data(withJSONObject: manifest).write(to: output.appendingPathComponent(file), options: .atomic)
    }
}
