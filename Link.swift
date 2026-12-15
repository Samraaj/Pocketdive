import AVFoundation
import CryptoKit
import Network
import SwiftUI
import VisionKit

struct Peer: Codable, Identifiable, Equatable {
  var name: String, ip: String, os: String, pin: Data, secret: String
  var id: Data { pin }
  init?(_ invitation: String) {
    let a = invitation.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
    func decode(_ s: String) -> Data? {
      Data(
        base64Encoded: s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
          of: "_", with: "/") + String(repeating: "=", count: (4 - s.count % 4) % 4))
    }
    guard a.count == 6, a[0] == "R1", IPv4Address(a[1]) != nil,
      ["darwin", "windows"].contains(a[2]),
      let label = decode(a[3]), let name = String(data: label, encoding: .utf8), !name.isEmpty,
      let p = decode(a[4]), p.count == 32, decode(a[5])?.count == 32, a[5].count == 43
    else { return nil }
    self.name = name
    ip = a[1]
    os = a[2]
    pin = p
    secret = a[5]
  }
}
enum Vault {
  static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.relay.peers",
    kSecAttrAccount as String: "devices",
  ]
  static func read() throws -> [Peer] {
    var q = query
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    let s = SecItemCopyMatching(q as CFDictionary, &result)
    if s == errSecItemNotFound { return [] }
    guard s == errSecSuccess, let d = result as? Data else {
      throw CocoaError(.fileReadNoPermission)
    }
    return try JSONDecoder().decode([Peer].self, from: d)
  }
  static func save(_ list: [Peer]) throws {
    let values =
      [
        kSecValueData as String: try JSONEncoder().encode(list),
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      ] as [String: Any]
    var s = SecItemUpdate(query as CFDictionary, values as CFDictionary)
    if s == errSecItemNotFound { s = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil) }
    guard s == errSecSuccess else { throw CocoaError(.fileWriteNoPermission) }
  }
}
final class Pin: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  let expected: Data?
  init(_ data: Data?) { expected = data }
  func urlSession(
    _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    guard let expected else {
      completionHandler(.performDefaultHandling, nil)
      return
    }
    guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      let trust = challenge.protectionSpace.serverTrust,
      let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
      Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)) == expected
    else {
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }
    completionHandler(.useCredential, URLCredential(trust: trust))
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
// A WebSocket carries either the existing pinned LAN protocol or authenticated
// records. The Worker never receives the R1 secret or either traffic key.
final class Wire: @unchecked Sendable {
  let socket: URLSessionWebSocketTask
  let remote: Bool
  private let lock = NSLock()
  private var tx: SymmetricKey?
  private var rx: SymmetricKey?
  private var outgoing: UInt64 = 0
  private var incoming: UInt64 = 0
  init(_ socket: URLSessionWebSocketTask, remote: Bool) {
    self.socket = socket
    self.remote = remote
  }
  static func auth(_ token: String) -> String {
    let tag = HMAC<SHA256>.authenticationCode(
      for: Data("relay/1/phone".utf8), using: SymmetricKey(data: Data(token.utf8)))
    return tag.map { String(format: "%02x", $0) }.joined()
  }
  func open(_ token: String) async throws {
    guard remote else { return }
    let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    try await socket.send(.data(nonce))
    guard case .data(let challenge) = try await socket.receive(), challenge.count == 32 else {
      throw URLError(.badServerResponse)
    }
    let secret = SymmetricKey(data: Data(token.utf8))
    func key(_ role: String) -> SymmetricKey {
      HKDF<SHA256>.deriveKey(
        inputKeyMaterial: secret, salt: nonce + challenge,
        info: Data(("relay/1/" + role + "/traffic").utf8), outputByteCount: 32)
    }
    tx = key("phone")
    rx = key("host")
  }
  private func iv(_ n: UInt64) throws -> AES.GCM.Nonce {
    let bytes = withUnsafeBytes(of: n.bigEndian) { Data($0) }
    return try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + bytes)
  }
  func send(
    _ message: URLSessionWebSocketTask.Message,
    completion: @escaping @Sendable (Error?) -> Void = { _ in }
  ) {
    lock.lock()
    defer { lock.unlock() }
    if !remote {
      socket.send(message, completionHandler: completion)
      return
    }
    do {
      guard let key = tx else { throw URLError(.notConnectedToInternet) }
      let plain: Data
      switch message {
      case .data(let d): plain = Data([2]) + d
      case .string(let s): plain = Data([1]) + Data(s.utf8)
      @unknown default: throw URLError(.badServerResponse)
      }
      let b = try AES.GCM.seal(plain, using: key, nonce: iv(outgoing))
      outgoing += 1
      socket.send(.data(b.ciphertext + b.tag), completionHandler: completion)
    } catch {
      completion(error)
      socket.cancel(with: .protocolError, reason: nil)
    }
  }
  func receive() async throws -> URLSessionWebSocketTask.Message {
    let message = try await socket.receive()
    if !remote { return message }
    guard let key = rx, case .data(let body) = message, body.count > 16 else {
      throw URLError(.badServerResponse)
    }
    let box = try AES.GCM.SealedBox(
      nonce: iv(incoming), ciphertext: body.dropLast(16), tag: body.suffix(16))
    let data = try AES.GCM.open(box, using: key)
    incoming += 1
    switch data.first {
    case 1: return .string(String(decoding: data.dropFirst(), as: UTF8.self))
    case 2: return .data(Data(data.dropFirst()))
    default: throw URLError(.badServerResponse)
    }
  }
}

