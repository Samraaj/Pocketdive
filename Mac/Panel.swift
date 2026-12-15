import AppKit
import SwiftUI

let lime = Color(red: 0.76, green: 0.97, blue: 0.43)
let ink = Color(red: 0.055, green: 0.063, blue: 0.075)
struct Panel: View {
  @ObservedObject var m: Model
  @State var pair = false
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Image(systemName: "rectangle.connected.to.line.below").foregroundStyle(lime)
        Text("Relay").font(.system(size: 20, weight: .bold))
        Spacer()
        Text(m.status).font(.system(size: 12, weight: .medium)).foregroundStyle(
          m.running ? lime : .secondary)
        Toggle(isOn: Binding(get: { m.running }, set: { m.share($0) })) { EmptyView() }.fixedSize()
          .padding(.leading, 7).accessibilityLabel("Sharing").toggleStyle(SwitchStyle())
          .controlSize(.small).tint(lime)
      }
      if pair, let qr = m.qr, m.running {
        VStack(spacing: 12) {
          Text("Pair your iPhone").font(.headline)
          Image(nsImage: qr).interpolation(.none).resizable().frame(width: 208, height: 208)
            .padding(10).background(.white, in: .rect(cornerRadius: 12))
          Text("In Relay, tap Pair a computer, then Scan QR code. Keep this code private.")
            .multilineTextAlignment(.center).foregroundStyle(.secondary)
          Button("Done") { pair = false }.buttonStyle(.bordered)
        }.frame(maxWidth: .infinity)
      } else {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 12) {
            Image(systemName: m.connected ? "iphone.gen3" : "desktopcomputer").font(
              .system(size: 26)
            ).foregroundStyle(lime)
            VStack(alignment: .leading, spacing: 3) {
              Text(m.peer).font(.system(size: 15, weight: .semibold)).lineLimit(1)
              Text(m.address).font(.system(size: 12, design: .monospaced)).foregroundStyle(
                .secondary)
            }
            Spacer()
            Text(m.delay).font(.system(size: 12, design: .monospaced)).foregroundStyle(lime)
          }
          Divider()
          HStack {
            Image(systemName: "mic.fill").foregroundStyle(m.voice ? lime : Color.gray)
            Text(m.voice ? "Voice active" : "Microphone off")
            Spacer()
            HStack(spacing: 3) {
              ForEach(0..<18) { i in
                Capsule().fill(i < m.level ? lime : Color.white.opacity(0.14)).frame(
                  width: 4, height: CGFloat([6, 10, 15, 12, 18, 9][i % 6]))
              }
            }
          }
        }.padding(15).background(.white.opacity(0.07), in: .rect(cornerRadius: 15))
        if !m.notice.isEmpty {
          Text(m.notice).font(.callout).foregroundStyle(.orange).fixedSize(
            horizontal: false, vertical: true)
        }
        Button {
          pair = true
        } label: {
          Label("Pair iPhone", systemImage: "qrcode").font(.headline).frame(maxWidth: .infinity)
            .padding(.vertical, 11).background(lime, in: .capsule).foregroundStyle(ink)
        }.buttonStyle(.plain).disabled(m.qr == nil || !m.running).opacity(
          m.qr == nil || !m.running ? 0.45 : 1)
        if m.bridgeHost != nil {
          Toggle(isOn: $m.relayEnabled) {
            HStack {
              Text("Remote access")
              Text(m.bridgeState).font(.caption).foregroundStyle(.secondary)
            }
          }.toggleStyle(SwitchStyle()).help(
            "Prefer a direct local connection. Changing this restarts sharing.")
        }
        row("waveform", "BlackHole 2ch", m.driver ? "Installed" : "Missing")
        Toggle("Switch microphone on Talk", isOn: $m.automatic).toggleStyle(SwitchStyle())
          .controlSize(.small).tint(lime)
        Toggle("Start Skydive on Talk", isOn: $m.autoListen).toggleStyle(SwitchStyle())
        Toggle("Reopen at login", isOn: Binding(get: { m.login }, set: { m.setLogin($0) }))
          .toggleStyle(SwitchStyle()).controlSize(.small).tint(lime)
        Divider()
        HStack {
          #if MOCK
            HStack {
              Text("Controls")
              Image(systemName: "chevron.down").font(.caption)
            }
          #else
            Menu("Controls") {
              Button("Open Skydive  ⌃Space") { m.shortcut(false) }
              Button("Toggle Skydive voice  ⌃⌥Space") { m.shortcut(true) }
              Divider()
              if !m.driver { Button("Install BlackHole…") { m.installDriver() } }
              Button("Screen Recording…") { m.permissions(false) }
              Button("Accessibility…") { m.permissions(true) }
            }.menuStyle(.borderlessButton).fixedSize()
          #endif
          Spacer()
          Button("Quit Relay") { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(
            .secondary)
        }
      }
    }.padding(20).frame(width: 350).background(ink).foregroundStyle(.white).preferredColorScheme(
      .dark
    )
    .onDisappear { pair = false }
    .onChange(of: m.running) { _, _ in pair = false }
  }
  func row(_ icon: String, _ name: String, _ value: String) -> some View {
    HStack {
      Label(name, systemImage: icon)
      Spacer()
      Text(value).foregroundStyle(.secondary)
    }
  }
}
struct SwitchStyle: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      HStack {
        configuration.label
        Spacer(minLength: 0)
        Capsule().fill(configuration.isOn ? lime : Color.white.opacity(0.25)).frame(
          width: 32, height: 19
        )
        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
          Circle().fill(configuration.isOn ? ink : .white).frame(width: 15, height: 15).padding(2)
        }
      }.contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
}
