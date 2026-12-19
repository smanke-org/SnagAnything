import CloudKit
import CryptoKit
import Foundation
import IOKit
import SystemConfiguration

/// Publishes this app's daily Activity counts for HabitLens (the iPhone heatmap widget).
///
/// Drop this file and HabitRecord.swift into a Mac app, then:
///
///     HabitPublisher.shared.start(app: "textLens") { /* "yyyy-MM-dd" → count */ }
///     HabitPublisher.shared.countsDidChange()   // after each recorded action
///
/// It writes one CloudKit record for this app on this Mac, at most once a minute, and only
/// numbers and the Mac's name. It does nothing until the app's entitlements include the
/// HabitLens container, so the code can ship before the container is provisioned, and
/// nothing while the "habitLens.publish" default is false (Settings toggle).
@MainActor
final class HabitPublisher {
    static let shared = HabitPublisher()

    static let enabledKey = "habitLens.publish"
    /// Where the on/off choice is kept; set to the app's own store if it has one.
    static var defaults: UserDefaults = .standard

    private var app = ""
    private var counts: (() -> [String: Int])?
    private var pending: Task<Void, Never>?
    private var lastSent: [String: Int]?
    private var zoneReady = false

    private init() {}

    /// Whether counts are published: on by default once the container is provisioned.
    var isEnabled: Bool {
        get { Self.defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            Self.defaults.set(newValue, forKey: Self.enabledKey)
            if newValue { schedule(after: 1) } else { Task { await removeRecord() } }
        }
    }

    /// Whether this build can reach the HabitLens container at all.
    static let isProvisioned: Bool = {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil),
              let ids = value as? [String] else { return false }
        return ids.contains(HabitRecord.containerID)
    }()

    var isActive: Bool { Self.isProvisioned && isEnabled && counts != nil }

    func start(app: String, counts: @escaping () -> [String: Int]) {
        self.app = app
        self.counts = counts
        schedule(after: 10)
    }

    /// Call after each recorded action; publishes within a minute, even during a busy stretch.
    func countsDidChange() {
        schedule(after: 60)
    }

    private func schedule(after seconds: Double) {
        guard isActive, pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            await self?.publish()
            self?.pending = nil
        }
    }

    private var database: CKDatabase { CKContainer(identifier: HabitRecord.containerID).privateCloudDatabase }

    private func publish() async {
        guard isActive, let counts else { return }
        let days = HabitRecord.trimmed(counts())
        guard days != lastSent else { return }
        let record = CKRecord(recordType: HabitRecord.recordType,
                              recordID: HabitRecord.recordID(app: app, deviceID: Self.deviceID))
        do {
            try HabitRecord.fill(record, app: app, deviceID: Self.deviceID, deviceName: Self.deviceName, days: days)
            try await ensureZone()
            // One writer per record, so overwriting whatever is there is always right.
            _ = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
            lastSent = days
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            zoneReady = false
            NSLog("HabitPublisher: zone missing, will recreate next time")
        } catch {
            NSLog("HabitPublisher: couldn't publish: \(error.localizedDescription)")
        }
    }

    private func ensureZone() async throws {
        guard !zoneReady else { return }
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: HabitRecord.zoneID)], deleting: [])
        zoneReady = true
    }

    /// Turning publishing off removes this Mac's record for this app, so HabitLens stops counting it.
    private func removeRecord() async {
        guard Self.isProvisioned, !app.isEmpty else { return }
        lastSent = nil
        _ = try? await database.modifyRecords(saving: [], deleting: [HabitRecord.recordID(app: app, deviceID: Self.deviceID)])
    }

    // MARK: - This Mac

    /// The same ID in every app on this Mac, so HabitLens can combine them per Mac, and not
    /// the hardware UUID itself.
    static let deviceID: String = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String ?? Host.current().name ?? "unknown"
        let digest = SHA256.hash(data: Data("HabitLens:\(uuid)".utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }()

    static var deviceName: String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? Host.current().localizedName ?? "Mac"
    }
}
