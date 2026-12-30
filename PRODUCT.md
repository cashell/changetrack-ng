# changetrack-ng - Product Overview

**Homepage:** <https://github.com/cashell/changetrack-ng>

Version: 0.7.7

For quick start and reference, see [README.md](README.md). For deployment and package building, see [INSTALL.md](INSTALL.md). For engineering internals, see [ARCHITECTURE.md](ARCHITECTURE.md).

---

## What It Does

`changetrack-ng` provides automated, versioned configuration backup and change tracking for Linux systems. It monitors arbitrary files and directories for modifications, records complete revision history (including content, POSIX permissions, ownership, and symlinks) in a local version control system, and supports one-command rollback (`changetrack-ng revert <path> <rev>`) to restore broken or lost configurations. It optionally sends notifications when changes are detected and runs unattended via cron or systemd timer, providing an auditable record of configuration drift, unauthorized edits, or routine maintenance activity.

It is a complete rewrite of the original `changetrack` (last maintained 2009), combining per-file flexibility with `etckeeper`-style metadata tracking, ignore patterns, and multi-VCS support.

---

## Key Features

- **Versioned backup & one-command recovery:** Preserves full revision history (contents, permissions, ownership, symlinks via versioned `.changetrack-metadata`) and allows instant restoration of prior states or deleted files with `changetrack-ng revert <path> <rev>` (plus `--dry-run` preview and `show <path> <rev>` / historical `diff` inspection). Out of the box, it tracks its own configuration (`/etc/changetrack-ng`) and writes structured change events to `/var/log/changetrack-ng.jsonl` with logrotate support.
- **Multi-VCS backends** - Git, RCS, Fossil, SVN, or Mercurial. Choose the tool your team already knows.
- **Pluggable notifications** - Email, webhook (HTTP POST JSON), OTLP (OpenTelemetry logs), or local JSON file log. Multiple notifiers can be active simultaneously.
- **Sensitive file protection** - Files without world-read permission are automatically flagged; diffs can be suppressed from notifications to prevent secret leakage.
- **Metadata tracking** - Records ownership, permissions, file type, and symlink targets alongside content history.
- **Ignore patterns** - Glob-based exclusions in `[ignore]` sections to skip noisy or irrelevant files and prune excluded subtrees during traversal.
- **File size guard** - Configurable `max_file_size` (default `10485760` bytes / 10 MB; `0` = unlimited) tracks oversized files as metadata-only without reading file content.
- **Package manager hooks** - Pre/post-transaction snapshots for apt, dnf, and pacman annotate commits with package-manager markers (`-m "pre-install: <pm>"` / `-m "post-install: <pm>"`) and wait up to `--lock-timeout 30` seconds if a background scan is active.
- **Heartbeat signaling** - Configurable "no changes" heartbeats for monitoring systems that alert on silence.
- **Zero non-core dependencies** - Runs on any Perl 5.20+ system with no CPAN modules required.
- **Execution watchdog** - Bounded external command execution (`command_timeout`, default 120s) with automatic process termination to prevent runaway subprocesses from stalling scheduled runs.
- **Cron-safe locking** - `flock`-based; overlapping invocations silently skip rather than corrupt state.
- **Flexible config loading** - explicit `-c` path, `$CHANGETRACK_CONFIG` env var, `--system`/`--user` scope flags, or convention-based defaults. Cron, systemd, and package manager hooks source a distro-native defaults file (`/etc/default/changetrack-ng` or `/etc/sysconfig/changetrack-ng`) so admins can override config path or add extra flags without editing unit or hook files.

---

## Subcommands

| Command | Purpose |
|---------|---------|
| `run` (default) | Full scan → commit → notify cycle |
| `init` | Initialize the VCS output directory |
| `status` | Show files with pending changes - including content modifications and metadata-only changes (chmod/chown) - without modifying the VCS mirror (exit 1 if any) |
| `diff [path] [rev1] [rev2]` | Show unified diff for pending (including directories/metadata) or historical changes |
| `log [path]` | Show VCS history for a tracked path, directory, or repository |
| `show <path> <rev>` | Print historical content (or symlink target) and metadata at a revision |
| `revert <path> <rev>` | Restore a file to a specific historical revision (supports `--dry-run`; pins parent directories with `O_NOFOLLOW` and refuses untrusted parent symlinks) |

