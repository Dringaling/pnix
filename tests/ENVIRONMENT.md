# Environment-only switches

These variables are **not** read from `.pnix.local.config`. They are one-off
overrides, safety switches, or test hooks, and must be exported in the
environment (or passed with `env VAR=value pnix-...`). See `.pnix.local.config` (created from `.pnix.config`) for
the persistent settings (help language, editor, source builds).

## Runtime / safety

| Variable | Example | Meaning |
| --- | --- | --- |
| `PNIX_TOKEN` | `PNIX_TOKEN=deadbeef00` | Override the checkout's ownership token instead of reading `.pnix.state`. Useful for recovery/testing; prefer `.pnix.state`. |
| `PNIX_ALLOW_ROOT` | `PNIX_ALLOW_ROOT=1` | Allow running as root (disposable containers). Without it, `pnix-init/install/remove/gc` refuse EUID 0. `makepkg` still refuses root. |
| `PNIX_NO_PROMPT` | `PNIX_NO_PROMPT=1` | Never prompt; use the safe default (**no action**) instead of proceeding, even for prompts that show `[Y/n]` interactively. Use `-y`/`--yes` to accept a profile `WARNING` in automation. Used by the test suite and by non-interactive flows. |
| `PNIX_BUILD_EPOCH` | `PNIX_BUILD_EPOCH=1700000000` | Fixed epoch for `<VERSION>.<epoch>` (reproducible builds/tests). |
| `PNIX_NO_HOOKS` | `PNIX_NO_HOOKS=1` | Same as `--no-hooks` on `pnix-install`/`pnix-remove`: skip `post_install()`/`post_remove()` and their syntax check. |
| `PNIX_UPDATE` | `PNIX_UPDATE=1` | Force (`1`) or skip (`0`) package updates for unchanged profiles, bypassing the prompt. Set by `pnix-install -u/--update` and `-y`; tests/CI may set it directly. |
| `PNIX_STATE_DIR` | `PNIX_STATE_DIR=/tmp/pnix-state` | Root of pnix state (default `${XDG_STATE_HOME:-~/.local/state}/pnix`); pnix appends `<distro>/state`, `installed/`, `staging/`. |
| `PNIX_STATE_FILE` | `PNIX_STATE_FILE=/tmp/state` | Use this file instead of `<distro>/state` (tests keep the legacy path). |
| `PNIX_CONFIG_FILE` | `PNIX_CONFIG_FILE=/tmp/pnix.conf` | Active user config path (default `${XDG_CONFIG_HOME:-~/.config}/pnix/config`). |
| `PNIX_LOCAL_PROFILES_ROOT` | `PNIX_LOCAL_PROFILES_ROOT=/tmp/local` | User local profiles overlay root (default `${XDG_CONFIG_HOME:-~/.config}/pnix/local`). |
| `PNIX_STATE_LOCK_WAIT` | `PNIX_STATE_LOCK_WAIT=1` | Seconds to wait for the per-distro state lock. |

## Installer

`install.sh` and `uninstall.sh` install/remove pnix per-user under XDG paths
(normally via `make install` / `make uninstall`).

| Variable | Example | Meaning |
| --- | --- | --- |
| `PNIX_INSTALL_ROOT` | `PNIX_INSTALL_ROOT=/tmp/pnix-app` | Target app directory (default `${XDG_DATA_HOME:-~/.local/share}/pnix`). |
| `PNIX_INSTALL_NO_RC` | `PNIX_INSTALL_NO_RC=1` | Same as `--no-rc`: never touch `.bashrc`, `.zshrc` or `.profile`. |
| `PNIX_INSTALL_NO_CONFIGURE` | `PNIX_INSTALL_NO_CONFIGURE=1` | Same as `--no-configure`: skip the language/editor step. |

## Interactive UI

`PNIX_UI` and `PNIX_UI_HEIGHT` are normal settings (environment or
`.pnix.local.config`). The binary overrides below are environment-only test
hooks; production uses the bundled `vendor/gum` and `vendor/fzf` binaries.

| Variable | Example | Meaning |
| --- | --- | --- |
| `PNIX_UI` | `PNIX_UI=plain` | `auto` (default), `gum`, `fzf`, or `plain`. `auto` uses the bundled tools on a TTY; `plain` disables them. |
| `PNIX_UI_HEIGHT` | `PNIX_UI_HEIGHT=25%` | Picker height. `fzf` takes it as-is; `gum` converts a percentage to lines using `LINES`. |
| `PNIX_GUM_BIN` | `PNIX_GUM_BIN=/tmp/gum` | Explicit gum binary, bypassing `vendor/gum`. |
| `PNIX_FZF_BIN` | `PNIX_FZF_BIN=/tmp/fzf` | Explicit fzf binary, bypassing `vendor/fzf`. |
| `PNIX_CART_FILE` | `PNIX_CART_FILE=/tmp/pnix-cart.list` | Save the `pnix-flow` profile cart to this file. Unset = session-only; `none` disables. |

## Source builds (Void/xbps)

These override the `.pnix.local.config` defaults for one command. Profile fields
(`SRC_ALLOW_RESTRICTED`, `SRC_KEEP_BINPKGS`, `SRC_CLEAN`) take precedence over both.

