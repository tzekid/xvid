import Foundation
import AVFoundation
import ImageIO
import Photos

struct TransferRecord: Codable, Identifiable, Sendable {
    enum State: String, Codable { case downloading, validating, saving, saved, failed, cancelled, exportReady }
    let id: UUID
    let source: String
    let provider: String
    var item: MediaItem
    let session: String
    let created: Date
    var state: State = .downloading
    var progress: Double = 0
    var taskID: Int?
    var refreshAttempt = 0
    var file: String?
    var message: String?
}

/// Each manifest update is coordinated across the app and extension processes.
final class TransferStore: @unchecked Sendable {
    let root: URL
    let records: URL
    let files: URL
    static var groupID: String { Bundle.main.object(forInfoDictionaryKey: "XvidAppGroupIdentifier") as? String ?? "group.ru.plosca.xvid" }
    init(root: URL? = nil) throws {
        guard let directory = root ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.groupID) else { throw XvidError.message("The shared app storage is unavailable. Open Xvid once to finish setup.") }
        self.root = directory
        records = directory.appendingPathComponent("Transfers", isDirectory: true)
        files = directory.appendingPathComponent("Media", isDirectory: true)
        for path in [records,files] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: path.path)
            var excluded = path; var values = URLResourceValues(); values.isExcludedFromBackup = true; try excluded.setResourceValues(values)
        }
    }
    func all() -> [TransferRecord] {
        ((try? FileManager.default.contentsOfDirectory(at: records, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(TransferRecord.self, from: Data(contentsOf: $0)) }.sorted { $0.created > $1.created }
    }
    func get(_ id: UUID) -> TransferRecord? { try? JSONDecoder().decode(TransferRecord.self, from: Data(contentsOf: path(id))) }
    private func path(_ id: UUID) -> URL { records.appendingPathComponent(id.uuidString).appendingPathExtension("json") }
    @discardableResult func update(_ id: UUID, _ change: (inout TransferRecord) -> Void) throws -> TransferRecord? {
        var result: TransferRecord?
        try coordinated(path(id)) { url in
            guard var record = try? JSONDecoder().decode(TransferRecord.self, from: Data(contentsOf: url)) else { return }
            change(&record)
            try JSONEncoder().encode(record).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            result = record
        }
        return result
    }
    func put(_ record: TransferRecord) throws { try coordinated(path(record.id)) { try JSONEncoder().encode(record).write(to: $0, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } }
    private func coordinated(_ url: URL, _ operation: (URL) throws -> Void) throws {
        var coordinationError: NSError?; var operationError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in do { try operation(target) } catch { operationError = error } }
        if let error = operationError ?? coordinationError { throw error }
    }
    func fileURL(_ record: TransferRecord) -> URL? {
        guard let file = record.file, file == URL(fileURLWithPath: file).lastPathComponent else { return nil }
        return files.appendingPathComponent(file)
    }
    func cleanCompleted() {
        let cutoff = Date().addingTimeInterval(-7*24*60*60)
        for record in all() where record.created < cutoff && [.saved,.cancelled].contains(record.state) {
            if let file = fileURL(record) { try? FileManager.default.removeItem(at:file) }
            try? FileManager.default.removeItem(at: path(record.id))
        }
    }
}

struct MediaSaver {
    static func validate(_ url: URL, item: MediaItem) async throws {
        let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard size > 0 && Int64(size) <= 4*1024*1024*1024 else { throw XvidError.message("The downloaded file is empty or too large.") }
        if item.kind == "video" {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else { throw XvidError.message("The original file has no readable video.") }
            let dimensions = try await track.load(.naturalSize)
            guard dimensions.width > 0 && dimensions.height > 0 && dimensions.width <= 16384 && dimensions.height <= 16384 else { throw XvidError.message("The original video is invalid.") }
            if let width = item.width, let height = item.height {
                guard Int(abs(dimensions.width)) == width && Int(abs(dimensions.height)) == height else { throw XvidError.message("The downloaded rendition does not match the selected resolution.") }
            }
            let duration = try await asset.load(.duration)
            guard duration.seconds.isFinite && duration.seconds > 0 else { throw XvidError.message("The video duration is invalid.") }
        } else {
            guard let image = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(image) > 0,
                  CGImageSourceCopyPropertiesAtIndex(image, 0, nil) != nil else { throw XvidError.message("The original image is invalid.") }
        }
    }
    static func authorized() -> Bool { PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized }
    static func permission() async -> Bool { await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized }
    static func save(_ file: URL, item: MediaItem) async throws {
        guard authorized() else { throw XvidError.message("Allow Photos access in Xvid, or export the original file.") }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            request.addResource(with: item.kind == "video" ? .video : .photo, fileURL: file, options: options)
        }
    }
}

