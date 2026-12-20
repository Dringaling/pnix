<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](README.vi.md)

# pnix — A Poor Man's Nix

**Package power-user experience into effortless installers — right on top of your distro.**
*Plain text. Transparent. Convenience without ecosystem lock-in.*

---

## The cage keeping Linux away from everyday users

How many times have you wondered: *Why does installing enough software to actually get work done on Linux take so much effort?*

You run dozens of commands, pull in a pile of dependencies and tweaks, and a couple of years later you stare at your system with no idea why half of them are there — what you still need, and what is just leftover clutter.

It gets even more awkward when you want to set up Linux for someone you care about — a partner, parent, or friend — because you genuinely want them to have a clean, lightweight machine free of distractions. Right away, you hit the classic dilemma:

- Whether you pick a **"beginner-friendly" distro** or a **clean, minimal, rock-solid distro** like Void or Arch, it feels easy to *you* — yet your family member cannot be expected to open a terminal and type dozens of commands every time they need to install or fix an app.

So you are left with two bad options: become their **lifelong on-call IT support** retyping that entire ritual on their laptop, or somehow **"gaslight"** them into believing that not having a simple *Next → Next* installer is actually a feature — that *"the joy is in the tinkering"*, blah blah...

---

## The trade-off — and why *Poor Man's Nix*

Complexity in computing never disappears; every tool is simply a trade-off.

- Many people chase the dream of building a brand-new, "perfect" OS or distro. It sounds great on paper, until reality hits: *you can build a new car, but where do you find people to make the spare parts, repair it, and maintain it for you?*

### Coming back to Linux, what do we have?

- **Flatpak** and **Snap** solve convenience, yet trade it for bloated storage, fragmentation, and desktop integration hurdles.
- **Nix** and **GNU Guix** are as elegant as philosophy — and just as steep to learn. You pick up a new language and still wrestle with compatibility hurdles whenever software touches the host system.