| Variable | Example | Meaning |
| --- | --- | --- |
| `PNIX_SRC_DIR` | `PNIX_SRC_DIR=/var/tmp/void-packages` | Use a different `void-packages` checkout (tests use a sandbox). |
| `PNIX_SRC_REPO` | `PNIX_SRC_REPO=file:///tmp/vp` | Clone URL when the checkout is missing. |
| `PNIX_SRC_BINPKGS_DIR` | `PNIX_SRC_BINPKGS_DIR=/tmp/xbps-binpkgs` | Flat cache directory for built `.xbps` packages (`~/.cache/pnix/xbps-binpkgs`). |
| `PNIX_SRC_FORCE` | `PNIX_SRC_FORCE=1` | Rebuild source packages even when versions match. |
| `PNIX_SRC_MIN_FREE_MB` | `PNIX_SRC_MIN_FREE_MB=0` | Free-space warning threshold in MB; `0` disables it. |
| `PNIX_SRC_ALLOW_RESTRICTED` | `PNIX_SRC_ALLOW_RESTRICTED=false` | Allow restricted templates via `etc/conf.pnix`. |
| `PNIX_SRC_KEEP_BINPKGS` | `PNIX_SRC_KEEP_BINPKGS=false` | Keep built `.xbps` files in `xbps-binpkgs`. |
| `PNIX_SRC_CLEAN` | `PNIX_SRC_CLEAN=none` | `clean`, `none`, or `zap` after building. |

## Self-update

| Variable | Example | Meaning |
| --- | --- | --- |
| `PNIX_SELF_UPDATE_CHECK` | `PNIX_SELF_UPDATE_CHECK=0` | Disable the throttled update check in tests. |
| `PNIX_SELF_UPDATE_INTERVAL` | `PNIX_SELF_UPDATE_INTERVAL=24` | Hours between checks. |
| `PNIX_SELF_UPDATE_PROMPT` | `PNIX_SELF_UPDATE_PROMPT=0` | Notice only; never prompt to pull. |
| `PNIX_SELF_UPDATE_REMOTE` | `PNIX_SELF_UPDATE_REMOTE=origin` | Remote used for fetch/pull. |
| `PNIX_SELF_UPDATE_RELEASE_REPO` | `PNIX_SELF_UPDATE_RELEASE_REPO=Dringaling/pnix` | GitHub `owner/repo` queried by release-mode self-update. |
| `PNIX_RELEASE_API_URL` | `PNIX_RELEASE_API_URL=file:///tmp/latest.json` | Override the GitHub latest-release API URL in tests. |
| `PNIX_RELEASE_BASE_URL` | `PNIX_RELEASE_BASE_URL=file:///tmp/releases` | Override the release download base URL in tests. |
| `PNIX_SELF_UPDATE_CURL_BIN` | `PNIX_SELF_UPDATE_CURL_BIN=/tmp/mock-curl` | Replace the curl binary used by release-mode self-update. |
| `PNIX_SELF_UPDATE_REEXEC` | `PNIX_SELF_UPDATE_REEXEC=1` | Test hook: suppress the check after a re-exec. |
| `PNIX_GIT_BIN` | `PNIX_GIT_BIN=/nonexistent` | Replace the git binary in update tests. |

## Contribute

| Variable | Example | Meaning |
| --- | --- | --- |
| `PNIX_CONTRIBUTE_UPSTREAM` | `PNIX_CONTRIBUTE_UPSTREAM=upstream` | Upstream URL or remote name. |
| `PNIX_CONTRIBUTE_FORK` | `PNIX_CONTRIBUTE_FORK=origin` | Fork URL or remote name. |
| `PNIX_CONTRIBUTE_BASE` | `PNIX_CONTRIBUTE_BASE=contrib/review` | PR base branch. |
| `PNIX_CONTRIBUTE_BRANCH` | `PNIX_CONTRIBUTE_BRANCH=contrib/profiles` | PR branch. |
| `PNIX_CONTRIBUTE_CACHE` | `PNIX_CONTRIBUTE_CACHE=/tmp/pnix` | Workspace cache root. |
| `PNIX_GH_BIN` | `PNIX_GH_BIN=/tmp/fake-gh` | Replace the gh binary. |

## Editor

| Variable | Example | Meaning |
| --- | --- | --- |
| `PNIX_EDITOR` | `PNIX_EDITOR=nvim` | Editor command for `pnix-edit` (overrides `.pnix.local.config`). `@bundled` forces the vendored micro. |
| `PNIX_MICRO_BIN` | `PNIX_MICRO_BIN=/path/to/micro` | Explicit micro binary. |

`PNIX_EDIT_HELP`, `PNIX_EDIT_HOOKS` and `PNIX_EDIT_AFTER_INIT` are normal
settings (environment or `.pnix.local.config`).

## Tests and detection hooks (do not use in normal workflows)