final class Voice {
  let engine = AVAudioEngine()
  let limit = DispatchSemaphore(value: 4)
  func start(_ socket: Wire) throws {
    let a = AVAudioSession.sharedInstance()
    try a.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
    try a.setActive(true)
    let source = engine.inputNode
    let f = source.outputFormat(forBus: 0)
    guard f.sampleRate > 0, f.channelCount > 0,
      let dest = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: f, to: dest)
    else { throw CocoaError(.featureUnsupported) }
    let gate = limit
    source.installTap(onBus: 0, bufferSize: 960, format: f) { buf, _ in
      guard let out = AVAudioPCMBuffer(pcmFormat: dest, frameCapacity: 4096) else { return }
      var supplied = false
      let status = converter.convert(to: out, error: nil) { _, state in
        if supplied {
          state.pointee = .noDataNow
          return nil
        }
        supplied = true
        state.pointee = .haveData
        return buf
      }
      guard status != .error, out.frameLength > 0, let p = out.int16ChannelData,
        gate.wait(timeout: .now()) == .success
      else { return }
      socket.send(.data(Data(bytes: p[0], count: Int(out.frameLength) * 2))) { _ in gate.signal() }
    }
    try engine.start()
  }
  func stop() {
    engine.stop()
    engine.inputNode.removeTap(onBus: 0)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}
