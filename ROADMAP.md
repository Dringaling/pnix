<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](ROADMAP.vi.md)

# pnix Roadmap & Non-Goals

> Keep the `pnix` core stupidly simple — all the real power and value belong in the profiles.

`pnix` is built to be **finishable software**: pragmatic, transparent, easy for everyday users to run, and lean enough to maintain over 5–10 years without feature creep.

---

## 1. Philosophy & Focus: Growing `pnix-profiles`

`pnix` keeps its core intentionally dead simple: small enough to understand in an afternoon, predictable enough to never break your system. The tool is just the frame everyone can make; what users actually need is software that works out of the box. That is why the core stays minimal, and almost all energy goes into building [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles).

*(For deeper technical details on metapackage internals and the Go/TOML engine migration, see [Technical Architecture](docs/architecture.en.md).)*

---

## 2. Version Roadmap

### `v1.0` — Pure Bash Core & Multi-Distro Validation
*Focus: freeze core features (YAGNI), validate real-machine stability across `xbps`, `apt`, and `pacman`, and stock essential profiles.*

- Freeze new CLI commands; focus on reliability across the two main interactive flows (`pnix-flow`, `pnix-list`) and safe install/remove/cleanup lifecycle.
- Complete real-machine validation for:
  - **Void Linux** (`xbps`) — stable starting point
  - **Linux Mint / Debian / Ubuntu** (`apt`)
  - **CachyOS / EndeavourOS / Arch** (`pacman`)
- Package an essential starter set of desktop profiles for Debian/Mint and Arch/CachyOS alongside Void so first-time users can open `pnix-flow` and start immediately.
- Publish the documentation site via GitHub Pages (`github.io`).

### `v2.0` — Lean Go Core + TOML Profiles (Keeping Bash `-hooks.sh`)
*Focus: remove Bash maintenance limits in the core while making profiles cleaner and safer.*

- Move core orchestration into a statically compiled Go binary to reduce subtle bugs and keep maintenance effortless; ship a `pnix-dev` profile so anyone can edit the small Go source directly and rebuild it in seconds.
- Transition declarative profile metadata from `.conf` to **TOML** with a built-in converter for existing profiles, while keeping `-hooks.sh` in plain Bash so power users can read and edit them easily.

### Post-`v2.0` — Full Focus: `pnix-profiles` & Everyday UX
*Focus: stop expanding core architecture and put all energy into the profile library and effortless daily interaction — like finishable software such as `tmux` or `ripgrep`.*

- Freeze core features; ongoing work focuses strictly on bug fixes, distro compatibility, and performance.
- Dedicate nearly all effort to **growing and maintaining `pnix-profiles`** across distros and everyday desktop workflows.
- Continuously **simplify terminal interaction**: streamline menus and reduce keystrokes so non-technical users feel right at home.
- New core features are considered only when they solve a clear, widespread real-world need **and** are used regularly by the maintainer.

### `v3.0` *(Long-Term Vision — Not Needed Yet)* — Integrated Terminal UI & Single Executable
*Only considered far in the future, once `pnix` has a large, well-proven profile library running stably.*

- Replace external TUI wrappers (`fzf`, `gum`) with a native Go TUI, condensing `pnix` into a single static executable alongside plain-text profiles and hooks.

---

## 3. Non-Goals

- **Do not replace your native package manager** or build a parallel package store, sandbox, or container runtime (like Nix, Guix, Flatpak, or Snap). The author neither has the capacity nor the desire to reinvent what other tools already do well.
- **Do not chase bit-for-bit version locking** (`flake.lock`-style pinning). Desktop users benefit from receiving native distro security updates and driver fixes; `pnix` targets *practical, functional reproducibility* instead (YAGNI).
- **Do not maintain a centralized cross-distro package-name mapping table.** Package names and conventions differ across distributions; `pnix` deliberately delegates each distro's profiles to power users who actually use and know that distro.
- **Do not build an official heavy graphical UI (GTK/Qt/Wayland).** `pnix` focuses on making the terminal effortless and consistent everywhere (including low-spec machines and SSH). Because the core is licensed under **MPL-2.0**, third parties or organizations are welcome to build their own GUI wrappers on top of it.
- **Do not redistribute copyrighted binaries, installers, or ISOs.** Profiles must stay strictly text-only and legal; any workflow involving proprietary software requires the user to supply their own legal installer or media.

---

## 4. Where Contributions Matter Most

If you want to contribute to `pnix`, don't make the core smarter or heavier — share a profile that already works well on your own machine. A clever core feature helps a few; a solid profile saves everyone else from repeating the exact setup headache you already solved.

See [Contributing Guide](CONTRIBUTING.md) and [Technical Architecture](docs/architecture.en.md).