---

## Configuration

Configuration uses an INI-style format with `[global]`, `[ignore]`, `[track]`, and `[notifier:<type>:<name>]` sections:

```ini
[global]
output_dir    = /var/lib/changetrack-ng
vcs           = git
max_file_size = 10485760

[notifier:email:default]
enabled = true
to      = ops@example.com

[notifier:webhook:default]
enabled = true
url     = https://hooks.example.com/changetrack

[ignore]
*.swp
*~
/etc/letsencrypt/

[track]
DIRECTORY /etc
DIRECTORY /usr/local/etc
DIRECTORY /var/spool/cron
/home/deploy/.ssh/authorized_keys
```

**`[global]`** controls VCS backend selection, file size cap (`max_file_size`), sensitive file
behavior, and operational parameters (lock timeout, command timeout, push remotes, etc.).

**`[ignore]`** lists glob/path exclusion patterns, one per line. `[ignore]`
always overrides `[track]` and prunes ignored directories during traversal.
Ready-to-use whole-`/etc` exclusions are shipped in
`packaging/etc/examples/track.d/etc-full.conf`.

**`[notifier:<type>:<name>]`** configures a notification instance.  Each
section requires `enabled = true|false`.  Supported types: `email`, `webhook`,
`otlp`, `file`.  Multiple instances of the same type are supported.

**`[track]`** lists individual files or directories (`DIRECTORY /path`) to
monitor.  Directories are traversed recursively; `[ignore]` patterns apply
during traversal and post-filtering.

Drop-in directories (`conf.d/`, `track.d/` for `[track]` and `[ignore]`,
`ignore.d/`, `notifier.d/`) and `@include` directives (`@include`,
`@include-track`, `@include-ignore`, `@include-notifier`) allow configs to be
split across multiple files for composability.
Drop-in files in `conf.d/*.conf` can override scalar `[global]` keys (`vcs`,
`output_dir`, `max_file_size`, etc.) defined in the base config file, while conflicting
definitions between multiple drop-in files or duplicate keys within the same file
remain fatal errors. `push_remote` appends across files, and `[ignore]` patterns
are collected across all loaded files.

The `HOSTNAME` / `${HOSTNAME}` token is interpolated in values, useful for multi-host configs managed by a CM tool.

---

## VCS Backends

| Backend | Model | Commit style | Notes |
|---------|-------|-------------|-------|
| Git | Whole-repo mirror | Batch (all changes in one commit per run) | Optional `push_remote` for central collection |
| RCS | Per-file flat layout | Immediate (`ci -l` per file) | Lightweight; no external repo needed |
| Fossil | Whole-repo mirror | Batch | Self-contained SQLite repo |
| SVN | Whole-repo mirror | Batch | Local `file://` repository via `svnadmin` |
| Mercurial | Whole-repo mirror | Batch | Uses `hg -R` (no working directory change) |

All whole-repo backends store tracked files in a mirror tree: `/etc/passwd` becomes `$output_dir/etc/passwd`. Symlinks are serialized as text files containing their target path.

---

## Notification Channels

| Channel | Payload | Heartbeat | Use case |
|---------|---------|-----------|----------|
| Email | Plain-text with inline diffs | Always off | Human review; existing alerting workflows |
| Webhook | JSON POST to one or more URLs | Opt-in | ChatOps, ticketing, custom integrations |
| OTLP | OpenTelemetry log records (default uncompressed `''`; optional `compression = gzip`) | On by default | Observability platforms; alert-on-absence |
| File | Per-event OTel-shaped NDJSON | Opt-in | Local audit trail; log shipping |

Notifications include: hostname, timestamp, VCS revision ID (when committed), list of changed files, metadata diffs, and (unless suppressed) content diffs.

The OTLP and File notifiers share a canonical OTel attribute model. Each event record carries `event.name` (`changetrack.file.changed`, `changetrack.file.created`, `changetrack.file.removed`, `changetrack.run.heartbeat`, `changetrack.run.warning`), configurable `severity_text`/`severity_number` per record class, separate occurred-time (file mtime) and observed-time (scan start) timestamps, and an attributes map with canonical keys (`file.path`, `file.name`, `file.directory`, `config_change.type`, `config_change.sensitive`, `config_change.diff`, `vcs.revision`, `config_change.revision`). Diffs can be capped to a configurable byte limit (`max_diff_bytes`); when truncated, a `config_change.diff_truncated` flag is added. Configured recipients can optionally be emitted as a `config_change.notified` attribute (`emit_recipients`).

