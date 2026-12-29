// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Combine
import BackgroundTasks

/// Automatic backup preferences and scheduling state, matching upstream `BackupWorker.kt` & `SettingsScreen.BackupSettings`.
public final class BackupManager: ObservableObject, @unchecked Sendable {
    public static let bgTaskIdentifier = "com.maureranton.nocean.automatic-backups"

    @Published public var folderPath: String?
    @Published public var enabled: Bool
    @Published public var hours: Int
    @Published public var keep: Int
    @Published public var lastBackup: Int64
    @Published public var lastError: String?

    private let defaults: UserDefaults
    private let prefix: String
    private let fileManager: FileManager

    public static let allowedFrequencies: [Int] = [6, 12, 24, 168]

    public init(defaults: UserDefaults = .standard, prefix: String = "nocean.backups.") {
        self.defaults = defaults
        self.prefix = prefix
        self.fileManager = .default
        self.folderPath = defaults.string(forKey: prefix + "folder")
        self.enabled = defaults.bool(forKey: prefix + "enabled")
        self.hours = defaults.object(forKey: prefix + "hours") != nil ? defaults.integer(forKey: prefix + "hours") : 24
        self.keep = defaults.object(forKey: prefix + "keep") != nil ? defaults.integer(forKey: prefix + "keep") : 5
        self.lastBackup = Int64(defaults.double(forKey: prefix + "lastBackup"))
        self.lastError = defaults.string(forKey: prefix + "error")
    }

    /// Returns archives that should be removed when `history` has more than `keep` entries.
    /// Only rotates archives recorded by this installation for this particular folder.
    public static func expiredBackups(history: [String], keep: Int) -> [String] {
        let safeKeep = max(keep, 1)
        guard history.count > safeKeep else { return [] }
        return Array(history.dropLast(safeKeep))
    }

    public func frequencyLabel(_ hours: Int) -> String {
        switch hours {
        case 24: return "Daily"
        case 168: return "Weekly"
        default: return "Every \(hours) hours"
        }
    }

    public func setFolder(_ path: String) {
        let previous = folderPath
        folderPath = path
        defaults.set(path, forKey: prefix + "folder")
        defaults.removeObject(forKey: prefix + "lastBackup")
        defaults.removeObject(forKey: prefix + "error")
        lastBackup = 0
        lastError = nil
        schedule(enabled: true, hours: hours)
        if let prev = previous, prev != path {
            cleanupHistory(for: prev)
        }
    }

    public func schedule(enabled: Bool, hours: Int) {
        self.enabled = enabled
        self.hours = hours
        defaults.set(enabled, forKey: prefix + "enabled")
        defaults.set(hours, forKey: prefix + "hours")
        if enabled {
            submitBackgroundTask()
        } else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.bgTaskIdentifier)
        }
    }

    public func setKeep(_ count: Int) {
        let clamped = min(max(count, 1), 30)
        self.keep = clamped
        defaults.set(clamped, forKey: prefix + "keep")
    }

    /// Registers BGTaskScheduler launch handler. Call from app launch.
    public func registerBackgroundTask(repo: NoteRepository) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgTaskIdentifier, using: nil) { [weak self] task in
            guard let self = self, let appTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handleBackgroundTask(appTask, repo: repo)
        }
    }

    private func submitBackgroundTask() {
        guard enabled, folderPath != nil else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.bgTaskIdentifier)
        let interval = TimeInterval(max(hours, 1) * 3600)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handleBackgroundTask(_ task: BGAppRefreshTask, repo: NoteRepository) {
        scheduleNextAfterTask()
        let work = Task {
            let result = await self.runAutomaticBackupIfNeeded(repo: repo)
            task.setTaskCompleted(success: result)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    private func scheduleNextAfterTask() {
        guard enabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.bgTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(max(hours, 1) * 3600))
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Runs an automatic backup in `folderPath` if enabled, rotating only expired auto-backups for that folder.
    @discardableResult
    public func runAutomaticBackupIfNeeded(repo: NoteRepository, nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)) async -> Bool {
        guard let folder = folderPath, !folder.isEmpty else { return true }
        guard isEnabled(for: folder) else { return true }

        await repo.waitUntilLoaded()
        guard isEnabled(for: folder) else { return true }

        let folderURL = URL(fileURLWithPath: folder, isDirectory: true)
        let filePrefix = "nocean-auto-\(nowMillis)-"
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let fileName = "\(filePrefix)\(suffix).zip"
        let targetURL = folderURL.appendingPathComponent(fileName)

        do {
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
            let exported = try ZipBackup.export(repo: repo, nowMillis: nowMillis)
            try exported.data.write(to: targetURL, options: .atomic)

            let historyKey = prefix + "history:\(folder)"
            var history = (defaults.string(forKey: historyKey) ?? "")
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map(String.init)
            history.append(targetURL.path)
            defaults.set(history.joined(separator: "\n"), forKey: historyKey)

            var cleanupFailed = false
            for oldPath in Self.expiredBackups(history: history, keep: keep) {
                if !isEnabled(for: folder) { break }
                let oldURL = URL(fileURLWithPath: oldPath)
                do {
                    try fileManager.removeItem(at: oldURL)
                    history.removeAll { $0 == oldPath }
                } catch let error as CocoaError where error.code == .fileNoSuchFile {
                    history.removeAll { $0 == oldPath }
                } catch {
                    cleanupFailed = true
                }
            }
            defaults.set(history.joined(separator: "\n"), forKey: historyKey)

            if isEnabled(for: folder) {
                defaults.set(Double(nowMillis), forKey: prefix + "lastBackup")
                let errText: String? = cleanupFailed ? "Some older backups could not be removed." : nil
                setError(errText)
                lastBackup = nowMillis
                lastError = errText
            }
            return true
        } catch {
            if isEnabled(for: folder) {
                let message = "Backup failed. Check storage and folder access."
                defaults.set(message, forKey: prefix + "error")
                lastError = message
            }
            return false
        }
    }

    public func isEnabled(for folder: String) -> Bool {
        defaults.bool(forKey: prefix + "enabled")
            && defaults.string(forKey: prefix + "folder") == folder
    }

    private func setError(_ value: String?) {
        if let value = value {
            defaults.set(value, forKey: prefix + "error")
        } else {
            defaults.removeObject(forKey: prefix + "error")
        }
    }

    private func cleanupHistory(for folder: String) {
        defaults.removeObject(forKey: prefix + "history:\(folder)")
    }
}
