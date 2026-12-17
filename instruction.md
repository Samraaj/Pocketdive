# INSTRUCTION.md — Aiyako

> Working instructions for the Aiyako fork (our clone of Pocketdive).
> For humans and AI collaborators.
> Last updated: 2026-12-17

---

## 0. Repo status (read this first)

We maintain **our own clone/fork** of Pocketdive as the Aiyako project.

| Fact | Detail |
|------|--------|
| Upstream base | Pocketdive 0.5.3 (main) |
| Our copy | Fork at `git@github.com:Nairobytes-Tech/myai.git`; work is on branch `linux-host` |
| Current naming in tree | Still `pocketdive` (module `pocketdive.local/host`, web package `pocketdive`) |
| Instruction file | Committed as lowercase `instruction.md`; uppercase `INSTRUCTION.md` stays deferred with the full rename |
| Go toolchain | Locally `/usr/local/go/bin/go` (go1.27.5); upstream checks ask 1.26.12 or newer |

**Policy:** Do not mass-rename to `aiyako` until Linux screen + virtual mic work is proven with an agent. Rename is a deliberate milestone, not step zero.

### Linux branch status (2026-12-17)

- `Host/native_linux.go` implements X11 display capture through the existing JPEG path and moves phone PCM into a PipeWire null sink named **Aiyako Phone Mic**.
- `Host/cli.go` plus the `-cli` flag in `Host/main.go` print a QR and ask for the phone’s six digits. The user reported that real phone pairing succeeded.
- Opensky is the first Linux agent being validated and stays a **separate app**. Its AppImage, model cache, logs, settings and live pairing data are not part of this repository.
- Local Ollama with `qwen3-vl:2b-instruct` loads and answers text prompts. This host’s test machine is CPU-only, so screenshot requests are slow and can be cancelled into a 500 before completion.
- Simulated checks are `go test -race ./...`, `go vet ./...`, `go build` and a synthetic `-cli -demo -local-pair` smoke run. They do not prove end-to-end speech, Opensky/Whisper behavior, real display capture or Windows behavior.

---

## 1. What Aiyako is

**Aiyako** is our multi-OS fork of Pocketdive.

Core product:

- **Phone browser** = control surface
- Secure **pairing** to a desktop/laptop host
- Live **screen / camera / voice bridge** so a computer-use agent can see and hear what the user shows
- Strong privacy defaults: **no remote input injection from the phone by default**

Goal of the fork: make the **host cross-platform**, with **Ubuntu first**, and keep the agent layer **pluggable** (official Skydive on Mac + open computer-use clients elsewhere).

**Not in scope for this fork:** Muse/OpenClaw-style personal chat agents, notes/goals/Deep Agents product work. That was a previous direction. This repo is a **phone ↔ machine bridge for computer-use agents**.

---

## 2. What we inherit (and keep)

| Piece | Action | Notes |
|-------|--------|--------|
| Phone web client (`Web/`) | **Keep almost unchanged** | WebRTC + Web Crypto + AudioWorklet; Chrome/Firefox on Android/iOS |
| Go host (`Host/`) | **Primary portable core** | WebRTC, capture pipeline, mic routing, pairing |
| Mac menu app (`Mac/`) | **Mac backend only** | ScreenCaptureKit, Accessibility, BlackHole |
| Pairing flow | **Keep** | Short-lived QR + six-digit confirmation; desktop Chrome fallback |
| Screen stream model | **Keep** | JPEG frames over data channel by default |
| Phone camera path | **Keep** | Phone → host |
| Voice pattern | **Keep** | PCM → virtual mic |
| Privacy posture | **Keep and strengthen** | No phone→desktop input injection by default; recovery keys; session isolation |
| License | **GPL-3.0-only** | Preserve upstream license notices |

**Portable today:** Go host + web client
**Working on `linux-host`:** X11 capture, terminal pairing, PipeWire PCM sink
**Still missing for our target:** Wayland/portal capture, reliable agent-visible Linux source, Whisper wiring, Linux packaging

### Known tree gaps vs this plan

- Native backends now: `native_darwin.go`, `native_windows.go` and experimental `native_linux.go`
- No portal / Wayland capture path; Linux capture is X11-only
- Linux voice creates a null sink and monitor, but WirePlumber may not expose it as a source to the agent
- No `cmd/aiyako-host` or `aiyako` CLI (`setup` / `start` / `pair` / `status`); only the host’s `-cli` flag
- No agent-agnostic host contract beyond “whatever Skydive expects on Mac”
- No Linux `.deb` / systemd user unit
- Docs and branding still mostly Pocketdive / Mac / Skydive-focused
- Opensky, Ollama and Whisper are external setup; this repo only supplies screens, camera and phone voice

