# clamp

**CL**aude **A**I **M**ove **P**roject

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Platform: macOS | Linux | Windows](https://img.shields.io/badge/Platform-macOS%20%7C%20Linux%20%7C%20Windows-blue.svg)](https://github.com/klukacin/claude-move-project#supported-platforms)
[![CI](https://github.com/klukacin/claude-move-project/actions/workflows/ci.yml/badge.svg)](https://github.com/klukacin/claude-move-project/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/klukacin/claude-move-project)](https://github.com/klukacin/claude-move-project/releases/latest)

A bash utility that moves Claude Code projects while preserving all session history and settings.

## Features

- **Move** project folders to new locations
- **Move here** (`--here`): move a project into the current directory
- **Fix** (`--fix`): repair broken references after manual `mv`
- **List** (`--list`): show all Claude projects with status
- **Verify** (`--verify`): health check for project references
- **Prune** (`--prune`): remove orphaned session folders
- **Info** (`--info`): detailed info about a single project
- **Remove** projects and all associated session data (`--remove`)
- **Pack** projects into portable `.claudepack` archives (`--pack`)
- **Unpack** archives with automatic path rewriting (`--unpack`)
- Auto-create parent directories with `-p`/`--parents`
- Automatically migrates session history from `~/.claude/projects/`
- Updates all path references in `~/.claude/history.jsonl`
- Handles additional context directories: session-linked `file-history/`,
  `todos/`, `tasks/`, `debug/` and `session-env/` entries, plus legacy
  encoded-path entries (see [Additional Context Directories](#additional-context-directories))
- Atomic rollback if any step fails
- Dry-run mode to preview changes before execution

## Installation

### Quick install (curl)

Downloads the latest release, verifies its SHA-256 checksum and installs to `/usr/local/bin` (or `~/.local/bin` if that is not writable):

```bash
curl -fsSL https://raw.githubusercontent.com/klukacin/claude-move-project/main/install.sh | bash
```

Options via environment variables:

```bash
# Pin a specific version
CLAMP_VERSION=1.5.0 curl -fsSL https://raw.githubusercontent.com/klukacin/claude-move-project/main/install.sh | bash

# Choose the install directory
CLAMP_BIN_DIR=~/.local/bin curl -fsSL https://raw.githubusercontent.com/klukacin/claude-move-project/main/install.sh | bash
```

To update, run the same command again. To uninstall, delete the `clamp` binary from the install directory.

### Homebrew (macOS/Linux)

```bash
brew install klukacin/tap/clamp
```

Update with `brew upgrade clamp`. The tap is refreshed automatically on every release (see [Releasing](#releasing)).

### AUR (Arch Linux)

The package is not on the AUR yet. Download the `PKGBUILD` asset from the [latest release](https://github.com/klukacin/claude-move-project/releases/latest) and run `makepkg -si`.

### Debian/Ubuntu

Each release ships a `.deb` package:

```bash
curl -fsSLO https://github.com/klukacin/claude-move-project/releases/latest/download/clamp_1.5.0_all.deb
sudo apt install ./clamp_1.5.0_all.deb
```

Replace the version with the one shown on the [releases page](https://github.com/klukacin/claude-move-project/releases/latest). There is no apt repository; update by installing the newer `.deb`.

### Manual

```bash
git clone https://github.com/klukacin/claude-move-project.git
cd claude-move-project
chmod +x clamp
sudo ln -s "$(pwd)/clamp" /usr/local/bin/clamp
```

## Usage

```bash
# Move a project
clamp <source> <destination> [options]

# Move project into current directory
clamp --here <source>

# Move to deeply nested path (auto-create parents)
clamp <source> <destination> -p

# Fix broken references after manual mv
clamp --fix
clamp --fix <new-path>
clamp --fix --from <old-path> --to <new-path>

# List all Claude projects
clamp --list [--json]

# Health check
clamp --verify

# Remove orphaned session folders
clamp --prune

# Project info
clamp --info <project-path>

# Remove a project and all session data
clamp --remove <project-path>

# Pack a project into a portable archive
clamp --pack <project-path> [archive-path]

# Unpack an archive to a new location
clamp --unpack <archive-path> <destination>
```

### Examples

```bash
# Preview what would happen (recommended first step)
clamp ./my-project ~/new-location --dry-run

# Move a project (specifying full destination path)
clamp ./my-project ~/new-location/my-project

# Move into current directory
cd ~/new-location && clamp --here ~/old/my-project

# Move to nested path that doesn't exist yet
clamp ./my-project ~/deep/nested/new/path -p

# Move into an existing directory (mv-like behavior)
clamp ./my-project ~/projects

# Move without confirmation prompt
clamp ./my-project ~/new-location --force

# Fix after manual mv (most common scenario)
mv ~/old/my-project ~/new/my-project
clamp --fix ~/new/my-project       # auto-detect old path
clamp --fix --from ~/old/my-project --to ~/new/my-project

# List all projects and their status
clamp --list
clamp --list --json

# Check health of all project references
clamp --verify

# Remove orphaned session folders
clamp --prune
clamp --prune --dry-run

# Get detailed info about a project
clamp --info ./my-project

# Remove project and all session data
clamp --remove ./my-project

# Pack/unpack project for transfer
clamp --pack ./my-project
clamp --unpack backup.claudepack ~/new-location
```

### Destination Behavior

The destination argument works like `mv`:

- If destination **doesn't exist**: Creates it as the new project location
- If destination **is an existing directory**: Moves the project *into* that directory

```bash
# Destination doesn't exist - creates ~/new-location as the project
clamp ./my-app ~/new-location

# ~/projects exists - moves to ~/projects/my-app
clamp ./my-app ~/projects
```

### Options

| Option | Description |
|--------|-------------|
| `--here` | Move project into current directory |
| `--fix` | Repair broken references after manual mv |
| `--list` | List all Claude projects with status |
| `--verify` | Health check for project references |
| `--prune` | Remove orphaned session folders |
| `--info` | Show detailed info about a project |
| `--remove` | Delete project and all Claude session data |
| `--pack` | Archive project into .claudepack file |
| `--unpack` | Restore archive to destination |
| `-p, --parents` | Create parent directories as needed |
| `-n, --dry-run` | Preview changes without executing |
| `-f, --force` | Skip confirmation prompt |
| `--json` | Output in JSON format (for --list) |
| `--from <path>` | Original path (for --fix; requires `--to`) |
| `--to <path>` | New path (for --fix) |
| `--encoding <mode>` | History path encoding: `posix` (default) or `windows` (for Git Bash / native Windows Claude Code history) |
| `--no-backup` | Skip backup of history.jsonl |
| `-v, --verbose` | Show detailed output |
| `-h, --help` | Show help message |
| `--version` | Show version |

## How It Works

Claude Code stores project data in three locations:

1. **Project folder** - Your actual project with `.claude/` settings
2. **History folder** - `~/.claude/projects/[encoded-path]/` with session JSONL files
3. **History index** - `~/.claude/history.jsonl` with project path references

This script handles all three, ensuring your session history follows your project.

If you use a custom config directory via `CLAUDE_CONFIG_DIR`, clamp respects it automatically:

```bash
CLAUDE_CONFIG_DIR=~/custom-claude-config clamp ./my-project ~/new-location
```

### Migration Sequence

1. Backup `history.jsonl` (each backup gets a unique name, so several fixes
   in the same second never overwrite an earlier backup)
2. Move project folder to destination
3. Rename history folder in `~/.claude/projects/`, including folders of
   nested projects (sub-projects and `.claude-worktrees` sessions). If a
   destination folder already exists, its contents are merged instead
4. Rewrite matching path references (bounded by ASCII separators/quotes so
   look-alike prefixes such as `app-other` and embedded paths such as
   `/mnt/café/old/x` or `file:///old/x` are untouched, and files without
   matches keep their timestamps) inside session transcript `.jsonl` files,
   including `/projects/<encoded-folder>/` references (other inline forms such
   as `<path>:line` or MSYS `/c/...` in Windows transcripts are left as-is)
5. Update path references in `history.jsonl`, including nested paths
6. Remove folders emptied by a merge

Every history folder migration is planned before anything changes. The plan
is refused before any write (nothing is moved, no backup is made) when:

- a history folder involved is a symlink or not a directory (a regular file at
  the old history path counts too), so session files are never written
  through a link to somewhere else;
- a source folder is the same directory as its destination;
- a shared folder cannot be split safely (see Nested Projects below).

With `--parents`, missing parent directories of the destination are created
only after the plan has passed these checks and the move is confirmed, so a
refused move leaves no new directories behind.

When an old folder name equals another folder's new name (moving `proj` to
`proj-sub` while `proj/sub` has its own history), those folders are first
moved to temporary `.clamp-stage-*` names inside `~/.claude/projects/` and
then to their final names. This also covers names that differ only in case
on a case-insensitive filesystem (macOS by default): moving `proj` to
`proj-V2` while both `proj/sub` and `proj/v2/sub` have histories makes
`proj-V2/sub` and `proj/v2/sub` one folder, and clamp stages `proj/v2/sub`
instead of merging the two histories.

Paths are matched in `history.jsonl` and session files the way Claude Code
writes them, as JSON strings, so backslashes and quotes in folder names are
handled.

If any step fails, clamp undoes every recorded move in reverse order: modified
session transcript files are restored from temporary backups first, merged
files go back to their original folders, renamed and staged folders get their
old names back, and the project folder returns to its source. Folders emptied
by a merge are only removed after `history.jsonl` is updated, so a rollback
finds them unchanged, with their original permissions. `history.jsonl` is
restored only when a backup was made (not with `--no-backup`). If an undo
step fails, clamp reports `Rollback incomplete (N error(s))` with the paths
involved instead of `Rollback complete`. `--fix` rolls back the same way, but
never touches the project folder itself. Automatic `--fix` applies one fix
per broken project and commits each one before the next, so a failure only
rolls back the fix in progress.

### Nested Projects

Claude Code treats every working directory as its own project. If you ran
sessions from a subdirectory (for example `my-project/webapp`), those sessions
live in a separate encoded folder in `~/.claude/projects/`. Both the move and
fix operations detect these nested folders and migrate them along with the
parent. A folder counts as nested when a `cwd` recorded in its session files,
or a project path in `history.jsonl`, lies inside the moved project and
encodes to exactly that folder's name. Sibling projects that merely share a
name prefix (like `my-project-api`) are left alone.

Limitations of the lossy folder names:

- A folder name can belong to two projects at once: `my-project-api` and
  `my-project/api` both encode to `...-my-project-api`. When a session `cwd`
  or `history.jsonl` in that folder also records an outside project that is
  live (it exists on disk or is listed in `history.jsonl`):
  - if `history.jsonl` does not list the nested path (`my-project/api`), clamp
    skips the folder with a warning and has no nested index entry to rewrite;
    move it by hand if it belongs to the moved project;
  - if `history.jsonl` also lists the nested path (`my-project/api`), clamp
    refuses the whole move or fix before any change, because rewriting that
    entry while the folder stays behind would break it. Separate the sessions
    by hand first.
- The same applies to the destination. With `--fix --from proj --to proj-sub`
  the old `proj/sub` folder has the new root's name (or matches it on a
  case-insensitive filesystem). That the new path exists on disk is expected
  and does not block the fix. But if a session `cwd` or an index entry in
  that folder already names `proj-sub` (or a case variant of it on a
  case-insensitive filesystem), the folder holds sessions of both projects and
  clamp refuses the fix before any change.
- clamp rewrites `cwd` and bounded project path references inside session
  `.jsonl` files during move, `--fix`, and `--unpack`. A nested folder with a
  current `history.jsonl` entry or updated `cwd` is found again on every later
  move; older pre-existing sessions that had no `cwd` or nested index entry
  before moving still cannot be inferred from the lossy folder name alone.

### Existing Destination Folders

If Claude Code was already opened at the new location, the destination history
folder exists before the move. clamp then merges the old folder into it instead
of nesting one inside the other. Subfolders present on both sides, such as
`memory/`, are merged file by file. When a file exists on both sides the
destination copy is kept, the old copy stays in the old folder, and clamp warns
you; review that folder before running `--prune`. If the old folder had been
staged because of an overlapping name, it returns to its old name, or to a
`.clamp-conflict-*` folder when that name is taken, and clamp prints which.

### Additional Context Directories

Besides `projects/` and `history.jsonl`, Claude Code keeps per-session
context in other directories of `~/.claude/`. Current Claude Code names
these entries after the **session ID**, the name of a `<id>.jsonl` transcript
in the project's history folder, not after the project path:

| Entry | Content |
|-------|---------|
| `file-history/<id>/` | File snapshots for checkpoint/rewind |
| `todos/<id>.json`, `todos/<id>-agent-*.json` | Todo lists |
| `tasks/<id>/` | Task lists |
| `debug/<id>.txt` | Debug logs |
| `session-env/<id>/` | Session environment hooks |

`shell-snapshots/` holds global `snapshot-<shell>-<id>.sh` files that belong
to no project or session; clamp never moves, packs or deletes them.

Older tools and scripts (for example `claude-mv`) also keep entries named
after the encoded project path: `file-history/<encoded>`, `todos/<encoded>`,
`shell-snapshots/<encoded>` and `debug/<encoded>` (`EXTRA_DIRS` in `clamp`).

What each operation does:

- **Move and `--fix`**: session IDs do not change, so session-linked context
  stays where it is and stays linked; the preview reports how much there is.
  Legacy encoded-path entries of the project and of its nested projects are
  renamed with the history folders, using the same plan: they are checked
  before any write (a symlinked entry or directory, or a collision between a
  file and a directory, refuses the whole migration), merged into an existing
  destination directory, staged through `.clamp-stage-*` names when old and
  new names overlap, and rolled back with everything else if a later step
  fails.
- **`--pack`**: the context of the project's sessions is stored under
  `session-context/` and legacy entries under `extra-dirs/`; `manifest.json`
  records a summary. Entries that contain a symlink are skipped, and the
  preview already leaves them out of its counts.
- **`--unpack`**: restores both. Only known directories and entries of
  sessions in the archive are restored; symlinks (including symlinked
  `session-context/` or `extra-dirs/` members), entries with any other link
  or special record (a hard link, FIFO or device) inside `session-context/`
  or `extra-dirs/`, and symlinked target directories are refused, and an
  entry that already exists is kept (with a warning), never overwritten.
  `--dry-run` shows what would be restored: validation copies the archive to
  a private snapshot (canonicalized to a physical path), checks that an exact `project/` directory exists,
  classifies and extracts it once, and reuses that exact snapshot and
  classification through confirmation and restore. An archive located
  (lexically or physically through a symlink) inside a destination or session
  directory that `--force` will actually remove is refused before anything is
  deleted; an archive inside an untouched session folder (when the archive's
  `sessions/` is empty) is left alone, and physical archive/temp-dir identity
  is verified before `--force` deletes anything. Literal newline characters in
  project paths (`<source>`, `<destination>`, `--from`, `--to`) are refused
  before any write (and skipped during automatic `--fix` discovery), and empty
  required path operands are refused. The temporary extraction directory
  (`TMPDIR`) is canonicalized to its physical path first, so physically nested
  directories and inward-pointing symlinks into a deleted target are refused,
  while an outward-pointing symlink (such as `TMPDIR="$new/link"` pointing
  outside) whose canonical extraction directory survives is accepted. If
  the unpack fails later, the restored entries and any context directories
  it created are removed again. Archives made by older clamp versions unpack
  as before.
- **`--remove`**: deletes the context of the project's sessions, except for
  sessions that another history folder in `~/.claude/projects/` also
  references, and the project's legacy entries.
- **`--info`**: shows counts and sizes per directory.

Only a regular `<id>.jsonl` file counts as a session: a directory or a
symlink with that name never claims context. In an archive, a hard link
record named `sessions/<id>.jsonl` does not count either, in the `--unpack`
preview and in the restore alike: only a regular member at exactly
`sessions/<id>.jsonl` counts (a leading `./` and repeated or `/./` slashes
are ignored), and any non-regular record with that same name (a duplicate
hard link, symlink or directory) drops the session. Members with longer
names, such as `sessions/<id>.jsonl copy/`, never affect it, nor do owner
names with spaces. A pack made on a case-sensitive filesystem can hold
paths that differ only in case, such as `sessions/<id>.jsonl` and
`sessions/<ID>.jsonl`, or `sessions/` and `Sessions/`. When the extraction
or the destination filesystem is case-insensitive (macOS APFS), `--unpack`
and its `--dry-run` refuse such an archive before any write (even before
`--parents` creates a directory) and name the two colliding `sessions/`,
`session-context/` or `extra-dirs/` paths; Unicode collisions (such as
U+017F `ſ` aliases or NFC vs NFD names in `sessions/`, `session-context/`
or `extra-dirs/`, including PAX archives and directory prefixes) are
likewise refused before any write (on a case-insensitive filesystem, archives
with non-ASCII or backslash-escaped paths outside `project/` require `perl`
and `gzip` to verify raw member names, and are refused if either is absent;
when extracting on a case-sensitive temp directory for a case-insensitive
destination, non-ASCII paths outside `project/` are refused conservatively
— inspecting both archive listings and extracted non-`project/` files,
including materialized AppleDouble sidecars — unless `TMPDIR` is set on the
destination filesystem),
and exact directory entry lookups ignore
aliases of canonical folders. On a case-sensitive
filesystem all distinct names are restored (multiply hard-linked pairs
such as `a` and `A` in one directory do not count as case-insensitive).

The encoded name is lossy, so `/a/proj/api` and `/a/proj-api` share the
history folder and legacy names `-a-proj-api`. If another live project (an
existing directory or a `history.jsonl` entry, found through `history.jsonl`
and the session `cwd` values) shares the source's encoded name while a
history folder or legacy entry exists under it, move, `--fix`, `--remove`
and `--pack` refuse before any write, and `--info` reports the ambiguous
owner. On a case-insensitive filesystem (macOS APFS) names that differ only
in case, such as `-a-proj-api` and `-a-Proj-api`, count as shared when they
reach the same history folder or legacy entry; on a case-sensitive
filesystem they stay distinct. Separate the two projects by hand first. A
same-encoding rename such as `my_app` -> `my-app` is not ambiguous.
Move and `--fix` also refuse before any write to merge legacy entries into
an existing destination entry that another live project owns (for example
moving `/a/dest` to `/a/proj/api` while `/a/proj-api` exists). This holds
inside the moved and destination trees too: moving `/a/proj` (with the
nested project `/a/proj/api/service`) to `/a/dest` refuses while
`/a/dest/api-service` owns the entry, and moving `/a/proj` to `/a/proj-api`
refuses while the indexed child `/a/proj/api` (without a history folder, so
it is not migrated) owns it. A destination entry left by exactly the
destination path (the new root, or a nested project's new path) is merged
as before. When merging into an existing destination legacy entry, a nested
project's path is taken from current evidence (a `history.jsonl` entry or
an existing directory); an obsolete session `cwd` counts only when nothing
current is left (after a manual `mv`), and evidence that names two
different projects is refused. Without an existing destination entry
nothing is merged, so this check does not apply.
- **`--prune`**: only removes orphaned folders in `~/.claude/projects/`; it
  never looks inside the context directories.

### Fix Operation

The most common scenario: you already moved a folder with `mv` and Claude sessions broke.

```bash
# Auto-detect: scans for broken entries, tries to match by project name
clamp --fix

# Point to the new location: auto-finds the broken old entry
clamp --fix ~/new/location/my-project

# Explicit: specify both old and new paths
clamp --fix --from ~/old/path --to ~/new/path
```

`--fix --dry-run` changes nothing and prints the full history plan for each
fix it can resolve to a single match (root and nested folders, merges,
staging). In automatic mode, broken entries with several possible matches
are only listed. If any planned fix would be refused, the dry run says why
and exits with status 1.

### Archive Format (.claudepack)

The `--pack` command creates a tar.gz archive with this structure:

```
project-name.claudepack
├── manifest.json        # Metadata (version, original path, timestamp)
├── project/             # Project files including .claude/ settings
├── sessions/            # Session JSONL files from ~/.claude/projects/
├── session-context/     # Optional: file-history/, todos/, tasks/, debug/,
│                        #   session-env/ entries of the packed sessions
├── extra-dirs/          # Optional: legacy <dir>/<encoded-path> entries
└── history-entries.jsonl  # Relevant entries from history.jsonl
```

When unpacking, paths are automatically rewritten to match the new destination.

## Testing

Run the test suite to verify the script works correctly:

```bash
# Run all tests
./test.sh

# Run a specific test
./test.sh test_basic_move
```

The test suite covers:
- Basic move operations
- Relative path resolution
- mv-like destination behavior
- Special characters (brackets, spaces, dots)
- Paths with spaces, underscores and dots (including `.claude/worktrees/...` and Windows paths) across every command (Issue #11)
- Relative paths that start with `-`, encoded names that look like options (`/n` -> `-n`), and output under `bash -O xpg_echo`
- Symlink handling
- Dry-run mode
- Error conditions (missing source, existing dest)
- Backup/rollback functionality
- `--list` (basic, JSON, empty, broken projects)
- `--here` mode
- `--parents` flag
- `--verify` (healthy and broken states)
- `--info` output
- `--fix` (explicit paths, auto-detect, nothing broken, rollback)
- Nested project histories (sub-projects, worktrees, repeated moves, look-alike siblings)
- Merging into an existing destination history folder, including `memory/`
- Anchored session transcript `.jsonl` path rewriting and rollback
- Windows encoding (`--encoding windows`), drive/UNC/MSYS normalization, and interactive pipe-safe prompts
- `--prune` (orphaned folders, nothing to prune, dry-run, known-project lists larger than a pipe buffer, context directories untouched)
- Empty path arguments and `--fix --from` without `--to` are refused before any write
- Additional context directories: legacy encoded-path entries (move, dry run,
  merge, nested projects, overlapping names, symlink and collision refusal,
  rollback, `--fix`, `--remove`, pack/unpack, `--info`) and session-linked
  context (stays in place on move, pack/unpack round trip, collisions, old
  archives, unsafe archive entries, shared-session guard on `--remove`,
  global shell snapshots, `--info`), shared encoded root names, large session
  lists, fake transcripts and unpack rollback

Continuous integration runs the suite on Ubuntu, macOS, and Windows (Git Bash), plus `shellcheck`, on every push and pull request (`.github/workflows/ci.yml`). The macOS job matters because it runs bash 3.2, the oldest version clamp supports.

## Releasing

For maintainers. The whole flow is: bump, tag, push. GitHub Actions does the rest.

```bash
# 1. Bump the version, run tests, commit and tag (nothing is pushed yet)
scripts/release.sh 1.5.0

# 2. Publish
git push origin main v1.5.0
```

The version in the `clamp` script (`VERSION="..."`) is the single source of truth. Add a matching `## [X.Y.Z]` section to `CHANGELOG.md` first; `scripts/release.sh` verifies that section and script syntax, updates `VERSION`, runs `./test.sh`, commits `chore: release v1.5.0` and creates the annotated tag `v1.5.0`.

### What the Release workflow does

Pushing a `v*` tag triggers `.github/workflows/release.yml`, which:

1. Fails if the tag does not match `VERSION` inside the `clamp` script.
2. Runs the test suite.
3. Builds all artifacts with `scripts/build-dist.sh`.
4. Creates a GitHub release with notes extracted from the matching `CHANGELOG.md` section (falling back to generated notes) and these assets:

| Asset | Purpose |
|-------|---------|
| `clamp` | Raw script, downloaded by `install.sh` |
| `clamp-X.Y.Z.tar.gz` | Source tarball for Homebrew and the AUR |
| `clamp_X.Y.Z_all.deb` | Debian/Ubuntu package |
| `clamp.rb` | Homebrew formula pinned to this release |
| `PKGBUILD` | AUR build file pinned to this release |
| `checksums.txt` | SHA-256 checksums of all assets |

5. If the `HOMEBREW_TAP_TOKEN` secret is set, commits `clamp.rb` to `<owner>/homebrew-tap` at `Formula/clamp.rb`.

You can build the same artifacts locally with `scripts/build-dist.sh` (output goes to `dist/`, which is gitignored). The formula and PKGBUILD are rendered from the templates in `packaging/`.

### One-time setup per channel

- **curl install and .deb**: nothing to set up. They work as soon as the first release exists.
- **Homebrew**: the tap repository (`klukacin/homebrew-tap`) already exists. Add a repository secret `HOMEBREW_TAP_TOKEN` here (a fine-grained personal access token with read/write contents permission on `homebrew-tap`) and the workflow keeps `Formula/clamp.rb` up to date. Users run `brew install klukacin/tap/clamp`.
- **AUR**: publishing is manual because it needs your personal AUR SSH key. After each release, download the `PKGBUILD` asset, then:

  ```bash
  git clone ssh://aur@aur.archlinux.org/clamp.git aur-clamp
  cp PKGBUILD aur-clamp/
  cd aur-clamp
  makepkg --printsrcinfo > .SRCINFO
  git add PKGBUILD .SRCINFO
  git commit -m "Update to 1.5.0"
  git push
  ```

  This can be automated later with an AUR deploy action and an SSH key secret.
- **apt**: the `.deb` asset covers direct installs. A real apt repository (PPA or self-hosted) is out of scope for now.

### For downstream package maintainers

Every release provides stable URLs:

```
https://github.com/klukacin/claude-move-project/releases/download/vX.Y.Z/clamp-X.Y.Z.tar.gz
https://github.com/klukacin/claude-move-project/releases/latest/download/checksums.txt
```

The tarball contains a `clamp-X.Y.Z/` directory with the `clamp` script, `LICENSE`, `README.md` and `CHANGELOG.md`. The `clamp.rb` and `PKGBUILD` assets already contain the correct version and SHA-256, so packaging for another distribution usually means adapting one of them.

## Supported Platforms

| Platform | Status |
|----------|--------|
| macOS | Fully supported |
| Linux | Supported |
| Windows | Via WSL or Git Bash |

### Windows Users

This script requires a bash environment. Windows users can run it using:

**Option 1: WSL2 (Recommended)**
1. Install WSL2: `wsl --install` in PowerShell (admin)
2. Open your WSL distro (e.g., Ubuntu)
3. Navigate to your project: `cd /mnt/c/Users/YourName/projects/myproject`
4. Run: `./clamp ./my-project /mnt/c/new-location`

**Option 2: Git Bash (MSYS2)**
1. Install [Git for Windows](https://git-scm.com/download/win) (includes Git Bash)
2. Open Git Bash
3. Run with `--encoding windows` when migrating projects against native Windows Claude Code history (`C:\Users\...\.claude`):

```bash
clamp --encoding windows /c/Users/YourName/projects/my-app /d/work/my-app
```

## Disclaimer

**USE AT YOUR OWN RISK**

- This tool has been tested on macOS and should work on Linux
- Windows users must use WSL or Git Bash (see above)
- Always run with `--dry-run` first to preview changes
- Consider backing up your `~/.claude/` directory before use
- The authors are not responsible for any data loss

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for the full release history.

## Attribution

Created by [ws.agency](https://ws.agency)

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

Copyright (c) 2025 WEB Solutions Ltd. (ws.agency) & Kristijan Lukačin
