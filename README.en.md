# DeskFoundry

DeskFoundry is a Windows-first Rust desktop application monorepo with an update helper and publishing support for native macOS Swift apps.

It exists to collect the reusable infrastructure extracted from real desktop tools such as **LogcatX** and **clipImg**:

- reusable SDK crates
- release/build workflow patterns
- packaging scripts
- template project structure
- design notes and reuse documentation

## What is inside

### Reusable crates

- [`desktop-logger`](./crates/desktop-logger/README.en.md) — file + console logging, log rotation, panic hook, timestamps
- [`desktop-config`](./crates/desktop-config/README.en.md) — portable/AppData config path strategy, JSON config IO, writable-dir helpers
- [`desktop-egui`](./crates/desktop-egui/README.en.md) — `egui` CJK font fallback and system font discovery
- [`desktop-i18n`](./crates/desktop-i18n/README.en.md) — lightweight locale catalogs, fallback translation, system locale detection
- [`desktop-fs`](./crates/desktop-fs/README.en.md) — user-facing path normalization, open-path helpers, byte formatting, safe path components
- [`desktop-notify`](./crates/desktop-notify/README.en.md) — portable Windows toasts: AUMID registration, brand icon, send and removal
- [`desktop-updater`](./crates/desktop-updater/README.en.md) — signed portable-ZIP checks, downloads, replacement, and startup-ack rollback
- [`desktop-update-publisher`](./crates/desktop-update-publisher/README.en.md) — release-side CLI for creating and signing GitHub Raw update manifests

### macOS updates

- [Swift update helper](./macOS/README.md) — atomic app-bundle replacement, startup acknowledgment and rollback for macOS 13+, using native Swift 5 without third-party dependencies.
- [Update manifest publisher](./crates/desktop-update-publisher/README.en.md) — signs and verifies update manifests for Windows portable ZIPs and macOS app ZIPs.

### Template

- [`desktop-app-template`](./templates/desktop-app-template/README.en.md) — a starter structure for new Windows-first desktop apps

### Docs

- [`docs/desktop-app-reuse-guide.md`](./docs/desktop-app-reuse-guide.md) — the comparison and reuse summary for LogcatX / clipImg
- [`docs/portable-update-guide.md`](./docs/portable-update-guide.md) — portable-update integration and publishing with GitHub Raw + Releases
- [`docs/portable-toast-guide.md`](./docs/portable-toast-guide.md) — Windows toast integration and AUMID registration for portable apps

## Repository strategy

DeskFoundry is intentionally a **monorepo**:

- each crate has its own folder and README
- each crate is designed to be publishable independently
- apps can reuse crates by:
  1. local `path` dependency during extraction
  2. GitHub `git` dependency during cross-repo validation
  3. crates.io dependency after API stabilization

## Versioning

Current initial SDK versions:

- `desktop-logger` — `0.1.0`
- `desktop-config` — `0.1.0`
- `desktop-egui` — `0.1.0`
- `desktop-i18n` — `0.1.0`
- `desktop-fs` — `0.1.1`
- `desktop-notify` — `0.1.1`

## Local development

```bash
cargo test
```

## License

[MIT](./LICENSE)