final class NativeTransfers: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var values: [String: NativeTransfers] = [:]
    }
    private static let registry = Registry()
    static func shared(identifier: String) throws -> NativeTransfers {
        try registry.lock.withLock {
            if let current = registry.values[identifier] { return current }
            let current = NativeTransfers(store: try TransferStore(), identifier: identifier)
            registry.values[identifier] = current
            return current
        }
    }
    static let appSession = "ru.plosca.xvid.download.app"
    static let shareSession = "ru.plosca.xvid.download.share"
    let store: TransferStore
    let identifier: String
    private let resolver: NativeResolver
    private var session: URLSession!
    private let lock = NSLock()
    private var processing = 0
    private var eventsFinished = false
    private var completion: (@Sendable () -> Void)?
    private var progressTimes: [Int: Date] = [:]
    init(store: TransferStore, identifier: String, configuration: URLSessionConfiguration? = nil, resolver: NativeResolver = NativeResolver()) {
        self.store = store; self.identifier = identifier; self.resolver = resolver
        super.init()
        let config = configuration ?? URLSessionConfiguration.background(withIdentifier: identifier)
        if configuration == nil { config.sharedContainerIdentifier = TransferStore.groupID; config.sessionSendsLaunchEvents = true }
        config.isDiscretionary = false
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        config.timeoutIntervalForResource = 4*60*60
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let recoverable = store.all().filter { $0.session == identifier }
        session.getAllTasks { tasks in
            let ids = Set(tasks.compactMap(\.taskDescription))
            for record in recoverable {
                if record.state == .downloading && !ids.contains(record.id.uuidString) {
                    _ = try? store.update(record.id) { if $0.state == .downloading { $0.state = .failed; $0.message = "The download was interrupted. Try again." } }
                }
                if record.state == .validating, let file = store.fileURL(record) { self.finishFile(record, at:file) }
            }
            for task in tasks {
                guard let text = task.taskDescription, let id = UUID(uuidString:text), let record = store.get(id), record.state != .cancelled else { task.cancel(); continue }
                if task.state == .suspended { task.resume() }
            }
        }
    }
    func start(source: String, plan: ResolvedPlan, item: MediaItem) throws -> UUID {
        guard let raw = item.url, let url = URL(string: raw), NativeResolver.mediaAllowed(url, provider: plan.provider, kind: item.kind) else { throw XvidError.message("This media source is not allowed.") }
        var record = TransferRecord(id: UUID(), source: source, provider: plan.provider, item: item, session: identifier, created: Date())
        let task = session.downloadTask(with: url)
        task.taskDescription = record.id.uuidString
        record.taskID = task.taskIdentifier
        do { try store.put(record) } catch { task.cancel(); throw error }
        task.resume()
        return record.id
    }
    func cancel(_ id: UUID) {
        let updated = try? store.update(id) { record in if ![.saved,.saving].contains(record.state) { record.state = .cancelled; record.message = nil; record.item.url = nil } }
        if let updated, updated.state == .cancelled, let file = store.fileURL(updated) { try? FileManager.default.removeItem(at:file) }
        session.getAllTasks { tasks in tasks.filter { $0.taskDescription == id.uuidString }.forEach { $0.cancel() } }
    }
    func handleEvents(completion: @escaping @Sendable () -> Void) { lock.lock(); self.completion = completion; lock.unlock(); finishIfReady() }
    private func record(_ task: URLSessionTask) -> TransferRecord? {
        guard let description = task.taskDescription, let id = UUID(uuidString: description) else { return nil }
        guard let record = store.get(id), record.taskID == task.taskIdentifier, record.session == identifier else { return nil }
        return record
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let record = record(downloadTask) else { downloadTask.cancel(); return }
        if record.state == .cancelled || totalBytesWritten > 4*1024*1024*1024 || totalBytesExpectedToWrite > 4*1024*1024*1024 { downloadTask.cancel(); return }
        let now = Date()
        if now.timeIntervalSince(progressTimes[downloadTask.taskIdentifier] ?? .distantPast) < 0.4 { return }
        progressTimes[downloadTask.taskIdentifier] = now
        _ = try? store.update(record.id) { if $0.state == .downloading { $0.progress = totalBytesExpectedToWrite > 0 ? min(1,Double(totalBytesWritten)/Double(totalBytesExpectedToWrite)) : 0 } }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let record = record(downloadTask), record.state == .downloading else { return }
        if let response = downloadTask.response as? HTTPURLResponse, [403,404,410].contains(response.statusCode), record.refreshAttempt == 0 {
            refreshExpired(record)
            return
        }
        guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
              let final = response.url, NativeResolver.mediaAllowed(final, provider: record.provider, kind: record.item.kind) else {
            _ = try? store.update(record.id) { if $0.state == .downloading { $0.state = .failed; $0.message = "The original is unavailable or expired. Try the post again." } }; return
        }
        let ext = record.item.kind == "video" ? "mp4" : ((response.mimeType == "image/png") ? "png" : (response.mimeType == "image/webp" ? "webp" : "jpg"))
        let name = record.id.uuidString + "." + ext
        let target = store.files.appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: location, to: target)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: target.path)
            guard let updated = try store.update(record.id, { if $0.state == .downloading { $0.state = .validating; $0.file = name; $0.progress = 1 } }), updated.state == .validating else { try? FileManager.default.removeItem(at: target); return }
        } catch {
            try? FileManager.default.removeItem(at: target)
            _ = try? store.update(record.id) { if $0.state == .downloading { $0.state = .failed; $0.message = "The file could not be stored on this device." } }
            return
        }
        finishFile(record, at: target)
    }
    private func finishFile(_ record: TransferRecord, at target: URL) {
        lock.lock(); processing += 1; lock.unlock()
        Task {
            defer { self.lock.withLock { self.processing -= 1 }; self.finishIfReady() }
            var imported = false
            var validated = false
            do {
                try await MediaSaver.validate(target, item: record.item)
                validated = true
                guard MediaSaver.authorized() else {
                    try self.store.update(record.id) { if $0.state != .cancelled { $0.state = .exportReady; $0.message = "Allow Photos access or export the original." } }; return
                }
                var claimed = false
                try self.store.update(record.id) { if $0.state == .validating { $0.state = .saving; claimed = true } }
                guard claimed else { return }
                try await MediaSaver.save(target, item: record.item)
                imported = true
                try self.store.update(record.id) { $0.state = .saved; $0.file = nil; $0.message = nil; $0.item.url = nil }
            } catch {
                _ = try? self.store.update(record.id) {
                    if !imported && ($0.state == .saving || $0.state == .validating) {
                        $0.state = validated ? .exportReady : .failed
                        $0.message = validated ? "Photos could not save this original. You can export the file." : "The downloaded original could not be verified. Try again."
                        if !validated { $0.file = nil }
                    }
                }
                if !validated { try? FileManager.default.removeItem(at: target) }
            }
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        progressTimes.removeValue(forKey: task.taskIdentifier)
        guard error != nil, let record = record(task) else { return }
        _ = try? store.update(record.id) { if $0.state == .downloading { $0.state = .failed; $0.message = "The download was interrupted. Try again." } }
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { lock.lock(); eventsFinished = true; lock.unlock(); finishIfReady() }
    private func finishIfReady() {
        lock.lock()
        let callback = (eventsFinished && processing == 0) ? completion : nil
        if callback != nil { completion = nil; eventsFinished = false }
        lock.unlock()
        if let callback { DispatchQueue.main.async(execute: callback) }
    }
    private func refreshExpired(_ record: TransferRecord) {
        var claimed = false
        _ = try? store.update(record.id) { if $0.state == .downloading && $0.refreshAttempt == 0 { $0.refreshAttempt = 1; claimed = true } }
        guard claimed else { return }
        lock.withLock { processing += 1 }
        Task {
            defer { self.lock.withLock { self.processing -= 1 }; self.finishIfReady() }
            do {
                let plan = try await self.resolver.resolve(record.source)
                guard let item = plan.items.first(where: { $0.id == record.item.id && $0.kind == record.item.kind }), let raw = item.url, let url = URL(string: raw), NativeResolver.mediaAllowed(url, provider:record.provider,kind:item.kind) else { throw XvidError.message("The selected item is no longer available.") }
                let task = self.session.downloadTask(with:url); task.taskDescription = record.id.uuidString
                guard let current = try self.store.update(record.id, { if $0.state == .downloading { $0.item = item; $0.taskID = task.taskIdentifier; $0.progress = 0 } }), current.state == .downloading else { task.cancel(); return }
                task.resume()
            } catch { _ = try? self.store.update(record.id) { if $0.state == .downloading { $0.state = .failed; $0.message = "The original could not be refreshed. Try again." } } }
        }
    }
    func saveExisting(_ record: TransferRecord) async throws {
        guard record.state == .exportReady, let url = store.fileURL(record) else { return }
        guard await MediaSaver.permission() else { throw XvidError.message("Photos access is not enabled. You can export the file instead.") }
        try await MediaSaver.validate(url, item: record.item)
        var claimed = false
        try store.update(record.id) { if $0.state == .exportReady { $0.state = .saving; claimed = true } }
        guard claimed else { return }
        var imported = false
        do {
            try await MediaSaver.save(url, item: record.item)
            imported = true
            try store.update(record.id) { $0.state = .saved; $0.file = nil; $0.message = nil; $0.item.url = nil }
        } catch {
            if !imported { _ = try? store.update(record.id) { $0.state = .exportReady; $0.message = "Photos could not save this original." } }
            throw error
        }
    }
}