These gaps define the remaining work, not blockers to validating the Linux bridge.

---

## 3. Execution order (do not reorder)

Work **on the clone**. Prefer a branch such as `linux-host` until the first vertical slice is proven.

| Step | Goal | Done when |
|------|------|-----------|
| **1** | Map native interface | Done: `capture`, `captureDisplay`, `play`, `stopAudio`, `takeRenderPeak`, `cableAvailable` |
| **2** | Linux screen capture | Done for X11: existing phone client path with JPEG frames; Wayland/portal still open |
| **3** | Linux virtual mic | Partial: null sink receives phone PCM; agent-visible source / Whisper path still needs verification |
| **4** | Pairing on Linux | Done: QR and six-digit flow via `-cli`; user reported a successful real pairing |
| **5** | Thin CLI | Partial: `-cli` provides pair/session/quit; no `setup` / `status` commands yet |
| **6** | Packaging | Pending: `.deb` or single binary + dependency checks + optional systemd user unit |
| **7** | Rename + land this file | Pending: module/docs/branding → Aiyako; lowercase `instruction.md` landed early as branch source of truth |

**First real milestone:** Ubuntu host + existing phone client + screen + camera + virtual mic, end-to-end. X11 bridge and pairing are in place; agent-side voice remains the open part.

### Explicit non-priorities until step 4 works

- Full product rename / `go.mod` rewrite
- Windows path work
- Multi-agent framework
- Self-hosted TURN (optional later)
- File/clipboard bridge
- Native Android companion
- Input injection from phone

---

## 4. Multi-OS strategy

### Phase 1 — Ubuntu (current)

1. Reuse phone web client (branding only when we rename).
2. Extend Go host with Linux backends:
   - **Capture:** X11 is implemented via the existing screenshot/JPEG path. Portal + PipeWire for Wayland is still the preferred next step.
   - **Audio:** the current backend creates a PipeWire null sink (`aiyako-phone-mic`, described as **Aiyako Phone Mic**) and writes 24 kHz mono phone PCM to it. Some agents only see the sink’s monitor and need an explicit remap; do not change the user’s default source without permission.
   - **Shell:** minimal `-cli` is implemented; optional tray and full `setup` / `status` commands come later.
3. Pairing & WebRTC: reuse existing Go host logic — do not reimplement.
4. Validate with an external agent. Opensky 0.8.0 on X11 needs `xdotool`; Linux voice needs local Whisper; local Ollama `qwen3-vl:2b-instruct` works for text/vision on the test machine but CPU vision is slow.
5. Packaging after AV works: binary or `.deb` with deps on `pipewire`, `xdg-desktop-portal`, optional appindicator.

### Phase 2 — Other platforms

- **Mac:** keep upstream path as one backend.
- **Windows:** DXGI + WASAPI when Linux path is stable (existing `native_windows.go` is a starting point only).

### Agent model

Treat the agent as **pluggable**:

- Official Skydive (Mac)
- Opensky (first Linux validation target, separate app; do not bundle its AppImage or settings)
- Open clients (opendyv, freefall, OpenSkydive-style, etc.)
- Future local or other cloud computer-use agents

Host contract to aim for (minimal):

- Screen frames (existing JPEG/data-channel path)
- Virtual mic fed by phone PCM
- Session status (paired / listening / muted / ended)

Do **not** hard-wire the host to one closed agent.

---

## 5. Product principles

1. Phone is the **control surface**, not a full remote desktop.
2. Host is **multi-OS**; Ubuntu is first-class.
3. Bridge is **agent-agnostic** (vision + voice in; no assumed agent UI).
4. **Privacy by default** — no mouse/keyboard injection from the phone unless later designed and gated.
5. Pairing can stay on upstream service initially; **self-hosted pairing/TURN** is an option later.
6. Stay **GPL-3.0-only**; document third-party audio/video deps.

---

## 6. Feature roadmap (after Linux AV works)

### Core

- [x] Ubuntu-first multi-OS host (X11 CLI bridge)
- [ ] Agent-agnostic voice bridge (phone → agent-visible source)
- [ ] Optional self-hosted pairing
- [ ] Stronger recovery / away mode (session across network blips; explicit keep-awake)

