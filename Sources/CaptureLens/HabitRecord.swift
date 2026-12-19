import CloudKit
import Foundation

/// The CloudKit layout every publishing Mac app and the HabitLens reader agree on.
///
/// Container `iCloud.com.smanke.HabitLens`, the user's private database, zone `Habits`.
/// One record per app per Mac, named `<app>_<deviceID>`: each Mac writes only its own
/// records, so there is nothing to merge. The counts are whole-day totals, so a record
/// written twice never counts anything twice. Everything but the app name goes in
/// `encryptedValues` (end-to-end encrypted by iCloud with the user's keys); only numbers
/// and the Mac's name are stored, never what was pasted, captured or typed.
///
/// Keep this file identical in HabitLens and in each Mac app's copy (HabitPublisher).
enum HabitRecord {
    static let containerID = "iCloud.com.smanke.HabitLens"
    static let zoneName = "Habits"
    static let recordType = "DailyCounts"
    /// How many days each record carries: a year plus a few weeks for the heatmap's edges.
    static let daysKept = 400

    static var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName) }

    static func recordID(app: String, deviceID: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "\(app)_\(deviceID)", zoneID: zoneID)
    }

    /// Fills `record` with one app's counts from one Mac.
    static func fill(_ record: CKRecord, app: String, deviceID: String, deviceName: String, days: [String: Int]) throws {
        record["app"] = app as CKRecordValue
        record.encryptedValues["deviceID"] = deviceID
        record.encryptedValues["deviceName"] = deviceName
        record.encryptedValues["days"] = try JSONEncoder().encode(days)
    }

    /// The fields of a published record, or nil if it isn't one.
    static func read(_ record: CKRecord) -> (app: String, deviceID: String, deviceName: String, updated: Date, days: [String: Int])? {
        guard record.recordType == recordType,
              let app = record["app"] as? String,
              let deviceID = record.encryptedValues["deviceID"] as? String,
              let data = record.encryptedValues["days"] as? Data,
              let days = try? JSONDecoder().decode([String: Int].self, from: data) else { return nil }
        let name = record.encryptedValues["deviceName"] as? String ?? "Mac"
        return (app, deviceID, name, record.modificationDate ?? .distantPast, days)
    }

    /// The last `daysKept` days of a day-key → count map, dropping empty days.
    static func trimmed(_ days: [String: Int], today: Date = .now, calendar: Calendar = .current) -> [String: Int] {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        guard let cutoff = calendar.date(byAdding: .day, value: -daysKept, to: calendar.startOfDay(for: today)) else { return days }
        let cutoffKey = f.string(from: cutoff)
        return days.filter { $0.value > 0 && $0.key >= cutoffKey }
    }
}