@MainActor final class Link: ObservableObject {
  @Published var list: [Peer] = []
  @Published var selected: Peer?
  @Published var image: UIImage?
  @Published var alert = ""
  @Published var speaking = false
  private var task: URLSessionWebSocketTask?
  private var session: URLSession?
  private var voice: Voice?
  private var timeout: Task<Void, Never>?
  private var last = Date()
  init() {
    do { list = try Vault.read() } catch { alert = "Unlock the phone to read paired computers." }
  }
  func save(_ peers: [Peer]) {
    do {
      try Vault.save(peers)
      list = peers
    } catch { alert = "Could not save to Keychain." }
  }
  func add(_ text: String) {
    guard let p = Peer(text) else {
      alert = "Invalid invitation. Scan the host QR or paste the entire R1 code."
      return
    }
    save(list.filter { $0.id != p.id } + [p])
  }
  private var wire: Wire?
  private var retry: Task<Void, Never>?
  private var failures = 0
  private var network: NWPathMonitor?
  private var wifi: Bool?
  private var host: String? {
    guard let v = Bundle.main.object(forInfoDictionaryKey: "RelayBridgeHost") as? String,
      v.hasSuffix(".workers.dev"),
      v.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." })
    else { return nil }
    return v
  }
  func connect(_ p: Peer) {
    close()
    selected = p
    let monitor = NWPathMonitor()
    network = monitor
    monitor.pathUpdateHandler = { [weak self, weak monitor] path in
      let onWiFi = path.usesInterfaceType(.wifi)
      guard path.status == .satisfied else { return }
      Task { @MainActor [weak self, weak monitor] in
        guard let self, let monitor, self.network === monitor else { return }
        defer { self.wifi = onWiFi }
        if let old = self.wifi, old != onWiFi {
          self.failures = 0
          self.begin(p, remote: false)
        }
      }
    }
    monitor.start(queue: DispatchQueue(label: "relay.path"))
    begin(p, remote: false)
  }
  private func begin(_ p: Peer, remote: Bool) {
    resetTransport()
    last = Date()
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = remote ? 10 : 3
    config.urlCredentialStorage = nil
    config.httpShouldSetCookies = false
    let s = URLSession(
      configuration: config, delegate: Pin(remote ? nil : p.pin), delegateQueue: nil)
    session = s
    let url = remote ? "wss://" + (host ?? "") + "/phone" : "wss://" + p.ip + ":49721/session"
    guard let endpoint = URL(string: url) else {
      close()
      return
    }
    var req = URLRequest(url: endpoint)
    req.setValue(
      "Bearer " + (remote ? Wire.auth(p.secret) : p.secret), forHTTPHeaderField: "Authorization")
    let t = s.webSocketTask(with: req)
    let channel = Wire(t, remote: remote)
    task = t
    wire = channel
    t.resume()
    timeout = Task {
      while task === t {
        try? await Task.sleep(for: .milliseconds(250))
        guard task === t else { return }
        let limit: TimeInterval = image == nil && !remote && host != nil ? 2.25 : 10
        if Date().timeIntervalSince(last) > limit {
          lost(p, channel)
          return
        }
      }
    }
    Task {
      do {
        try await channel.open(p.secret)
        guard task === t else { return }
        send(.frame)
        while task === t {
          let packet = try await channel.receive()
          guard task === t else { return }
          switch packet {
          case .data(let data):
            guard let img = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            image = img
            last = Date()
            failures = 0
            send(.frame)
          case .string(let message):
            if message.hasPrefix("Audio") {
              mute()
              alert = message
            } else if message.hasPrefix("Busy:") {
              lost(p, channel)
            } else {
              close()
              alert = message
            }
          @unknown default: break
          }
        }
      } catch { if task === t { lost(p, channel) } }
    }
  }
  private func lost(_ p: Peer, _ channel: Wire) {
    guard wire === channel else { return }
    let retryLocal = image != nil || channel.remote
    resetTransport()
    if !retryLocal && host != nil {
      begin(p, remote: true)
      return
    }
    failures += 1
    if failures > 4 {
      close()
      alert = "Cannot reach this computer. Check Sharing, remote access and your network."
      return
    }
    retry = Task {
      do { try await Task.sleep(for: .seconds(min(failures * 2, 5))) } catch { return }
      guard selected == p else { return }
      begin(p, remote: false)
    }
  }

  private enum Request: String { case frame, mic, mute }
  private func send(_ op: Request) {
    guard let t = wire else { return }
    let obj = ["op": op.rawValue]
    guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
    t.send(.string(String(decoding: d, as: UTF8.self))) { _ in }
  }
  func close() {
    network?.cancel()
    network = nil
    wifi = nil
    failures = 0
    selected = nil
    resetTransport()
  }
  private func resetTransport() {
    retry?.cancel()
    retry = nil
    mute()
    wire = nil
    timeout?.cancel()
    timeout = nil
    task?.cancel(with: .goingAway, reason: nil)
    task = nil
    session?.invalidateAndCancel()
    session = nil
    image = nil
  }
  func toggle() async {
    if speaking {
      mute()
      return
    }
    guard let t = task, let active = wire, image != nil else { return }
    let allowed = await AVAudioApplication.requestRecordPermission()
    guard t === task, !speaking else { return }
    guard allowed else {
      alert = "Allow microphone access in iPhone Settings."
      return
    }
    let v = Voice()
    voice = v
    send(.mic)
    do {
      try v.start(active)
      speaking = true
    } catch {
      mute()
      alert = "Microphone unavailable."
    }
  }
  func mute() {
    if let v = voice {
      v.stop()
      voice = nil
      send(.mute)
    }
    speaking = false
  }
}
struct Scan: UIViewControllerRepresentable {
  var found: (String) -> Void
  final class Handler: NSObject, DataScannerViewControllerDelegate {
    let done: (String) -> Void
    var consumed = false
    init(_ done: @escaping (String) -> Void) { self.done = done }
    func dataScanner(
      _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
      allItems: [RecognizedItem]
    ) {
      for item in addedItems {
        if !consumed, case .barcode(let b) = item, let s = b.payloadStringValue, s.hasPrefix("R1:")
        {
          consumed = true
          dataScanner.stopScanning()
          done(s)
        }
      }
    }
  }
  func makeCoordinator() -> Handler { Handler(found) }
  func makeUIViewController(context: Context) -> DataScannerViewController {
    let v = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
    v.delegate = context.coordinator
    Task { try? v.startScanning() }
    return v
  }
  func updateUIViewController(_ v: DataScannerViewController, context: Context) {}
}
