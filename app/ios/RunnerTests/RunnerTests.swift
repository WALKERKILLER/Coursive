import PDFKit
import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
    func testPrivateDataIsExcludedOnCreationAndReopen() throws {
        var root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try NativeFiles.preparePrivateData(root)
        XCTAssertEqual(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let fixture = root.appendingPathComponent("fixture")
        try Data([1]).write(to: fixture)
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try root.setResourceValues(values)
        try NativeFiles.preparePrivateData(root)
        root.removeAllCachedResourceValues()
        XCTAssertEqual(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try Data(contentsOf: fixture), Data([1]))
    }

    func testNativePathsStayUnderTheirAnchors() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let library = root.appendingPathComponent("Coursive")
        let cache = library.appendingPathComponent(".cache")
        let sibling = root.appendingPathComponent("Coursive-old")
        for dir in [cache, sibling] { try files.createDirectory(at: dir, withIntermediateDirectories: true) }
        let input = library.appendingPathComponent("notes.pdf")
        XCTAssertEqual(try NativeFiles.checked(input.path, under: [library]).path, input.path)
        let output = cache.appendingPathComponent("frame.png")
        XCTAssertEqual(try NativeFiles.checked(output.path, under: [cache]).path, output.path)
        XCTAssertThrowsError(try NativeFiles.checked(input.path, under: [cache]))
        XCTAssertThrowsError(try NativeFiles.checked(sibling.appendingPathComponent("notes.pdf").path, under: [library]))
        try files.createSymbolicLink(at: output, withDestinationURL: input)
        XCTAssertThrowsError(try NativeFiles.checked(output.path, under: [cache]))
        try files.removeItem(at: cache)
        try files.createSymbolicLink(at: cache, withDestinationURL: sibling)
        XCTAssertThrowsError(try NativeFiles.checked(output.path, under: [cache]))
    }

    func testStaleBookmarkRenewsTheSameHandle() throws {
        let id = UUID()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id.uuidString))
        defer { defaults.removePersistentDomain(forName: id.uuidString) }
        let key = "coursive.sync." + id.uuidString
        defaults.set(Data([1]), forKey: key)
        try SyncFolders.renew(stale: false, id: id, defaults: defaults) { XCTFail("fresh bookmark was rewritten"); return Data() }
        XCTAssertEqual(defaults.data(forKey: key), Data([1]))
        try SyncFolders.renew(stale: true, id: id, defaults: defaults) { Data([2]) }
        XCTAssertEqual(defaults.data(forKey: key), Data([2]))
    }

    func testNativeMediaReceivesCancellation() throws {
        let interrupted = expectation(description: "AVFoundation cancellation callback")
        let lock = NSLock()
        var stopped = false
        let operation = MediaCancellation { lock.withLock { stopped } }
        let watcher = try operation.watch { interrupted.fulfill() }
        defer { watcher.cancel() }
        lock.withLock { stopped = true }
        wait(for: [interrupted], timeout: 2)
        XCTAssertThrowsError(try operation.check())
    }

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
