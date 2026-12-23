import SwiftUI
import Combine
import WatchConnectivity

final class RecallWatchStore: NSObject, ObservableObject, WCSessionDelegate {
  private struct State: Codable {
    var snapshot = RecallWatchSnapshot()
    var pending: [RecallWatchCommand] = []
    var draft = ""
  }
  @Published private var state = RecallWatchDisk.read("watch.json", as: State.self) ?? State()
  @Published var message: String?
  @Published var reachable = false
  var snapshot: RecallWatchSnapshot { state.snapshot }
  var pendingCount: Int { state.pending.count }
  var draft: String {
    get { state.draft }
    set { state.draft = String(newValue.prefix(1000)); try? save() }
  }
  var connectedAccount: Bool { snapshot.accountId != nil && snapshot.epoch != nil }
  var actions: [RecallWatchAction] {
    snapshot.actions.filter { action in !state.pending.contains(where: { $0.kind == "complete" && $0.actionId == action.id }) }
  }
  func pending(_ id: String) -> Bool { state.pending.contains { $0.actionId == id } }

  override init() {
    super.init()
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }
  private func save() throws { try RecallWatchDisk.write(state, to: "watch.json") }
  func requestSync() {
    let session = WCSession.default
    reachable = session.isReachable
    guard session.activationState == .activated else { return }
    if let data = session.receivedApplicationContext["recallSnapshot"] as? Data { receive(data) }
    guard session.isReachable else { message = "Open Recall on your iPhone to sync. Your saved list is still available."; return }
    session.sendMessage(["requestSync": true], replyHandler: { _ in }, errorHandler: { _ in
      DispatchQueue.main.async { self.message = "Open Recall on your iPhone to sync." }
    })
    sendPending()
  }
  private func receive(_ data: Data) {
    guard data.count < 64_000, let next = try? JSONDecoder().decode(RecallWatchSnapshot.self, from: data),
          next.version == 1, next.revision >= state.snapshot.revision else { return }
    if state.snapshot.accountId != next.accountId || state.snapshot.epoch != next.epoch {
      state.pending.removeAll()
      state.draft = ""
    }
    let receipts = Dictionary(next.receipts.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
    for command in state.pending {
      if let receipt = receipts[command.id] { message = receipt.error ?? (command.kind == "note" ? "Note is ready to review on your iPhone." : "Updated on your iPhone.") }
    }
    state.pending.removeAll { receipts[$0.id] != nil }
    state.snapshot = next
    try? save()
  }
  func submit(_ kind: String, actionId: String? = nil, text: String? = nil) {
    guard let account = snapshot.accountId, let epoch = snapshot.epoch else { message = "Sign in to Recall on your iPhone first."; return }
    guard state.pending.count < 25 else { message = "Open Recall on your iPhone to sync your queued changes first."; return }
    guard actionId == nil || !pending(actionId!) else { return }
    let command = RecallWatchCommand(id: UUID().uuidString, accountId: account, epoch: epoch,
                                    kind: kind, actionId: actionId, text: text?.trimmingCharacters(in: .whitespacesAndNewlines), requestedAt: Date().timeIntervalSince1970)
    guard command.valid else { message = "Enter a note between 3 and 1,000 characters."; return }
    state.pending.append(command)
    if kind == "note" { state.draft = "" }
    do { try save(); sendPending(); message = "Queued for your iPhone. Open Recall there to finish syncing." }
    catch { state.pending.removeAll { $0.id == command.id }; if kind == "note" { state.draft = text ?? "" }; message = "Could not save this change. Please retry." }
  }
  private func sendPending() {
    let session = WCSession.default
    guard session.activationState == .activated else { return }
    let outstanding = Set(session.outstandingUserInfoTransfers.compactMap { transfer -> String? in
      guard let data = transfer.userInfo["recallCommand"] as? Data else { return nil }
      return (try? JSONDecoder().decode(RecallWatchCommand.self, from: data))?.id
    })
    for command in state.pending {
      guard let data = try? JSONEncoder().encode(command) else { continue }
      if !outstanding.contains(command.id) { session.transferUserInfo(["recallCommand": data]) }
      if session.isReachable { session.sendMessage(["recallCommand": data], replyHandler: { _ in }, errorHandler: { _ in }) }
    }
  }
  func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
    DispatchQueue.main.async { self.requestSync() }
  }
  func sessionReachabilityDidChange(_ session: WCSession) { DispatchQueue.main.async { self.requestSync() } }
  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    guard let data = applicationContext["recallSnapshot"] as? Data else { return }
    DispatchQueue.main.async { self.receive(data) }
  }
  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    guard let data = message["recallSnapshot"] as? Data else { return }
    DispatchQueue.main.async { self.receive(data) }
  }
}

