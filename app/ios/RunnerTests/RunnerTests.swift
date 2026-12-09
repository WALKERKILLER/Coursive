import PDFKit
import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
    func testWorkingCopyCanBeResavedWithItsOriginalIdentity() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = PDFDocument()
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 480, height: 640), for: .mediaBox)
        original.insert(page, at: 0)
        original.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Lecture"]
        let digest = String(repeating: "a", count: 64)
        var document = original
        for margin in [25, 50] {
            XCTAssertTrue(document.write(to: url))
            try PDFWorkingCopy.stamp(url, origin: digest, margin: margin)
            document = try XCTUnwrap(PDFDocument(url: url))
            XCTAssertEqual(document.pageCount, 1)
            XCTAssertEqual(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "Lecture")
            XCTAssertEqual(PDFWorkingCopy.value(document, key: "CoursiveSourceSHA256"), digest)
            XCTAssertEqual(PDFWorkingCopy.value(document, key: "CoursiveRightMargin"), String(margin))
        }
    }
}
