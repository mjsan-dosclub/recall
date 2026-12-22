import Foundation

struct RecallWatchAction: Codable, Identifiable {
  let id: String
  let title: String
  let contactName: String
  let dueAt: String?
  let alertAt: String?
  let timeSpecified: Bool
}

struct RecallWatchReceipt: Codable {
  let id: String
  let error: String?
}

struct RecallWatchSnapshot: Codable {
  var version = 1
  var revision: Int64 = 0
  var accountId: String?
  var epoch: String?
  var actions: [RecallWatchAction] = []
  var receipts: [RecallWatchReceipt] = []
  var updatedAt: Double = 0

  func owns(_ command: RecallWatchCommand) -> Bool {
    version == 1 && accountId != nil && accountId == command.accountId && epoch == command.epoch
  }
}

struct RecallWatchCommand: Codable, Identifiable {
  let id: String
  let accountId: String
  let epoch: String
  let kind: String
  let actionId: String?
  let text: String?
  let requestedAt: Double

  var valid: Bool {
    UUID(uuidString: id) != nil && !accountId.isEmpty && !epoch.isEmpty &&
      requestedAt.isFinite && (
        (kind == "note" && (3...1000).contains(text?.count ?? 0)) ||
        (["complete", "snooze"].contains(kind) && !(actionId ?? "").isEmpty)
      )
  }
}

enum RecallWatchDisk {
  static func url(_ name: String) throws -> URL {
    let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                            appropriateFor: nil, create: true).appendingPathComponent("RecallWatch", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent(name)
  }
  static func read<T: Decodable>(_ name: String, as: T.Type) -> T? {
    guard let file = try? url(name), let data = try? Data(contentsOf: file), data.count <= 256_000 else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
  }
  static func write<T: Encodable>(_ value: T, to name: String) throws {
    let file = try url(name)
    try JSONEncoder().encode(value).write(to: file, options: .atomic)
    #if os(iOS) || os(watchOS)
    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
    #endif
    var excluded = file
    var properties = URLResourceValues()
    properties.isExcludedFromBackup = true
    try excluded.setResourceValues(properties)
  }
}

func recallWatchDate(_ value: String?) -> Date? {
  guard let value = value else { return nil }
  let parser = ISO8601DateFormatter()
  parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return parser.date(from: value) ?? ISO8601DateFormatter().date(from: value)
}

/// Use the same IST day boundary as Recall's phone screens. An explicit snooze
/// is an upcoming alert even when its original follow-up was date-only.
func recallWatchActions(_ actions: [RecallWatchAction], upcoming: Bool, now: Date = Date()) -> [RecallWatchAction] {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
  let today = calendar.startOfDay(for: now)
  return actions.filter { action in
    if upcoming { return (recallWatchDate(action.alertAt) ?? .distantPast) > now }
    guard let due = recallWatchDate(action.dueAt) else { return false }
    return due < today || calendar.isDate(due, inSameDayAs: now)
  }.sorted {
    (recallWatchDate(upcoming ? $0.alertAt : $0.dueAt) ?? .distantFuture) <
      (recallWatchDate(upcoming ? $1.alertAt : $1.dueAt) ?? .distantFuture)
  }
}

/// Leave room for command receipts inside WatchConnectivity's context limit.
/// Keep acknowledgements so an offline Watch can clear its durable queue.
func recallWatchSnapshotData(_ snapshot: RecallWatchSnapshot) -> Data? {
  var transport = snapshot
  while let data = try? JSONEncoder().encode(transport) {
    if data.count < 60_000 { return data }
    guard !transport.actions.isEmpty else { return nil }
    transport.actions.removeLast()
  }
  return nil
}

func recallWatchTime(_ value: String?, timed: Bool = true, now: Date = Date()) -> String {
  guard let date = recallWatchDate(value) else { return "No date" }
  let format = DateFormatter()
  format.locale = Locale(identifier: "en_US_POSIX")
  format.timeZone = TimeZone(identifier: "Asia/Kolkata")!
  if !timed {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = format.timeZone
    if calendar.isDate(date, inSameDayAs: now) { return "Today · Any time" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
       calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow · Any time" }
  }
  format.dateFormat = timed ? "d MMM · h:mm a 'IST'" : "d MMM · 'Any time'"
  return format.string(from: date)
}
