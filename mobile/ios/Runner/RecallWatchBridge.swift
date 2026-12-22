import Flutter
import WatchConnectivity

// No login credential crosses WatchConnectivity. Commands are retained until
// Flutter has persisted an account-scoped intent, then acknowledged in context.
final class RecallWatchBridge: NSObject, WCSessionDelegate {
  static let shared = RecallWatchBridge()
  private struct State: Codable {
    var snapshot = RecallWatchSnapshot()
    var pending: [RecallWatchCommand] = []
  }
  private var state = RecallWatchDisk.read("phone.json", as: State.self) ?? State()
  private var channel: FlutterMethodChannel?
  private var processing = false
  // Wait for Flutter to validate the phone account before replaying cached state.
  private var authenticatedThisLaunch = false

  func start() {
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
  }

  func attach(to messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "recall/watch", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "publish":
        guard let json = call.arguments as? String, let data = json.data(using: .utf8), data.count < 60_000,
              var snapshot = try? JSONDecoder().decode(RecallWatchSnapshot.self, from: data), snapshot.version == 1 else {
          result(FlutterError(code: "invalid_snapshot", message: "Invalid Watch snapshot", details: nil)); return
        }
        snapshot.revision = max(self.state.snapshot.revision + 1, Int64(Date().timeIntervalSince1970 * 1000))
        snapshot.receipts = self.state.snapshot.ownsScope(snapshot) ? self.state.snapshot.receipts : []
        self.state.snapshot = snapshot
        self.state.pending.removeAll { !snapshot.owns($0) }
        do { try self.persist(); self.authenticatedThisLaunch = true; self.publish(); result(nil); self.drain() }
        catch { result(FlutterError(code: "watch_storage", message: "Could not save Watch sync state", details: nil)) }
      case "drain": self.drain(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func persist() throws { try RecallWatchDisk.write(state, to: "phone.json") }
  private func publish() {
    let session = WCSession.default
    guard authenticatedThisLaunch, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
          let data = recallWatchSnapshotData(state.snapshot) else { return }
    try? session.updateApplicationContext(["recallSnapshot": data])
    if session.isReachable { session.sendMessage(["recallSnapshot": data], replyHandler: nil, errorHandler: { _ in }) }
  }
  private func receive(_ dictionary: [String: Any]) {
    guard let data = dictionary["recallCommand"] as? Data, data.count < 8000,
          let command = try? JSONDecoder().decode(RecallWatchCommand.self, from: data), command.valid else { return }
    guard state.snapshot.owns(command) else { publish(); return }
    if state.snapshot.receipts.contains(where: { $0.id == command.id }) { publish(); return }
    if !state.pending.contains(where: { $0.id == command.id }) {
      guard state.pending.count < 25 else { return }
      state.pending.append(command)
      do { try persist() } catch { state.pending.removeAll { $0.id == command.id }; return }
    }
    drain()
  }
  private func drain() {
    guard authenticatedThisLaunch, !processing, let command = state.pending.first, let channel = channel,
          let data = try? JSONEncoder().encode(command),
          let arguments = try? JSONSerialization.jsonObject(with: data) else { return }
    guard state.snapshot.owns(command) else { state.pending.removeFirst(); try? persist(); drain(); return }
    processing = true
    channel.invokeMethod("processWatchCommand", arguments: arguments) { [weak self] value in
      guard let self = self else { return }
      self.processing = false
      guard let response = value as? [String: Any], response["retry"] as? Bool != true else { return }
      self.state.pending.removeAll { $0.id == command.id }
      if self.state.snapshot.owns(command) {
        self.state.snapshot.receipts.append(RecallWatchReceipt(id: command.id, error: response["error"] as? String))
        self.state.snapshot.receipts = Array(self.state.snapshot.receipts.suffix(100))
        self.state.snapshot.revision = max(self.state.snapshot.revision + 1, Int64(Date().timeIntervalSince1970 * 1000))
      }
      // If persistence fails, retain the command. Flutter intents are idempotent
      // under the command ID and safe to replay after an app restart.
      do { try self.persist(); self.publish(); self.drain() }
      catch { if !self.state.pending.contains(where: { $0.id == command.id }) { self.state.pending.insert(command, at: 0) } }
    }
  }

  func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
    DispatchQueue.main.async { self.publish(); self.drain() }
  }
  func sessionDidBecomeInactive(_ session: WCSession) {}
  func sessionDidDeactivate(_ session: WCSession) { session.activate() }
  func sessionReachabilityDidChange(_ session: WCSession) {
    DispatchQueue.main.async { self.publish(); self.drain() }
  }
  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
    DispatchQueue.main.async { self.receive(userInfo) }
  }
  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    DispatchQueue.main.async { self.receive(message) }
  }
  func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
    DispatchQueue.main.async {
      if message["requestSync"] as? Bool == true { self.channel?.invokeMethod("refreshWatch", arguments: nil) }
      self.receive(message)
      replyHandler(["queued": true])
      self.publish()
    }
  }
}

private extension RecallWatchSnapshot {
  func ownsScope(_ other: RecallWatchSnapshot) -> Bool { accountId == other.accountId && epoch == other.epoch }
}
