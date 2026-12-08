# Antigravity iOS Remote

A native SwiftUI iOS / iPadOS client with a clean native glassmorphism UI, paired with a zero-dependency Node.js host bridge that wraps the unmodified official **Antigravity CLI (`agy`)**.

## Architecture

```text
iPhone / iPad (SwiftUI + URLSession SSE)
        │  HTTPS + Bearer Token (via Tailscale / Cloudflare Tunnel / LAN)
        ▼
Host Bridge (bridge/src/server.mjs — Node.js 18+, zero npm deps)
        │  spawns unmodified `agy --output-format stream-json`
        ▼
Official Antigravity CLI Runtime (`agy`)
```

- **ToS-friendly design:** Never reads or extracts Antigravity OAuth tokens; drives only the official unmodified `agy` CLI runtime.
- **100% Native SwiftUI:** Uses standard Apple components (`NavigationSplitView`, `List`, `Form`, `Section`, `ContentUnavailableView`, `DisclosureGroup`, `Menu`, `Picker`, `LabeledContent`, `TextField`, `SecureField`) layered with native SwiftUI materials (`.ultraThinMaterial`, `.thinMaterial`, `.regularMaterial`) and `.presentationBackground(.ultraThinMaterial)`. No custom controls or third-party Swift packages.

---

## Project Layout

```text
antigravity-ios-remote/
├── AGENTS.md                 # Guidelines for AI coding agents
├── README.md
├── bridge/                   # Zero-dependency Node.js HTTP + SSE bridge
│   ├── package.json
│   ├── src/
│   │   ├── server.mjs        # HTTP + SSE API & Bearer auth
│   │   ├── agy-runner.mjs    # Unmodified `agy` CLI runner & stream-json parser
│   │   ├── discovery.mjs     # Local CLI & Desktop conversation transcript sync
│   │   └── store.mjs         # Token & conversation persistence (bridge/data/)
│   └── test/smoke.mjs        # End-to-end smoke test against local `agy`
└── ios/                      # Native SwiftUI app (iOS 17+, Swift 5.9+)
    ├── AntigravityRemote.xcodeproj/
    ├── project.yml           # Optional XcodeGen spec
    └── AntigravityRemote/
        ├── App/
        ├── Models/
        ├── Services/
        ├── Views/
        └── Resources/
```

---

## 1. Run the Host Bridge (Windows / macOS / Linux)

### Prerequisites
- **Node.js 18+**
- **Antigravity CLI (`agy`)** installed and signed in (`agy models` works)

### Start the Bridge

```bash
cd bridge
node src/server.mjs
```

On first run, the bridge automatically generates a 32-character base64url auth token in `bridge/data/bridge-config.json` (gitignored) and prints:
- `Listen`: `http://127.0.0.1:8787`
- `Auth Token`: `<your-secret-token>`
- `Pairing URI`: `antigravity-remote://connect?url=...&token=...`

### Environment Variables (Optional)

| Variable | Default | Description |
| --- | --- | --- |
| `BRIDGE_HOST` | `127.0.0.1` | Bind interface (use `0.0.0.0` for direct LAN / Tailscale IP access) |
| `BRIDGE_PORT` | `8787` | Listening port |
| `BRIDGE_TOKEN` | Auto-generated | Override the persisted Bearer auth token |
| `BRIDGE_DATA_DIR` | `bridge/data` | Directory for `bridge-config.json` and `conversations.json` |
| `AGY_BIN` | `agy` | Path to the official `agy` binary if not on `PATH` |

### Verify the Bridge

```bash
cd bridge
node test/smoke.mjs
```

### Expose Securely to Your iPhone

**Recommended — Tailscale Serve (automatic HTTPS, private to your tailnet):**

```bash
tailscale serve https / http://127.0.0.1:8787
```

Enter your Tailscale HTTPS URL (e.g., `https://my-pc.tailnet-name.ts.net`) and bridge token in the iOS app.

**Alternative — Cloudflare Tunnel (zero-open-ports HTTPS):**

```bash
cloudflared tunnel --url http://127.0.0.1:8787
```

**Alternative — Local Wi-Fi / Tailscale IP directly (PowerShell):**

```powershell
$env:BRIDGE_HOST = "0.0.0.0"
$env:BRIDGE_PORT = "8787"
node src/server.mjs
```

---

## 2. Build & Run the Native iOS App (on macOS with Xcode)

1. Clone this repository on a Mac with **Xcode 16+** (iOS 17.0+ deployment target):
   ```bash
   git clone https://github.com/leo-elstin/antigravity-ios-remote.git
   cd antigravity-ios-remote
   ```
2. Open `ios/AntigravityRemote.xcodeproj` in Xcode (or regenerate with `xcodegen generate` from `ios/project.yml`).
3. Select the **AntigravityRemote** target → **Signing & Capabilities** → choose your Apple Developer Team (and adjust the Bundle Identifier if needed).
4. Select your iPhone or an iOS Simulator and press **Run (`Cmd + R`)**.
5. In the **Connection** sheet, enter your bridge URL and Auth Token (saved in the iOS Keychain) and tap **Save & Connect**.
   - Alternatively, open the `antigravity-remote://connect?url=...&token=...` link printed by the bridge on your iPhone to auto-fill and connect.

---

## Bridge REST & SSE Endpoints

All endpoints require `Authorization: Bearer <token>`.

| Method | Path | Description |
| --- | --- | --- |
| `GET` | `/api/health` | Host info and `agy` availability check |
| `GET` | `/api/models` | Available models from `agy models` (`?refresh=1` to bypass cache) |
| `GET` | `/api/conversations` | List unified conversations (Mobile + synced local CLI & Desktop sessions, newest first) |
| `POST` | `/api/conversations` | Create a new conversation (`title`, `model`, `mode`, `workspacePath`) |
| `GET` | `/api/conversations/:id` | Fetch full conversation and message history |
| `PATCH` | `/api/conversations/:id` | Update `title`, `model`, `mode`, or `workspacePath` |
| `DELETE` | `/api/conversations/:id` | Delete a conversation |
| `POST` | `/api/conversations/:id/messages` | Send a prompt and stream `text/event-stream` (`user_message`, `session`, `thought`, `delta`, `step`, `done`, `error`) |
| `POST` | `/api/conversations/:id/cancel` | Cancel an in-flight `agy` turn |
