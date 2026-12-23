import Foundation

@main
struct WatchProtocolChecks {
  static func main() throws {
    let id = UUID().uuidString
    func command(_ kind: String = "complete", account: String = "a", epoch: String = "session-1", text: String? = nil) -> RecallWatchCommand {
      RecallWatchCommand(id: id, accountId: account, epoch: epoch, kind: kind,
        actionId: "action-1", text: text, requestedAt: Date().timeIntervalSince1970)
    }
    var snapshot = RecallWatchSnapshot()
    snapshot.accountId = "a"; snapshot.epoch = "session-1"
    precondition(snapshot.owns(command()))
    precondition(!snapshot.owns(command(account: "b")))
    precondition(!snapshot.owns(command(epoch: "logged-out-session")))
    snapshot.accountId = nil
    precondition(!snapshot.owns(command()))
    precondition(command().valid && command("snooze").valid)
    precondition(!command("delete").valid)
    precondition(command("note", text: "Call Arumugam tomorrow").valid)
    precondition(!command("note", text: "Hi").valid)
    precondition(!command("note", text: String(repeating: "a", count: 1001)).valid)
    let data = try JSONEncoder().encode(command("note", text: "Call ஆருமுகம் tomorrow"))
    let copy = try JSONDecoder().decode(RecallWatchCommand.self, from: data)
    precondition(copy.text == "Call ஆருமுகம் tomorrow" && copy.valid)
    precondition(recallWatchDate("2026-12-22T08:30:00.000Z") == recallWatchDate("2026-12-22T08:30:00Z"))
    precondition(recallWatchDate("bad-date") == nil)
    let now = recallWatchDate("2026-12-22T19:00:00Z")! // 00:30 IST on Dec 23
    let dateOnly = RecallWatchAction(id: "date-only", title: "Follow up", contactName: "Arumugam",
      dueAt: "2026-12-22T18:30:00Z", alertAt: "2026-12-22T19:05:00Z", timeSpecified: false)
    let future = RecallWatchAction(id: "future", title: "Meeting", contactName: "Arumugam",
      dueAt: "2026-12-24T03:30:00Z", alertAt: "2026-12-22T20:00:00Z", timeSpecified: true)
    let expired = RecallWatchAction(id: "expired", title: "Call", contactName: "Arumugam",
      dueAt: "2026-12-22T03:30:00Z", alertAt: "2026-12-22T03:15:00Z", timeSpecified: true)
    precondition(recallWatchActions([future, dateOnly, expired], upcoming: false, now: now).map { $0.id } == ["expired", "date-only"])
    precondition(recallWatchActions([future, dateOnly, expired], upcoming: true, now: now).map { $0.id } == ["date-only", "future"])
    var large = RecallWatchSnapshot()
    large.actions = (0..<40).map { RecallWatchAction(id: "\($0)", title: String(repeating: "Name and long action ", count: 150), contactName: "Arumugam", dueAt: nil, alertAt: nil, timeSpecified: false) }
    large.receipts = (0..<100).map { RecallWatchReceipt(id: "command-\($0)", error: String(repeating: "retry ", count: 20)) }
    let transport = recallWatchSnapshotData(large)!
    precondition(transport.count < 60_000)
    let bounded = try JSONDecoder().decode(RecallWatchSnapshot.self, from: transport)
    precondition(bounded.receipts.count == 100 && !bounded.actions.isEmpty)
    precondition(recallWatchTime("2026-12-22T19:00:00Z", timed: false, now: now) == "Today · Any time")
    precondition(recallWatchTime("2026-12-22T19:00:00Z") == "23 Dec · 12:30 AM IST")
    print("PASS: Watch protocol account/session isolation, validation, Unicode and ISO dates")
  }
}
