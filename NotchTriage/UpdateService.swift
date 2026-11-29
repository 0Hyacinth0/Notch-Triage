import CryptoKit
import Darwin
import Foundation

actor UpdateService {
    private static let stableReleaseURL = URL(
        string: "https://api.github.com/repos/0Hyacinth0/Notch-Triage/releases/latest"
    )!
    private static let betaReleasesURL = URL(
        string: "https://api.github.com/repos/0Hyacinth0/Notch-Triage/releases?per_page=100"
    )!
    private static let expectedBundleIdentifier = "com.hyacinth.notchtriage"

    func latestRelease(channel: AppUpdateChannel) async throws -> AppRelease {
        var request = URLRequest(url: channel == .stable ? Self.stableReleaseURL : Self.betaReleasesURL)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("NotchTriage-Updater", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse,
              response.statusCode == 200 else {
            throw UpdateServiceError.invalidReleaseResponse
        }

        let payload: ReleasePayload
        if channel == .stable {
            payload = try JSONDecoder().decode(ReleasePayload.self, from: data)
        } else {
            let releases = try JSONDecoder().decode([ReleasePayload].self, from: data)
            guard let prerelease = releases.first(where: { $0.isPrerelease && !$0.isDraft }) else {
                throw UpdateServiceError.noBetaRelease
            }
            payload = prerelease
        }
        guard let asset = payload.assets.first(where: { asset in
            asset.name.localizedCaseInsensitiveContains("macOS-universal")
                && asset.name.lowercased().hasSuffix(".dmg")
        }) ?? payload.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) else {
            throw UpdateServiceError.missingInstaller
        }

        guard asset.downloadURL.host?.lowercased() == "github.com",
              asset.downloadURL.path.contains(
                "/0Hyacinth0/Notch-Triage/releases/download/"
              ) else {
            throw UpdateServiceError.untrustedDownloadLocation
        }

        return AppRelease(
            tagName: payload.tagName,
            version: Self.normalizedVersion(payload.tagName),
            title: payload.name ?? payload.tagName,
            notes: payload.body ?? "",
            releaseURL: payload.htmlURL,
            downloadURL: asset.downloadURL,
            assetName: asset.name,
            assetSize: asset.size,
            digest: asset.digest
        )
    }

    func prepareUpdate(
        _ release: AppRelease,
        replacing currentAppURL: URL,
        onDownloadProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) async throws -> PreparedAppUpdate {
        guard let expectedDigest = release.digest?.lowercased(),
              expectedDigest.hasPrefix("sha256:"),
              expectedDigest.count == "sha256:".count + 64,
              expectedDigest.dropFirst("sha256:".count)
                .allSatisfy(\.isHexDigit) else {
            throw UpdateServiceError.missingDigest
        }

        var request = URLRequest(url: release.downloadURL)
        request.timeoutInterval = 120
        request.setValue("NotchTriage-Updater", forHTTPHeaderField: "User-Agent")

        let downloader = ProgressiveUpdateDownloader(
            request: request,
            fallbackTotalBytes: Int64(release.assetSize),
            onProgress: onDownloadProgress
        )
        let (downloadedURL, response) = try await downloader.download()
        defer {
            try? FileManager.default.removeItem(at: downloadedURL)
        }
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
            throw UpdateServiceError.downloadFailed
        }

        let attributes = try FileManager.default.attributesOfItem(
            atPath: downloadedURL.path
        )
        if let fileSize = attributes[.size] as? NSNumber,
           release.assetSize > 0,
           fileSize.intValue != release.assetSize {
            throw UpdateServiceError.downloadSizeMismatch
        }

        if let fileSize = attributes[.size] as? NSNumber {
            let actualBytes = fileSize.int64Value
            onDownloadProgress(
                AppUpdateDownloadProgress(
                    receivedBytes: actualBytes,
                    totalBytes: release.assetSize > 0
                        ? Int64(release.assetSize)
                        : actualBytes
                )
            )
        }

        let data = try Data(contentsOf: downloadedURL, options: .mappedIfSafe)
        let actualDigest = SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
        guard actualDigest == String(expectedDigest.dropFirst("sha256:".count)) else {
            throw UpdateServiceError.downloadDigestMismatch
        }

        let mountURL = try mountDiskImage(at: downloadedURL)
        defer {
            try? detachDiskImage(at: mountURL)
        }

        let appURL = try installerApp(in: mountURL)
        try validate(
            appAt: appURL,
            expectedVersion: release.version,
            currentAppURL: currentAppURL
        )

        let replacementDirectory = try FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: currentAppURL,
            create: true
        )
        let stagedAppURL = replacementDirectory.appendingPathComponent(
            "NotchTriage.app",
            isDirectory: true
        )
        do {
            try FileManager.default.copyItem(at: appURL, to: stagedAppURL)
            try validate(
                appAt: stagedAppURL,
                expectedVersion: release.version,
                currentAppURL: currentAppURL
            )
        } catch {
            try? FileManager.default.removeItem(at: replacementDirectory)
            throw error
        }

        return PreparedAppUpdate(
            appURL: stagedAppURL,
            replacementDirectory: replacementDirectory
        )
    }

    private func mountDiskImage(at url: URL) throws -> URL {
        let result = try runProcess(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-readonly", "-plist", url.path]
        )
        guard result.status == 0 else {
            throw UpdateServiceError.mountFailed(result.errorText)
        }

        let propertyList = try PropertyListSerialization.propertyList(
            from: result.output,
            options: [],
            format: nil
        )
        guard let dictionary = propertyList as? [String: Any],
              let entities = dictionary["system-entities"] as? [[String: Any]],
              let mountPoint = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw UpdateServiceError.mountFailed("系统没有返回挂载路径")
        }
        return URL(fileURLWithPath: mountPoint, isDirectory: true)
    }

    private func detachDiskImage(at url: URL) throws {
        _ = try runProcess(
            executable: "/usr/bin/hdiutil",
            arguments: ["detach", url.path]
        )
    }

    private func installerApp(in mountURL: URL) throws -> URL {
        let contents = try FileManager.default.contentsOfDirectory(
            at: mountURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        guard let appURL = contents.first(where: { url in
            url.pathExtension.lowercased() == "app"
                && Bundle(url: url)?.bundleIdentifier == Self.expectedBundleIdentifier
        }) else {
            throw UpdateServiceError.invalidInstaller
        }
        return appURL
    }

    private func validate(
        appAt appURL: URL,
        expectedVersion: String,
        currentAppURL: URL
    ) throws {
        guard let bundle = Bundle(url: appURL),
              bundle.bundleIdentifier == Self.expectedBundleIdentifier else {
            throw UpdateServiceError.invalidBundleIdentifier
        }
        let installedVersion = bundle.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? ""
        guard Self.normalizedVersion(installedVersion)
                == Self.normalizedVersion(expectedVersion) else {
            throw UpdateServiceError.versionMismatch
        }

        let verification = try runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appURL.path]
        )
        guard verification.status == 0 else {
            throw UpdateServiceError.invalidSignature(verification.errorText)
        }

        let currentTeam = try teamIdentifier(for: currentAppURL)
        let updateTeam = try teamIdentifier(for: appURL)
        guard !currentTeam.isEmpty, currentTeam == updateTeam else {
            throw UpdateServiceError.signingTeamMismatch
        }
    }

    private func teamIdentifier(for appURL: URL) throws -> String {
        let result = try runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["-d", "--verbose=4", appURL.path]
        )
        guard result.status == 0 else {
            throw UpdateServiceError.invalidSignature(result.errorText)
        }

        let lines = result.errorText.split(separator: "\n")
        guard let line = lines.first(where: { $0.hasPrefix("TeamIdentifier=") }) else {
            throw UpdateServiceError.missingSigningTeam
        }
        let identifier = String(line.dropFirst("TeamIdentifier=".count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty,
              identifier.caseInsensitiveCompare("not set") != .orderedSame else {
            throw UpdateServiceError.missingSigningTeam
        }
        return identifier
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 120
    ) throws -> ProcessResult {
        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let termination = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        process.terminationHandler = { _ in
            termination.signal()
        }

        try process.run()

        let timeoutInterval = DispatchTimeInterval.microseconds(
            Int(max(1, timeout) * 1_000_000)
        )
        guard termination.wait(timeout: .now() + timeoutInterval) == .timedOut else {
            return ProcessResult(
                status: process.terminationStatus,
                output: outputPipe.fileHandleForReading.readDataToEndOfFile(),
                error: errorPipe.fileHandleForReading.readDataToEndOfFile()
            )
        }

        process.terminate()
        if termination.wait(timeout: .now() + .seconds(2)) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            _ = termination.wait(timeout: .now() + .seconds(1))
        }
        throw UpdateServiceError.processTimedOut(executable)
    }

    private static func normalizedVersion(_ version: String) -> String {
        version.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
    }
}