---

## Scheduling

`changetrack-ng` is designed for periodic invocation:

- **systemd timer** (preferred): hourly with `Persistent=true` to catch up after downtime.
- **cron**: drop-in script for `/etc/cron.hourly/`.
- **Package hooks**: apt, dnf, and pacman hooks trigger pre/post-transaction runs with static commit annotations (`-m "pre-install: <pm>"` / `-m "post-install: <pm>"`, where `<pm>` is `apt`, `dnf`, or `pacman`) and `--lock-timeout 30`.

The flock-based lock ensures concurrent invocations (e.g., cron + package hook) do not conflict.

---

## File Type Handling

| Detected type | Tracked content | Example |
|---------------|----------------|---------|
| Regular text file | Full versioned diff | `/etc/passwd` |
| Symlink | Link target path | `/etc/localtime` |
| Binary file | Metadata only (size, perms, ownership) | `/etc/selinux/.../policy.kern` |
| Oversize file (`> max_file_size`) | Metadata only (warns on first detection) | Large log or data files |
| Empty file | Metadata only | `/etc/machine-id` (before population) |
| Unreadable file | Metadata only (warns on first detection) | `/etc/shadow` |
| Special (FIFO, socket, device) | Metadata only (warns) | `/dev/log` |
| Missing (previously tracked) | Reported as removed | Deleted config files |

Foreign VCS control directories (`.git`, `.hg`, `.svn`, `CVS`, `.bzr`, `_darcs`) and Fossil checkout databases (`.fslckout`, `_FOSSIL_`) inside tracked trees are automatically skipped so whole-repo mirrors remain isolated from nested repositories (such as `etckeeper` in `/etc`).

---

## Diagnostics

Three levels of diagnostic output are available, all written to STDERR (keeping STDOUT clean for subcommand data):

| Flag | Level | Implies | What it shows |
|------|-------|---------|---------------|
| `-v, --verbose` | `[VERBOSE]` | - | High-level run structure: config file path used, VCS backend and output directory, lock status, resolved path count, commit and notification milestones, run summary |
| `-d, --debug` | `[DEBUG]` | verbose | Every external VCS command with full arguments, effective config values (secrets redacted), files where action is taken (new/changed/removed), notification send outcomes |
| `-t, --trace` | `[TRACE]` | debug | Per-file disposition for every tracked file - fast-path skips (mtime+size unchanged), type classifications, ignore-pattern matches. Produces O(N) output for N tracked files. Use for diagnosing why a specific file is or isn't being tracked. |

Examples:

```bash
# High-level run overview
changetrack-ng --verbose run

# Full diagnostic detail (commands + actioned files)
changetrack-ng --debug run 2>debug.log

# Everything including per-file decisions (can be very large)
changetrack-ng --trace run 2>trace.log

# Inspect config + VCS commands without modifying anything
changetrack-ng --debug --dry-run run
```

---

## Deployment and Installation

`changetrack-ng` supports standard FHS system installations (under `/usr/local` or `/usr`), per-user home-directory setups, and native distribution packages (Debian `.deb`, RPM `.spec`, and standalone FatPack single-file scripts).

The defaults environment file (`/etc/default/changetrack-ng` on Debian/Ubuntu or `/etc/sysconfig/changetrack-ng` on RHEL/Fedora) allows administrators to configure `CHANGETRACK_CONFIG` and `CHANGETRACK_EXTRA_ARGS` system-wide without modifying unit files or package manager hooks.

For complete build targets, staging options, unprivileged user mode, and path tables, see [INSTALL.md](INSTALL.md).

---

## Exit Codes

Exit codes follow standard POSIX conventions: `0` indicates success (or no changes detected); `1` indicates pending changes under `status` or operational warnings; `2` indicates runtime exceptions or VCS failures; `64` indicates usage or configuration syntax errors.

For detailed subcommand exit semantics, see [man/changetrack-ng.8](man/changetrack-ng.8) and [ARCHITECTURE.md](ARCHITECTURE.md#85-exit-codes).