@main
struct RecallWatchApp: App {
  @StateObject private var store = RecallWatchStore()
  @Environment(\.scenePhase) private var scenePhase
  var body: some Scene { WindowGroup { RecallWatchHome().environmentObject(store)
    .onChange(of: scenePhase) { _, phase in if phase == .active { store.requestSync() } }
  } }
}

private let recallGold = Color(red: 0.94, green: 0.76, blue: 0.35)
struct RecallWatchHome: View {
  @EnvironmentObject var store: RecallWatchStore
  var body: some View {
    NavigationStack {
      List {
        if store.connectedAccount {
          NavigationLink { RecallWatchActions(upcoming: false) } label: { Label("Today", systemImage: "checklist") }
          NavigationLink { RecallWatchActions(upcoming: true) } label: { Label("Upcoming", systemImage: "bell") }
          NavigationLink { RecallWatchNote() } label: { Label("New note", systemImage: "mic") }
          if store.pendingCount > 0 { Text("\(store.pendingCount) waiting to sync").font(.footnote).foregroundStyle(.secondary) }
          if store.snapshot.updatedAt > 0 { Text("List updated \(Date(timeIntervalSince1970: store.snapshot.updatedAt).formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.secondary) }
        } else {
          Label("Sign in on iPhone", systemImage: "iphone.and.arrow.forward")
          Text("Open Recall on your paired iPhone, sign in, then tap Sync.").font(.footnote)
        }
        Button("Sync with iPhone", systemImage: "arrow.triangle.2.circlepath") { store.requestSync() }
        if let message = store.message { Text(message).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("watchStatus") }
      }
      .navigationTitle("Recall")
      .tint(recallGold)
      .onAppear { store.requestSync() }
    }
  }
}

struct RecallWatchActions: View {
  @EnvironmentObject var store: RecallWatchStore
  let upcoming: Bool
  private var filtered: [RecallWatchAction] {
    recallWatchActions(store.actions, upcoming: upcoming)
  }
  var body: some View {
    List {
      if filtered.isEmpty { Text(upcoming ? "No upcoming reminders in your synced list." : "Nothing due today in your synced list.").foregroundStyle(.secondary) }
      ForEach(filtered) { action in
        NavigationLink { RecallWatchDetail(action: action) } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(action.title).lineLimit(3)
            if !action.contactName.isEmpty { Text(action.contactName).font(.caption).foregroundStyle(recallGold) }
            Text(recallWatchTime(upcoming ? action.alertAt : action.dueAt, timed: upcoming || action.timeSpecified)).font(.caption2).foregroundStyle(.secondary)
          }
        }
      }
    }.navigationTitle(upcoming ? "Upcoming" : "Today")
  }
}

struct RecallWatchDetail: View {
  @EnvironmentObject var store: RecallWatchStore
  @Environment(\.dismiss) var dismiss
  let action: RecallWatchAction
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text(action.title).font(.headline)
        if !action.contactName.isEmpty { Text(action.contactName).foregroundStyle(recallGold) }
        Text(recallWatchTime(action.dueAt, timed: action.timeSpecified)).font(.footnote)
        Button("Mark completed", systemImage: "checkmark.circle") { store.submit("complete", actionId: action.id); dismiss() }
          .disabled(store.pending(action.id))
        Button("Remind in 5 minutes", systemImage: "clock.arrow.circlepath") { store.submit("snooze", actionId: action.id); dismiss() }
          .disabled(store.pending(action.id))
        Text("Changes sync through your iPhone. Snoozing needs iPhone notification permission.").font(.caption2).foregroundStyle(.secondary)
      }
    }.navigationTitle("Action")
  }
}

struct RecallWatchNote: View {
  @EnvironmentObject var store: RecallWatchStore
  @Environment(\.dismiss) var dismiss
  var body: some View {
    Form {
      // watchOS supplies Dictation, Scribble and keyboard through TextField.
      TextField("Speak or type a note", text: Binding(get: { store.draft }, set: { store.draft = $0 }))
        .accessibilityIdentifier("watchNote")
      Text("Tap the field, then the microphone to dictate. Your words stay editable.").font(.footnote)
      Text("Send to Recall on iPhone to review names, dates and reminders before saving.").font(.caption2).foregroundStyle(.secondary)
      Button("Send to iPhone", systemImage: "paperplane") { store.submit("note", text: store.draft); dismiss() }
        .disabled(store.draft.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
    }.navigationTitle("New note")
  }
}