private final class ProgressiveUpdateDownloader: NSObject,
    URLSessionDownloadDelegate,
    @unchecked Sendable {
    private let request: URLRequest
    private let fallbackTotalBytes: Int64
    private let onProgress: @Sendable (AppUpdateDownloadProgress) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var downloadedURL: URL?
    private var response: URLResponse?
    private var isFinished = false
    private var isCancelled = false

    init(
        request: URLRequest,
        fallbackTotalBytes: Int64,
        onProgress: @escaping @Sendable (AppUpdateDownloadProgress) -> Void
    ) {
        self.request = request
        self.fallbackTotalBytes = fallbackTotalBytes
        self.onProgress = onProgress
    }

    func download() async throws -> (URL, URLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }

                self.continuation = continuation
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 120
                configuration.timeoutIntervalForResource = 300
                let delegateQueue = OperationQueue()
                delegateQueue.maxConcurrentOperationCount = 1
                delegateQueue.qualityOfService = .userInitiated
                let session = URLSession(
                    configuration: configuration,
                    delegate: self,
                    delegateQueue: delegateQueue
                )
                let task = session.downloadTask(with: request)
                self.session = session
                self.task = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            cancel()
        }
    }

    private func cancel() {
        lock.lock()
        isCancelled = true
        let task = task
        lock.unlock()
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let expectedBytes = totalBytesExpectedToWrite > 0
            ? totalBytesExpectedToWrite
            : fallbackTotalBytes
        onProgress(
            AppUpdateDownloadProgress(
                receivedBytes: totalBytesWritten,
                totalBytes: expectedBytes
            )
        )
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let ownedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotchTriage-\(UUID().uuidString)")
            .appendingPathExtension("dmg")

        do {
            try FileManager.default.moveItem(at: location, to: ownedURL)
            lock.lock()
            downloadedURL = ownedURL
            response = downloadTask.response
            lock.unlock()
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error {
            if (error as NSError).code == NSURLErrorCancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(error))
            }
            return
        }

        lock.lock()
        let downloadedURL = downloadedURL
        let response = response
        lock.unlock()

        guard let downloadedURL, let response else {
            finish(.failure(UpdateServiceError.downloadFailed))
            return
        }
        finish(.success((downloadedURL, response)))
    }

    private func finish(_ result: Result<(URL, URLResponse), Error>) {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        isFinished = true
        let continuation = continuation
        self.continuation = nil
        let session = session
        self.session = nil
        let downloadedURL = downloadedURL
        task = nil
        lock.unlock()

        if case .failure = result, let downloadedURL {
            try? FileManager.default.removeItem(at: downloadedURL)
        }
        session?.finishTasksAndInvalidate()
        continuation?.resume(with: result)
    }
}

