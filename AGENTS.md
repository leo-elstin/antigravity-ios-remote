# AGENTS.md

Instructions and architectural guardrails for AI coding agents working on **Antigravity iOS Remote**.

## Project Overview

This repository contains two components that connect a native iOS/iPadOS SwiftUI app to a remote host running the official **Google Antigravity CLI (`agy`)**:

- **`bridge/`** — Zero-dependency Node.js 18+ HTTP + Server-Sent Events (SSE) server wrapping the unmodified `agy` CLI (`--output-format stream-json`).
- **`ios/`** — Native SwiftUI iOS 17+ / iPadOS app (`AntigravityRemote.xcodeproj`) using stock Apple components and native SwiftUI materials for a clean glassmorphism UI.

## Non-Negotiable Rules

### 1. Terms of Service & Security Boundaries
- **Only interface with the unmodified `agy` CLI runtime** (via `spawn("agy", ...)` / `execFile("agy", ...)`).
- **Never** read, copy, extract, or proxy Antigravity OAuth tokens, refresh tokens, or internal credentials.
- **Never** commit `bridge/data/` or any generated bridge auth tokens (already ignored in `.gitignore`).
- Keep `Authorization: Bearer <token>` enforced with `crypto.timingSafeEqual` on every bridge endpoint, including `/api/health`.
- Default the bridge bind address to `127.0.0.1` (`BRIDGE_HOST`); require explicit opt-in for `0.0.0.0`.

### 2. iOS UI & Swift Conventions
- **Use stock native SwiftUI components only — do not build custom controls** (no custom nav bars, custom tab bars, custom text inputs, or custom button chrome). Stick to `NavigationSplitView`, `NavigationStack`, `List`, `Form`, `Section`, `ContentUnavailableView`, `DisclosureGroup`, `Menu`, `Picker`, `LabeledContent`, `TextField`, `SecureField`, `ProgressView`, `ToolbarItem`, and SF Symbols.
- **Glassmorphism must use native Apple Materials only**: `.ultraThinMaterial`, `.thinMaterial`, `.regularMaterial`, `.presentationBackground(.ultraThinMaterial)`, and `.toolbarBackground(.ultraThinMaterial, for: .navigationBar)` over `GlassBackdrop`. Do not add custom blur shaders or third-party UI libraries.
- Keep **zero external Swift package dependencies** unless explicitly requested.
- Target **iOS 17.0+** and keep Swift 6 strict-concurrency compatibility (`Sendable`, `@MainActor`, `@Observable`).
- Store secrets (the bridge auth token) only in the iOS Keychain via `KeychainStore.swift`, never in `UserDefaults`.
- **Xcode project sync:** Whenever you add, rename, or remove a `.swift` file under `ios/AntigravityRemote/`, update **both** `ios/AntigravityRemote.xcodeproj/project.pbxproj` (`PBXBuildFile`, `PBXFileReference`, `PBXGroup`, `PBXSourcesBuildPhase`) and `ios/project.yml` (or regenerate with `xcodegen generate` on macOS).

### 3. Bridge Conventions
- Keep `bridge/` **zero external npm dependencies** (pure Node.js 18+ built-in ES modules `.mjs`).
- Keep SSE events as single-line JSON payloads (`event: <name>\ndata: <json>\n\n`) so `URLSession.AsyncBytes.lines` parses them reliably on all iOS versions.
- When invoking `agy` in print/stream mode, always pass `-p=<prompt>` (attached with `=`) so flags are never misparsed as the prompt, and pass `--conversation=<agyConversationId>` for multi-turn continuity.

## Repository Layout

```text
.
├── AGENTS.md
├── README.md
├── .gitignore
├── bridge/
│   ├── package.json
│   ├── src/
│   │   ├── server.mjs        # HTTP + SSE server, Bearer auth, routing
│   │   ├── agy-runner.mjs    # Unmodified `agy` CLI wrapper & stream-json parser
│   │   ├── discovery.mjs     # Local CLI & Desktop conversation transcript sync
│   │   └── store.mjs         # File-backed token & conversation persistence
│   └── test/
│       └── smoke.mjs         # End-to-end smoke test against local `agy`
└── ios/
    ├── project.yml           # XcodeGen spec (kept in sync with .xcodeproj)
    ├── AntigravityRemote.xcodeproj/
    │   └── project.pbxproj
    └── AntigravityRemote/
        ├── App/AntigravityRemoteApp.swift
        ├── Models/Models.swift
        ├── Services/
        │   ├── AppStore.swift
        │   ├── BridgeClient.swift
        │   └── KeychainStore.swift
        ├── Views/
        │   ├── ChatView.swift
        │   ├── ConnectionSettingsView.swift
        │   ├── ConversationListView.swift
        │   ├── GlassBackdrop.swift
        │   ├── MarkdownBlockView.swift
        │   ├── MessageRowView.swift
        │   ├── NewConversationSheet.swift
        │   └── RootView.swift
        └── Resources/
            ├── Info.plist
            └── Assets.xcassets/
```

## Verification Commands

### Bridge (Windows / macOS / Linux)
```bash
cd bridge
node test/smoke.mjs
```
This spins up an isolated bridge instance in a temp directory and verifies Bearer auth, `/api/health`, `/api/models`, conversation CRUD, live `agy` SSE streaming, and persistence.

### iOS App (macOS with Xcode 16+)
```bash
cd ios
xcodebuild -project AntigravityRemote.xcodeproj -scheme AntigravityRemote -destination 'generic/platform=iOS Simulator' build
```
(If editing on Windows/Linux where `xcodebuild` is unavailable, verify Swift syntax/references carefully and note that Xcode compilation must be run on macOS.)
