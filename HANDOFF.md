# Relay 0.4 · Handoff for Samraaj’s agent

**Goal** — Run Relay on Samraaj’s own Mac and iPhone, verify the connection, then make changes on a branch. The Mac streams its primary display. The phone shows a landscape viewer with Close and Mute/Unmute. Skydive can act on voice commands. Touch gestures stay on the phone.

## 1. Get a working tree

Accept the GitHub invitation, then clone the private repository with the GitHub account that has access.

```sh
gh repo clone akhchandan/relay
cd relay
git switch -c samraaj/dev
```

Use a separate branch for each change. Push with `git push -u origin HEAD` and open a pull request against `main` so the other developer can review it. The original source snapshot is tagged `v0.3.0`. Use the latest `main` for new work.

If you already cloned the offline bundle, run `git remote -v` first. Replace a local bundle origin with `git remote set-url origin https://github.com/akhchandan/relay.git`, or use `git remote add origin https://github.com/akhchandan/relay.git` if you removed it. Then run `git fetch origin`. Keep any changes on a branch and merge `origin/main` before opening your pull request.

## 2. Build without sharing the Mac

Use Apple silicon, macOS 14 or newer, full Xcode with its first launch complete, and Go 1.25 or newer. The reference environment used macOS 27.3, Xcode 27.3, and Go 1.25.7. For the iOS simulator, install an iPhone runtime in Xcode. The phone deployment target is iOS 18.

```sh
xcodebuild -version
go version
bash setup-mac.sh
```

The script checks the Go modules, tests and vets the host, downloads BlackHole 2ch 0.7.1 from Existential Audio over HTTPS, checks its pinned SHA-256 and Apple installer signature, and builds the menu app and installer. Its self-test runs a temporary synthetic host on loopback. It does not install software, grant permissions, or enable desktop sharing. Look for **PASS** and the output folder under `dist/release.*/`. A driver detection result of false is expected before installation.

The default Mac build uses an ad hoc signature. For a consistent development identity across rebuilds, use `RELAY_SIGNER="Apple Development: …" bash setup-mac.sh` with an exact identity from `security find-identity -v -p codesigning`. The outer package is a local development installer with no Developer ID signature or notarization. Do not disable Gatekeeper. Build the app locally and use the app directly if necessary. The original driver installer remains intact inside the app.

