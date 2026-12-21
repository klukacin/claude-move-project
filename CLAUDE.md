# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

`clamp` (**CL**aude **A**I **M**ove **P**roject) is a bash utility that moves, fixes, lists, verifies, prunes, and manages Claude Code projects while preserving all session history and settings. It handles three interconnected data stores:

1. **Project folder** - The actual project directory with code and `.claude/` settings
2. **History folder** - `~/.claude/projects/[encoded-path]/` containing session JSONL files
3. **History index** - `~/.claude/history.jsonl` with project path references

The encoded path format replaces every non-alphanumeric character with `-`: `/path/to/my_dir.v2` becomes `-path-to-my-dir-v2`. Only `encode_path` in `clamp` (and its mirror in `test.sh`) may implement this rule.

## Releasing

`VERSION="..."` inside the `clamp` script is the single source of truth. Add a matching `## [X.Y.Z]` section to `CHANGELOG.md` first, then run `scripts/release.sh X.Y.Z` to verify the changelog and script syntax, bump `VERSION`, run tests, commit and tag. Pushing the `vX.Y.Z` tag triggers `.github/workflows/release.yml`, which builds artifacts via `scripts/build-dist.sh` (templates in `packaging/`) and creates the GitHub release with notes extracted from `CHANGELOG.md` (falling back to generated notes). See the Releasing section in README.md.

## Testing

Test locally by running with `--dry-run` flag:
```bash
./clamp ./test-project ~/new-location --dry-run
```

## Key Implementation Details

