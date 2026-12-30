# Changelog

All notable changes will be documented here.

**Project homepage:** <https://github.com/cashell/changetrack-ng>

## [Unreleased]

## [0.7.7] - 2026-12-30
### Security

- **Revert parent-symlink traversal & race fixes:** Hardened `ChangeTrack::Util::restore_mirror_path()` (and added `validate_restore_path()`, called from `Runner::validate_revert()` before interactive confirmation) to pin parent directories step-by-step in a forked child using `O_RDONLY | O_DIRECTORY | O_NOFOLLOW` and `fchdir(2)`. Symlink parent components are refused unless owned by root inside a root-owned directory that is non-group/world-writable or sticky, and `..` components are rejected. Restores now stream from a pre-opened mirror handle into a newly created `O_CREAT | O_EXCL | O_NOFOLLOW` tempfile handle, apply `fchown` then `fchmod` directly on that handle before atomic `rename`, and atomically rename symlink snapshots. Removed the post-revert path-based `_restore_file_metadata()` call from `ChangeTrack::Runner`. Thank you to kta1kri (<https://github.com/kta1kri>) for reporting the parent-symlink privilege escalation vulnerability.

### Changed

- **Modern Perl pragma standardization:** Standardized all scripts, modules, tools, tests, and developer docs on `use v5.20; use warnings; use utf8;`, removing redundant `use strict;` and `use feature` directives (and stripping a stray UTF-8 BOM from `MockSendmail.pm`).

### Fixed

- **Notification UTF-8 encoding & email MIME headers:** Added `MIME-Version: 1.0` and `Content-Transfer-Encoding: 8bit` headers in `ChangeTrack::Notify::Email`, and added shared `_decode_utf8_safe()` UTF-8 normalization in `ChangeTrack::Notify::Base` (applied across Email, Webhook, OTLP, and File notifiers) to prevent double UTF-8 encoding of raw VCS diff bytes and paths.

## [0.7.6] - 2026-11-17
### Added

- **Dedicated `[ignore]` config section & `ignore.d/` drop-ins (`CONF-3`):**
 - Added a line-oriented `[ignore]` section to `ChangeTrack::Config` (accepted in the main config, `conf.d/*.conf`, `track.d/*.conf`, `ignore.d/*.conf`, and `@include` / `@include-track` / `@include-ignore`), returning deduplicated patterns via `$cfg->ignore()`.
 - Added `packaging/etc/examples/track.d/etc-full.conf` as a ready-to-use drop-in for tracking `DIRECTORY /etc` with curated `[ignore]` rules.
- **File size guard (`max_file_size`, `CONF-4`):**
 - Added `[global] max_file_size` (default `10485760` bytes / 10 MB; `0` = unlimited). Files exceeding the limit are classified as `oversize` and tracked as metadata-only with a one-time warning without reading file content.
- **Versioned `.changetrack-metadata` & full-fidelity historical `revert` (`FEAT-5`):**
 - Staged and committed `.changetrack-metadata` in whole-repo VCS backends (`Git`, `Fossil`, `SVN`, `Mercurial`) before `commit()` (with rollback on commit failure), and embedded `[changetrack-meta: ...]` tags in `RCS::checkin()` (`ci -f -l`) so metadata-only changes create real VCS revisions and `revert <path> <rev>` restores historical `mode`, `uid`, and `gid` across all 5 backends.
- **Non-destructive historical inspection (`FEAT-6`):**
 - Added `changetrack-ng show <path> <rev>` (`Runner::show_path` and `VCS::*::show_at_revision`) to print recorded metadata and historical file content (or symlink target) without mutating disk or mirror state.
 - Extended `changetrack-ng diff [path] [rev1] [rev2]` across all 5 VCS backends (`0` revs = live vs HEAD, `1` rev = `<rev1>` vs live, `2` revs = `<rev1>` vs `<rev2>`).
 - Added `revert --dry-run` / `-n` to preview target metadata and unified diff without acquiring the run lock or modifying disk.
- **VCS revision IDs in `Report` and all 4 notifiers (`NOTIFY-3`):**
 - Captured commit/checkin revision identifiers across all 5 VCS backends in `ChangeTrack::Report` and emitted them in `Report::to_text()`, Email summaries, Webhook JSON payloads, and File/OTLP attributes (`vcs.revision` and `config_change.revision`).
- **CLI `--lock-timeout` override & DNF5 `actions.d` support (`OPS-10`, `PKG-6`):**
 - Added `--lock-timeout <seconds>` CLI option (passed into `run` and `revert`) and configured `--lock-timeout 30` across apt, DNF4/DNF5, and pacman package-manager hooks.
 - Added `packaging/hooks/dnf/changetrack-ng.actions` for DNF5 (`libdnf5-plugin-actions`) alongside DNF4 Python `sitelib` plugin installation.
- **Default self-configuration tracking:**
 - Added `DIRECTORY /etc/changetrack-ng` to default configuration templates so changes to changetrack-ng's own configuration and drop-ins are automatically tracked and versioned out of the box.
- **Logrotate configuration and packaging:**
 - Added logrotate configuration for `/var/log/changetrack-ng.jsonl` (and `/var/log/changetrack-ng-apt-debug.log`) with monthly rotation and retention, integrated into Debian packaging, RPM spec, and installation targets.

### Changed

- **Two-stage ignore engine with directory pruning & glob enhancements (`CONF-3`, `DEBT-5`):**
 - Updated `ChangeTrack::Runner` to prune ignored directories early during `File::Find` traversal (`$File::Find::prune = 1`), apply a unified post-filter so `[ignore]` unconditionally overrides `[track]`, purge newly ignored paths from `.changetrack-metadata`, and support `**`, `/**/`, and `[...]` character-class globs in `_glob_to_re()`.
- **Strict `[track]` validation & `${HOSTNAME}` expansion (`CONF-4`, `DOC-5`):**
 - Validated `[track]` option tokens (`sensitive=auto|yes|no|true|false|1|0`), added comma-separated per-track email recipient parsing, handled bare directories listed without `DIRECTORY` with a warning, and supported `${HOSTNAME}` alongside bare `HOSTNAME`.
- **Metadata dirty tracking (`PERF-6`):**
 - Added `is_dirty()` tracking to `ChangeTrack::Metadata` so `Runner::run()` skips rewriting `.changetrack-metadata` when no records changed.
- **Strict CLI argument/flag validation & default VCS alignment (`CORR-15`, `PKG-7`):**
 - Rejected unknown flags and unexpected positional arguments across all subcommands (`run`, `init`, `status`, `diff`, `log`, `show`, `revert`) with exit status `64`.
 - Aligned unset `vcs` fallback in `ChangeTrack::Runner` to `git` (matching `init` and config templates).
- **Packaging & installation defaults (`PKG-6`, `PKG-7`):**
 - Changed `Makefile` defaults to `SYSCONFDIR ?= /etc` and `LOGROTATEDIR ?= /etc/logrotate.d`, rewrote the default config path in `_install_bin` when `SYSCONFDIR` is overridden, updated Pacman hooks to source `/etc/default/changetrack-ng`, and added `override_dh_fixperms` in `packaging/debian/rules` (`0640` config, `0700` `/var/lib/changetrack-ng`).
- **Tracked path deduplication:**
 - Deduplicated tracked files during scan expansion in `ChangeTrack::Runner`, preventing redundant `stat()` calls, duplicate notifications, or multiple processing when individual files overlap with tracked directories or when paths are specified multiple times.
- **Default file notifier enabled:**
 - Enabled the local JSONL file notifier (`[notifier:file:default]`) by default in standard configurations pointing to `/var/log/changetrack-ng.jsonl` with `full_diff = 0` (metadata and change summary without raw diff payload), providing an immediate local audit log out of the box.
- **Documentation reconciliation (`DOC-5`):**
 - Reconciled `README.md`, `PRODUCT.md`, `ARCHITECTURE.md`, `INSTALL.md`, `docs/COOKBOOK.md`, `docs/QUICKSTART.md`, `man/changetrack-ng.8`, `man/changetrack-ng.conf.5`, `AGENTS.md`, `lib/ChangeTrack/Util.pm`, and `packaging/debian/control` with `[ignore]`, `max_file_size`, `show`, historical `diff`, `revert --dry-run`, `--lock-timeout`, OTLP `compression` default, `push_remote` backends, `__CHANGETRACK_NG_SYMLINK_TARGET__` spelling, exit codes, and install paths.

### Removed

- **Legacy `[global] ignore =` configuration key (`CONF-3`):**
 - Removed `ignore` from `[global]` (now a fatal parse error directing users to `[ignore]`).
- **Obsolete `update-ignore` subcommand (`DEBT-15`):**
 - Removed `update-ignore` from `bin/changetrack-ng`, tests, and documentation (obsoleted by Perl-side ignore filtering and mirror isolation flags).

### Fixed

- **`revert` permission bugs, missing parent directories & clean mirror state (`CORR-14`, `CORR-18`):**
 - Fixed `0777` symlink-to-file permission corruption, `0600` deleted-file fallback permissions, spurious symlink warnings, missing parent directory creation in `Util::restore_mirror_path()`, dirty mirror index state after `revert` across all 5 backends, and `SVN` (`r2`) / `Mercurial` (`1:hash`) revision normalization.
- **`diff`, `status`, and `log` edge cases (`CORR-16`, `CORR-18`):**
 - Fixed `diff` crashing with `Is a directory` on directory paths, surfaced metadata-only diffs in `changetrack-ng diff`, fixed `status` skipping `file -> binary/unreadable/oversize` transitions, and implemented repo-wide `log` (including deleted files) and directory `log` expansion on `Fossil` and `RCS`.
- **Non-trackable metadata reporting & notification consistency (`CORR-17`, `NOTIFY-4`):**
 - Reported metadata changes (`chmod`/`chown`) on already-tracked `binary`, `unreadable`, `special`, and `oversize` files, unioned parent-directory email recipients on deleted files, deduplicated per-track recipients across multiple `[notifier:email:*]` instances, and propagated `push_remote` failures into `$report->warnings`.

## [0.7.5] - 2026-11-03
### Added

- **Packaging documentation coverage:**
 - Added [SECURITY.md](SECURITY.md), [docs/QUICKSTART.md](docs/QUICKSTART.md), and [docs/COOKBOOK.md](docs/COOKBOOK.md) to Debian (`dh_installdocs`) and RPM (`%doc`) package manifests.
 - Expanded [.reuse/dep5](.reuse/dep5) patterns to recursively cover all documentation and packaging directories.

### Changed

- **Maintainer contact address:**
 - Updated project maintainer contact email address across repository files.
- **Atomic `.gitignore` updates in `update-ignore`:**
 - `bin/changetrack-ng` (`_update_gitignore`) now writes `output_dir/.gitignore` via a mode-`0600` sibling temporary file and atomic `rename()`, matching `ChangeTrack::Metadata::save()`.
- **Consolidated `--debug` config redaction:**
 - Deduplicated `[global]` and notifier `--debug` config-dump masking in `ChangeTrack::Runner` into `_redacted_config_value()` and expanded the secret key matcher to cover `key`, `auth`, `bearer`, and `credential`.
- **Mirror isolation for foreign VCS control paths:**
 - Foreign VCS control directories (`.git`, `.hg`, `.svn`, `CVS`, `.bzr`, `_darcs`), `.git` submodule/worktree files, Fossil checkout databases (`.fslckout`, `_FOSSIL_`), and internal excluded directories are now pruned during directory traversal instead of being mirrored or walked.
- **Versioned release and build staging directories:**
 - Updated `tools/build-packages` (`make packages`, `make deb`, `make rpm`, `make clean-build`) to stage build trees and release artifacts under versioned subdirectories (`~/dev/build/changetrack-ng/v<version>/` and `~/dev/releases/changetrack-ng/v<version>/`) so historical release builds are preserved cleanly.
 - Updated `generate_checksums()` in `tools/build-packages` to exclude `.buildinfo` and `.changes` metadata files from `SHA256SUMS` so checksums match the published release assets, and cleaned temporary in-tree tarballs/fatpack scripts and `rpmbuild` subdirectories during builds.
 - Documented the mandatory pre-release package build verification gate (`make packages`), version-confirmation discipline, annotated Git tagging (`git tag -a vx.y.z`), and GitHub Release publication workflow (`gh release create`) with the 10 canonical release assets in `AGENTS.md` and `CONTRIBUTING.md`.

### Fixed

- **Run lock enforcement on `revert`:**
 - `ChangeTrack::Runner::revert_path()` now acquires the advisory run lock (`lock_path` / `lock_timeout`) before modifying the VCS mirror or live file, refusing if another run holds the lock without ever stealing a live run's lock under `--force`.
- **Retained metadata on failed VCS removals:**
 - `ChangeTrack::Runner` now stages `$vcs->remove()` before marking a vanished (or newly non-trackable) file as removed in `.changetrack-metadata` and the run report, preserving the metadata record on error so the removal is retried on the next run.
- **Honest permission-tightening failure warning:**
 - `ChangeTrack::Runner::_enforce_output_permissions()` now checks the return value of `chmod()` and logs `"Cannot tighten insecure permissions..."` when `chmod()` fails instead of falsely reporting success.
- **Unbounded `run_cmd()` stdin write on hung subprocesses:**
 - `ChangeTrack::Util::run_cmd()` now enforces `command_timeout` while writing and flushing `input` to a child process's stdin pipe, preventing a stalled `sendmail` or external command from blocking past the timeout and holding the run lock indefinitely.
- **Silent tracking failure on etckeeper and nested-repository trees:**
 - Files inside a tracked directory containing another tool's VCS repository (such as `/etc/.git` on `etckeeper` hosts, `.svn/`, or `.hg/`) were previously mirrored along with the foreign control directory, causing whole-repo backends to treat the subtree as a nested repository and silently skip committing changes below it. Added a startup warning for pre-existing nested repositories inside `output_dir`, and silently purge stale foreign-VCS records from `.changetrack-metadata`.
- **Tracked ignore and attributes file interference:**
 - Whole-repo backends now isolate mirror commits from VCS ignore and attribute files inside tracked trees (`git add -f --`, `.git/info/attributes` neutralization of `text`/`eol`/`ident`/`filter`/`diff`, `svn add --no-ignore`, `hg status -A` for `.hgignore`-matched paths, and `fossil add --force`).

## [0.7.4] - 2026-10-24
### Added

- **Documentation additions:**
 - Added [SECURITY.md](SECURITY.md) covering supported release branches, responsible vulnerability disclosure process (`topher+github@zyp.org`), and architectural threat boundaries.
 - Added [docs/COOKBOOK.md](docs/COOKBOOK.md) providing production recipes for host integrity, Nginx/reverse proxy team routing, OpenTelemetry (OTLP) enterprise monitoring, multi-destination audit logging, user dotfile tracking, and central remote Git backups.
 - Added [docs/QUICKSTART.md](docs/QUICKSTART.md) with a 5-minute practical onboarding walkthrough.
 - Added a comprehensive Documentation Index table and reciprocal cross-links across `README.md`, `PRODUCT.md`, `INSTALL.md`, `ARCHITECTURE.md`, and `CONTRIBUTING.md`.
- **Automated documentation verification tooling:**
 - Enhanced `tools/doc-lint` to validate POD syntax across all modules and manual pages via `Pod::Checker`, and verify that all relative markdown links resolve to existing files.

### Changed

- **Configuration drop-in inheritance:**
 - `conf.d/*.conf` drop-in files can now override scalar `[global]` keys (`vcs`, `output_dir`, `interval`, etc.) defined in the base config file while still rejecting conflicting definitions between multiple `conf.d/*.conf` drop-ins or duplicate keys within the same file.
- **Structured notification event consolidation:**
 - Consolidated OpenTelemetry change-event normalization into `ChangeTrack::Notify::Base::_build_change_event()`, ensuring `Notify::File` and `Notify::OTLP` emit identical attributes and consistently emit the `'[diff suppressed - sensitive file; view via VCS log]'` placeholder when `sensitive_notify = suppress`.
- **Codebase pruning and dead code elimination:**
 - Removed unused `config_keys()` and duplicate `_sleep()` methods from notifier classes, unused `parse_claude_md()` from `tools/doc-lint`, and redundant `install` rules from `packaging/debian/rules`.
- **VCS execution optimizations:**
 - Cached `HEAD` existence in `ChangeTrack::VCS::Git` and removed redundant per-commit `crlf-glob` subprocess invocation in `ChangeTrack::VCS::Fossil::commit()`.
- **Documentation de-duplication and separation of concerns:**
 - Streamlined `README.md` by delegating detailed OTLP/File attribute tables to `man/changetrack-ng.conf.5` and `ARCHITECTURE.md`, and delegating full Makefile variable override tables to `INSTALL.md`.
 - Streamlined `PRODUCT.md` by delegating raw filesystem layout paths to `INSTALL.md` and exit code definitions to `man/changetrack-ng.8` and `ARCHITECTURE.md`.
- **Legacy documentation archival:**
 - Archived pre-v0.3.0 implementation plan `PLAN.md` to `docs/archive/PLAN.md` with historical archive notice.
 - Archived `docs/agy-fixes.md` to `docs/archive/reviews/2026-09-agy-fixes.md`.
 - Consolidated completed feature design specifications and execution plans from `docs/superpowers/` into `docs/archive/plans/` and `docs/archive/specs/`.

### Fixed

- **VCS non-mutation during read-only commands:**
 - Made `diff()` (and `is_dirty()`) non-mutating across all 5 VCS backends (`Git`, `RCS`, `SVN`, `Mercurial`, `Fossil`) via `ChangeTrack::VCS::Base::_with_temp_mirror_sync()`, preventing read-only `status`, `diff`, and `run --dry-run` invocations from altering the VCS mirror or masking changes from subsequent runs.
- **RCS revert safety and path traversal protection:**
 - Fixed `ChangeTrack::VCS::RCS::revert()` to use `co -p<rev>` instead of `co -r<rev> -l`, preventing RCS lock corruption on subsequent check-ins, and routed `RCS::output_path()` through `_mirror_rel()` to reject `..` path traversal.
- **File truncation diffs and metadata-only status reporting:**
 - Fixed `run`, `status`, and `diff` to capture unified diffs when a tracked non-empty file is truncated to 0 bytes, and updated `status` to report metadata-only changes (`chmod`/`chown`) with `(meta: ...)`.
- **Deleted file history and revert operations:**
 - Fixed `Mercurial::log_history()`, `SVN::log_history()`, and `SVN::revert()` to support files that have been deleted from the working tree.
- **Self-tracking exclusion boundaries:**
 - Expanded `Runner::_internal_exclude_paths()` to automatically exclude the SVN repository directory (`$output_dir-svnrepo`), `lock_path`, and enabled `file` notifier log paths from self-tracking.
- **Subcommand timeouts and email delivery protection:**
 - Routed `Notify::Email::_send_one()` through `ChangeTrack::Util::run_cmd()` with `SIGPIPE` protection (`local $SIG{PIPE} = 'IGNORE'`) and applied `command_timeout` across all CLI subcommands (`status`, `diff`, `log`, `revert`, `init`).
- **User systemd unit packaging:**
 - Fixed `make install-user-systemd` in `Makefile` to strip the root-only `@DEFAULTSDIR@` `EnvironmentFile` directive and rewrite `--system` to `--user`.
- **Documentation technical accuracy and defects:**
 - Corrected `man/changetrack-ng.conf.5` sensitive file auto-detection formula from `(mode & 0044 == 0)` to `(mode & 0004 == 0)` (no world-read bit) to accurately reflect `Runner.pm`.
 - Removed invalid per-notifier `sensitive_notify` override from `man/changetrack-ng.conf.5` which was rejected as an unknown key by `Config.pm`.
 - Documented missing `max_diff_bytes` option under `HTTP Webhook notifier` in `man/changetrack-ng.conf.5`.
 - Documented `OTEL_EXPORTER_OTLP_HEADERS` in `=head1 ENVIRONMENT` in `man/changetrack-ng.conf.5`.
 - Removed nonexistent exit code `75` from `man/changetrack-ng.8` and documented `--system` and `--user` options.
 - Fixed POD syntax error in `lib/ChangeTrack/Notify/Base.pm` (missing `=back` before `=head1 SUBCLASS HELPERS`).
 - Fixed single-test command examples in `README.md` and `CONTRIBUTING.md` referencing non-existent `t/01-config*.t` files to use `t/06-vcs-git.t`.

## [0.7.3] - 2026-10-12

### Added

- **Automated package building tooling:**
 - Added `tools/build-packages` to orchestrate isolated out-of-tree builds for release tarballs, standalone FatPack script, Debian packages (`3.0 quilt`), and RPM packages (`.noarch.rpm` and `.src.rpm`).
 - Added `make deb`, `make rpm`, `make packages` (alias `make release-artifacts`), and `make clean-build` targets to root `Makefile`.

### Fixed

- **Defaults environment file installation in packages and Makefile:**
 - `Makefile`'s `install` target now installs `_install_defaults` (`/etc/default/changetrack-ng` on Debian/Ubuntu or `/etc/sysconfig/changetrack-ng` on RHEL/Fedora).
 - `packaging/debian/rules` explicitly installs `/etc/default/changetrack-ng` and marks it as a conffile.
 - `packaging/rpm/changetrack-ng.spec` passes `DEFAULTSDIR=%{_sysconfdir}/sysconfig` and registers `/etc/sysconfig/changetrack-ng` as `%config(noreplace)`.
- **Debian source format compliance:**
 - Switched Debian source format from `3.0 (native)` to standard `3.0 (quilt)` in `packaging/debian/source/format` for Debian and Ubuntu distribution readiness.
- **Release tarball test resilience:**
 - Made `CLAUDE.md` presence check conditional in `tools/doc-lint` so that `make test` executed inside unpacked release tarballs passes cleanly without requiring repository-internal developer docs.
- **RPM spec documentation manifest completeness:**
 - Added `CONTRIBUTING.md`, `ARCHITECTURE.md`, and `PRODUCT.md` to `MANIFEST.toml` full distribution target so `%doc` declarations in `changetrack-ng.spec` succeed during `rpmbuild`.

## [0.7.2] - 2026-10-11

### Security

- **Enforce private permissions and restrictive umask.**
 - `bin/changetrack-ng` initializes with `umask(0077)` so all created files, repositories, mirrors, and temp files are created with private permissions.
 - `ChangeTrack::Runner` inspects the permissions of `output_dir` and sibling repositories (`output_dir.fossil`, `output_dir-svnrepo`), tightening permissions (`chmod $mode & ~0077`) when group or world access is detected, and records a warning in both logger and run report.
 - `Makefile` and `packaging/rpm/changetrack-ng.spec` configure `/var/lib/changetrack-ng` with `0700` permissions on installation.

### Fixed

- **Prevent permanent loss of changes on VCS and file processing failures.**
 - `ChangeTrack::Runner` rolls back in-memory metadata records to their loaded state (or deletes newly tracked records) when `_process_file` encounters an error, preventing updated mtime/size from being written to the sidecar.
 - Metadata sidecar persistence is sequenced to occur after whole-repo VCS commit completes, ensuring failed commits do not advance the metadata snapshot.
 - VCS backends (`Git`, `Mercurial`, `SVN`, `Fossil`) now croak with stderr details when `diff()` commands fail, preventing failed VCS executions from being treated as "unchanged".
- **Packaging template placeholder substitutions.**
 - `packaging/debian/rules` now substitutes `@BINDIR@` and `@DEFAULTSDIR@` in `packaging/hooks/apt-pre`, `packaging/hooks/apt-post`, and `packaging/cron/changetrack-ng`.
 - `packaging/debian/changetrack-ng.service` is synced with `packaging/systemd/changetrack-ng.service` (`EnvironmentFile`, `WorkingDirectory`, `--system`, and `$CHANGETRACK_EXTRA_ARGS`).
 - `packaging/rpm/changetrack-ng.spec` substitutes `@DEFAULTSDIR@` with `%{_sysconfdir}/sysconfig` in service, cron, and dnf plugin files.
- **Non-blocking DNF hook execution.**
 - `packaging/hooks/dnf/changetrack_ng.py` executes pre-install hook with `required=False` and outputs warnings to `sys.stderr` on hook exit failures rather than raising `dnf.exceptions.Error`, preventing changetrack failures from blocking package manager transactions.
- **Atomic temporary-file-and-rename for revert restore operations.**
 - `ChangeTrack::Util::restore_mirror_path` restores regular files via a temporary file in the destination directory (`File::Temp::tempfile`) and atomic `rename`, preventing truncation of live system files during restore. Preserves existing file mode and ownership prior to rename and unlinks the temporary file on error.
- **Dead stubs removed and config key deprecation documented.**
 - Removed unused stubs `ChangeTrack::Metadata::import_from_v1_statistics` and `ChangeTrack::Runner::_glob_match`. Documented deprecation of `interval` global configuration key (scheduling handled by systemd timer or cron).
- **Notifier error propagation and report context.**
 - `ChangeTrack::Report` supports `vcs` and `message` fields, initialized by `Runner` to ensure notifiers receive VCS type and commit message metadata.
 - `ChangeTrack::Notify::Base::send` bubbles errors from `send_changes` to `Runner`, which catches notifier exceptions and records actionable warnings in the report.
 - `ChangeTrack::Notify::Webhook` and `ChangeTrack::Notify::OTLP` now die on terminal failure after 3 failed attempts in `_post_with_retry`.
 - `ChangeTrack::Notify::Email` dies if the sendmail delivery pipe fails to close cleanly.

### Performance

- **Lazy DNS resolution in configuration loader.**
 - `ChangeTrack::Config` only evaluates `_config_hostname()` (and invokes DNS lookups) when a parsed configuration value contains the `\bHOSTNAME\b` token, avoiding unnecessary DNS queries on systems where HOSTNAME interpolation is not used.
- **Single-pass lstat and stat caching in metadata processing (PERF-4).**
 - `ChangeTrack::Metadata` methods `can_skip_content_diff`, `changed_since_load`, `update_from_stat`, and `diff_summary` accept an optional `$stat_ref` arrayref parameter (with `_classify_file` handling optional `$stat_ref`), maintaining full backward compatibility by falling back to `lstat($path)` when omitted.
 - `ChangeTrack::Runner::_process_file` executes a single `lstat` call per tracked file at entry, using the result for vanished-file detection, passing the stat buffer into `Metadata` check and update routines, and forwarding the pre-extracted file mode integer to `_resolve_sensitive` to eliminate redundant filesystem stat operations.

### Changed

- **VCS backend consolidation and Subversion modernization.**
 - Hoisted default implementations of `output_path`, `_rel_path`, `checkin`, and `is_dirty` into `ChangeTrack::VCS::Base`.
 - Removed duplicate method implementations across whole-repo backends (`Git`, `Mercurial`, `Fossil`, `SVN`).
 - Removed redundant `eval` error handling wrapper around `run_cmd` in `ChangeTrack::VCS::Fossil::_run`.
 - Modernized `ChangeTrack::VCS::SVN` to use native absolute working-copy paths (`$mirror`, `$output_dir`) across all SVN commands, eliminating the process-wide `getcwd()` and `chdir()` context switching.
- **Runner non-trackable file handling deduplicated.**
 - Extracted shared helper `_handle_non_trackable` in `ChangeTrack::Runner` to deduplicate VCS removal staging, change reporting, and logging across `special`, `unreadable`, and `binary` file types.
- **Consolidate HTTP retry and backoff in notification base class (DEBT-11).**
 - Hoisted shared HTTP request retry helper `_http_post_with_retry` and fallback `_sleep` into `ChangeTrack::Notify::Base`.
 - Consolidated 3-attempt exponential backoff logic between `ChangeTrack::Notify::Webhook` and `ChangeTrack::Notify::OTLP` while preserving notifier-specific JSON encoding, gzip compression, header resolution, and test-mockable `_sleep` overrides.

### Documentation

- **Developer and architecture documentation reconciliation.**
 - Reconciled `CLAUDE.md`, `ARCHITECTURE.md`, and manual pages (`man/changetrack-ng.8`, `man/changetrack-ng.conf.5`) with codebase implementation: configurable `command_timeout` (default 120s), Fossil backend `--chdir` command flags, Subversion backend absolute working-copy paths, private 0700 storage permissions, removal of legacy v1 config auto-detection reference, and updated test suite count (1,043 tests across 36 files).

## [0.7.1] - 2026-09-18

### Fixed

- **Config parser now strips inline comments.** `#` or `;` preceded by
  whitespace is treated as an inline comment and removed before parsing.
  Previously only full-line `#` comments were recognized, so uncommenting a
  sample config line like `max_diff_bytes = 0  # unlimited` would fail with
  a parse error.
- **Full-line `;` comments are now recognized** in addition to `#`, following
  standard INI conventions.
- **Sample config inline comments corrected.** All four copies of the default
  config file used `;` for inline comments (an INI convention the parser did
  not previously support).  Replaced with `#` for consistency.
- **Directory deletion detection and VCS removal.** Tracked directories now
  reconcile vanished files against recorded metadata sidecar entries. When a
  file in a tracked directory is deleted from disk, `Runner` detects the deletion,
  removes the mirror working copy and stages/records removal across all VCS backends
  (Git, SVN, Mercurial, Fossil, RCS), removes the metadata record, and reports
  the removal in run reports and `status`/`diff` subcommands.
- **Bidirectional file type transition handling.** When files transition between
  trackable types (`file`, `symlink`, `empty`) and non-trackable types (`special`,
  `binary`, `unreadable`), transitions are now detected and recorded cleanly:
  trackable-to-non-trackable transitions remove the mirror from the VCS backend,
  while non-trackable-to-trackable transitions treat the file as a new checkin.
- **Subcommand debug and trace propagation.** CLI subcommands (`status`, `diff`,
  `log`, `revert`) now pass `--debug` and `--trace` flags into `Runner`, activating
  command execution debug tracing in `ChangeTrack::Util::run_cmd`.
- **Test suite platform safety.** Wrapped symlink creation tests in capability
  probes to prevent test aborts on restricted filesystems, and corrected the
  decompression module in OTLP tests to core `IO::Uncompress::Gunzip`.

### Security

- **Drop-in configuration permission audit.** Insecure permission warnings now
  inspect all loaded configuration files returned by `ChangeTrack::Config->loaded_files`
  (including drop-in directories and `@include` files), warning if any configuration
  file in a secret-bearing setup is world-readable (`mode & 0004`).

### Documentation

- Clarify automatic drop-in directories and explicit `@include*` support for
  custom drop-in files/directories in the README and sample configs.

## [0.7.0] - 2026-06-29

Security hardening release. Consolidated from a multi-tool security review
(`SECURITY-REVIEW.md`); see `SECURITY-PLAN.md` and `SECURITY-IMPL-LOG.md` for the
phased implementation and per-finding status.

### Security

- **TLS verification is now explicit** on the webhook and OTLP notifiers
  (`verify_SSL => 1` on the secure path). Previously verification relied on the
  `HTTP::Tiny` default, which is unverified on the Perl 5.20 floor
  (`HTTP::Tiny` < 0.083), so payloads with auth headers/tokens could be sent over
  unverified TLS even without `insecure = 1`.
- **Credential redaction in logs.** A shared `redact_secrets`/`redact_url` helper
  masks URI userinfo and token-like parameters in: the `--debug` command trace,
  the `--debug` effective-config dump (now also covering `url`/`uri`/`endpoint`/
  `remote`), webhook failure warnings, and Git/Fossil/Mercurial push-failure
  warnings.
- **OTLP header CRLF-injection defense.** Header keys/values are stripped of
  CR/LF/NUL after percent-decoding, preventing HTTP header injection via
  `OTEL_EXPORTER_OTLP_HEADERS`.
- **Email hardening.** Sendmail invocation adds a `--` end-of-options terminator
  before the recipient (argument-injection defense); `From:`/`To:`/`Subject:`
  values are stripped of CR/LF (header-injection defense); `_find_sendmail` skips
  relative `PATH` entries.
- **Path-traversal containment.** Track paths containing `..` are now rejected at
  config load, and the whole-repo VCS backends assert mirror paths stay within
  `output_dir`.
- **Safer on-disk writes.** Metadata sidecar saves now use `File::Temp`
  (`O_EXCL`, mode 0600) instead of a predictable `*.tmp.$$` name; the lock file is
  opened with `O_NOFOLLOW` where available and no longer falls back to a bare,
  world-writable `/tmp` path; `revert` re-checks the target is a regular file
  immediately before `chmod`/`chown`.
- **Webhook info-leak fix.** Diff line counts are zeroed for sensitive files when
  the diff body is suppressed, and the webhook now honors `max_diff_bytes`.

### Added

- **`command_timeout` global config key** (default `120`, `0` = unlimited).
  Bounds every external command with a wall-clock watchdog that kills the child,
  so a hung or runaway tool cannot hang a scheduled (cron/systemd) run.
- **`max_diff_bytes` for the webhook notifier** (default `0` = unlimited),
  matching the otlp/file notifiers; truncation adds a `diff_truncated` flag.
- **`ctime` in the metadata fast path**, so a same-size edit that restores the
  previous mtime is no longer missed.

### Changed

- `run_cmd` now drains stdout/stderr to EOF (no more silent truncation after an
  idle gap) and reports signal termination as `128 + signal`.
- `status`/`diff`/`log` now fail loudly when a VCS backend errors instead of
  reporting a false-clean (empty) result.
- Notifier send failures are now surfaced as warnings and recorded on the run
  report (previously visible only under `--debug`).
- A failed metadata save now aborts the run before committing/notifying, instead
  of proceeding with desynced state.
- OTLP endpoint resolution ignores a defined-but-empty `OTEL_*` env var instead
  of letting it silently disable sends.

### Fixed

- RCS flat-layout archive collision: distinct paths such as `/etc/a/b` and a real
  file named `/etc/a:b` no longer map to the same archive (colon/percent are now
  escaped).
- `git diff --cached` errors are no longer misread as "has changes".
- Unchecked I/O is now checked: `git config` results, `close` after content writes
  (SVN/Mercurial/Fossil), and the `update-ignore` write.
- `init` accepts the `mercurial` alias (not just `hg`).
- An unknown command-line option is reported as such (exit 64) instead of being
  mislabeled as an unknown subcommand.
- A disabled notifier no longer reserves its name, so an enabled same-named
  instance elsewhere loads correctly.
- `revert <path> <rev>` rejects a revision beginning with `-` (argument-injection
  defense).
- Dead/unreachable branches removed; corrected the symlink-snapshot prefix typo;
  fixed POD in `Report`, `VCS::Base`, and `Lock`.

### Migration notes

- **TLS:** endpoints using self-signed certificates without `insecure = 1` will
  now fail TLS verification (correct behavior). Set `insecure = 1` per notifier if
  you intentionally use self-signed certificates.
- **RCS backend:** mirror/archive filenames for tracked paths that contain a
  literal `:` change (the colon is now percent-escaped). Existing archives for
  such paths will be re-created under the new name on the next run.
- **Tracked symlinks** are re-snapshotted once after upgrade due to the corrected
  snapshot prefix constant.
- **Config:** any `[track]` entry containing a `..` segment is now a fatal config
  error; rewrite it as a canonical absolute path.
- **Lock path:** non-root runs without `HOME`/`XDG_*` now use a per-UID lock path
  rather than a shared `/tmp/changetrack-ng.lock`.

## [0.6.1] - 2026-06-25

### Added

- **`emit_recipients` config key** (both `otlp` and `file` notifiers, default `0`).
  When enabled, each change record includes a `config_change.notified` attribute
  listing the configured recipients for that file. Off by default to keep
  recipient lists out of the telemetry stream.
- **`max_diff_bytes` config key** (both `otlp` and `file` notifiers, default `0` =
  unlimited). Caps the size of the `config_change.diff` attribute in the emitted
  record. When a diff exceeds the cap it is truncated and a
  `config_change.diff_truncated = true` flag is added to the record. The full diff
  always remains in the VCS; this only bounds the notification payload. Sensitive-file
  suppressed-diff placeholders are never truncated.
- **`severity_change` config key** (both `otlp` and `file` notifiers, default
  `INFO`). Severity name assigned to file-change, file-create, and file-remove
  event records. Accepts `DEBUG`, `INFO`, `WARN`, or `ERROR` (case-insensitive);
  invalid or blank values fall back to `INFO`.
- **`severity_heartbeat` config key** (both `otlp` and `file` notifiers, default
  `DEBUG`). Severity name for heartbeat ("nothing changed") records.
- **`severity_warning` config key** (both `otlp` and `file` notifiers, default
  `WARN`). Severity name for scan-warning records.
- **Canonical OTel attribute model on both notifiers.** Every event record now
  carries a common set of attributes: `file.path`, `file.name`, `file.directory`,
  `config_change.type`, `config_change.sensitive`, `config_change.diff`,
  `file.mode`, `file.owner.name`, `file.group.name`, `file.size`,
  `changetrack.files_tracked`, `changetrack.run_duration_ms`. Event name values
  are `changetrack.file.changed`, `changetrack.file.created`,
  `changetrack.file.removed`, `changetrack.run.heartbeat`,
  `changetrack.run.warning`.
- **Occurred-time vs observed-time distinction.** Both notifiers now populate
  separate occurred and observed timestamps per record. Occurred time is the
  file mtime (mapped to `timeUnixNano` / `timestamp`); observed time is the
  scan start (`observedTimeUnixNano` / `observed_timestamp`). Records without
  an mtime fall back to observed time for both fields.

### Changed

- **File notifier output format.** The File notifier now writes one
  OTel-shaped JSON record **per event** (one per changed file, one per
  heartbeat, one per warning) as append-only NDJSON, replacing the previous
  single-object-per-run format. Each record carries `timestamp`,
  `observed_timestamp`, `event_name`, `severity_text`, `severity_number`,
  `body`, `resource`, and an `attributes` map.

## [0.6.0] - 2026-05-19

### Breaking Changes

- **Notifier configuration format redesigned.** The flat `notify = email webhook`
  list and all `[global]`-prefixed notifier keys (`email_to`, `email_from`,
  `webhook_url`, `webhook_full_diff`, `otlp_endpoint`, `otlp_headers`,
  `otlp_compression`, `otlp_heartbeat`, `otlp_full_diff`,
  `otlp_resource_attributes`, `notify_log_path`, `file_heartbeat`) are removed.
  Notifiers are now configured via `[notifier:<type>:<name>]` subsections (e.g.,
  `[notifier:email:default]`).  Each section requires `enabled = true|false`.
  Multiple instances of the same type are supported.  Disabled instances are
  discarded at parse time; duplicate instance names (within or across files) are
  a fatal parse error.  See README.md § "Notification Channels" and the example
  configs in `packaging/etc/examples/` for the new format.
- **`migrate-config` subcommand removed.** The `changetrack-ng migrate-config`
  subcommand (which converted a legacy upstream `changetrack` config to the old
  prefixed-key format) has been removed.  Users migrating from the upstream
  `changetrack` tool should refer to `packaging/etc/examples/` for the current
  config format and construct the new format manually.

### Added

- **Drop-in directory support.** Three sibling directories (`conf.d/`,
  `track.d/`, `notifier.d/`) adjacent to the main config file are scanned
  automatically.  Each directory enforces a section restriction (`[global]`
  only, `[track]` only, and `[notifier:*]` only, respectively).  Files are
  processed in sorted order.  Non-existent directories are silently skipped.
- **`@include` directives.** Three include forms are supported in any config
  file:
 - `@include <path>` - include a file or directory (inherits parent
    restriction)
 - `@include-track <path>` - restrict included content to `[track]` sections
 - `@include-notifier <path>` - restrict included content to `[notifier:*]`
    sections

  Directory paths process all `*.conf` files in sorted order.  A visited-paths
  guard prevents infinite recursion.  A missing path is a fatal parse error.
- **Multi-instance notifiers.** Each `[notifier:<type>:<name>]` section
  produces an independent notifier object at runtime.  All instances of all
  enabled types are dispatched during a run.
- **New test files** `t/24-config-sections.t`, `t/25-config-drop-in-dirs.t`,
  `t/26-config-include-directives.t`, `t/27-config-cross-file-errors.t`
  covering the new configuration features.

## [0.5.5] - 2026-05-15

### Added
- `--system` and `--user` flags to explicitly declare which config scope to load.
 - `--system` (default): `/etc/changetrack-ng/changetrack-ng.conf`
 - `--user`: `$HOME/.config/changetrack-ng/changetrack-ng.conf`
 - The two flags are mutually exclusive; specifying both exits with code 64.
 - `--user` without `HOME` set exits with code 64 and an actionable error.
- `CHANGETRACK_CONFIG` environment variable: when set, overrides the default config
  location. Takes precedence over `--system`/`--user` but is superseded by an explicit
  `-c`/`--config` argument. Useful for per-invocation config overrides in scripts.
- Defaults file support: package manager hooks, cron, and systemd timer now source
  `/etc/default/changetrack-ng` (Debian/Ubuntu) or `/etc/sysconfig/changetrack-ng`
  (RHEL/Fedora) before invoking the CLI. This allows administrators to set
  `CHANGETRACK_CONFIG` or `CHANGETRACK_EXTRA_ARGS` system-wide without modifying
  hook or unit files. Template installed by `make install-hooks`.
- `DEFAULTSDIR` Makefile variable (default: `/etc/default` on Debian-like systems,
  `/etc/sysconfig` on RHEL-like systems; auto-detected via `command -v dnf`).
- `packaging/etc/changetrack-ng.default`: template defaults file with commented-out
  `CHANGETRACK_CONFIG` and `CHANGETRACK_EXTRA_ARGS` variables and inline documentation.
- `t/23-config-resolution.t`: 8-test suite covering the full config resolution priority
  chain: `-c` explicit, `$CHANGETRACK_CONFIG` env var, `-c` beats env var, `--user` flag,
  env var beats `--user`, default=system path, `--system`+`--user` conflict, `--user`
  without `HOME`.

## [0.5.4] - 2026-05-14

### Added
- Three-tier diagnostic system with `--verbose/-v`, `--debug/-d`, and `--trace/-t` flags.
 - `--verbose`: high-level run structure - config path, VCS backend, lock lifecycle, file
    counts, commit/notify milestones, and run summary.
 - `--debug`: every external command run (via `run_cmd`), effective config values (keys
    matching `header`, `secret`, `token`, or `password` redacted as `***REDACTED***`),
    per-file actions taken (new/changed/removed only), and notification outcomes.
 - `--trace`: per-file disposition for **all** tracked paths (O(N) output): fast-path
    skips, type classifications, ignore-pattern and internal-path exclusions.
 - Implication chain: `--trace` implies `--debug`; `--debug` implies `--verbose`.
    Chain is enforced at both the CLI layer (`bin/changetrack-ng`) and in `Runner::new()`.
 - All diagnostic output uses STDERR (`warn`); STDOUT remains clean for subcommand data
    (`diff`, `status`, `log`), making it safe to pipe.
- `Util::set_debug($bool)` and `$ChangeTrack::Util::DEBUG` package variable. `run_cmd()`
  emits `[DEBUG] exec: <cmd>` to STDERR before each subprocess, and on non-zero exit.
- `VCS::Base::new()` now accepts and stores `debug` and `trace` arguments.
- `t/22-verbose-debug.t`: 42-test suite covering implication chain, tier isolation,
  secrets redaction, `run_cmd()` debug logging, and STDOUT/STDERR separation.
- `PRODUCT.md`: product-facing overview of functionality, architecture, and diagnostics.
- `CONTRIBUTING.md`: developer guidelines covering coding style, testing, security, and
  dependency policy.

## [0.5.2] - 2026-05-08

### Performance
- `status`, `diff`, and `log` subcommands now apply the metadata sidecar fast-path,
  skipping unchanged files without spawning a VCS process per file. Previously, these
  subcommands invoked the VCS backend once per tracked file regardless of change state.
  The fast-path (`can_skip_content_diff` + `changed_since_load`) was already used by
  `run`; it is now consistently applied across all read-only subcommands.
- `log_path(undef)` additionally skips files where the VCS mirror path doesn't exist
  (never committed, no history to retrieve).

### Tests
- `t/16-subcommands.t`: added fast-path test for `diff_path` on a clean file (expects
  empty result without VCS call) and a multi-file `status` fast-path test confirming
  only the modified file surfaces when one of two tracked files is unchanged.

## [0.5.1] - 2026-05-06

### Fixed
- All unattended invocations (apt, pacman hooks; cron; systemd) now pass `--quiet` by default,
  preventing change reports from flooding terminal output during package manager operations.
  DNF plugin was already fully silent via `subprocess.DEVNULL`.

## [0.5.0] - 2026-05-06

### Added
- `--dry-run` / `-n` flag to analyze changes statically without writing VCS or dispatching notifications.
- Symlink metadata lifecycle maps correctly.
- Added troubleshooting guide in INSTALL.md and documentation for `OTEL_EXPORTER_*` config precedence hierarchy.
- Reimplemented tests mapping to `DEB_BUILD_OPTIONS=nocheck`.
- Each notifier class declares `config_keys()`; `Runner::_build_notifier` now filters the config arg pool to only the keys the target notifier accepts. Surfaced missing `webhook_timeout` key.
- `t/21-report.t`: 52-test dedicated suite for `ChangeTrack::Report`. Added missing `start_time()` / `end_time()` accessors.

### Fixed
- **Webhook Diff Counting**: Prevented diff counts from inflating due to unified diff `+++`/`---` headers.
- **Redundant Commits**: Eliminated redundant `$vcs->add()` execution in checkin flow.
- **VCS Backend Hardening**: Evaluated and wrapped `chdir()` usages in Fossil and SVN in exception-safe environments to prevent directory poisoning on failures. Mercurial utilizes `-R` option.
- **MockSendmail version**: `t/lib/ChangeTrack/Test/MockSendmail.pm` now derives `$VERSION` from `ChangeTrack::Version` instead of a hardcoded string.

### Changed
- **Runner Helper**: Extracted `_build_notifier` inside Runner.
- **Ignore Pre-compilation**: Refactored logic to statically pre-compile all ignore patterns, drastically improving scaling.
- **OTLP performance**: `/etc/machine-id` is now read once via `state` variable and cached for process lifetime.
- **Sensitive detection performance**: `_resolve_sensitive()` accepts pre-computed mode from metadata record, eliminating a redundant `stat()` syscall per tracked file per run.

## [0.4.3] - 2026-05-04

### Changed

- **Metadata type system overhaul**: Replaced `skip_reason` field with unified `type` values
  (`file`, `symlink`, `binary`, `empty`, `unreadable`, `special`, `directory`, `missing`).
  Old metadata files are transparently migrated on next run (lazy, no manual step).
- **Runner rewritten as type-based dispatch**: `_process_file()` uses a single `update_from_stat`
  classification followed by a clean switch on type, eliminating redundant stat calls and
  split-brain logic.

### Fixed

- **Performance**: metadata-based fast path now skips all unchanged files (any type) before
  any file I/O, VCS subprocess calls, or binary probes.
- **Symlinks misclassified as binary**: `-f` follows symlinks, so symlinks to binary targets
  were entering the binary detection path. Now excluded via `!-l` guard in classification.
- **Empty files flagged as binary**: Perl's `-B` returns true for zero-byte files. Now
  classified as `empty` type and handled with a content-free fast path.
- **Binary warnings on every run**: Previously warned even for known-binary files with
  unchanged mtime+size. Now warns only on first detection.
- **getpwuid/getgrgid on non-POSIX**: Guarded with `$^O` check for Windows portability.

### Added

- dnf package-manager integration via plugin files:
	- `packaging/hooks/dnf/changetrack_ng.py`
	- `packaging/hooks/dnf/changetrack_ng.conf`
- `make install-hooks` now installs dnf hooks automatically to `/etc/dnf/plugins/` on dnf systems.
- RPM packaging now ships dnf plugin files and installs them under `/etc/dnf/plugins/`.

## [0.3.0] - 2026-04-28

Initial release.  Clean Perl rewrite of the original `changetrack` tool
(last maintained 2009, broken on Perl 5.26+).

### Added

**Core**
- INI v2 config format with auto-detection and one-shot migration from v1
- JSONL metadata sidecar tracking per-file mtime, size, mode, and sensitive flag
- `flock`-based locking with configurable timeout (default: silent skip)
- Per-file error handling: skip with warning, continue run
- Ignore pattern system with built-in defaults for common noise files
- Pre-commit checks: warn on special files (sockets, FIFOs, devices) and hardlinks
- Sensitive file auto-detection by mode (no group/world read bit); diff suppression in notifications

**VCS backends**
- RCS - per-file `,v` files in output directory (back-compatible layout)
- Git - whole-repo mirror tree; optional push to remotes
- Fossil - whole-repo mirror; fossil open/commit/diff
- SVN - whole-repo mirror; svn add/commit/diff
- Mercurial - whole-repo mirror; hg add/commit/diff

**Subcommands**
- `run` - scan, commit, notify (default)
- `init` - explicit VCS initialization
- `status` - list changed files (exit 1 if any)
- `diff [path]` - show pending unified diff
- `log [path]` - show VCS history
- `revert <path> <rev>` - restore file from a revision
- `update-ignore` - write/refresh VCS-native ignore file
- `migrate-config` - convert v1 config to v2 format

**Notification channels**
- Email - pipes to sendmail; per-file recipient lists in track section
- Webhook - HTTP POST via `HTTP::Tiny`; optional full diff; optional heartbeat
- OTLP/OpenTelemetry - OTLP/HTTP+JSON; gzip; env-var endpoint precedence; 3-attempt retry backoff; heartbeat ON by default
- File - append-only JSON log; optional heartbeat

**Integration**
- systemd oneshot service + hourly timer with `Persistent=true`
- cron.hourly script with systemd-timer guard (no duplicate runs)
- apt hooks (apt.conf.d pre/post directives)
- pacman/ALPM hooks (pre/post transaction)
- `make install-hooks` auto-detects and installs the appropriate hooks
- `make dist` produces a release tarball

**Documentation**
- `man/changetrack-ng.8` - CLI reference (POD source)
- `man/changetrack-ng.conf.5` - config reference (POD source)
- `README.md` - overview and quickstart
- `INSTALL.md` - install paths, scheduling, distro notes
