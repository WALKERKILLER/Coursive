import AVFoundation
import Flutter
import UIKit
import UniformTypeIdentifiers

enum NativeFiles {
    static func preparePrivateData(_ directory: URL) throws {
        var directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }

    static func checked(_ path: String, under roots: [URL]) throws -> URL {
        let files = FileManager.default
        guard path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
            throw NativeFailure.invalid("原生服务路径无效")
        }
        let url = URL(fileURLWithPath: path)
        // Resolve the parent separately because an output file may not exist yet.
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let file = parent.appendingPathComponent(url.lastPathComponent)
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue,
              (try? files.destinationOfSymbolicLink(atPath: file.path)) == nil,
              roots.contains(where: { file.path.hasPrefix($0.path + "/") }) else {
            throw NativeFailure.invalid("原生服务路径超出允许目录")
        }
        return file
    }
}

private func nativeService(_ text: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    return autoreleasepool {
        var response = [String: Any]()
        do {
            guard let text, let args = try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any],
                  let op = args["op"] as? String, let source = args["source"] as? String else {
                throw NativeFailure.invalid("原生服务请求无效")
            }
            let files = FileManager.default
            // Canonicalize the system-owned anchors only. A symlink replacing
            // Coursive or .cache must never redefine the authorized subtree.
            let documents = try files.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            let library = documents.resolvingSymlinksInPath().standardizedFileURL.appendingPathComponent("Coursive")
            let temp = files.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
            let readRoots = [library, temp]
            let writeRoots = [library.appendingPathComponent(".cache"), temp]
            let cancel = (args["id"] as? String).map { id in
                MediaCancellation { id.withCString { CoursiveOperationCancelled(UnsafeMutablePointer(mutating: $0)) != 0 } }
            }
            switch op {
            case "acquireFolder": response = try SyncFolders.shared.acquire(source)
            case "releaseFolder": SyncFolders.shared.release(source)
            case "duration":
                response["seconds"] = try MediaService.duration(AVURLAsset(url: try NativeFiles.checked(source, under: readRoots)), requireVideo: args["video"] as? Bool ?? false, cancel: cancel)
            default:
                guard let output = args["output"] as? String else { throw NativeFailure.invalid("缺少输出路径") }
                let input = try NativeFiles.checked(source, under: readRoots)
                let dest = try NativeFiles.checked(output, under: writeRoots)
                let start = args["start"] as? Double ?? 0
                switch op {
                case "studyPDF": try StudyPDF.render(source: input, output: dest, page: args["page"] as? Int ?? 0)
                case "audio": try MediaService.audio(AVURLAsset(url: input), start: start, end: args["end"] as? Double ?? 0, to: dest, cancel: cancel)
                case "frame": try MediaService.frame(AVURLAsset(url: input), at: start, to: dest, cancel: cancel)
                default: throw NativeFailure.invalid("未知的原生服务")
                }
            }
        } catch NativeFailure.limit {
            response = ["limit": true]
        } catch {
            response = ["error": error.localizedDescription]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: response) else { return nil }
        return strdup(String(decoding: data, as: UTF8.self))
    }
}

