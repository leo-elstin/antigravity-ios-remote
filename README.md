# Antigravity iOS Remote (Option 1)

A native SwiftUI iOS / iPadOS client with a clean glassmorphism UI paired with a zero-dependency Node.js host bridge that wraps the unmodified official **Antigravity CLI (`agy`)**.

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
- **100% Native SwiftUI:** Uses standard Apple components (`NavigationSplitView`, `List`, `Form`, `Section`, `ContentUnavailableView`, `DisclosureGroup`, `Menu`, `Picker`, `LabeledContent`, `TextField`) layered with native SwiftUI materials (`.ultraThinMaterial`, `.thinMaterial`, `.regularMaterial`) and `.presentationBackground(.ultraThinMaterial)`. No custom controls or third-party Swift packages.

---

## 1. Run the Host Bridge (Windows / macOS / Linux)

Prerequisites:
- **Node.js 18+**
- **Antigravity CLI (`agy`)** installed and signed in (`agy models` works)

Start the bridge:

```powershell
cd bridge
node src/server.mjs
```

On first run, the bridge automatically generates a 32-byte auth token in `bridge/data/bridge-config.json` and prints:
- `Listen`: `http://127.0.0.1:8787`
- `Auth Token`: `<your-secret-token>`
- `Pairing URI`: `antigravity-remote://connect?url=...&token=...`

### Verify the Bridge

```powershell
cd bridge
node test/smoke.mjs
```

### Expose Securely to Your iPhone

**Recommended — Tailscale Serve (automatic HTTPS, private to your tailnet):**

```bash
tailscale serve https / http://127.0.0.1:8787
```

Then enter your Tailscale HTTPS URL (e.g., `https://my-pc.tailnet-name.ts.net`) and the bridge token in the iOS app.

**Alternative — Cloudflare Tunnel (zero-open-ports HTTPS):**

```bash
cloudflared tunnel --url http://127.0.0.1:8787
```

**Alternative — Local Wi-Fi / Tailscale IP directly:**

```powershell
$env:BRIDGE_HOST = "0.0.0.0"
$env:BRIDGE_PORT = "8787"
node src/server.mjs
```

---

## 2. Build & Run the Native iOS App (on macOS with Xcode)

1. Copy or sync this project folder to a Mac with **Xcode 16+** (iOS 17.0+ deployment target).
2. Open `ios/AntigravityRemote.xcodeproj` in Xcode (or regenerate with `xcodegen generate` from `ios/project.yml`).
3. Select the **AntigravityRemote** target → **Signing & Capabilities** → select your Apple Developer Team (and adjust the Bundle Identifier if needed).
4. Select your iPhone or an iOS Simulator and press **Run (`Cmd + R`)**.
5. In the **Connection** sheet, enter your bridge URL and Auth Token (stored in the iOS Keychain) and tap **Save & Connect**.
   - Alternatively, open the `antigravity-remote://connect?url=...&token=...` link printed by the bridge on your iPhone to auto-fill and connect.

---

## Bridge REST & SSE Endpoints

All endpoints require `Authorization: Bearer <token>`.

| Method | Path | Description |
| --- | --- | --- |
| `GET` | `/api/health` | Host info and `agy` availability check |
| `GET` | `/api/models` | Available models from `agy models` |
| `GET` | `/api/conversations` | List saved conversations |
| `POST` | `/api/conversations` | Create a new conversation (`title`, `model`, `mode`, `workspacePath`) |
| `GET` | `/api/conversations/:id` | Fetch full conversation and message history |
| `PATCH` | `/api/conversations/:id` | Update `title`, `model`, `mode`, or `workspacePath` |
| `DELETE` | `/api/conversations/:id` | Delete a conversation |
| `POST` | `/api/conversations/:id/messages` | Send a prompt and stream `text/event-stream` (`user_message`, `session`, `thought`, `delta`, `step`, `done`, `error`) |
| `POST` | `/api/conversations/:id/cancel` | Cancel an in-flight `agy` turn |