If the download is unavailable, set `BLACKHOLE_PKG` to an absolute path to the original [BlackHole 2ch 0.7.1 package](https://existential.audio/downloads/BlackHole2ch-0.7.1.pkg). If the digest changes, check the upstream release and signature before updating both checks. The handoff excludes the vendor binary. Review upstream terms before distributing any generated installer.

**Optional simulator demo** — From the source root run `bash Demo.command`. The script builds the standalone helper on first use and launches a synthetic desktop. Press Return in that terminal to end the demo. Its localhost invitation is temporary. Use it to test layout and gestures without granting desktop permissions. Stop it before running another self-test. After Go changes, rebuild the helper with `(cd Host && go build -trimpath -o ../RelayHost-Mac .)`.

## 3. Run the Mac app

1. Quit older Relay copies and stop Terminal hosts on the same IP. Choose one installation route. Open the generated `Relay-Installer.pkg`, or copy the built `Relay.app` to Applications. Open Relay from Applications. It lives in the menu bar.
2. If BlackHole is missing, first launch offers the included vendor installer. Let Samraaj review its terms, authenticate, and restart if requested. Reopen Relay. Start with a physical microphone selected in Sound → Input and keep normal speakers selected for output.
3. Switch on Sharing. Allow local network access if prompted. Use Controls to grant Screen Recording for viewing. Skydive automation needs Accessibility access to its launcher. On newer macOS this appears under Privacy & Security → System & App Protection Override. Full desktop control is powerful. Explain the scope to Samraaj and let him approve the relevant permissions. If macOS relaunches Relay, recheck Sharing.
4. For voice, open Skydive in ChatGPT on the Mac and confirm local voice access works. Leave it muted before testing. Enable **Switch microphone on Talk** and **Start Skydive on Talk** in Relay. The integration recognizes English accessibility labels and tries Control–Space when the launcher is hidden. A customized launcher shortcut or changed labels can break this. Viewing works independently of Skydive.
5. Leave **Reopen at login** off unless requested. Enabling it can also resume the last sharing state at login. Turn Sharing off to end access.

## 4. Install on Samraaj’s iPhone

Open `Relay.xcodeproj` in Xcode. Add Samraaj’s Apple Account under Xcode Settings → Apple Accounts. In the Relay target’s Signing & Capabilities panel choose his team, keep automatic signing on and replace the placeholder bundle identifier with a unique identifier he controls. Keep that identifier stable for subsequent updates. No original developer profile or signing key is needed.

Pair the iPhone in Xcode Device Hub. On iOS 27 with Xcode 27, try Pair Nearby Device on the same Wi-Fi. A cable also works. Enable Developer Mode, confirm trust on the phone, select the physical phone as the run destination, and press Command-R. If iOS requests developer trust, verify the identity under Settings → General → VPN & Device Management. Personal-team installs may need periodic re-signing.

## 5. Verify the real session

| Check | Expected result |
| --- | --- |
| Pair | On Mac choose Pair iPhone. In Relay on the phone choose Pair a computer → Scan QR code. Check the host name and IP before saving. |
| Connect | Tap the saved Mac. The display rotates 90° inside the portrait app. The Mac panel shows the peer and round-trip delay. |
| View | Single taps do nothing. Pinch up to 6×, drag to pan, double-tap to fill or reset. The Mac cursor must not move in response. |
| Talk | Tap the crossed-out mic. Grant phone microphone access. Verify BlackHole becomes Mac input, the meter moves during speech and Skydive says Listening. Try a harmless command such as “Open Notes.” |
| Mute | Mute on the phone and check Skydive reports muted. Verify the prior physical input returns. Repeat by closing the session while live. Check manually if Skydive's button cannot be located. |
| Shortcut | Control–Option–Space on an external iPhone keyboard toggles Talk in a session. The same shortcut on the Mac toggles Skydive on its current input. It cannot activate the phone microphone. |
| Disconnect | X closes the session. Select another saved computer from the list. Backgrounding the app disconnects. |

### Connection and privacy boundaries

For direct connections, both devices need a direct route to one private IPv4 address on TCP 49721. Prefer the same trusted Wi-Fi for initial setup. An existing VPN may work if the selected address is reachable. For optional remote access, follow the [personal Worker guide](Cloud/README.md). The phone tries the saved LAN address first and retries it when Wi-Fi connectivity changes. Remote access maintains an outbound standby connection even during direct use. Do not port-forward the host. The Mac prefers en0, then another en interface, then another eligible address. After a network change, toggle Sharing and pair again if the address changed.

A QR or R1 invitation contains a **reusable bearer credential** and certificate pin. Never send one in chat or commit it. The host uses the OS credential store. The iPhone uses its device-only Keychain. Forgetting a host removes the phone’s local copy only. To revoke all invitations, stop sharing, then run the standalone helper locally with `-ip YOUR_PRIVATE_IP -reset -pair` after confirming the reset with the owner. Keep its output private, stop it with Control-C, restart menu sharing and re-pair. After resetting, replace the old Worker enrollment too. One authenticated session is allowed at a time across both routes.

The iOS app is view-only for touch input. The Mac menu host drops legacy pointer and keyboard requests. **The separate command-line hosts still accept legacy control commands.** Skydive can act on spoken instructions. Other apps using the default microphone can receive the forwarded audio. There is no return audio. This prototype has not had an independent security audit.

## 6. Change the code

| Files | Responsibility |
| --- | --- |
| `Relay.swift`, `Link.swift` | SwiftUI device list, rotated scroll view, local gestures, QR scan, Keychain, pinned WebSocket and microphone conversion. |
| `Relay.xcodeproj`, `Info.plist` | iOS target, signing, camera, microphone and network descriptions. The macOS app builds separately. |
| `Mac/RelayMac.swift`, `Mac/Panel.swift` | SwiftUI menu bar, helper lifetime, QR rendering, status events, login and permissions. |
| `Mac/Listening.swift`, `Mac/Audio.swift` | Skydive button matching, global shortcut, Core Audio input selection and restoration. |
| `Mac/build.sh`, `setup-mac.sh` | Compile, sign, package the host, and validate BlackHole. The helper exits when the parent pipe closes. |
| `Host/main.go`, `Host/main_test.go` | TLS, shared credential, one peer, message validation, panel filtering, telemetry and synthetic test host. |
| `Host/native_darwin.go`, `Host/host_darwin.m`, `Host/native_windows.go` | OS capture, legacy input, and virtual audio endpoints. |

On the LAN the phone opens a pinned TLS WebSocket at `/session`. It sends JSON operations `frame`, `mic` and `mute`. Host-to-phone binary messages are JPEG frames, capped at 15 fps. Phone-to-host binary messages are mono 24 kHz signed 16-bit little-endian PCM. The Mac helper emits status lines over a private pipe. Its ready line contains the invitation. Keep it out of logs. When changing the protocol, check both parsers and the existing tests.

### Regression checks

```sh
(cd Host && go test -race ./... && go vet ./...)
xcodebuild -quiet -project Relay.xcodeproj -scheme Relay -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/ios" \
  CODE_SIGNING_ALLOWED=NO build
bash setup-mac.sh
```

A generic iOS build checks compilation only. Use the simulator for gesture layout, then a real phone for voice and camera. Rebuild the Mac app after any helper change. Preserve the existing host identity when updating. If a shortcut does nothing, check for a global hotkey conflict and verify the current English labels in Listening.swift. If BlackHole is installed but absent from Core Audio, restart first. If the app is installed but unreachable, check the selected address, the Sharing switch, local network permission, and whether another phone owns the session.

### Windows

On Windows x64 with Go installed, run from the source root in PowerShell.

```powershell
Set-Location Host
go build -trimpath -o ..\RelayHost-Windows.exe .
Set-Location ..
.\RelayHost-Windows.exe
.\RelayHost-Windows.exe -ip YOUR_PRIVATE_IP -pair
```

Replace the placeholder with a listed private address. Windows voice requires VB-CABLE separately with CABLE Output selected as the recording input. This host does not implement the Mac Skydive integration. The Windows target has been cross-compiled only.

## Evidence and limits

The original devices ran the v0.3 iPhone and Mac apps. A silent authenticated test session triggered Skydive Listening and mute and restored the previous input. The Mac helper self-test uses synthetic data. Recheck real speech, hardware shortcuts, login launch, permissions, and a fresh driver installation on Samraaj’s machine. Do not infer those results from the local build.