final class EmbeddedDaemon: NSObject, UIDocumentPickerDelegate {
    private let worker = DispatchQueue(label: "coursive.lifecycle")
    private let channel: FlutterMethodChannel
    private let notes = IosPdfNotes()
    private let assistant = WebAssistant()
    private var pickResult: FlutterResult?
    private var connection: [String: Any]?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var flushGeneration = 0

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "coursive/ios", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler(handle)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(foreground), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    private func start(reply: @escaping FlutterResult) {
        worker.async {
            do {
                let files = FileManager.default
                let library = try files.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Coursive")
                let data = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("coursive")
                try NativeFiles.preparePrivateData(data)
                guard let assets = Bundle.main.url(forResource: "CoursiveHost", withExtension: nil) else { throw NativeFailure.invalid("缺少助手资源") }
                let a = strdup(assets.path)
                defer { free(a) }
                let l = strdup(library.path), d = strdup(data.path)
                defer { free(l); free(d) }
                guard let raw = CoursiveStart(l, d, a, nativeService) else { throw NativeFailure.invalid("Daemon 启动失败") }
                defer { free(raw) }
                guard let info = try JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8)) as? [String: Any],
                      info["port"] is Int, info["token"] is String else {
                    throw NativeFailure.invalid("无法打开本机课程库")
                }
                guard let config = CoursiveWebConfig() else { throw NativeFailure.invalid("助手启动信息不可用") }
                defer { free(config) }
                let webData = Data(String(cString: config).utf8)
                DispatchQueue.main.async {
                    self.connection = info
                    self.assistant.start(webData)
                    reply(info)
                }
            } catch {
                DispatchQueue.main.async { reply(FlutterError(code: "daemon", message: error.localizedDescription, details: nil)) }
            }
        }
    }

    private var presenter: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var current = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        while let next = current?.presentedViewController { current = next }
        return current
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "start": start(reply: result)
        case "stop":
            connection = nil
            assistant.stop()
            worker.async {
                let stopped = CoursiveStop() != 0
                DispatchQueue.main.async {
                    if stopped { result(nil) }
                    else { result(FlutterError(code: "daemon_stopping", message: "后台任务仍在退出，请稍后重试", details: nil)) }
                }
            }
        case "pickSyncFolder":
            guard pickResult == nil, let controller = presenter else {
                result(FlutterError(code: "picker", message: "目录选择器正在使用", details: nil)); return
            }
            pickResult = result
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            picker.delegate = self
            controller.present(picker, animated: true)
        case "share":
            guard let path = call.arguments as? String, let controller = presenter else { result(false); return }
            let sheet = UIActivityViewController(activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = controller.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 1, height: 1)
            sheet.completionWithItemsHandler = { _, completed, _, _ in result(completed) }
            controller.present(sheet, animated: true)
        case "pdfNotes", "cancelPDFNotes": notes.handle(call, result: result)
        default: result(FlutterMethodNotImplemented)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { pickResult?(nil); pickResult = nil }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        defer { pickResult = nil }
        do {
            guard let folder = urls.first else { pickResult?(nil); return }
            pickResult?(["local_folder": try SyncFolders.shared.remember(folder)])
        } catch { pickResult?(FlutterError(code: "folder", message: error.localizedDescription, details: nil)) }
    }

    private func request(_ path: String, method: String, completion: @escaping ([String: Any]?) -> Void) {
        guard let info = connection, let port = info["port"] as? Int, let token = info["token"] as? String,
              let url = URL(string: "http://127.0.0.1:\(port)/api/\(path)") else { completion(nil); return }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: req) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let body = ok ? data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } : nil
            DispatchQueue.main.async { completion(body) }
        }.resume()
    }

    @objc private func foreground() {
        finishBackground()
        guard connection != nil else { return }
        start { info in
            if let value = info as? [String: Any] {
                self.channel.invokeMethod("connected", arguments: value)
                self.request("sync/resume", method: "POST") { _ in }
            }
        }
    }

    @objc private func background() {
        guard connection != nil, backgroundTask == .invalid else { return }
        let generation = flushGeneration
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Coursive sync") { self.finishBackground() }
        request("sync/flush", method: "POST") { status in
            guard status?["auto"] as? Bool == true else { self.finishBackground(); return }
            self.waitForTransfer(generation)
        }
    }

    private func waitForTransfer(_ generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard generation == self.flushGeneration, self.backgroundTask != .invalid else { return }
            self.request("sync", method: "GET") { status in
                guard generation == self.flushGeneration else { return }
                if status?["running"] as? Bool == true { self.waitForTransfer(generation) }
                else { self.finishBackground() }
            }
        }
    }

    private func finishBackground() {
        flushGeneration += 1
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}