**`pnix` (*A Poor Man's Nix*)** was born from that exact love-and-fear experience with Nix. Inspired by Nix yet choosing a more pragmatic trade-off: **step back from strict bit-for-bit reproducibility in exchange for 100% of the simplicity and lightness of your distro's own package manager (`xbps`, `apt`, `pacman`).**

You get **practical reproducibility** — the right packages, the right repos, and the right post-install tweaks — while inheriting tens of thousands of native packages, security updates, and hardware support from your distro.

---

## What is `pnix`'s *practical reproducibility*, anyway?

Imagine a different workflow:

You — or any experienced user — solve the hard setup **once** on your own machine: picking the right packages, adding any required repository, and automating post-install tweaks inside a plain-text profile.

From that moment on, **no SSH, no TeamViewer, and no retyping commands**. Anyone on the same distro only has to do one simple thing:

> *"Open your terminal, type `pnix-flow`, update, then pick and reinstall the profile — done."*

---

## A small project — and the real secret behind its simplicity

> Keep the `pnix` core stupidly simple — all the real power and value belong in the profiles.

In reality, `pnix` has no magic. `pnix` keeps its core intentionally dead simple: small enough to understand in an afternoon, predictable enough to never break your system. Anyone can write a wrapper; what users actually need is software that works out of the box. That is why the core stays minimal, and almost all energy goes into building `pnix-profiles`.

What makes `pnix` simple for everyday users is **asymmetric complexity** — **caring power users packaging their hard-won setup once and sharing it.**

- If you know Void Linux, you package profiles for Void.
- If another power user knows Linux Mint, Debian, Arch, or CachyOS, they craft accurate profiles for their distro.

Nobody has to abandon the distro they love, and nobody has to carry every ecosystem alone. *Each knowledgeable user takes one step ahead so the people they care about only have to follow with arrow keys and **Enter**.*

---

### From a fresh Void Linux install to a complete desktop

`pnix` does far more than bundle package names. With hooks (scripts that run automatically before, during, or after installation), a profile can configure apps, patch quirks, and install handy helper scripts you are likely to need.

Starting from a minimal base of roughly 40 manually installed packages (such as Void Linux), the profiles already available in [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) cover most everyday needs:

- **Everyday work & essentials:** Vietnamese input method (`fcitx5-ngosen/lotus`), `brave` browser, `wps-office-src` (including bundled `libfreetype`, missing fonts, MIME and Wayland fixes), `onlyoffice`, and font packs (`vietnamese-fonts`, `base-fonts`).
- **System tools & desktops:** `sys-utilities` (fastest mirror finder `pnix-mirror-check`, RAM optimization and SSD wear reduction via compressed swap `pnix-zramen-config`, `pnix-sysinfo`), full Desktop Environments (`kde`, `gnome`, `xfce`, `cinnamon`), and small desktop helpers (`copy-image-to-clipboard`, `recent-folders`).
- **Remote control & coding agents:** `tmux` (interactive SSH session menu + Tailscale login helper), `syncthing`, `dev-tools`, and AI coding agents (`opencode`, `goose`).
- **File sharing across devices:** `syncthing`, `droppy`, `samba`.

And because every profile pairs declarative packages with full lifecycle hooks, power users can push the exact same mechanism even further — from local self-hosted services (like SearXNG) to automating frictionless Windows app bridges (such as WinApps with a user-supplied legal installer/ISO) — all reduced to a few arrow keys and **Enter** for the end user.

---

## What does a real profile look like?

Every profile is a plain-text directory containing a declarative `.conf` file and an optional `-hooks.sh` script. Here is a shortened excerpt from the real [`fcitx5-lotus`](https://github.com/Dringaling/pnix-profiles/tree/main/cached_profiles/void/fcitx5-lotus) profile:

```bash
# cached_profiles/void/fcitx5-lotus/fcitx5-lotus.conf
NAME="fcitx5-lotus"
VERSION="1.0_1"
DESC="Fcitx5 Vietnamese Lotus input method (GTK/Qt integration)"
REPOS="https://repo.osowoso.org/x86_64"
DEPS="
  fcitx5-lotus
  fcitx5-lotus-settings
  fcitx5-configtool
  fcitx5-qt5
  fcitx5-qt6
  fcitx5-gtk+2
  fcitx5-gtk+3
  fcitx5-gtk4
"
TAGS="pnix input vietnamese fcitx5 ime desktop"
```

```bash
# cached_profiles/void/fcitx5-lotus/fcitx5-lotus-hooks.sh (excerpt)
post_install() {
  sudo modprobe uinput
  echo "uinput" | sudo tee /etc/modules-load.d/uinput-fcitx5-lotus.conf > /dev/null
  # Enable user runit service and export GTK/Qt/XMODIFIERS env vars once
}

post_remove() {
  # Clean up uinput loader file, user runit service, and third-party repo RSA key
}
```

`pnix` packages this plain-text profile into a **real native metapackage** (`pnix-<token>-<NAME>`) owned by your distro's package manager — no background daemon, no proprietary repository, no container. If you ever uninstall `pnix`, every installed application stays intact and keeps working normally.

---

## Supported distributions

| Distribution (`PNIX_DISTRO`) | Native Backend (`PNIX_BACKEND`) | Status |
| --- | --- | --- |
| **Void Linux** | `xbps` (`xbps-create`, `xbps-src`) | **Daily-driven** — tested end-to-end (`v0.1.0`) |
| Debian, Ubuntu, Linux Mint, antiX | `apt` (`equivs-build`) | Driver implemented (in progress) |
| Arch Linux, Artix, CachyOS, EndeavourOS | `pacman` (`makepkg`) | Driver implemented (in progress) |

---

## Get started in 2 steps

### Step 1: Install (one command)

Open your terminal and run (installs cleanly into `~/.local/share/pnix` and `~/.local/bin`, without touching system directories):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Upgrade anytime with `pnix-update` (your local profiles, config, and snapshots live in XDG directories and are never overwritten). Need offline tarballs, SHA-256 verification, `git clone`, or XDG details? See [Getting Started & Installation](docs/getting-started.en.md).

### Step 2: Use it (just read and press Enter)

For everyday use, **you never need to memorize a single CLI flag**. Only two commands matter:

1. **Find and install software:**
   ```sh
   pnix-flow
   ```
   Search profiles or packages, read the preview, pick what you want with arrow keys, and press **Enter** — `pnix-flow` guides you step by step until everything is installed.

2. **View, update, reinstall, or cleanly remove what is installed:**
   ```sh
   pnix-list
   ```
   Browse local profiles and installed packages with a live preview, then pick an action (`Install`, `Update`, `Reinstall`, `Edit`, `Remove`, `Archive`) straight from the menu.

*(Tip: Run `pnix` anytime to reopen this quick guide; closing it on a TTY opens an interactive menu of suggested commands.)*

<details>
<summary><strong>For power users: Core CLI commands</strong> (all 20 commands &amp; flags are in <a href="docs/cli-reference.en.md">docs/cli-reference.en.md</a>)</summary>

| Command | Purpose |
| --- | --- |
| `pnix-search <query>` | Search profiles, catalogs, and backend repositories with `fzf` preview. |
| `pnix-install <name...>` | Validate, build, and install one or more profiles (`-u` update, `-f` force reinstall, `--no-hooks`). |
| `pnix-remove <name...>` | Remove profile metapackages without recursive dependency removal (`--gc` to clean orphans after). |
| `pnix-gc` | Clean broken symlinks, stale snapshots (`--prune`), and unused native orphan packages. |
| `pnix-init [name]` | Scaffold a new profile from your distro's template (`--full` / `--min`). |
| `pnix-edit [name]` | Pick, fork (if upstream), and edit `<name>.conf` / `<name>-hooks.sh` with syntax checks. |

Also available: `pnix-update`, `pnix-profile-sync` (3-way fork sync), `pnix-contribute` (submit profiles upstream), `pnix-recover`, and `pnix-why`. Run `<command> -h` or see the [Full CLI & Scripting Reference](docs/cli-reference.en.md).

</details>

---

## Search that understands you (English or Vietnamese)

- **9,600+ Void packages with tags out of the box**: ~8,700 official Void packages plus ~870 popular community packages that are *not* in the official repo, all pre-tagged and described.
- **Fast**: 1–2 s to initialize, ~8 ms to load each preview.
- **Type naturally**: `go tieng viet`, `chụp màn hình`, `pdf editor` all find the right packages (e.g. `fcitx5-unikey`), where plain `xbps-query -Rs` only matches package names/descriptions literally.
- **Less friction when packaging a profile**: find in `pnix-search`/`pnix-flow`, add to the draft, and create or update a profile without leaving the picker.

See [Search & Discovery](docs/search-and-discovery.en.md) for the design.

---

## Frequently Asked Questions (FAQ)

<details>
<summary><strong>1. Why interactive terminal menus instead of a graphical app (GUI)?</strong></summary>

On Linux, sooner or later you will open a terminal to install something or fix an issue. Instead of hiding the terminal behind a heavy GUI layer (fragile across GTK/Qt/Wayland themes and extra toolkits), `pnix` makes **the terminal itself effortless**: arrow-key menus with live previews that work identically on full desktops, low-spec hardware, and remote SSH sessions. Because the core is licensed under **MPL-2.0**, third parties are also free to build their own GUI wrappers on top of it.

</details>

<details>
<summary><strong>2. Why is Void Linux prioritized before Linux Mint/Ubuntu or Arch/CachyOS?</strong></summary>

Because Void Linux (`xbps`) is the author's daily driver, so every install, remove, snapshot, and recovery path is tested and used on personal machines before being called stable. The frontend is strictly backend-neutral; drivers for `apt` and `pacman` already have their full feature frame and are being polished for `v1.0` testing.

</details>

<details>
<summary><strong>3. Where does transparency come from — and what is the technical roadmap?</strong></summary>

Transparency in `pnix` rests on three permanent guarantees: **plain-text declarative profiles**, **readable standalone `-hooks.sh` scripts**, and **visible native package-manager commands** (`--dry-run` / verbose output). Even with the read-only data/discovery engine (`libexec/pnix-core`) running as a compiled Go binary, the core stays small — paired with a `pnix-dev` profile so you can edit the Go source directly and rebuild it in seconds (`make build-core`, `make test-go`).

`v1.0` pairs the static Go read-only engine (`libexec/pnix-core`) with Bash orchestration drivers; `v2.0` moves the remaining write-path orchestration to Go with **TOML** profiles (plus an automatic `.conf` converter while keeping `-hooks.sh` in Bash), then freezes the core to focus on `pnix-profiles` and simpler terminal UX (`v3.0` native Go TUI is a distant long-term option). See [ROADMAP.md](ROADMAP.md) for details.

</details>

<details>
<summary><strong>4. Does pnix replace my native package manager or lock me in?</strong></summary>

**No.** `pnix` runs no background daemon, custom repository, or container. Every package is installed and tracked natively by `xbps`, `apt`, or `pacman` through a standard metapackage. If you ever uninstall `pnix`, every application you installed continues working normally.

</details>

<details>
<summary><strong>5. Can removing a profile accidentally delete packages still needed by the system, another profile, or installed manually?</strong></summary>

**No.** `pnix-remove` removes only the metapackage representing that profile and **never** removes dependencies recursively. Unused orphan packages are only cleaned up when you explicitly run `pnix-gc` (or your native package manager's orphan cleanup) — so if you already installed package `A` manually, installing and later removing a profile that also depends on `A` leaves `A` completely untouched.

</details>

---

## Contributing to `pnix`

If you want to contribute to `pnix`, don't make the core smarter or heavier — share a profile that already works well on your own machine. A clever core feature helps a few; a solid profile saves everyone else from repeating the exact setup headache you already solved.

---

## Documentation & Roadmap

- **[Roadmap & Non-Goals](ROADMAP.md)** — `pnix-profiles` focus, `v1.0` → `v2.0` → `v3.0`, & finishable-software philosophy.
- **[Technical Architecture](docs/architecture.en.md)** — Core invariants, metapackage internals, and Go/TOML migration details.
- **[Getting Started & Offline Install](docs/getting-started.en.md)** — Release tarballs, SHA-256 verification, `git clone`, XDG layout, and bundled fonts.
- **[Search & Discovery](docs/search-and-discovery.en.md)** — 3-layer search design and catalog format.
- **[Full User Guide](docs/user-guide.en.md)** — Complete walkthrough of profiles, search, syncing, and contributing.
- **[Writing Profile Hooks](docs/hooks-guide.en.md)** — Hook lifecycle and `pnix_hook_*` API for profile authors.
- **[Full CLI & Scripting Reference](docs/cli-reference.en.md)** — All 20 commands, flags, recovery snapshots, and non-interactive mode.
- **[Contributing & Architecture](CONTRIBUTING.md)** — 3-repository layout, BATS test suites, linting, and contributor rules.
- **[Changelog](CHANGELOG.md)** — Release history (`v0.1.0`+).

## License

- Scripts, tests, Makefiles, and installers: **MPL-2.0** (see [LICENSE](LICENSE))
- Profile data in `pnix-profiles`: **CC0-1.0**
- Optional bundled terminal fonts (JetBrainsMonoNL Nerd Font Mono & Noto Sans): **OFL-1.1**