- Uses `set -euo pipefail` for strict error handling
- Rolls back via an EXIT trap if any step fails: replays the mv journal in reverse and restores `history.jsonl` when a backup exists; failed undo steps are reported, not hidden
- Handles macOS vs Linux `sed -i` differences
- Path resolution works for both existing and non-existing destination paths
- Must be compatible with bash 3.2 (macOS default), so no associative arrays or `${var^^}`
- Encoded path format is lossy (can't decode back), use history.jsonl as source of truth
- `--encoding windows` normalizes MSYS `/d/...`, forward/backslash Windows paths, and UNC paths via `windows_path`, `to_history_form`/`from_history_form`, `path_dirname`, and `filesystem_pwd` while keeping `encode_path`'s ASCII non-alphanumeric replacement rule intact and preserving `CLAUDE_CONFIG_DIR`
- Interactive confirmations use `read_confirmation` (stdin works for both tty and piped runs); auto-detect `--fix` iterates `$broken_paths` on FD 3 (`3<<<`) so confirmations never consume loop lines
- `_list_has` uses an in-shell exact newline-delimited comparison (`[[ $'\n'"$list"$'\n' == *$'\n'"$val"$'\n'* ]]`) with `nocasematch` temporarily disabled, so it avoids pipes, forks, and Bash 3.2 here-string temp files while remaining case-sensitive and literal. Session-folder classification goes through `_encoding_is_known`, which treats only status 1 as unknown and exits on a lookup error, so `--prune` never deletes a folder after a failed lookup
- `parse_args` refuses empty path arguments (positional, `--from`, `--to`), `--from` without `--to`, and a positional new path next to `--to`, so an empty or partial operand never falls back to automatic `--fix`
- Paths are printed with `printf '%s'` (colors via `%b`), never `echo` or `echo -e`, so backslashes in a path stay literal (also under `bash -O xpg_echo`). Command lines printed for the user to paste (`cd ... && claude --continue`, `mkdir -p ...`, `clamp --unpack ...`, `clamp --fix ...`) quote paths with `shell_quote_path` (`shell_quote` plus a `./` prefix for a relative path that starts with `-`)
- `resolve_absolute_path` gives a relative path that starts with `-` a `./` prefix, passes `--` to `dirname`, `basename` and `cd`, and fails (printing nothing) on an empty path or a failed step; `--fix` resolves `--from`/`--to` through `resolve_fix_path`, which stops before any write
- `encode_path` prints with `printf`, since `/n` and `/e` encode to `-n` and `-e`, and refuses an empty result. Known-encoding lists for `--list`, `--verify`, `--prune` and automatic `--fix` come from `encode_path_list`, which fails the command rather than drop a project (and delete its folder as an orphan)
- Automatic `--fix` reads `find -print0` directory paths and filters basenames literally (`[[ "${match##*/}" == "$bp_name" ]]`), so `[`, `]`, `*`, `?`, `\`, and LF paths are never matched by glob patterns; `find -name` callers elsewhere still use `escape_glob`

## Migration Sequence

The script performs operations in this order (critical for rollback):
1. Backup `history.jsonl` (`create_backup`; appends `.1`, `.2`, ... when a
   backup with the same timestamp exists)
2. Create missing parents (`--parents`, `NEED_CREATE_PARENTS`), then move
   the project folder
3. Rename history folder in `~/.claude/projects/`, plus nested project
   folders (sub-projects, worktrees). If a destination folder already
   exists, merge into it (`merge_history_folder`, recursive for subfolders
   such as `memory/`; colliding files stay in the source with a warning).
   Then rename or merge legacy encoded-path entries (`apply_extra_plan`)
4. Rewrite matching bounded path references inside session transcript `.jsonl`
   files (`rewrite_paths_in_session_jsonls`: backs up modified files under
   `TRANSCRIPT_BACKUP_DIR` first, skips non-matching files, and uses
   boundary-anchored two-pass `sed` for root/nested paths and `/projects/<encoded>/`
   references)
5. Update path references in `history.jsonl` (`update_history_paths`:
   exact path plus `OLD/` or `OLD\\` prefix)
6. Commit (`commit_history_plan`): discard `TRANSCRIPT_BACKUP_DIR`, remove
   directories emptied by merges and give staged folders that still hold
   colliding files their name back

Rollback (EXIT trap) restores `history.jsonl` from the backup, if one was
made, restores modified session transcripts (`restore_transcript_backups`), and
replays the journal in reverse. `--fix --from/--to` runs steps 1, 3, 4, 5 and
6 with the same journal and never touches the project folder. Automatic `--fix`
commits each fix before the next, so rollback covers only the fix in progress.

## History Folder Plan

- `build_history_plan` lists every `(source, destination)` folder pair before
  anything is changed (in `validate_move` for move, at the top of
  `execute_fix_explicit` for fix). Previews and execution use the same plan;
  automatic `--fix --dry-run` runs `execute_fix_explicit` for every single
  match, so it shows the same plan. `validate_history_plan` refuses, before
  any write, a plan with `PLAN_AMBIGUOUS` entries or with symlinked,
  non-directory (a regular file at the old root path enters the plan) and
  aliased (`-ef`) endpoints. `validate_move` never creates directories:
  `--parents` only sets `NEED_CREATE_PARENTS` and `execute_move` runs
  `mkdir -p` after validation and confirmation.
- `plan_has_source` / `plan_has_destination` compare folders with
  `same_history_folder`: equal names or existing names that are the same
  directory (`-ef`, case-insensitive filesystems). `apply_history_plan`
  decides which sources to stage before anything moves.
- The new root name is not skipped when scanning `<old>-*`: with
  `proj -> proj-sub` the old `proj/sub` folder is the new root's name and
  still has to move on to `proj-sub/sub`. The new path competes only when a
  `cwd` or index entry in that folder names it (bare existence on disk does
  not): then the folder is shared with the destination and the plan is
  refused (`PLAN_AMBIGUOUS`).
- A folder is nested only if a session `cwd` or a `history.jsonl` project
  lies strictly under the source path AND encodes to the folder's exact name.
  Always try `history.jsonl` too: older sessions without an updated `cwd` can
  still match via `history.jsonl`, while `rewrite_paths_in_session_jsonls`
  keeps `cwd` current across moves and fixes. A folder with no `history.jsonl`
  entry and no `cwd` cannot be matched automatically.
- If an evidence path outside both the old and the new path encodes to the
  same folder name and is a live project (on disk or in `history.jsonl`),
  the folder is shared. If `history.jsonl` also lists the nested path under
  the old path, the plan is refused (`PLAN_AMBIGUOUS`), since the index
  rewrite would move that entry without its folder; otherwise the folder is
  skipped with a warning. Stale outside cwd values of paths that no longer
  exist do not compete.
- Paths that share an encoding (`my_app` -> `my-app`) plan nothing and never
  merge a folder into itself (though a symlink or non-directory at the old root
  history path is still refused before writes).
- `apply_history_plan`: when a source is another pair's destination, phase A
  moves such sources to `.clamp-stage-$$-<i>` inside `$PROJECTS_DIR`, phase B
  renames or merges every folder into its destination.

## Additional Context Directories

- Session-linked context (`SESSION_CONTEXT_DIRS`): `file-history/<id>/`,
  `todos/<id>.json`, `todos/<id>-agent-*.json`, `tasks/<id>/`,
  `debug/<id>.txt`, `session-env/<id>/`, keyed by the session ID of a
  `<id>.jsonl` in the history folder. `session_ids_in` discovers IDs (only
  regular, non-symlink transcripts count) and `valid_context_name` rejects
  empty, `.`, `..`, slash and glob names.
  Move/fix never touch these (IDs do not change); previews report them via
  `print_context_stays_linked`.
- Legacy encoded-path entries (`EXTRA_DIRS`: file-history, todos,
  shell-snapshots, debug, as `<dir>/<encoded>`): `build_extra_plan` pairs
  the root and planned nested history folder pairs, `validate_extra_plan`
  refuses symlinks, aliased endpoints and non-directory collisions before
  any write, `apply_extra_plan` stages/renames/merges through `journal_mv`
  and `_merge_dir_contents` (deferred rmdir), `commit_extra_plan` unstages
  leftovers.
- Root ownership: `check_root_owner` (move, fix, remove, pack) refuses
  before any write when a history folder or legacy entry exists at the root
  encoded name and `root_competing_owner` finds another live project with
  that name (`history.jsonl` paths and session `cwd` values; the source and
  the move/fix destination never compete, by name or `-ef`). Candidate
  names match through `same_encoded_entry`: equal names, the same history
  folder, or the same existing legacy entry in any `EXTRA_DIRS` directory
  (`-ef`, so APFS case aliases count without case folding). `--info`
  reports the ambiguous owner. `validate_extra_plan <old> <new>` also
  refuses a merge into an existing destination legacy entry whose encoded
  name another live project owns. Only the exact paths of that pair are
  exempt (`extra_pair_paths`: `<old> -> <new>` for the root pair; for a
  nested pair the evidence paths strictly under `<old>` that encode to the
  nested history folder, each remapped under `<new>`), never whole
  subtrees, so a sibling in the destination tree or an unmigrated child of
  the source competes. Current evidence (indexed in `history.jsonl` or an
  existing directory) wins over leftover `cwd` values, which count only
  when nothing current exists (manual `mv`), and the chosen paths must name
  one project (equal or `-ef` at the source or the destination). A pair
  that cannot be established or is ambiguous is refused.
  Destinations staged away as planned sources are not merged or checked.
- `--remove` (`plan_remove_context`) skips sessions referenced by another
  history folder (`session_id_shared`, every direct child including `..*`).
  `--pack` stores `session-context/` and `extra-dirs/`, and `validate_pack`
  already drops entries that contain a symlink. `--unpack`:
  - `validate_unpack` calls `prepare_unpack_snapshot` before any write
    (and defers `--parents` `mkdir -p` until `execute_unpack`, also
    refusing an archive located lexically or physically through symlinks
    inside a `--force` destination or a session folder that
    `unpack_will_replace_sessions` confirms will be replaced; `TEMP_DIR` is
    canonicalized first, so physically nested directories and
    inward-pointing symlinks are refused while outward-pointing symlinks
    whose physical extraction directory survives outside deleted targets
    are accepted).
    It copies `ARCHIVE_PATH` to a private snapshot (canonicalizing both
    `UNPACK_SNAPSHOT` and `TEMP_DIR` via `resolve_physical_path` — using
    `parent_dir_exact` so trailing newlines in parent paths survive — so
    deleting a target with `--force` cannot invalidate indirect `TMPDIR`
    paths such as `../scratch` or symlinked intermediate hops;
    `create_transcript_backup_dir` likewise uses `parent_dir_exact` and is
    pre-created in `execute_unpack` before backup or `--force` deletions;
    `parent_dir_exact` is also used for per-transcript backup parent
    directories in `rewrite_paths_in_session_jsonls` and for ancestor walks
    in `path_is_or_under`, `resolve_absolute_path` (all branches including
    missing parents, with sentinel-preserved captures in `get_absolute_path`,
    `resolve_physical_path` (using `readlink -n` with a sentinel so macOS BSD
    `readlink` cannot strip a target's trailing LF, propagating read/resolution
    failures and rejecting remaining symlinks at the depth limit), `archive_inside_target`
    and `validate_pack`),
    `remap_project_path`, `mkdir_tracked_parent` and `dir_is_case_insensitive`
    (which preserves trailing LF bytes around `tr` case toggling with a `:`
    sentinel). Literal newlines in explicit project paths are refused up front
    by `reject_newline_path`, empty required operands are rejected in
    `parse_args`/`validate_unpack`, `validate_unpack` rejects any unresolved
    symlink (`-L`) or missing/mismatched physical `-ef` identity of
    `ARCHIVE_PATH` and `TEMP_DIR` before `--force` deletion, and
    `execute_fix_auto` filters `find -print0` candidates by exact literal
    basename (`[[ "${match##*/}" == "$bp_name" ]]`) before skipping
    LF-bearing paths), reads `tar -tz` once
    and checks `manifest.json`, runs `check_archive_case_collisions`
    reusing that listing (via `unpack_fs_is_case_insensitive` /
    `dir_is_case_insensitive`, which skips ambiguous hard-link pairs
    present in `readdir`; canonical lowercase root and known context
    subdirectory names are pre-seeded), reads `tar -tvz` once for paired
    classification, rejects duplicate regular records under
    `session-context/`, `extra-dirs/`, nested `sessions/` paths or
    non-ASCII `sessions/` names (and duplicate directory records if raw
    header parsing is unavailable), extracts once into `TEMP_DIR`,
    requires an exact real `project/` directory before any destructive
    step, refuses non-ASCII paths outside `project/` conservatively when
    `TEMP_DIR` is case-sensitive while `$PROJECTS_DIR` or `$CLAUDE_DIR` is
    case-insensitive (`_listing_has_non_ascii_non_project` and
    `_extracted_has_non_ascii_non_project` so materialized AppleDouble
    sidecars are also checked), checks raw tar member paths (`archive_raw_member_paths`, honoring
    PAX `size=` overrides, escaping `\`, CR and LF reversibly, avoiding
    `bsdtar` NFD normalization of PAX `path=` records, skipping AppleDouble
    `._*` headers and checking completeness against non-AppleDouble
    `tar -tz` records; without complete raw inspection on a
    case-insensitive filesystem, non-ASCII or backslash-escaped paths
    outside `project/` are refused) using the greater of the plain-listing
    and raw unique normalized counts (`_count_unique_non_project_paths`) so
    extracted entries outside `project/` never collapse below it, caches
    `UNPACK_ARCHIVE_IDS` and `UNPACK_UNSAFE_CONTEXT`, and removes the
    snapshot.
  - `show_preview_unpack` and `execute_unpack` reuse `TEMP_DIR`,
    `UNPACK_ARCHIVE_IDS` and `UNPACK_UNSAFE_CONTEXT` without re-reading
    `ARCHIVE_PATH`, looking up canonical archive paths (`manifest.json`,
    `project`, `sessions`, `session-context`, `extra-dirs`,
    `history-entries.jsonl`) with `exact_child_path`. A dry run removes
    `TEMP_DIR`; a real unpack cleans it up on exit or failure.
  - `_pair_archive_listings` / `archive_paired_records` pair each exact
    name of `LC_ALL=C tar -tz` line for line with the type (first mode
    character) of `tar -tvz`, never parsing owner, date or link columns,
    normalize `./`, `//`, `/./` and a trailing `/`, and fail on a
    line-count or mode mismatch. `_session_ids_from_pairs` /
    `archive_session_ids` keep regular `sessions/<id>.jsonl` records
    without any non-regular record of that name (none on failure),
    intersected with `session_ids_in`. `_unsafe_context_from_pairs` /
    `archive_unsafe_context_entries` list context entries (up to three
    path components) with a record that is neither regular nor a
    directory (both trees on failure).
  - `restore_archived_context` uses `exact_child_path` for top-level
    roots, context subdirectories and `extra-dirs/<dir>/<OLD_ENCODED>`,
    refuses symlinked or non-directory top-level members, restores only
    known entries of archived sessions, refuses symlinks and then the
    unsafe entries, keeps existing entries and records created ones in
    `UNPACK_CREATED` and created context parents in
    `UNPACK_CREATED_PARENTS` (rollback uses `rmdir` only).
- Global `shell-snapshots/snapshot-*.sh` files and `--prune` are never
  involved. Never touch `~/.claude.json`.

## Rollback Journal

- Every `mv` of a move or fix goes through `journal_mv`, which appends to
  `RB_OP`/`RB_SRC`/`RB_DST` in execution order. `rollback_journal` replays
  it from the last entry to the first.
- Merges never `rmdir` mid-migration; emptied directories go to
  `DEFERRED_RMDIRS` and are removed in `commit_history_plan`, so rollback
  finds every original directory with its own mode.
- A failed undo step (missing path, occupied original path, failed `mv`) is
  logged and counted in `ROLLBACK_ERRORS`; cleanup then prints
  `Rollback incomplete (N error(s))` instead of `Rollback complete`.
- `history.jsonl` and session files hold JSON strings (`\\` and `\"`). Every
  lookup or rewrite of a path uses `json_escape_string` first (then
  `escape_sed_pattern` on the left side and `escape_sed_replacement` (`\`,
  `&`, `|`) on the right side of `sed`, or `count_history_entries` for
  `grep -F` counts). Values read back (`json_field_values`) go through
  `json_unescape_stream` before they are compared with disk paths or
  encoded. The escape helpers use `sed`, not `${var//}`, so bash 3.2 and 5.2
  agree.