### Quality of life

- [ ] Multi-display switch without full re-pair
- [ ] Optional H.264/AV1 path with JPEG fallback
- [ ] Better phone “show camera” window UX
- [ ] User-gated file drop / clipboard bridge
- [ ] Clearer recovery-key re-pair UX
- [ ] Optional native Android companion (same protocol)

### Agent / training

- [ ] Training mode: record voice + screen + agent actions
- [ ] Side-by-side open vs official agent runs from phone
- [ ] Reliable listening / muted / thinking status across backends
- [ ] One-tap stop + restore mic/input (Linux + Mac)

### Safety

- [ ] Permission model + audit log of what the phone could see/hear
- [ ] End session + wipe recovery key from either side
- [ ] Verified / reproducible builds where practical

---

## 7. Target layout (evolve toward this; don’t force on day one)

```text
aiyako/   # name after rename milestone
  cmd/
    aiyako-host/
    aiyako/                 # CLI: setup | start | pair | status
  internal/
    capture/                # portal | x11 | wayland | sck | dxgi
    audio/                  # virtual source backends
    webrtc/
    pair/
    session/
  web/                      # phone client (from Pocketdive Web/)
  packaging/
    deb/
    systemd/
  docs/
  LICENSE                   # GPL-3.0-only
  README.md
  INSTRUCTION.md
```

Until rename, keep working inside the Pocketdive-shaped tree and add Linux files beside existing `native_*.go` patterns.

Suggested CLI (post step 5):

```bash
aiyako setup      # virtual audio + portal checks
aiyako start
aiyako pair
aiyako status
```

---

## 8. How to work on the clone

1. **Branch first** — e.g. `linux-host`; avoid drive-by renames on `main`.
2. **Match existing native patterns** — mirror darwin/windows boundaries; don’t invent a parallel architecture.
3. **Vertical slices** — screen frames to phone before perfect abstraction.
4. **Permissions are part of the feature** — portal denials and missing PipeWire must fail with clear messages.
5. **Do not add input injection** without an explicit safety design reviewed for this fork.
6. **Preserve GPL-3.0-only** and upstream notices when copying files.
7. **AI collaborators:** prefer small diffs against the live host; no greenfield rewrite of WebRTC/pairing.

Current branch checks:

```sh
(cd Host && /usr/local/go/bin/go test -race ./... && /usr/local/go/bin/go vet ./...)
(cd Host && /usr/local/go/bin/go build -trimpath -o /tmp/aiyako-host .)
timeout 3s /tmp/aiyako-host -cli -demo -local-pair 2>/dev/null | awk '/Aiyako host \(Linux CLI\)/{found=1} END{exit !found}'
```

These are synthetic build, vet, test and terminal-start checks; the smoke command consumes its output without printing the QR or link and does not complete a pairing. They leave real pairing, audio, login and privacy settings alone.
 A real pairing check uses `/tmp/aiyako-host -cli`, a private QR scan and the phone’s six digits; keep all of it out of logs and commits.

**Definition of done (Linux host feature):**
Works on Ubuntu with the **existing** phone client; an external agent can select the phone voice path; setup steps documented; missing portal/audio rights produce actionable errors.

---

## 9. Non-goals (current phase)

- Rewriting the phone web client
- Shipping a personal AI assistant product inside this repo
- Default remote keyboard/mouse control from the phone
- Waiting for official Skydive on Linux
- Cloud-required pairing for the first Linux proof
- Windows polish before Linux AV works
- Early full rebrand that breaks imports and docs for no runtime gain

---

## 10. Open decisions (track explicitly)

- How to expose the PipeWire monitor as an agent-visible source without changing user defaults
- Whisper setup path for Opensky Linux voice and whether it stays user-managed
- CLI-only vs tray + local pair page for v1 Linux UX
- When to enable self-hosted TURN by default vs optional
- Whether file/clipboard lands in v1 or v1.1
- Exact timing of hard rename + public Aiyako remote (after step 4–5 recommended)

---

## 11. One-line summary

**Aiyako is our GPL fork of Pocketdive: phone browser as secure control surface, Ubuntu-first host, agent-agnostic screen/camera/voice bridge for Skydive and open computer-use clients — X11 CLI pairing landed on `linux-host`, agent-visible voice and rename still pending.**
