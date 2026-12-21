# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.5.0] - 2026-12-21

### Added

- Support for additional Claude Code context directories across move, `--fix`, `--remove`, `--pack`, `--unpack`, and `--info` ([#5](https://github.com/klukacin/claude-move-project/issues/5)):
  - Modern session-UUID-keyed directories (`file-history/<id>/`, `todos/<id>*.json`, `tasks/<id>/`, `debug/<id>.txt`, `session-env/<id>/`): preserved in place on move and `--fix`, reported in previews and `--info`, archived in `.claudepack` under `session-context/` with extended `manifest.json`, restored safely on `--unpack` (preserving existing entries with warnings and rejecting symlinks, hard links, and unsafe paths), and deleted on `--remove` only when unshared with other projects.
  - Legacy encoded-path entries (`file-history/`, `todos/`, `shell-snapshots/`, `debug/`): planned and migrated alongside root and nested project histories with staging for overlapping names, directory merging, competing-owner checks, atomic rollback journaling, `--remove` cleanup, `extra-dirs/` archiving and restoration, and `--info` reporting.
  - Global `shell-snapshots/snapshot-*.sh` files and `--prune` behavior remain untouched.
- `CHANGELOG.md` (Keep a Changelog format), bundled into source tarballs and `.deb` packages and used automatically by the Release workflow for GitHub Release notes.

### Changed

- Migrated repository, installer, and packaging references from `wsagency/claude-move-project` to `klukacin/claude-move-project` (including `klukacin/homebrew-tap`).
- `clamp --fix` lists orphaned session folders separately from broken `history.jsonl` references and prints directly usable `--prune` and `--fix --from/--to` suggestions.
- `--help` and `--version` no longer require `HOME` or `CLAUDE_CONFIG_DIR`.
- The Release workflow extracts release notes from the matching `CHANGELOG.md` section (falling back to `--generate-notes`), and `scripts/release.sh` verifies a matching `CHANGELOG.md` section and script syntax before running tests and tagging.

### Fixed

- Fixed `set -u` unbound variable errors in `clamp --fix` and across commands when Claude data directories, `history.jsonl`, or `HOME` are missing or empty ([#10](https://github.com/klukacin/claude-move-project/issues/10)).
- Hardened interactive selection menus against shell arithmetic evaluation and non-numeric input ([#10](https://github.com/klukacin/claude-move-project/issues/10)).
- Fixed path handling across spaces, underscores, dots, globs, backslashes, dash-leading names, `/n`/`/e`, and newline-containing paths ([#11](https://github.com/klukacin/claude-move-project/issues/11), [#5](https://github.com/klukacin/claude-move-project/issues/5)):
  - Quoted paths with `shell_quote_path` in printed `cd`, `mkdir -p`, `clamp --unpack`, and `clamp --fix` hints.
  - Switched automatic `--fix` matching to `find -print0` with literal basename comparison instead of glob expansion, skipping LF-containing candidates.
  - Replaced `echo`/`echo -e` with `printf '%s'` for path output so backslashes remain literal (including under `bash -O xpg_echo`).
  - Fixed dash-leading path resolution (`./` prefix and `--`) and `/n`/`/e` encoding via `printf`.
  - Replaced piped `grep -q` list lookups with an in-shell `nocasematch`-guarded exact lookup (`_list_has` / `_encoding_is_known`) to prevent SIGPIPE false-orphan deletion in `--prune -f` on large histories.
  - Refused empty path arguments, `--from` without `--to`, and a conflicting positional target next to `--to` before any writes.
  - Hardened `--pack`/`--unpack` against symlinked, hard-linked, case-colliding, or Unicode-colliding archive members (PAX NFC/NFD, `ſ`/`s`, mixed case-sensitive/APFS filesystems, `TMPDIR` containment, `readlink -n` failures, and LF-ending paths) and competing legacy-directory owners.
- Improved Windows Git Bash test portability for NTFS filename and case-folding semantics.

## [1.4.2] - 2026-12-15

### Added

- `--encoding windows` with drive, UNC, and MSYS path normalization and pipe-safe prompts ([#12](https://github.com/klukacin/claude-move-project/pull/12)).
- Nested project history migration and merging into existing destination history folders ([#15](https://github.com/klukacin/claude-move-project/pull/15)).
- `CLAUDE_CONFIG_DIR` support ([#8](https://github.com/klukacin/claude-move-project/pull/8)).
- Release pipeline and multi-channel packaging (`install.sh`, Homebrew formula, `.deb`, AUR `PKGBUILD`, and `checksums.txt`) ([#14](https://github.com/klukacin/claude-move-project/pull/14)).
- Windows Git Bash CI job with LF line-ending enforcement.

### Fixed

- Encode every non-alphanumeric path character as `-`, not only `/` ([#16](https://github.com/klukacin/claude-move-project/pull/16)).
- Anchored session transcript `.jsonl` path rewriting and rollback ([#12](https://github.com/klukacin/claude-move-project/pull/12)).
- JSON-escaped path matching and preflight collision, symlink, and rollback hardening ([#15](https://github.com/klukacin/claude-move-project/pull/15)).

## [1.4.1] - 2026-02-07

### Fixed

- Fixed macOS case-insensitive filesystem path mismatch in `validate_source_project()`.

## [1.4.0] - 2026-02-07

### Added

- `--prune` operation to remove orphaned session folders.

## [1.3.1] - 2026-02-07

### Added

- Homebrew tap installation instructions in `README.md`.

### Fixed

- Show help and exit cleanly when `clamp` is run with no arguments.
- Removed spurious rollback messages on validation errors.

## [1.3.0] - 2026-02-07

### Changed

- **Breaking:** Renamed executable from `claude-move-project` to `clamp`.

## [1.2.0] - 2026-02-07

### Added

- `--fix` to repair broken references after a manual `mv`.
- `--list` (including `--json`) to show all Claude projects with health status.
- `--verify` health check for project references.
- `--info` for detailed project information.
- `--here` to move a project into the current directory.
- `-p`/`--parents` to auto-create parent directories.

## [1.1.0] - 2026-01-19

### Added

- `--remove` to delete a project and its Claude session data.
- `--pack` and `--unpack` to archive and restore portable `.claudepack` archives.

## [1.0.0] - 2026-01-14

### Added

- Initial release: move Claude Code projects while preserving session history and `history.jsonl` references.
- Atomic rollback on failure, `--dry-run`, and `--verbose` options.
- macOS, Linux, and Windows (WSL2 / Git Bash) support.

[Unreleased]: https://github.com/klukacin/claude-move-project/compare/v1.5.0...HEAD
[1.5.0]: https://github.com/klukacin/claude-move-project/compare/v1.4.2...v1.5.0
[1.4.2]: https://github.com/klukacin/claude-move-project/compare/v1.4.1...v1.4.2
[1.4.1]: https://github.com/klukacin/claude-move-project/compare/v1.4.0...v1.4.1
[1.4.0]: https://github.com/klukacin/claude-move-project/compare/v1.3.1...v1.4.0
[1.3.1]: https://github.com/klukacin/claude-move-project/compare/v1.3.0...v1.3.1
[1.3.0]: https://github.com/klukacin/claude-move-project/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/klukacin/claude-move-project/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/klukacin/claude-move-project/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/klukacin/claude-move-project/releases/tag/v1.0.0