| Variable | Example | Used by |
| --- | --- | --- |
| `PNIX_FORCE_DISTRO` | `PNIX_FORCE_DISTRO=debian` | Override distro detection in tests. |
| `PNIX_FORCE_BACKEND` | `PNIX_FORCE_BACKEND=apt` | Override backend detection in tests. |
| `PNIX_OS_RELEASE` | `PNIX_OS_RELEASE=/tmp/os-release` | Alternate `os-release` file for `utils/detect.sh` tests. |
| `PNIX_GC_BIN` | `PNIX_GC_BIN=tests/mocks/pnix-gc` | Replace the `pnix-gc` binary invoked by `pnix-remove`. |
| `PNIX_INSTALL_BIN` | `PNIX_INSTALL_BIN=/tmp/pnix-install` | Replace `pnix-install` in search/create/update tests. |
| `PNIX_CREATE_PROFILE_BIN` | `PNIX_CREATE_PROFILE_BIN=/tmp/create` | Replace `pnix-create-profile` in `pnix-init` delegation tests. |
| `PNIX_CATALOG_FILE` | `PNIX_CATALOG_FILE=/tmp/catalog.tsv` | Override the catalog path. |
| `PNIX_RECOMMEND_FILE` | `PNIX_RECOMMEND_FILE=/tmp/recommend.tsv` | Override the recommendation file. |
| `PNIX_INDEX_CACHE` | `PNIX_INDEX_CACHE=0` | Disable the normalized search index cache. |
| `PNIX_INDEX_CACHE_DIR` | `PNIX_INDEX_CACHE_DIR=/tmp/index` | Directory for the normalized search index. |
| `PNIX_KEYWORD_MAP_FILE` | `PNIX_KEYWORD_MAP_FILE=/tmp/map.tsv` | Override the keyword map path. |
| `PNIX_ASSUME_TTY` | `PNIX_ASSUME_TTY=1` | Pretend stdin is a TTY (test prompts without a terminal). |
| `PNIX_FAKE_UID` | `PNIX_FAKE_UID=0` | Pretend to have a different EUID (`pnix_require_nonroot` and `.meta`/GC tests). |
| `PNIX_FAKE_USER` | `PNIX_FAKE_USER=userb` | Pretend to have a different username when writing `.meta` files in tests. |
| `PNIX_PKG_META_DIR` | `PNIX_PKG_META_DIR=/tmp/meta` | Override `/usr/share/pnix/packages` for read-only `.meta` package descriptors in tests. |
| `PNIX_TRASH_BIN` | `PNIX_TRASH_BIN=none` | Force the built-in trash fallback, or point to a stub instead of `gio`/`trash-put`. |
| `PNIX_COPY_IMAGE_MANAGERS` | `PNIX_COPY_IMAGE_MANAGERS="thunar nemo"` | Override the file managers detected by the `copy-image-to-clipboard` hook; `none` forces an empty list. |

## Test harness exports

`tests/helper.bash` exports deterministic values for every test:
`PNIX_TOKEN=deadbeef00`, `PNIX_BUILD_EPOCH=1700000000`, `PNIX_NO_PROMPT=1`,
`PNIX_GC_BIN=tests/mocks/pnix-gc`, `PNIX_SRC_DIR=$BATS_TEST_TMPDIR/src`,
`PNIX_SRC_MIN_FREE_MB=0`, plus `PNIX_FORCE_DISTRO`/`PNIX_FORCE_BACKEND`.
Tests may override them per case (e.g. `PNIX_EDITOR`, `PNIX_ASSUME_TTY`).

## Running split test suites

`tests/` is split into `tests/core/<group>/` (`lib`, `lifecycle`, `discovery`,
`overlay`, `hooks`, `ui`, `lang`), `tests/drivers/<backend>/` (`xbps`, `apt`,
`pacman`), and `tests/profiles/<distro>/<name>/`, routed by
`scripts/test-runner.sh` (`utils/detect.sh` auto-detects host distro/backend):

- `make tests` — run core suite, all 3 drivers (`xbps`, `apt`, `pacman`), and all distro static checks & profile suites.
- `make test-host` — run core suite, detected host driver, and detected host distro profiles.
- `make test-cores` — run all `tests/core/` suites.
- `make test-core <group|suite>` — run a core group (e.g. `ui`) or single suite (e.g. `recover`, `test_ui`).
- `make test-drivers [backend|all]` — run detected host driver by default, `all` (`ALL=1`) for all 3, or named backend.
- `make test-driver <backend>` — run a specific driver suite (`xbps`, `apt`, `pacman`, positional or `DRIVER=<name>`).
- `make test-profiles [distro|all]` — run `check-profiles.sh --distro`, `catalog-check.sh --distro`, and BATS suites for detected host distro by default (`all` / `ALL=1` checks all distros).
- `make test-profile [<distro>/]<name>` — run `check-profiles.sh --distro` and BATS tests for `<name>` in current or explicit distro.

## Test dependencies

The suite needs `bats`. `tests/profiles/void/tmux/test_profile_tmux.bats` also requires `zsh`
(5.9.2 tested) because it runs the generated rc menu in both Bash and Zsh; the
test fails with a clear message when `zsh` is missing. One test creates a Unix
socket with `python3`; it is skipped when `python3` is not installed.
