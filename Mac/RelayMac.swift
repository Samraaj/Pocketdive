import AppKit
import CoreImage
import Darwin
import ServiceManagement
import SwiftUI

func privateAddress() -> String? {
  var first: UnsafeMutablePointer<ifaddrs>?
  guard getifaddrs(&first) == 0, let head = first else { return nil }
  defer { freeifaddrs(head) }
  var candidates = [(String, String)]()
  var cur = first
  while let node = cur {
    let item = node.pointee
    cur = item.ifa_next
    guard item.ifa_flags & UInt32(IFF_UP) != 0, let a = item.ifa_addr,
      a.pointee.sa_family == AF_INET
    else { continue }
    var buffer = [CChar](repeating: 0, count: 64)
    guard getnameinfo(a, socklen_t(a.pointee.sa_len), &buffer, 64, nil, 0, NI_NUMERICHOST) == 0
    else { continue }
    let ip = String(cString: buffer)
    let octets = ip.split(separator: ".").compactMap { Int($0) }
    guard octets.count == 4 else { continue }
    if octets[0] == 10 || ip.hasPrefix("192.168.")
      || (octets[0] == 172 && (16...31).contains(octets[1]))
      || (octets[0] == 100 && (64...127).contains(octets[1]))
    {
      candidates.append((String(cString: item.ifa_name), ip))
    }
  }
  return candidates.first { $0.0 == "en0" }?.1 ?? candidates.first { $0.0.hasPrefix("en") }?.1
    ?? candidates.first?.1
}
func makeCode(_ invitation: String) -> NSImage? {
  guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
  f.setValue(Data(invitation.utf8), forKey: "inputMessage")
  f.setValue("M", forKey: "inputCorrectionLevel")
  guard let raw = f.outputImage else { return nil }
  let img = raw.transformed(by: .init(scaleX: 8, y: 8))
  guard let cg = CIContext().createCGImage(img, from: img.extent) else { return nil }
  return NSImage(cgImage: cg, size: img.extent.size)
}
@MainActor final class Model: ObservableObject {
  @Published var running = false
  let bridgeHost = Bundle.main.object(forInfoDictionaryKey: "RelayBridgeHost") as? String
  @Published var bridgeState = "Off"
  @Published var relayEnabled =
    UserDefaults.standard.object(forKey: "relayEnabled") as? Bool ?? true
  {
    didSet {
      UserDefaults.standard.set(relayEnabled, forKey: "relayEnabled")
      if running {
        stop()
        share(true)
      }
    }
  }
  @Published var connected = false
  let listening = Listening()
  @Published var autoListen = UserDefaults.standard.object(forKey: "autoListen") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(autoListen, forKey: "autoListen")
      if !autoListen { listening.finish() } else if voice { listening.start(remote: true) }
    }
  }
  @Published var voice = false
  @Published var level = 0
  @Published var delay = ""
  @Published var address = privateAddress() ?? "No private network"
  @Published var peer = Host.current().localizedName ?? "This Mac"
  @Published var notice = ""
  @Published var driver = Inputs.cable != nil
  @Published var login = SMAppService.mainApp.status == .enabled
  @Published var qr: NSImage?
  @Published var automatic = UserDefaults.standard.object(forKey: "automatic") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(automatic, forKey: "automatic")
      route()
    }
  }
  var status: String { running ? (connected ? "Connected" : "Sharing") : "Off" }
  var child: Process?
  var input: Pipe?
  var updateIcon: (() -> Void)?
  var testMode = false
  func refresh() {
    driver = Inputs.cable != nil
    login = SMAppService.mainApp.status == .enabled
    if notice.hasPrefix("Allow Screen Recording") && AXIsProcessTrusted()
      && CGPreflightScreenCaptureAccess()
    {
      notice = ""
    }
    if !running { address = privateAddress() ?? "No private network" }
    if !driver && notice.isEmpty {
      notice =
        FileManager.default.fileExists(atPath: "/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver")
        ? "Restart your Mac to finish audio setup."
        : "Install BlackHole from Controls to send voice."
    }
  }
  func installDriver() {
    guard !driver, let url = Bundle.main.url(forResource: "BlackHole2ch", withExtension: "pkg")
    else { return }
    NSWorkspace.shared.open(url)
  }
  func offerDriver() {
    guard !driver,
      !FileManager.default.fileExists(atPath: "/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver"),
      !UserDefaults.standard.bool(forKey: "driverAsked")
    else { return }
    UserDefaults.standard.set(true, forKey: "driverAsked")
    let a = NSAlert()
    a.messageText = "Set up iPhone voice?"
    a.informativeText =
      "Relay includes the signed BlackHole 2ch installer. It requires administrator approval and a restart. You can also install it later from Controls."
    a.addButton(withTitle: "Open Installer")
    a.addButton(withTitle: "Later")
    if a.runModal() == .alertFirstButtonReturn { installDriver() }
  }
  func route() {
    if testMode { return }
    if !voice { listening.finish() }
    if voice && automatic {
      if !Inputs.activate() { notice = "Couldn’t select BlackHole. Check Sound → Input." }
    } else {
      Inputs.restore()
    }
  }
  func clearSession() {
    voice = false
    route()
    level = 0
    delay = ""
    connected = false
    peer = Host.current().localizedName ?? "This Mac"
    address = privateAddress() ?? "No private network"
    updateIcon?()
  }
  func stop() {
    let p = child
    child = nil
    try? input?.fileHandleForWriting.close()
    input = nil
    if p?.isRunning == true { p?.terminate() }
    bridgeState = "Off"
    qr = nil
    running = false
    clearSession()
  }
  func share(_ on: Bool) {
    notice = ""
    guard on else {
      UserDefaults.standard.set(false, forKey: "resumeSharing")
      stop()
      return
    }
    guard child == nil else { return }
    guard let ip = testMode ? "127.0.0.1" : privateAddress() else {
      notice = "Connect to a private network and try again."
      return
    }
    address = ip
    let p = Process()
    let pipe = Pipe()
    let control = Pipe()
    p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/relay-host")
    p.arguments = testMode ? ["-panel", "-demo"] : ["-panel", "-ip", ip]
    if !testMode, relayEnabled, let bridgeHost {
      bridgeState = "Connecting…"
      p.arguments = ["-panel", "-ip", ip, "-bridge", "wss://" + bridgeHost]
    }
    p.standardOutput = pipe
    p.standardInput = control
    p.standardError = FileHandle.nullDevice
    p.terminationHandler = { [weak self] task in
      Task { @MainActor in
        guard let self, self.child === task else { return }
        self.stop()
        self.notice =
          "Couldn’t run the host. Stop any Terminal copy of Relay and check Keychain access, then turn sharing on again."
      }
    }
    do {
      try p.run()
      child = p
      input = control
      Task { [weak self] in
        do {
          for try await line in pipe.fileHandleForReading.bytes.lines {
            guard let self, self.child === p else { return }
            self.event(line)
          }
        } catch { if self?.child === p { self?.stop() } }
      }
    } catch { notice = "The host helper couldn’t start. Reinstall Relay." }
  }
  func event(_ line: String) {
    let parts = line.split(separator: " ", maxSplits: 1)
    guard parts.count == 2 else { return }
    let value = String(parts[1])
    switch parts[0] {
    case "ready":
      qr = makeCode(value)
      if !testMode { UserDefaults.standard.set(true, forKey: "resumeSharing") }
      running = true
      updateIcon?()
      if !testMode && (!CGPreflightScreenCaptureAccess() || !AXIsProcessTrusted()) {
        notice = "Allow Screen Recording and Accessibility in Controls before connecting."
      }
    case "bridge":
      switch value {
      case "ready": bridgeState = "Ready"
      case "denied": bridgeState = "Not enrolled"
      case "invalid": bridgeState = "Invalid address"
      default: bridgeState = "Reconnecting…"
      }
    case "session":
      if value == "-" {
        clearSession()
      } else {
        peer = value == "Cloudflare" ? "iPhone · Remote" : "iPhone · Local"
        address = value == "Cloudflare" ? "Cloudflare" : value
        connected = true
        updateIcon?()
      }
    case "voice":
      voice = value == "1"
      level = 0
      route()
      if voice && autoListen && !testMode { listening.start(remote: true) }
      updateIcon?()
    case "peak": level = min(18, Int(18 * sqrt(Double(value).map { $0 / 32768 } ?? 0)))
    case "delay": delay = value + " ms"
    case "error":
      switch value {
      case "audio": notice = "Voice unavailable. Check BlackHole in Controls."
      case "access": notice = "Allow Relay in Accessibility, then retry."
      default: notice = "Allow Relay in Screen Recording, then quit and reopen Relay."
      }
    default: break
    }
  }
  func setLogin(_ enabled: Bool) {
    do {
      if enabled {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
      refresh()
      if SMAppService.mainApp.status == .requiresApproval {
        notice = "Approve Relay in System Settings → Login Items."
      }
    } catch { notice = "Install Relay in Applications to use Open at login." }
  }
  func permissions(_ access: Bool) {
    if access {
      _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    } else {
      _ = CGRequestScreenCaptureAccess()
    }
    let key = access ? "Accessibility" : "ScreenCapture"
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + key)!)
  }
  func shortcut(_ voice: Bool) {
    guard AXIsProcessTrusted() else {
      notice = "Allow Accessibility in Controls to send shortcuts."
      return
    }
    if voice {
      listening.toggle()
      return
    }
    NSApp.hide(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
      for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: down)
        e?.flags = .maskControl
        e?.post(tap: .cghidEventTap)
      }
    }
  }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  let model = Model(), pop = NSPopover()
  var item: NSStatusItem!
  func applicationDidFinishLaunching(_ n: Notification) {
    model.testMode = CommandLine.arguments.contains("--self-test")
    if model.testMode {
      model.share(true)
      DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
        let m = self.model
        let ready = m.running && m.qr != nil && m.driver == (Inputs.cable != nil)
        m.event("session 127.0.0.1")
        m.event("delay 23")
        m.event("voice 1")
        m.event("peak 16384")
        let meter = m.connected && m.voice && m.level > 0 && m.delay == "23 ms"
        m.event("session -")
        let ok = ready && meter && !m.connected && !m.voice && m.level == 0 && m.delay.isEmpty
        print("BlackHole detected:", m.driver)
        self.model.stop()
        print(ok ? "PASS: helper, pipe, ready and QR" : "FAIL")
        exit(ok ? 0 : 1)
      }
      return
    }
    model.listening.report = { [weak self] text in self?.model.notice = text }
    if !model.listening.register() {
      model.notice = "Control–Option–Space is in use by another app."
    }
    Inputs.restore()
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.target = self
    item.button?.action = #selector(toggle)
    model.updateIcon = { [weak self] in self?.icon() }
    icon()
    pop.behavior = .transient
    pop.animates = false
    pop.contentViewController = NSHostingController(rootView: Panel(m: model))
    model.offerDriver()
    if (model.login || CommandLine.arguments.contains("--resume"))
      && UserDefaults.standard.bool(forKey: "resumeSharing")
    {
      model.share(true)
    } else {
      toggle()
    }
  }
  func icon() {
    item.button?.image = NSImage(
      systemSymbolName: model.voice
        ? "mic.fill"
        : model.connected
          ? "iphone.gen3"
          : model.running ? "rectangle.connected.to.line.below" : "rectangle.dashed",
      accessibilityDescription: "Relay")
    item.button?.toolTip = "Relay · " + model.status
  }
  @objc func toggle() {
    if pop.isShown {
      pop.performClose(nil)
      return
    }
    model.refresh()
    if let b = item.button {
      pop.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
      pop.contentViewController?.view.window?.makeKey()
    }
  }
  func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !pop.isShown { toggle() }
    return true
  }
  func applicationWillTerminate(_ n: Notification) { model.stop() }
}
@main struct Main {
  @MainActor static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
  }
}
