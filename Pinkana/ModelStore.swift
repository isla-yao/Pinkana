import Foundation
import Observation

/// AI 模型的下载和安装：下载 zip，解压到 ~/Library/Application Support/Pinkana 里各自的文件夹
/// - shared：校准歌词时间、校对读音的模型（CC-BY-NC-4.0，仅限非商业使用）
/// - vocals：AI 消音的模型（Meta 的 HTDemucs，别人转换好的 Core ML 版）
@MainActor
@Observable
final class ModelStore: NSObject {
    /// 校准用的模型，放在 GitHub Releases 上（tag：model-v1）
    static let shared = ModelStore(
        downloadURL: URL(string: "https://github.com/isla-yao/Pinkana/releases/download/model-v1/PinkanaAI-model-v1.zip")!,
        approximateSize: "1.2 GB",
        folderName: "Model",
        items: [Item(suffix: "MMSAligner.mlpackage", name: "MMSAligner.mlpackage"),
                Item(suffix: "vocab.json", name: "vocab.json")]
    )
    /// 消音用的模型，放在 Hugging Face 上
    static let vocals = ModelStore(
        downloadURL: URL(string: "https://huggingface.co/slaughters85j/htdemucs-coreml/resolve/main/htdemucs.mlpackage.zip")!,
        approximateSize: "290 MB",
        folderName: "VocalModel",
        items: [Item(suffix: ".mlpackage", name: "HTDemucs.mlpackage")]
    )

    /// 压缩包里要找的文件：名字以 suffix 结尾，安装后改名叫 name
    struct Item {
        let suffix: String
        let name: String
    }

    let downloadURL: URL
    let approximateSize: String
    private let folder: URL
    private let items: [Item]

    enum State: Equatable {
        case notInstalled
        case downloading(Double)   // 0～1
        case installing
        case installed
        case failed(String)
    }

    private(set) var state: State = .notInstalled
    // 这两个不需要让界面跟着变，所以不参与 @Observable 的观察
    @ObservationIgnored private var task: URLSessionDownloadTask?
    @ObservationIgnored private var session: URLSession!

    static var modelURL: URL { shared.folder.appendingPathComponent("MMSAligner.mlpackage") }
    static var vocabURL: URL { shared.folder.appendingPathComponent("vocab.json") }
    static var vocalsModelURL: URL { vocals.folder.appendingPathComponent("HTDemucs.mlpackage") }

    private var isInstalled: Bool {
        items.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.name).path) }
    }

    private init(downloadURL: URL, approximateSize: String, folderName: String, items: [Item]) {
        self.downloadURL = downloadURL
        self.approximateSize = approximateSize
        self.items = items
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pinkana/\(folderName)", isDirectory: true)
        super.init()
        state = isInstalled ? .installed : .notInstalled
        session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    }

    // MARK: - 下载

    func download() {
        guard task == nil else { return }
        state = .downloading(0)
        task = session.downloadTask(with: downloadURL)
        task?.resume()
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = isInstalled ? .installed : .notInstalled
    }

    /// 删掉已经安装的模型（想重新下载时用）
    func remove() {
        try? FileManager.default.removeItem(at: folder)
        state = .notInstalled
    }

    /// 下载好的 zip → 解压 → 找到模型文件 → 放到 Model 文件夹
    private func install(zip: URL) async {
        state = .installing
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("pinkana-model-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            // 用系统自带的 ditto 解压（和访达双击解压一样）
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", zip.path, temp.path]
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in continuation.resume() }
                do { try process.run() } catch { continuation.resume(throwing: error) }
            }
            guard process.terminationStatus == 0 else { throw StoreError.message(tr("解压失败", "Couldn’t unzip")) }

            // 压缩包里可能多一层文件夹，找到模型所在的位置
            let found = items.compactMap { item in Self.find(item.suffix, in: temp).map { (item, $0) } }
            guard found.count == items.count else {
                throw StoreError.message(tr("压缩包里没找到模型文件", "Model files not found in the archive"))
            }

            try? fm.removeItem(at: folder)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for (item, url) in found {
                try fm.moveItem(at: url, to: folder.appendingPathComponent(item.name))
            }
            try? fm.removeItem(at: temp)
            try? fm.removeItem(at: zip)
            state = .installed
        } catch {
            try? fm.removeItem(at: temp)
            state = .failed(error.localizedDescription)
        }
    }

    private static func find(_ suffix: String, in folder: URL) -> URL? {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            // __MACOSX 和 ._ 开头的是 macOS 压缩时附带的，不是真正的文件
            if url.lastPathComponent.hasSuffix(suffix), !url.lastPathComponent.hasPrefix("._"),
               !url.pathComponents.contains("__MACOSX") { return url }
        }
        return nil
    }

    enum StoreError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            if case .message(let text) = self { return text }
            return nil
        }
    }
}

// MARK: - 下载进度

extension ModelStore: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        MainActor.assumeIsolated { self.state = .downloading(fraction) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        // 系统给的临时文件马上会被删掉，先挪到自己的地方
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("pinkana-download-\(UUID().uuidString).zip")
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let moved = (try? FileManager.default.moveItem(at: location, to: kept)) != nil
        MainActor.assumeIsolated {
            self.task = nil
            guard status == 200, moved else {
                self.state = .failed(tr("下载失败（\(status)）", "Download failed (\(status))"))
                return
            }
            Task { await self.install(zip: kept) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as NSError).code != NSURLErrorCancelled else { return }
        MainActor.assumeIsolated {
            self.task = nil
            self.state = .failed(error.localizedDescription)
        }
    }
}