private struct ReleasePayload: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let assets: [ReleaseAssetPayload]
    let isPrerelease: Bool
    let isDraft: Bool

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case assets
        case isPrerelease = "prerelease"
        case isDraft = "draft"
    }
}

private struct ReleaseAssetPayload: Decodable {
    let name: String
    let size: Int
    let digest: String?
    let downloadURL: URL

    private enum CodingKeys: String, CodingKey {
        case name
        case size
        case digest
        case downloadURL = "browser_download_url"
    }
}

private struct ProcessResult {
    let status: Int32
    let output: Data
    let error: Data

    var errorText: String {
        String(data: error, encoding: .utf8) ?? "未知进程错误"
    }
}

enum UpdateServiceError: LocalizedError {
    case noBetaRelease
    case invalidReleaseResponse
    case missingInstaller
    case untrustedDownloadLocation
    case downloadFailed
    case missingDigest
    case downloadSizeMismatch
    case downloadDigestMismatch
    case processTimedOut(String)
    case mountFailed(String)
    case invalidInstaller
    case invalidBundleIdentifier
    case versionMismatch
    case invalidSignature(String)
    case missingSigningTeam
    case signingTeamMismatch
    case rollbackFailed(String, String)

    var errorDescription: String? {
        switch self {
        case .noBetaRelease:
            return "GitHub 上暂时没有可用的测试版 Pre-release"
        case .invalidReleaseResponse:
            return "无法读取 GitHub 最新版本"
        case .missingInstaller:
            return "最新 Release 中没有 macOS DMG 安装包"
        case .untrustedDownloadLocation:
            return "安装包下载地址不属于 Notch Triage 官方仓库"
        case .downloadFailed:
            return "安装包下载失败"
        case .missingDigest:
            return "Release 没有可验证的 SHA-256 摘要，已停止安装"
        case .downloadSizeMismatch:
            return "安装包大小与 GitHub 记录不一致"
        case .downloadDigestMismatch:
            return "安装包 SHA-256 校验失败"
        case .processTimedOut(let executable):
            return "系统验证进程超时：\(executable)"
        case .mountFailed(let detail):
            return "无法打开安装包：\(detail)"
        case .invalidInstaller:
            return "DMG 中没有有效的 NotchTriage.app"
        case .invalidBundleIdentifier:
            return "更新包的 Bundle ID 不匹配"
        case .versionMismatch:
            return "更新包版本与 Release 标签不匹配"
        case .invalidSignature(let detail):
            return "更新包签名无效：\(detail)"
        case .missingSigningTeam:
            return "当前 App 没有稳定开发者签名，不能自动替换"
        case .rollbackFailed(let backupPath, let detail):
            return "无法恢复旧版本（\(detail)）。旧版备份保存在 \(backupPath)"
        case .signingTeamMismatch:
            return "更新包与当前 App 的开发者签名不一致"
        }
    }
}
