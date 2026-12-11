# Zaimu

`Zaimu` is a self-hosted personal finance platform currently undergoing a ground-up overhaul. Moving beyond a simple email-parsed ledger, it unifies multi-source expense ingestion, investment monitoring, financial planning, and brokerage integration into a single lightweight native binary.

---

## Architectural Vision

Managing personal finances usually ends up fragmented across bank statements, broker dashboards, and ad-hoc spreadsheets. `Zaimu` consolidates these into one self-hosted system with zero third-party cloud lock-in:

- **Multi-Ingestion Hybrid Ledger:** Because Indian retail banks and UPI apps do not offer personal developer APIs or consistent alerts, `Zaimu` ingests transactions across four complementary streams instead of relying on a single brittle pipe.
- **Investments & Portfolio Tracking:** Monitors stock market and mutual fund holdings alongside day-to-day cash flow.
- **Financial Organization & Planning:** Handles budget allocation, savings projections, and structured planning—replacing manual spreadsheets.
- **Zerodha Integration:** Connects directly with the Zerodha API to interact with and track brokerage account activity.
- **Minimal Resource Footprint:** Built as a Foundation-free Swift and C hybrid powered by the `facil.io` event engine, with frontend assets packed directly into `.rodata` via Rust.

---

## Ingestion Pipeline

To achieve complete coverage without manual entry for every transaction, the ledger splits ingestion by transaction type:

1. **Real-Time UPI (`Android Notification Listener -> Webhook`):** Captures deterministic OS push notifications from Google Pay or FamApp the second a payment clears and `POST`s the payload to `/api/transactions/ingest` for live (<2s) updates.
2. **Wallet Micro-Spends (`Email Parser`):** Retains automated email parsing for `FamX` wallet receipts (`no-reply@famapp.in`) and any bank/provider that emits deterministic email alerts.
3. **Recurring Subscriptions / AutoPay (`Rule-Based Scheduler`):** Tracks fixed UPI AutoPay mandates and recurring bills via deterministic schedule rules (`X` times per month on day `Y`) when apps/banks omit reliable alerts.
4. **Non-UPI Bank Activity (`Periodic Statement Dump`):** Parses periodic bank statements (ATM withdrawals, NEFT/IMPS, debit card swipes, interest) while deduplicating against transactions already ingested by Streams 1–3.

---

## Current Status

The codebase is in active bring-up following the rewrite from Go to Swift/C/Rust:

- Established the C-to-Swift FFI boundary (`cutil`, `facil.io`, custom `Shim`).
- Built the embedded-compatible logging subsystem and `printf`-compatible `Cutil.String` formatting layer.
- Integrated the Rust `web_bundler` to embed transpiled frontend assets into `.rodata`.
- Core finance modules (multi-stream ingestion webhook, email/statement parsers, recurrence scheduler, investment tracking, budget/projection models, and Zerodha API integration) are under active development.

> [!NOTE]
> The codebase is written to remain **Embedded Swift**–compatible (no existentials, no runtime reflection, no `Foundation`). `-enable-experimental-feature Embedded` is temporarily deferred in `CMakeLists.txt` until Embedded Swift supports parameter packs; in the meantime, the Swift standard library is statically linked (`-static-stdlib`).

> [!WARNING]
> **Unconventional stack ahead.** This codebase mixes multiple languages for specific reasons:
> - **Rust** to pack web assets directly into `.rodata` at compile time
> - **Swift** for expressive syntax and straightforward memory management
> - **C** (`facil.io`, `cutil`) to avoid `Foundation` and runtime bloat

---

## Project Structure

```text
.
├── CMakeLists.txt       # Build, linking, and dual LSP generation
├── module.modulemap.in  # C-to-Swift module definitions
├── docs/                # Documentation and architecture notes
├── lib/
│   ├── cutil/           # C utility library
│   ├── fio/             # facil.io HTTP/event engine
│   ├── Jason/           # Swift JSON library
│   └── web/             # Frontend assets + Rust .rodata bundler
└── src/
    ├── main.swift       # Entry point
    ├── server.c         # facil.io HTTP server glue
    ├── parser.c         # Low-level parsing helpers
    ├── router.swift     # Request router
    ├── routes.swift     # Route registration
    ├── shim.swift       # Cutil.String bridging & printf formatting
    ├── logger.swift     # Thread-safe rotating logger
    ├── handler/         # API, auth, and web handlers
    └── util/            # Shared utilities
```

---

## Build & Development

### 1. Install Dependencies

Install the required system packages and toolchains (Fedora example):

```bash
sudo dnf install -y \
            glibc-devel \
            swiftlang \
            clang \
            ninja-build \
            openssl-devel \
            which \
            jq \
            rust \
            nodejs \
            git \
            tar \
            cmake \
            tcl
```

Install the standalone Tailwind CSS CLI binary into your `$PATH`:

```bash
ARCH=$(uname -m | sed 's/x86_64/x64/;s/aarch64/arm64/')
sudo curl -fsSL "[https://github.com/tailwindlabs/tailwindcss/releases/latest/download/tailwindcss-linux-$](https://github.com/tailwindlabs/tailwindcss/releases/latest/download/tailwindcss-linux-$){ARCH}" -o /usr/local/bin/tailwindcss
sudo chmod +x /usr/local/bin/tailwindcss
```

### 2. Configure & Build

```bash
git clone --recurse-submodules https://git.jelius.dev/jelius-sama/Zaimu.git
cd Zaimu

# Install frontend dependencies (managed outside CMake)
npm ci --prefix ./lib/web

# Configure with CMake + Ninja (Debug, RelWithDebInfo, or Release)
cmake -B build -DCMAKE_BUILD_TYPE=Debug -G Ninja

# Build web assets, Rust bundler, and the Zaimu executable
cmake --build build
```

For a stripped, optimized production binary:

```bash
cmake -B build -DCMAKE_BUILD_TYPE=Release -G Ninja
cmake --build build
```

All dependencies under `lib/` and the Swift standard library are statically linked into the executable; only standard system libraries (`glibc`, `libm`, `libssl`, `libcrypto`, etc.) remain dynamically linked.

### 3. Run

```bash
./build/Zaimu
```

### 4. LSP Setup

CMake automatically generates separate LSP configs inside `build/` to avoid tripping either language server:

* **SourceKit-LSP (Swift):** `build/compile_flags.txt` (symlinked at the project root)
* **clangd (C):** `build/compile_commands.json` (Swift entries scrubbed via `jq`, referenced by `.clangd`)

See [`docs/BUILDING`](./docs/BUILDING) for detailed build and toolchain conventions.

---

## License

This project is free software; you can redistribute it and/or modify it under the terms of the **GNU Affero General Public License v3.0 or later** (`AGPL-3.0-or-later`). See [LICENSE](./LICENSE) for details.

---

## Author

[Jelius Basumatary](https://jelius.dev) — Software Developer
