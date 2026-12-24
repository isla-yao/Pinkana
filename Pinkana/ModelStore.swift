import Foundation
import Observation

/// AI 模型的下载和安装：从 GitHub Releases 下载，解压到 ~/Library/Application Support/Pinkana/Model
/// 模型授权：CC-BY-NC-4.0（仅限非商业使用）
@MainActor
@Observable
final class ModelStore: NSObject {
    static let shared = ModelStore()

    /// 模型压缩包放在 GitHub Releases 上（tag：model-v1）
    static let downloadURL = URL(string: "https://github.com/isla-yao/Pinkana/releases/download/model-v1/PinkanaAI-model-v1.zip")!
    static let approximateSize = "1.2 GB"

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

    /// 安装好的模型放在这里
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Pinkana/Model", isDirectory: true)
    }
    static var modelURL: URL { folder.appendingPathComponent("MMSAligner.mlpackage") }
    static var vocabURL: URL { folder.appendingPathComponent("vocab.json") }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: modelURL.path) && FileManager.default.fileExists(atPath: vocabURL.path)
    }

    override init() {
        super.init()
        state = Self.isInstalled ? .installed : .notInstalled
        session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    }

    // MARK: - 下载

    func download() {
        guard task == nil else { return }
        state = .downloading(0)
        task = session.downloadTask(with: Self.downloadURL)
        task?.resume()
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = Self.isInstalled ? .installed : .notInstalled
    }

    /// 删掉已经安装的模型（想重新下载时用）
    func remove() {
        try? FileManager.default.removeItem(at: Self.folder)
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
            try process.run()
            await withCheckedContinuation { continuation in
                process.terminationHandler = { _ in continuation.resume() }
            }
            guard process.terminationStatus == 0 else { throw StoreError.message(tr("解压失败", "Couldn’t unzip")) }

            // 压缩包里可能多一层文件夹，找到模型所在的位置
            guard let package = Self.find("MMSAligner.mlpackage", in: temp),
                  let vocab = Self.find("vocab.json", in: temp)
            else { throw StoreError.message(tr("压缩包里没找到模型文件", "Model files not found in the archive")) }

            try? fm.removeItem(at: Self.folder)
            try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try fm.moveItem(at: package, to: Self.modelURL)
            try fm.moveItem(at: vocab, to: Self.vocabURL)
            try? fm.removeItem(at: temp)
            try? fm.removeItem(at: zip)
            state = .installed
        } catch {
            try? fm.removeItem(at: temp)
            state = .failed(error.localizedDescription)
        }
    }

    private static func find(_ name: String, in folder: URL) -> URL? {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if url.lastPathComponent == name { return url }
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
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("PinkanaAI-model.zip")
        try? FileManager.default.removeItem(at: kept)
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
