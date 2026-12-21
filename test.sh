#!/usr/bin/env bash
#
# test.sh - Test suite for clamp
#
# Usage: ./test.sh [test_name]
#   Run all tests: ./test.sh
#   Run single test: ./test.sh test_basic_move
#

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Mirror Claude Code's history-folder encoding: every non-alphanumeric char -> "-"
encode_path() {
    if [[ "$PATH_ENCODING" == windows ]]; then
        clamp_helper encode_path "$1"
    else
        local path="$1"
        printf '%s\n' "${path//[^ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789]/-}"
    fi
}

# Test directory setup
TEST_DIR=""
MOCK_CLAUDE_DIR=""
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/clamp"
ORIGINAL_HOME="$HOME"
MSYS_HOST=false
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) MSYS_HOST=true ;;
esac

# Keep clamp's globals and EXIT trap out of the test runner.
clamp_helper() (
    local encoding="$PATH_ENCODING"
    unset -f to_history_form from_history_form get_absolute_path is_absolute_path encode_path
    source "$SCRIPT"
    PATH_ENCODING="$encoding"
    "$@"
)

to_history_form() { clamp_helper to_history_form "$@"; }
from_history_form() { clamp_helper from_history_form "$@"; }
get_absolute_path() { clamp_helper get_absolute_path "$@"; }
is_absolute_path() { clamp_helper is_absolute_path "$@"; }

# Test counters
TESTS_PASSED=0
TESTS_FAILED=0
TESTS_SKIPPED=0

log_test() {
    echo -e "${BLUE}[TEST]${NC} $1"
}

log_pass() {
    echo -e "${GREEN}[PASS]${NC} $1"
    ((TESTS_PASSED++)) || true
}

log_fail() {
    echo -e "${RED}[FAIL]${NC} $1"
    ((TESTS_FAILED++)) || true
}

log_skip() {
    echo -e "${YELLOW}[SKIP]${NC} $1"
    ((TESTS_SKIPPED++)) || true
}

# Setup test environment
setup_test_env() {
    PATH_ENCODING=posix
    if [[ "$MSYS_HOST" == true ]]; then
        # The Git Bash /tmp alias is unsuitable for Windows path fixtures.
        TEST_DIR=$(TMPDIR="$ORIGINAL_HOME" mktemp -d -t clamp-test.XXXXXX) || return 1
        TEST_DIR=$(cd "$TEST_DIR" && pwd) || return 1
    else
        TEST_DIR=$(mktemp -d) || return 1
    fi
    MOCK_CLAUDE_DIR="$TEST_DIR/.claude"
    mkdir -p "$MOCK_CLAUDE_DIR/projects" || return 1
    touch "$MOCK_CLAUDE_DIR/history.jsonl" || return 1

    # Export for the script to use; never let a real CLAUDE_CONFIG_DIR leak into tests
    export HOME="$TEST_DIR"
    unset CLAUDE_CONFIG_DIR
}

# Cleanup test environment
cleanup_test_env() {
    # Return to original directory first (in case test changed cwd)
    cd "$SCRIPT_DIR" 2>/dev/null || true
    if [[ -n "$TEST_DIR" && -d "$TEST_DIR" ]]; then
        rm -rf "$TEST_DIR"
    fi
}

# Create a mock project with history
create_mock_project() {
    local project_path="$1"
    local project_name="${2:-test-project}"

    mkdir -p "$project_path"
    mkdir -p "$project_path/.claude"
    echo "# Test Project" > "$project_path/README.md"
    echo "test content" > "$project_path/.claude/settings.json"

    # Create encoded history folder
    local abs_path
    abs_path=$(cd "$project_path" && pwd)
    local encoded
    encoded=$(encode_path "$abs_path")

    mkdir -p "$MOCK_CLAUDE_DIR/projects/$encoded"
    echo '{"type":"session","data":"test"}' > "$MOCK_CLAUDE_DIR/projects/$encoded/session1.jsonl"

    # Add entry to history.jsonl
    echo "{\"project\":\"$abs_path\",\"session\":\"session1\"}" >> "$MOCK_CLAUDE_DIR/history.jsonl"
}

# Create a history folder with a session file that records its cwd,
# plus a matching history.jsonl entry (mirrors real Claude Code data)
create_mock_history_folder() {
    local encoded="$1"
    local cwd="$2"

    mkdir -p "$MOCK_CLAUDE_DIR/projects/$encoded"
    echo "{\"type\":\"session\",\"cwd\":\"$cwd\",\"data\":\"test\"}" > "$MOCK_CLAUDE_DIR/projects/$encoded/session1.jsonl"
    echo "{\"project\":\"$cwd\",\"session\":\"session1\"}" >> "$MOCK_CLAUDE_DIR/history.jsonl"
}

create_mock_windows_project() {
    local project_path="$1"
    mkdir -p "$project_path/.claude"
    echo "# Test Project" > "$project_path/README.md"
    echo "test content" > "$project_path/.claude/settings.json"

    local PATH_ENCODING=windows
    local win_abs win_encoded win_hist
    win_abs=$(get_absolute_path "$project_path") || return 1
    win_encoded=$(encode_path "$win_abs") || return 1
    win_hist=$(to_history_form "$win_abs") || return 1
    create_mock_history_folder "$win_encoded" "$win_hist"
}

# Assert file exists
assert_exists() {
    local path="$1"
    local msg="${2:-File should exist: $path}"
    if [[ -e "$path" ]]; then
        return 0
    else
        echo "  Assertion failed: $msg"
        return 1
    fi
}

# Assert file does not exist
assert_not_exists() {
    local path="$1"
    local msg="${2:-File should not exist: $path}"
    if [[ ! -e "$path" ]]; then
        return 0
    else
        echo "  Assertion failed: $msg"
        return 1
    fi
}

# Assert directory exists
assert_dir_exists() {
    local path="$1"
    local msg="${2:-Directory should exist: $path}"
    if [[ -d "$path" ]]; then
        return 0
    else
        echo "  Assertion failed: $msg"
        return 1
    fi
}

# Assert file contains string
assert_contains() {
    local file="$1"
    local pattern="$2"
    local msg="${3:-File should contain: $pattern}"
    if grep -qF -- "$pattern" "$file" 2>/dev/null; then
        return 0
    else
        echo "  Assertion failed: $msg"
        return 1
    fi
}

# Assert file does not contain string
assert_not_contains() {
    local file="$1"
    local pattern="$2"
    local msg="${3:-File should not contain: $pattern}"
    if ! grep -qF -- "$pattern" "$file" 2>/dev/null; then
        return 0
    else
        echo "  Assertion failed: $msg"
        return 1
    fi
}

assert_eq() {
    local actual="$1"
    local expected="$2"
    local msg="${3:-Expected [$expected] but got [$actual]}"
    if [[ "$actual" == "$expected" ]]; then
        return 0
    else
        echo "  Assertion failed: $msg"
        return 1
    fi
}

# Assert command fails
assert_fails() {
    local msg="$1"
    shift
    if ! "$@" >/dev/null 2>&1; then
        return 0
    else
        echo "  Assertion failed: $msg"
        return 1
    fi
}

# MSYS can emulate ln -s with a copy when native symlinks are unavailable.
make_test_symlink() {
    if ln -s "$1" "$2" && [[ -L "$2" ]]; then
        return 0
    fi
    if [[ "$MSYS_HOST" == true ]]; then
        log_skip "Native symlinks are unavailable on this Windows host"
        return 77
    fi
    echo "  Could not create a symlink at $2"
    return 1
}

# Run a single test with setup/teardown.
run_test() {
    local test_name="$1" skipped_before="$TESTS_SKIPPED" result=0
    log_test "Running: $test_name"

    if setup_test_env; then
        "$test_name" || result=$?
    else
        result=1
    fi

    case "$result" in
        0) [[ "$TESTS_SKIPPED" -ne "$skipped_before" ]] || log_pass "$test_name" ;;
        77) result=0 ;;
        *) log_fail "$test_name" ;;
    esac

    cleanup_test_env
    return "$result"
}

# ============================================================================
# TEST CASES
# ============================================================================

test_basic_move() {
    # Create source project
    create_mock_project "$TEST_DIR/source-project"
    local source_abs="$TEST_DIR/source-project"
    local dest_abs="$TEST_DIR/dest-project"

    # Run migration
    "$SCRIPT" "$source_abs" "$dest_abs" -f

    # Verify project moved
    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$dest_abs" "Destination should exist" || return 1
    assert_exists "$dest_abs/README.md" "README should be moved" || return 1
    assert_exists "$dest_abs/.claude/settings.json" "Settings should be moved" || return 1

    # Verify history folder renamed
    local old_encoded
    old_encoded="$(encode_path "$source_abs")"
    local new_encoded
    new_encoded="$(encode_path "$dest_abs")"
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_encoded" "Old history folder should be gone" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded" "New history folder should exist" || return 1

    # Verify history.jsonl updated
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$source_abs" "Old path should not be in history" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$dest_abs" "New path should be in history" || return 1
}

test_relative_source() {
    # Create source project
    mkdir -p "$TEST_DIR/workspace"
    create_mock_project "$TEST_DIR/workspace/my-app"

    # Run from workspace with relative source
    (
        cd "$TEST_DIR/workspace"
        "$SCRIPT" "./my-app" "$TEST_DIR/moved-app" -f
    )

    assert_not_exists "$TEST_DIR/workspace/my-app" "Source should be gone" || return 1
    assert_dir_exists "$TEST_DIR/moved-app" "Destination should exist" || return 1
}

test_relative_dest() {
    # Create source project
    mkdir -p "$TEST_DIR/workspace"
    create_mock_project "$TEST_DIR/workspace/project"
    mkdir -p "$TEST_DIR/workspace/subdir"

    # Run with relative destination
    (
        cd "$TEST_DIR/workspace"
        "$SCRIPT" "$TEST_DIR/workspace/project" "./subdir/renamed" -f
    )

    assert_not_exists "$TEST_DIR/workspace/project" "Source should be gone" || return 1
    assert_dir_exists "$TEST_DIR/workspace/subdir/renamed" "Destination should exist" || return 1
}

test_dest_is_directory() {
    # Create source project
    create_mock_project "$TEST_DIR/my-project"

    # Create destination directory (should move INTO it)
    mkdir -p "$TEST_DIR/target-dir"

    "$SCRIPT" "$TEST_DIR/my-project" "$TEST_DIR/target-dir" -f

    # Should be moved INTO target-dir, not replace it
    assert_not_exists "$TEST_DIR/my-project" "Source should be gone" || return 1
    assert_dir_exists "$TEST_DIR/target-dir/my-project" "Should be moved into target dir" || return 1
    assert_exists "$TEST_DIR/target-dir/my-project/README.md" "Files should be in new location" || return 1
}

test_special_chars_brackets() {
    # Create project with brackets in name
    create_mock_project "$TEST_DIR/project [test]"
    local source_abs="$TEST_DIR/project [test]"
    local dest_abs="$TEST_DIR/renamed [test]"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$dest_abs" "Destination should exist" || return 1

    # Verify history was updated correctly
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$dest_abs" "New path should be in history" || return 1
}

test_special_chars_spaces() {
    # Create project with spaces in name
    create_mock_project "$TEST_DIR/my project name"
    local source_abs="$TEST_DIR/my project name"
    local dest_abs="$TEST_DIR/new project name"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$dest_abs" "Destination should exist" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$dest_abs" "New path should be in history" || return 1
}

test_special_chars_dots() {
    # Create project with dots in name
    create_mock_project "$TEST_DIR/my.project.v1.0"
    local source_abs="$TEST_DIR/my.project.v1.0"
    local dest_abs="$TEST_DIR/my.project.v2.0"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$dest_abs" "Destination should exist" || return 1
}

test_special_chars_underscore() {
    # Claude Code encodes "_" as "-" in the history folder name, so the folder
    # for /tmp/my_project is "-tmp-my-project". Moving must find and rename it.
    create_mock_project "$TEST_DIR/my_project"
    local source_abs="$TEST_DIR/my_project"
    local dest_abs="$TEST_DIR/renamed_project"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$dest_abs" "Destination should exist" || return 1

    local old_encoded new_encoded
    old_encoded=$(encode_path "$source_abs")
    new_encoded=$(encode_path "$dest_abs")
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_encoded" "Old history folder should be gone" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded" "New history folder should exist" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded/session1.jsonl" "Session should be migrated" || return 1
}

test_symlink_source() {
    # Create actual project
    create_mock_project "$TEST_DIR/real-project"

    # Create symlink to it
    make_test_symlink "$TEST_DIR/real-project" "$TEST_DIR/link-project" || return $?

    # Move the symlink (should warn but proceed)
    local output
    output=$("$SCRIPT" "$TEST_DIR/link-project" "$TEST_DIR/moved-link" -f 2>&1)

    if ! echo "$output" | grep -q "symlink"; then
        echo "  Should warn about symlink"
        echo "  Output was: $output"
        return 1
    fi

    # The symlink should have been moved, not the target
    assert_not_exists "$TEST_DIR/link-project" "Symlink source should be gone" || return 1
    assert_dir_exists "$TEST_DIR/real-project" "Original project should still exist" || return 1
}

test_dry_run() {
    # Create source project
    create_mock_project "$TEST_DIR/dry-project"
    local source_abs="$TEST_DIR/dry-project"
    local dest_abs="$TEST_DIR/dry-dest"

    # Run with --dry-run
    "$SCRIPT" "$source_abs" "$dest_abs" --dry-run

    # Nothing should have changed
    assert_dir_exists "$source_abs" "Source should still exist" || return 1
    assert_not_exists "$dest_abs" "Destination should not exist" || return 1

    # History should be unchanged
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$source_abs" "History should still have old path" || return 1
}

test_nonexistent_source() {
    # Try to move nonexistent source
    assert_fails "Should fail with nonexistent source" \
        "$SCRIPT" "$TEST_DIR/does-not-exist" "$TEST_DIR/dest" -f
}

test_dest_exists() {
    # Create source and destination
    create_mock_project "$TEST_DIR/source"
    mkdir -p "$TEST_DIR/dest-exists"
    touch "$TEST_DIR/dest-exists/file.txt"

    # Try to move to existing destination (not a directory case - exact path exists)
    # First, move source into dest-exists (mv-like behavior)
    "$SCRIPT" "$TEST_DIR/source" "$TEST_DIR/dest-exists" -f

    # Should succeed by moving INTO the directory
    assert_dir_exists "$TEST_DIR/dest-exists/source" "Should move into existing dir" || return 1
}

test_dest_file_exists() {
    # Create source
    create_mock_project "$TEST_DIR/source"

    # Create a file (not directory) at destination path
    touch "$TEST_DIR/dest-file"

    # Should fail - destination exists but is a file
    # Note: This might need to be handled differently depending on implementation
    assert_fails "Should fail when destination is a file" \
        "$SCRIPT" "$TEST_DIR/source" "$TEST_DIR/dest-file" -f
}

test_missing_parent() {
    # Create source project
    create_mock_project "$TEST_DIR/source"

    # Try to move to location where parent doesn't exist
    assert_fails "Should fail when parent doesn't exist" \
        "$SCRIPT" "$TEST_DIR/source" "$TEST_DIR/nonexistent/subdir/dest" -f
}

test_no_history() {
    # Create project without history
    mkdir -p "$TEST_DIR/no-history-project"
    echo "# Test" > "$TEST_DIR/no-history-project/README.md"

    # Should still move the project folder (with warning)
    local output
    output=$("$SCRIPT" "$TEST_DIR/no-history-project" "$TEST_DIR/moved-no-history" -f 2>&1)

    if ! echo "$output" | grep -q "No Claude history"; then
        echo "  Should warn about missing history"
        echo "  Output was: $output"
        return 1
    fi

    assert_not_exists "$TEST_DIR/no-history-project" "Source should be gone" || return 1
    assert_dir_exists "$TEST_DIR/moved-no-history" "Destination should exist" || return 1
}

test_verbose_output() {
    # Create source project
    create_mock_project "$TEST_DIR/verbose-test"

    # Run with verbose flag
    local output
    output=$("$SCRIPT" "$TEST_DIR/verbose-test" "$TEST_DIR/verbose-dest" -f -v 2>&1)

    # Check for verbose output
    if echo "$output" | grep -q "\[VERBOSE\]"; then
        return 0
    else
        echo "  Verbose output not found"
        return 1
    fi
}

test_backup_created() {
    # Create source project
    create_mock_project "$TEST_DIR/backup-test"

    # Run migration
    "$SCRIPT" "$TEST_DIR/backup-test" "$TEST_DIR/backup-dest" -f

    # Check backup was created
    local backup_count
    backup_count=$(ls "$MOCK_CLAUDE_DIR"/history.jsonl.backup.* 2>/dev/null | wc -l | tr -d ' ')
    if [[ "$backup_count" -ge 1 ]]; then
        return 0
    else
        echo "  Backup file not found"
        return 1
    fi
}

test_no_backup_flag() {
    # Create source project
    create_mock_project "$TEST_DIR/no-backup-test"

    # Run migration with --no-backup
    "$SCRIPT" "$TEST_DIR/no-backup-test" "$TEST_DIR/no-backup-dest" -f --no-backup

    # Check no backup was created
    local backup_count
    backup_count=$(ls "$MOCK_CLAUDE_DIR"/history.jsonl.backup.* 2>/dev/null | wc -l | tr -d ' ')
    if [[ "$backup_count" -eq 0 ]]; then
        return 0
    else
        echo "  Backup file should not exist"
        return 1
    fi
}

test_same_source_dest() {
    # Create source project
    create_mock_project "$TEST_DIR/same-project"

    # Try to move to same location
    assert_fails "Should fail when source and dest are same" \
        "$SCRIPT" "$TEST_DIR/same-project" "$TEST_DIR/same-project" -f
}

# ============================================================================
# NEW FEATURE TESTS (v1.2.0)
# ============================================================================

test_list_basic() {
    # Create two projects
    create_mock_project "$TEST_DIR/project-a"
    create_mock_project "$TEST_DIR/project-b"

    # Run --list
    local output
    output=$("$SCRIPT" --list 2>&1)

    # Should show both projects
    if echo "$output" | grep -q "project-a" && echo "$output" | grep -q "project-b"; then
        return 0
    else
        echo "  Expected both projects in output"
        echo "  Output: $output"
        return 1
    fi
}

test_list_json() {
    # Create a project
    create_mock_project "$TEST_DIR/json-project"

    # Run --list --json
    local output
    output=$("$SCRIPT" --list --json 2>&1)

    # Should be valid JSON-ish (starts with [)
    if echo "$output" | grep -q '^\['; then
        return 0
    else
        echo "  Expected JSON output starting with ["
        echo "  Output: $output"
        return 1
    fi
}

test_list_empty() {
    # No projects created — empty env
    local output
    output=$("$SCRIPT" --list 2>&1)

    if echo "$output" | grep -q "No Claude projects found"; then
        return 0
    else
        echo "  Expected 'No Claude projects found' message"
        echo "  Output: $output"
        return 1
    fi
}

test_list_broken_project() {
    # Create project then delete the folder (simulate manual rm)
    create_mock_project "$TEST_DIR/broken-project"
    local abs_path
    abs_path=$(cd "$TEST_DIR/broken-project" && pwd)
    rm -rf "$TEST_DIR/broken-project"

    local output
    output=$("$SCRIPT" --list 2>&1)

    # Should show as broken/missing
    if echo "$output" | grep -q "missing"; then
        return 0
    else
        echo "  Expected 'missing' marker for broken project"
        echo "  Output: $output"
        return 1
    fi
}

test_here_mode() {
    # Create source project
    create_mock_project "$TEST_DIR/source-for-here"
    local source_abs="$TEST_DIR/source-for-here"

    # Create target dir and run --here from it
    mkdir -p "$TEST_DIR/target-dir"
    (
        cd "$TEST_DIR/target-dir"
        "$SCRIPT" --here "$source_abs" -f
    )

    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$TEST_DIR/target-dir/source-for-here" "Project should be in target dir" || return 1
    assert_exists "$TEST_DIR/target-dir/source-for-here/README.md" "Files should be moved" || return 1
}

test_parents_flag() {
    # Create source project
    create_mock_project "$TEST_DIR/parents-source"
    local source_abs="$TEST_DIR/parents-source"

    # Move to deeply nested non-existent path with -p
    "$SCRIPT" "$source_abs" "$TEST_DIR/deep/nested/new/location" -f -p

    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$TEST_DIR/deep/nested/new/location" "Nested destination should exist" || return 1
    assert_exists "$TEST_DIR/deep/nested/new/location/README.md" "Files should be moved" || return 1
}

test_parents_flag_not_set() {
    # Create source project
    create_mock_project "$TEST_DIR/no-parents-source"

    # Move to non-existent nested path WITHOUT -p should fail
    assert_fails "Should fail without -p flag" \
        "$SCRIPT" "$TEST_DIR/no-parents-source" "$TEST_DIR/nonexistent/deep/path" -f
}

test_verify_healthy() {
    # Create a healthy project
    create_mock_project "$TEST_DIR/healthy-project"

    local output
    output=$("$SCRIPT" --verify 2>&1)

    if echo "$output" | grep -q "All checks passed"; then
        return 0
    else
        echo "  Expected all checks to pass"
        echo "  Output: $output"
        return 1
    fi
}

test_verify_broken() {
    # Create project then delete it
    create_mock_project "$TEST_DIR/verify-broken"
    rm -rf "$TEST_DIR/verify-broken"

    local output
    output=$("$SCRIPT" --verify 2>&1)

    if echo "$output" | grep -q "broken history reference"; then
        return 0
    else
        echo "  Expected broken history reference"
        echo "  Output: $output"
        return 1
    fi
}

test_info_basic() {
    # Create a project
    create_mock_project "$TEST_DIR/info-project"

    local output
    output=$("$SCRIPT" --info "$TEST_DIR/info-project" 2>&1)

    # Should show path and session info
    if echo "$output" | grep -q "info-project" && echo "$output" | grep -q "Sessions:"; then
        return 0
    else
        echo "  Expected project info with sessions"
        echo "  Output: $output"
        return 1
    fi
}

test_fix_explicit() {
    # Create project, simulate manual mv
    create_mock_project "$TEST_DIR/fix-before"
    local old_abs
    old_abs=$(cd "$TEST_DIR/fix-before" && pwd)

    # Manual mv (breaking history)
    mv "$TEST_DIR/fix-before" "$TEST_DIR/fix-after"

    # Run fix with --from/--to
    "$SCRIPT" --fix --from "$old_abs" --to "$TEST_DIR/fix-after" -f

    # Verify history.jsonl was updated
    local new_abs
    new_abs=$(cd "$TEST_DIR/fix-after" && pwd)
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$new_abs" "History should point to new path" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$old_abs" "History should not contain old path" || return 1

    # Verify session folder was renamed
    local old_encoded
    old_encoded="$(encode_path "$old_abs")"
    local new_encoded
    new_encoded="$(encode_path "$new_abs")"
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_encoded" "Old session folder should be gone" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded" "New session folder should exist" || return 1
}

test_fix_auto_detect() {
    # Create project with a known name, simulate manual mv
    create_mock_project "$TEST_DIR/auto-project"
    local old_abs
    old_abs=$(cd "$TEST_DIR/auto-project" && pwd)

    # Manual mv to a different location
    mkdir -p "$TEST_DIR/new-home"
    mv "$TEST_DIR/auto-project" "$TEST_DIR/new-home/auto-project"

    local new_abs
    new_abs=$(cd "$TEST_DIR/new-home/auto-project" && pwd)

    # Run fix with just the new path — should auto-detect old
    "$SCRIPT" --fix "$new_abs" -f

    # Verify history was updated
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$new_abs" "History should point to new path" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$old_abs" "History should not contain old path" || return 1
}

test_fix_auto_missing_history() {
    rm "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    rmdir "$MOCK_CLAUDE_DIR/projects" || return 1

    "$SCRIPT" --fix > "$TEST_DIR/output" || return 1
    assert_contains "$TEST_DIR/output" "No broken references found" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects"
}

test_fix_auto_orphan_only() {
    local orphan="$MOCK_CLAUDE_DIR/projects/-orphan"
    local output="$TEST_DIR/output"
    mkdir "$orphan" || return 1
    # A display label passed to find would match this unrelated directory.
    mkdir "$TEST_DIR/-orphan)" || return 1

    local state
    for state in empty missing; do
        if [[ "$state" == missing ]]; then
            rm "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
        fi
        "$SCRIPT" --fix -f > "$output" || return 1
        assert_contains "$output" "$orphan" || return 1
        assert_not_contains "$output" "Possible match" || return 1
        assert_not_contains "$output" 'clamp --fix --from "(orphaned' || return 1
        assert_contains "$output" "clamp --prune" || return 1
        assert_contains "$output" "clamp --fix --from <original-path> --to <new-path>" || return 1
        assert_dir_exists "$orphan" || return 1
    done
}

test_fix_auto_mixed_references() {
    local old="$TEST_DIR/old/app" new="$TEST_DIR/new/app"
    local orphan="$MOCK_CLAUDE_DIR/projects/-unrelated"
    local output="$TEST_DIR/output"
    create_mock_project "$old" || return 1
    mkdir "$TEST_DIR/new" "$orphan" || return 1
    mv "$old" "$new" || return 1

    "$SCRIPT" --fix -f > "$output" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$new" || return 1
    assert_contains "$output" "$orphan" || return 1
    assert_not_contains "$output" 'clamp --fix --from "(orphaned' || return 1
    assert_contains "$output" "Fixed 1 of 1" || return 1
    assert_dir_exists "$orphan"
}

test_fix_invalid_selection() {
    local output="$TEST_DIR/output"
    mkdir "$TEST_DIR/app" || return 1
    printf '{"project":"%s"}\n' "$TEST_DIR/a/app" "$TEST_DIR/b/app" > "$MOCK_CLAUDE_DIR/history.jsonl"
    if "$SCRIPT" --fix "$TEST_DIR/app" <<< "no_such_choice" > "$output" 2>&1; then
        return 1
    fi
    assert_not_contains "$output" "unbound variable" || return 1
    assert_contains "$output" "Invalid selection" || return 1

    # EOF must print Invalid selection instead of exiting silently
    if "$SCRIPT" --fix "$TEST_DIR/app" < /dev/null > "$output" 2>&1; then
        return 1
    fi
    assert_contains "$output" "Invalid selection" || return 1

    # Surrounding spaces around a valid choice should still select that entry
    printf ' 2 \ny\n' | "$SCRIPT" --fix "$TEST_DIR/app" > "$output" 2>&1 || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/a/app" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/b/app" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/app"
}

test_fix_auto_invalid_selection() {
    local output="$TEST_DIR/output"
    mkdir -p "$TEST_DIR/a/app" "$TEST_DIR/b/app" || return 1
    printf '{"project":"%s"}\n' "$TEST_DIR/old/app" > "$MOCK_CLAUDE_DIR/history.jsonl"
    if "$SCRIPT" --fix <<< "no_such_choice" > "$output" 2>&1; then
        return 1
    fi
    assert_contains "$output" "Invalid selection"
}

test_missing_config_location() {
    (unset HOME CLAUDE_CONFIG_DIR; "$SCRIPT" --help) > "$TEST_DIR/output" 2>&1 || return 1
    assert_contains "$TEST_DIR/output" "Usage:" || return 1
    (unset HOME CLAUDE_CONFIG_DIR; "$SCRIPT" --version) > "$TEST_DIR/output" 2>&1 || return 1
    assert_contains "$TEST_DIR/output" "clamp v" || return 1

    if (unset HOME CLAUDE_CONFIG_DIR; "$SCRIPT" --list) > "$TEST_DIR/output" 2>&1; then
        return 1
    fi
    assert_not_contains "$TEST_DIR/output" "unbound variable" || return 1
    assert_contains "$TEST_DIR/output" "CLAUDE_CONFIG_DIR"
}

test_fix_auto_without_home() {
    local old="$TEST_DIR/old/app" new="$TEST_DIR/new/app"
    mkdir -p "$new" || return 1
    printf '{"project":"%s"}\n' "$old" > "$MOCK_CLAUDE_DIR/history.jsonl"
    (unset HOME; CLAUDE_CONFIG_DIR="$MOCK_CLAUDE_DIR" "$SCRIPT" --fix -f) || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$new"
}

test_fix_nothing_broken() {
    # Create healthy project
    create_mock_project "$TEST_DIR/all-good"

    local output
    output=$("$SCRIPT" --fix -f 2>&1)

    if echo "$output" | grep -q "No broken references found"; then
        return 0
    else
        echo "  Expected 'No broken references found'"
        echo "  Output: $output"
        return 1
    fi
}

# ============================================================================
# PRUNE TESTS
# ============================================================================

test_prune_orphaned() {
    # Create a real project (so history has entries)
    create_mock_project "$TEST_DIR/real-project"

    # Create an orphaned session folder (not referenced in history.jsonl)
    mkdir -p "$MOCK_CLAUDE_DIR/projects/-orphaned-session-folder"
    echo '{"type":"session","data":"orphaned"}' > "$MOCK_CLAUDE_DIR/projects/-orphaned-session-folder/session1.jsonl"

    # Run prune
    local output
    output=$("$SCRIPT" --prune -f 2>&1)

    # Orphaned folder should be removed
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/-orphaned-session-folder" "Orphaned session should be removed" || return 1

    # Real project session folder should still exist
    local real_abs
    real_abs=$(cd "$TEST_DIR/real-project" && pwd)
    local real_encoded
    real_encoded="$(encode_path "$real_abs")"
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$real_encoded" "Real project session should remain" || return 1

    # Output should mention pruning
    if echo "$output" | grep -q "Pruned"; then
        return 0
    else
        echo "  Expected 'Pruned' in output"
        echo "  Output: $output"
        return 1
    fi
}

test_prune_nothing() {
    # Create a healthy project (no orphans)
    create_mock_project "$TEST_DIR/healthy-project"

    local output
    output=$("$SCRIPT" --prune 2>&1)

    if echo "$output" | grep -q "No orphaned session folders found"; then
        return 0
    else
        echo "  Expected 'No orphaned session folders found'"
        echo "  Output: $output"
        return 1
    fi
}

test_prune_dry_run() {
    # Create a real project
    create_mock_project "$TEST_DIR/real-project"

    # Create an orphaned session folder
    mkdir -p "$MOCK_CLAUDE_DIR/projects/-orphaned-dry-run"
    echo '{"type":"session"}' > "$MOCK_CLAUDE_DIR/projects/-orphaned-dry-run/session1.jsonl"

    # Run prune with --dry-run
    local output
    output=$("$SCRIPT" --prune --dry-run 2>&1)

    # Orphaned folder should still exist
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/-orphaned-dry-run" "Orphaned session should NOT be removed in dry-run" || return 1

    # Output should indicate dry-run
    if echo "$output" | grep -q "Would remove"; then
        return 0
    else
        echo "  Expected 'Would remove' in output"
        echo "  Output: $output"
        return 1
    fi
}

# ============================================================================
# CASE-SENSITIVITY TESTS
# ============================================================================

test_case_insensitive_path() {
    # Skip on case-sensitive filesystems
    local testdir="$TEST_DIR/CaSeTest"
    mkdir -p "$testdir"
    if ! ls "$TEST_DIR/casetest" &>/dev/null 2>&1; then
        log_skip "Filesystem is case-sensitive, skipping"
        return 0
    fi
    rm -rf "$testdir"

    # Create project with lowercase path
    mkdir -p "$TEST_DIR/projects/myapp"
    create_mock_project "$TEST_DIR/projects/myapp"
    local source_abs
    source_abs=$(cd "$TEST_DIR/projects/myapp" && pwd)

    # Overwrite history.jsonl with canonical (lowercase) path
    # (simulating what Claude Code stores)
    echo "{\"project\":\"$source_abs\",\"session\":\"s1\"}" > "$MOCK_CLAUDE_DIR/history.jsonl"

    # Run clamp using UPPERCASE path (simulating user's shell casing)
    # On case-insensitive FS, this resolves to the same directory
    local upper_source="$TEST_DIR/PROJECTS/myapp"

    "$SCRIPT" "$upper_source" "$TEST_DIR/newloc/myapp" -f -p

    # Verify history was updated (the critical assertion)
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$source_abs" \
        "Old path should not be in history" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/newloc/myapp" \
        "New path should be in history" || return 1
}

test_move_same_encoding() {
    # my_app and my-app encode to the same history folder name
    create_mock_project "$TEST_DIR/my_app"
    local source_abs="$TEST_DIR/my_app"
    local dest_abs="$TEST_DIR/my-app"
    local encoded
    encoded="$(encode_path "$source_abs")"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$dest_abs" "Destination should exist" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$encoded" "History folder should stay in place" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$encoded/$encoded" "History folder must not be nested into itself" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$dest_abs" "New path should be in history" || return 1
}

# ============================================================================
# CLAUDE_CONFIG_DIR TESTS
# ============================================================================

test_claude_config_dir_move() {
    # Set up a custom config dir (not under $HOME/.claude)
    local custom_config="$TEST_DIR/custom-config"
    mkdir -p "$custom_config/projects"
    touch "$custom_config/history.jsonl"

    # Remove the default $HOME/.claude so we can verify it's not used
    rm -rf "$MOCK_CLAUDE_DIR"

    # Create source project and its session data in custom config dir
    local source_abs="$TEST_DIR/source-project"
    mkdir -p "$source_abs/.claude"
    echo "# Test" > "$source_abs/README.md"

    local encoded
    encoded="$(encode_path "$source_abs")"
    mkdir -p "$custom_config/projects/$encoded"
    echo "{\"type\":\"session\",\"cwd\":\"$source_abs\"}" > "$custom_config/projects/$encoded/session1.jsonl"
    echo "{\"project\":\"$source_abs\",\"session\":\"session1\"}" >> "$custom_config/history.jsonl"

    local dest_abs="$TEST_DIR/dest-project"

    # Run with CLAUDE_CONFIG_DIR
    CLAUDE_CONFIG_DIR="$custom_config" "$SCRIPT" "$source_abs" "$dest_abs" -f

    # Verify project moved
    assert_not_exists "$source_abs" "Source should be gone" || return 1
    assert_dir_exists "$dest_abs" "Destination should exist" || return 1

    # Verify session folder renamed in custom config dir
    local new_encoded
    new_encoded="$(encode_path "$dest_abs")"
    assert_not_exists "$custom_config/projects/$encoded" "Old session folder should be gone" || return 1
    assert_dir_exists "$custom_config/projects/$new_encoded" "New session folder should exist in custom config" || return 1

    # Verify history.jsonl updated in custom config dir
    assert_not_contains "$custom_config/history.jsonl" "$source_abs" "Old path should not be in history" || return 1
    assert_contains "$custom_config/history.jsonl" "$dest_abs" "New path should be in history" || return 1


    # Verify default $HOME/.claude was NOT created
    assert_not_exists "$MOCK_CLAUDE_DIR" "Default ~/.claude should not be created" || return 1
}

test_claude_config_dir_list() {
    # Set up a custom config dir
    local custom_config="$TEST_DIR/custom-config"
    mkdir -p "$custom_config/projects"
    touch "$custom_config/history.jsonl"

    # Remove the default $HOME/.claude
    rm -rf "$MOCK_CLAUDE_DIR"

    # Create a project entry in custom config
    local project_abs="$TEST_DIR/listed-project"
    mkdir -p "$project_abs"
    echo "{\"project\":\"$project_abs\",\"session\":\"s1\"}" >> "$custom_config/history.jsonl"

    local output
    output=$(CLAUDE_CONFIG_DIR="$custom_config" "$SCRIPT" --list 2>&1)

    if echo "$output" | grep -q "listed-project"; then
        return 0
    else
        echo "  Expected project in --list output"
        echo "  Output: $output"
        return 1
    fi
}

test_claude_config_dir_fix() {
    # Set up a custom config dir
    local custom_config="$TEST_DIR/custom-config"
    mkdir -p "$custom_config/projects"
    touch "$custom_config/history.jsonl"

    # Remove the default $HOME/.claude
    rm -rf "$MOCK_CLAUDE_DIR"

    # Create project, simulate manual mv
    local old_abs="$TEST_DIR/fix-old"
    mkdir -p "$old_abs/.claude"
    echo "# Test" > "$old_abs/README.md"

    local old_encoded
    old_encoded="$(encode_path "$old_abs")"
    mkdir -p "$custom_config/projects/$old_encoded"
    echo "{\"type\":\"session\",\"cwd\":\"$old_abs\"}" > "$custom_config/projects/$old_encoded/session1.jsonl"
    echo "{\"project\":\"$old_abs\",\"session\":\"s1\"}" >> "$custom_config/history.jsonl"

    # Manual mv
    mv "$old_abs" "$TEST_DIR/fix-new"
    local new_abs="$TEST_DIR/fix-new"

    # Run fix with CLAUDE_CONFIG_DIR
    CLAUDE_CONFIG_DIR="$custom_config" "$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f

    # Verify session folder renamed
    local new_encoded
    new_encoded="$(encode_path "$new_abs")"
    assert_not_exists "$custom_config/projects/$old_encoded" "Old session folder should be gone" || return 1
    assert_dir_exists "$custom_config/projects/$new_encoded" "New session folder should exist" || return 1

    # Verify history updated
    assert_contains "$custom_config/history.jsonl" "$new_abs" "History should have new path" || return 1
    assert_not_contains "$custom_config/history.jsonl" "$old_abs" "History should not have old path" || return 1

}

# ============================================================================
# NESTED PROJECT HISTORY TESTS
# ============================================================================

test_move_nested_project_history() {
    # Parent project with a nested Claude project inside it
    create_mock_project "$TEST_DIR/parent"
    local source_abs="$TEST_DIR/parent"
    local dest_abs="$TEST_DIR/dest-project"

    mkdir -p "$source_abs/webapp"
    local child_encoded
    child_encoded="$(encode_path "$source_abs")-webapp"
    create_mock_history_folder "$child_encoded" "$source_abs/webapp"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    local new_child_encoded
    new_child_encoded="$(encode_path "$dest_abs")-webapp"
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$child_encoded" \
        "Old nested history folder should be gone" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$new_child_encoded" \
        "Nested history folder should be renamed" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_child_encoded/session1.jsonl" \
        "Nested session file should survive the rename" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$source_abs/webapp" \
        "Old nested path should not be in history" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$dest_abs/webapp" \
        "New nested path should be in history" || return 1
}

test_move_nested_worktree_history() {
    create_mock_project "$TEST_DIR/parent"
    local source_abs="$TEST_DIR/parent"
    local dest_abs="$TEST_DIR/dest-project"

    # Claude Code encodes /parent/.claude-worktrees/feature-x with the dot
    # collapsed to a dash, producing a double dash after the parent prefix
    local wt_encoded
    wt_encoded="$(encode_path "$source_abs")--claude-worktrees-feature-x"
    create_mock_history_folder "$wt_encoded" "$source_abs/.claude-worktrees/feature-x"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    local new_wt_encoded
    new_wt_encoded="$(encode_path "$dest_abs")--claude-worktrees-feature-x"
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$wt_encoded" \
        "Old worktree history folder should be gone" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$new_wt_encoded" \
        "Worktree history folder should be renamed" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$dest_abs/.claude-worktrees/feature-x" \
        "Worktree history entry should point to new path" || return 1
}

test_move_skips_lookalike_sibling() {
    create_mock_project "$TEST_DIR/parent"
    local source_abs="$TEST_DIR/parent"
    local dest_abs="$TEST_DIR/dest-project"

    # Sibling project whose encoded name shares the parent's encoded prefix
    # (-...-parent-api starts with -...-parent-) but is not a child
    mkdir -p "$TEST_DIR/parent-api"
    local sibling_encoded
    sibling_encoded="$(encode_path "$TEST_DIR")-parent-api"
    create_mock_history_folder "$sibling_encoded" "$TEST_DIR/parent-api"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$sibling_encoded" \
        "Sibling history folder should be untouched" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/parent-api" \
        "Sibling history entry should be unchanged" || return 1
}

test_move_nested_dry_run() {
    create_mock_project "$TEST_DIR/parent"
    local source_abs="$TEST_DIR/parent"
    local dest_abs="$TEST_DIR/dest-project"

    mkdir -p "$source_abs/webapp"
    local child_encoded
    child_encoded="$(encode_path "$source_abs")-webapp"
    create_mock_history_folder "$child_encoded" "$source_abs/webapp"

    local output
    output=$("$SCRIPT" "$source_abs" "$dest_abs" --dry-run)

    if ! echo "$output" | grep -qF -- "$child_encoded"; then
        echo "  Assertion failed: dry-run preview should list the nested history folder"
        return 1
    fi
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$child_encoded" \
        "Dry run must not rename the nested history folder" || return 1
    assert_dir_exists "$source_abs" "Dry run must not move the project" || return 1
}

test_fix_nested_project_history() {
    # Simulate a manual mv: project already at the new location,
    # history data still under the old encoded names
    local old_abs="$TEST_DIR/old-location"
    local new_abs="$TEST_DIR/new-location"
    mkdir -p "$new_abs/webapp"

    local old_encoded
    old_encoded="$(encode_path "$old_abs")"
    local old_child_encoded
    old_child_encoded="$(encode_path "$old_abs")-webapp"
    create_mock_history_folder "$old_encoded" "$old_abs"
    create_mock_history_folder "$old_child_encoded" "$old_abs/webapp"

    "$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f

    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new_abs")" \
        "Main history folder should be renamed" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_child_encoded" \
        "Old nested history folder should be gone" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new_abs")-webapp" \
        "Nested history folder should be renamed by --fix" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$new_abs/webapp" \
        "Nested history entry should point to new path" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$old_abs/webapp" \
        "Old nested path should not remain in history" || return 1
}

test_move_nested_multi_cwd_history() {
    # Sessions resumed from different directories record several cwd values
    # in one file. The first cwd can be outside the nested project (e.g. the
    # parent root); the folder must still be recognized as nested.
    create_mock_project "$TEST_DIR/parent"
    local source_abs="$TEST_DIR/parent"
    local dest_abs="$TEST_DIR/dest-project"

    mkdir -p "$source_abs/webapp"
    local child_encoded
    child_encoded="$(encode_path "$source_abs")-webapp"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$child_encoded"
    {
        echo "{\"type\":\"session\",\"cwd\":\"$TEST_DIR\",\"data\":\"resumed elsewhere\"}"
        echo "{\"type\":\"session\",\"cwd\":\"$source_abs/webapp\",\"data\":\"test\"}"
    } > "$MOCK_CLAUDE_DIR/projects/$child_encoded/session1.jsonl"
    echo "{\"project\":\"$source_abs/webapp\",\"session\":\"session1\"}" >> "$MOCK_CLAUDE_DIR/history.jsonl"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    local new_child_encoded
    new_child_encoded="$(encode_path "$dest_abs")-webapp"
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$child_encoded" \
        "Old nested history folder should be gone" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$new_child_encoded" \
        "Nested folder with mixed cwd values should still be migrated" || return 1
}

test_move_merges_existing_history_folder() {
    # Destination history folder already exists (claude was opened at the
    # new location before running clamp). A plain mv would nest the old
    # folder inside it, hiding every session from --resume (issue #13).
    create_mock_project "$TEST_DIR/parent"
    local source_abs="$TEST_DIR/parent"
    local dest_abs="$TEST_DIR/dest-project"
    local old_encoded
    old_encoded="$(encode_path "$source_abs")"
    local new_encoded
    new_encoded="$(encode_path "$dest_abs")"

    mkdir -p "$MOCK_CLAUDE_DIR/projects/$new_encoded"
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/$new_encoded/session2.jsonl"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded/$old_encoded" \
        "Old history folder must not be nested inside the new one" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded/session1.jsonl" \
        "Old session should be merged into the existing folder" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded/session2.jsonl" \
        "Existing session should be preserved" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_encoded" \
        "Old history folder should be gone after the merge" || return 1
}

test_fix_merges_existing_history_folder() {
    # Manual mv already happened and claude was opened at the new location,
    # so both old and new history folders exist (main and nested)
    local old_abs="$TEST_DIR/old-location"
    local new_abs="$TEST_DIR/new-location"
    mkdir -p "$new_abs/webapp"

    local old_encoded
    old_encoded="$(encode_path "$old_abs")"
    local new_encoded
    new_encoded="$(encode_path "$new_abs")"
    create_mock_history_folder "$old_encoded" "$old_abs"
    create_mock_history_folder "${old_encoded}-webapp" "$old_abs/webapp"

    mkdir -p "$MOCK_CLAUDE_DIR/projects/$new_encoded"
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/$new_encoded/session2.jsonl"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/${new_encoded}-webapp"
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/${new_encoded}-webapp/session2.jsonl"

    "$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f

    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded/session1.jsonl" \
        "Old session should be merged into the existing folder" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded/session2.jsonl" \
        "Existing session should be preserved" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_encoded" \
        "Old history folder should be gone after the merge" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/${new_encoded}-webapp/session1.jsonl" \
        "Old nested session should be merged into the existing folder" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/${old_encoded}-webapp" \
        "Old nested history folder should be gone after the merge" || return 1
}

# Print the permission string of a path (e.g. drwx------), portable across
# BSD and GNU ls; extended-attribute markers after the mode are cut off
path_mode() {
    ls -ld "$1" | cut -c1-10
}

# Print a projects tree as sorted "path mode checksum" lines (directories
# end in "/"), so a rollback can be compared byte for byte and mode for
# mode with the original state
snapshot_tree() {
    local root="$1"
    (
        cd "$root" || exit 1
        find . -print | LC_ALL=C sort | while IFS= read -r p; do
            if [[ -f "$p" ]]; then
                printf '%s %s %s\n' "$p" "$(path_mode "$p")" "$(cksum < "$p")"
            else
                printf '%s/ %s\n' "$p" "$(path_mode "$p")"
            fi
        done
    )
}

# Write a session file that records the given cwd into a history folder
add_session() {
    local encoded="$1"
    local cwd="$2"
    local file="$3"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$encoded"
    echo "{\"type\":\"session\",\"cwd\":\"$(json_esc "$cwd")\",\"data\":\"$file\"}" > "$MOCK_CLAUDE_DIR/projects/$encoded/$file"
}

# Serialize a string as the inside of a JSON string literal (\ and ")
json_esc() {
    printf '%s\n' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

# Add a project entry to history.jsonl
index_project() {
    echo "{\"project\":\"$(json_esc "$1")\",\"session\":\"s\"}" >> "$MOCK_CLAUDE_DIR/history.jsonl"
}

# Assert that no staging or conflict folder is left in the projects dir
assert_no_staging_left() {
    local leftover
    leftover=$(find "$MOCK_CLAUDE_DIR/projects" -maxdepth 1 -name '.clamp-*' -print)
    if [[ -n "$leftover" ]]; then
        echo "  Assertion failed: staging folders left behind: $leftover"
        return 1
    fi
}

test_python() {
    if [[ "$MSYS_HOST" == true ]]; then
        command -v python
    else
        command -v python3
    fi
}

# Assert that every line of a file is valid JSON (skipped without Python).
assert_valid_jsonl() {
    local file="$1"
    local python
    python=$(test_python) || return 0
    if ! PYTHONUTF8=1 "$python" -c 'import json,sys
for line in sys.stdin:
    json.loads(line)' < "$file"; then
        echo "  Assertion failed: $file is not valid JSONL"
        sed 's/^/    /' "$file"
        return 1
    fi
}

# Put a sed wrapper first in PATH that fails on in-place edits (-i) and
# passes everything else to the real sed. clamp edits history.jsonl with
# sed -i as its last step, so this forces a failure after every folder has
# been renamed or merged. Unlike chmod 444 it also fails when run as root.
make_failing_sed() {
    local bin="$TEST_DIR/failbin"
    local fail_file="${1:-}" needle="${2:-}" transcript="${3:-}"
    local real_sed
    real_sed=$(command -v sed)
    mkdir -p "$bin"
    cat > "$bin/sed" <<WRAPPER
#!/bin/sh
for last do :; done
for arg in "\$@"; do
    if [ "\$arg" = "-i" ] && { [ -z '$fail_file' ] || [ "\$last" = '$fail_file' ]; }; then
        if [ -n '$transcript' ] && grep -qF -- '$needle' '$transcript'; then
            echo "sed: transcript rewritten before forced index failure" >&2
            printf '%s\n' 'partial index write' > "\$last"
        fi
        echo "sed: forced failure for rollback test" >&2
        exit 1
    fi
done
exec "$real_sed" "\$@"
WRAPPER
    chmod +x "$bin/sed"
    printf '%s\n' "$bin"
}

# Assert two snapshots are identical, printing the difference otherwise
assert_same_snapshot() {
    local before="$1"
    local after="$2"
    local msg="$3"
    if [[ "$before" == "$after" ]]; then
        return 0
    fi
    echo "  Assertion failed: $msg"
    diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | sed 's/^/    /'
    return 1
}

test_move_twice_keeps_nested_history() {
    # Move the nested folder twice and verify the index follows both moves.
    create_mock_project "$TEST_DIR/a"
    mkdir -p "$TEST_DIR/a/sub"
    local a_enc b_enc c_enc
    a_enc="$(encode_path "$TEST_DIR/a")"
    b_enc="$(encode_path "$TEST_DIR/b")"
    c_enc="$(encode_path "$TEST_DIR/c")"
    create_mock_history_folder "${a_enc}-sub" "$TEST_DIR/a/sub"

    "$SCRIPT" "$TEST_DIR/a" "$TEST_DIR/b" -f
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/${b_enc}-sub" \
        "First move should rename the nested folder" || return 1

    "$SCRIPT" "$TEST_DIR/b" "$TEST_DIR/c" -f

    assert_not_exists "$MOCK_CLAUDE_DIR/projects/${b_enc}-sub" \
        "Nested folder must not be stranded by the second move" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/${c_enc}-sub/session1.jsonl" \
        "Nested session should follow the second move" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$TEST_DIR/c/sub\"" \
        "Nested history entry should point to the final path" || return 1
}

test_fix_nested_with_stale_cwd() {
    # State after a move /a -> /b with an older clamp followed by a manual
    # mv /b -> /c: folders are named after /b, cwd values still say /a
    local a_abs="$TEST_DIR/a" b_abs="$TEST_DIR/b" c_abs="$TEST_DIR/c"
    mkdir -p "$c_abs/sub"
    local b_enc c_enc
    b_enc="$(encode_path "$b_abs")"
    c_enc="$(encode_path "$c_abs")"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$b_enc" "$MOCK_CLAUDE_DIR/projects/${b_enc}-sub"
    echo "{\"type\":\"session\",\"cwd\":\"$a_abs\"}" > "$MOCK_CLAUDE_DIR/projects/$b_enc/session1.jsonl"
    echo "{\"type\":\"session\",\"cwd\":\"$a_abs/sub\"}" > "$MOCK_CLAUDE_DIR/projects/${b_enc}-sub/session1.jsonl"
    {
        echo "{\"project\":\"$b_abs\",\"session\":\"session1\"}"
        echo "{\"project\":\"$b_abs/sub\",\"session\":\"session1\"}"
    } >> "$MOCK_CLAUDE_DIR/history.jsonl"

    "$SCRIPT" --fix --from "$b_abs" --to "$c_abs" -f

    assert_not_exists "$MOCK_CLAUDE_DIR/projects/${b_enc}-sub" \
        "Nested folder with a stale cwd must not be stranded" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/${c_enc}-sub/session1.jsonl" \
        "Nested folder should be renamed by --fix" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$c_abs/sub\"" \
        "Nested history entry should point to the new path" || return 1
}

test_move_prefix_extending_name() {
    # /w/proj -> /w/proj-v2: the new root name starts with "<old root>-",
    # so it must never be treated as a nested folder of the old root
    create_mock_project "$TEST_DIR/proj"
    local source_abs="$TEST_DIR/proj"
    local dest_abs="$TEST_DIR/proj-v2"
    local old_enc new_enc
    old_enc="$(encode_path "$source_abs")"
    new_enc="$(encode_path "$dest_abs")"
    mkdir -p "$source_abs/sub" "$source_abs/v2"
    # Root session resumed from subdirectories (multi-cwd)
    {
        echo "{\"type\":\"session\",\"cwd\":\"$source_abs\"}"
        echo "{\"type\":\"session\",\"cwd\":\"$source_abs/sub\"}"
        echo "{\"type\":\"session\",\"cwd\":\"$source_abs/v2\"}"
    } > "$MOCK_CLAUDE_DIR/projects/$old_enc/session1.jsonl"
    create_mock_history_folder "${old_enc}-sub" "$source_abs/sub"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_enc/session1.jsonl" \
        "Root history folder should be at the new name" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/${new_enc}-v2" \
        "Root history folder must not be renamed a second time" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/${new_enc}-sub/session1.jsonl" \
        "Nested history folder should be renamed" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_enc" \
        "Old root history folder should be gone" || return 1
}

test_move_same_encoding_with_nested() {
    # my_app and my-app share an encoding, so root and nested folders
    # already have the right names and must not be merged into themselves
    create_mock_project "$TEST_DIR/my_app"
    local source_abs="$TEST_DIR/my_app"
    local dest_abs="$TEST_DIR/my-app"
    local enc
    enc="$(encode_path "$source_abs")"
    mkdir -p "$source_abs/sub"
    create_mock_history_folder "${enc}-sub" "$source_abs/sub"

    local output
    output=$("$SCRIPT" "$source_abs" "$dest_abs" -f 2>&1)

    assert_exists "$MOCK_CLAUDE_DIR/projects/$enc/session1.jsonl" \
        "Root session should stay in place" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/${enc}-sub/session1.jsonl" \
        "Nested session should stay in place" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$dest_abs/sub\"" \
        "Nested history entry should point to the new path" || return 1
    if echo "$output" | grep -qi "merging"; then
        echo "  Assertion failed: a folder must not be merged into itself"
        echo "$output" | sed 's/^/    /'
        return 1
    fi
}

test_fix_same_encoding_with_nested() {
    local old_abs="$TEST_DIR/my_app"
    local new_abs="$TEST_DIR/my-app"
    local enc
    enc="$(encode_path "$old_abs")"
    mkdir -p "$new_abs/sub"
    create_mock_history_folder "$enc" "$old_abs"
    create_mock_history_folder "${enc}-sub" "$old_abs/sub"

    local output
    output=$("$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f 2>&1)

    assert_exists "$MOCK_CLAUDE_DIR/projects/$enc/session1.jsonl" \
        "Root session should stay in place" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/${enc}-sub/session1.jsonl" \
        "Nested session should stay in place" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new_abs/sub\"" \
        "Nested history entry should point to the new path" || return 1
    if echo "$output" | grep -qi "merging"; then
        echo "  Assertion failed: a folder must not be merged into itself"
        echo "$output" | sed 's/^/    /'
        return 1
    fi
}

test_move_skips_sibling_with_stray_cwd() {
    # A look-alike sibling with one stray cwd inside the source must not be
    # captured: the cwd has to encode to the folder's own name
    create_mock_project "$TEST_DIR/proj"
    local source_abs="$TEST_DIR/proj"
    local dest_abs="$TEST_DIR/other"
    local sibling_enc
    sibling_enc="$(encode_path "$TEST_DIR/proj-api")"
    mkdir -p "$TEST_DIR/proj-api" "$source_abs/sub"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$sibling_enc"
    {
        echo "{\"type\":\"session\",\"cwd\":\"$TEST_DIR/proj-api\"}"
        echo "{\"type\":\"session\",\"cwd\":\"$source_abs/sub\"}"
    } > "$MOCK_CLAUDE_DIR/projects/$sibling_enc/session1.jsonl"
    echo "{\"project\":\"$TEST_DIR/proj-api\",\"session\":\"session1\"}" >> "$MOCK_CLAUDE_DIR/history.jsonl"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    assert_exists "$MOCK_CLAUDE_DIR/projects/$sibling_enc/session1.jsonl" \
        "Sibling history folder should be untouched" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$dest_abs")-api" \
        "Sibling must not be renamed with the moved project" || return 1
}

test_move_merges_colliding_memory_dir() {
    # Both folders have memory/: its contents must be merged too, otherwise
    # the old memory stays in an orphaned folder that --prune may delete
    create_mock_project "$TEST_DIR/proj"
    local source_abs="$TEST_DIR/proj"
    local dest_abs="$TEST_DIR/dest"
    local old_enc new_enc
    old_enc="$(encode_path "$source_abs")"
    new_enc="$(encode_path "$dest_abs")"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/topics"
    echo "old note" > "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/old-note.md"
    echo "old topic" > "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/topics/a.md"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$new_enc/memory"
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/$new_enc/session2.jsonl"
    echo "new note" > "$MOCK_CLAUDE_DIR/projects/$new_enc/memory/new-note.md"

    "$SCRIPT" "$source_abs" "$dest_abs" -f

    local dst="$MOCK_CLAUDE_DIR/projects/$new_enc"
    assert_exists "$dst/session1.jsonl" "Old session should be merged" || return 1
    assert_exists "$dst/memory/old-note.md" "Old memory file should be merged into memory/" || return 1
    assert_exists "$dst/memory/topics/a.md" "Old memory subfolder should be merged" || return 1
    assert_exists "$dst/memory/new-note.md" "Existing memory file should be kept" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_enc" \
        "Old history folder should be gone once fully merged" || return 1
}

test_move_rollback_restores_memory_merge() {
    create_mock_project "$TEST_DIR/proj"
    local source_abs="$TEST_DIR/proj"
    local dest_abs="$TEST_DIR/dest"
    local old_enc new_enc
    old_enc="$(encode_path "$source_abs")"
    new_enc="$(encode_path "$dest_abs")"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/topics" "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/empty"
    echo "old index" > "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/MEMORY.md"
    echo "old note" > "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/old-note.md"
    echo "old topic" > "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/topics/a.md"
    # memory/empty exists on both sides: the emptied source copy is removed
    # by the merge and must be recreated by the rollback
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$new_enc/memory/topics" "$MOCK_CLAUDE_DIR/projects/$new_enc/memory/empty"
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/$new_enc/session2.jsonl"
    echo "new index" > "$MOCK_CLAUDE_DIR/projects/$new_enc/memory/MEMORY.md"
    echo "new topic" > "$MOCK_CLAUDE_DIR/projects/$new_enc/memory/topics/b.md"
    mkdir -p "$source_abs/sub"
    create_mock_history_folder "${old_enc}-sub" "$source_abs/sub"

    local before history_before failbin
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")
    history_before=$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")
    failbin=$(make_failing_sed)

    if PATH="$failbin:$PATH" "$SCRIPT" "$source_abs" "$dest_abs" -f; then
        echo "  Assertion failed: move should fail when history.jsonl cannot be updated"
        return 1
    fi

    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")" \
        "Rollback should restore every history folder byte for byte" || return 1
    if [[ "$history_before" != "$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")" ]]; then
        echo "  Assertion failed: history.jsonl should be restored"
        return 1
    fi
    assert_dir_exists "$source_abs" "Project folder should be moved back" || return 1
    assert_not_exists "$dest_abs" "Destination should be gone after rollback" || return 1
}

test_fix_rollback_restores_merge_and_nested() {
    # A failure while updating history.jsonl must undo the main merge
    # (including memory/), nested renames and nested merges
    local old_abs="$TEST_DIR/old-location"
    local new_abs="$TEST_DIR/new-location"
    local old_enc new_enc
    old_enc="$(encode_path "$old_abs")"
    new_enc="$(encode_path "$new_abs")"
    mkdir -p "$new_abs/webapp" "$new_abs/tools"
    create_mock_history_folder "$old_enc" "$old_abs"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$old_enc/memory"
    echo "old index" > "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/MEMORY.md"
    echo "old note" > "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/old-note.md"
    create_mock_history_folder "${old_enc}-webapp" "$old_abs/webapp"
    create_mock_history_folder "${old_enc}-tools" "$old_abs/tools"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$new_enc/memory" "$MOCK_CLAUDE_DIR/projects/${new_enc}-tools"
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/$new_enc/session2.jsonl"
    echo "new index" > "$MOCK_CLAUDE_DIR/projects/$new_enc/memory/MEMORY.md"
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/${new_enc}-tools/session2.jsonl"

    local before history_before failbin
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")
    history_before=$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")
    failbin=$(make_failing_sed)

    if PATH="$failbin:$PATH" "$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f; then
        echo "  Assertion failed: fix should fail when history.jsonl cannot be updated"
        return 1
    fi

    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")" \
        "Rollback should restore every history folder byte for byte" || return 1
    if [[ "$history_before" != "$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")" ]]; then
        echo "  Assertion failed: history.jsonl should be restored"
        return 1
    fi
    assert_dir_exists "$new_abs" "Fix rollback must not touch the project folder" || return 1
}

test_fix_rollback_restores_rename() {
    local old_abs="$TEST_DIR/old-location"
    local new_abs="$TEST_DIR/new-location"
    local old_enc
    old_enc="$(encode_path "$old_abs")"
    mkdir -p "$new_abs/webapp"
    create_mock_history_folder "$old_enc" "$old_abs"
    create_mock_history_folder "${old_enc}-webapp" "$old_abs/webapp"

    local before history_before failbin
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")
    history_before=$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")
    failbin=$(make_failing_sed)

    if PATH="$failbin:$PATH" "$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f; then
        echo "  Assertion failed: fix should fail when history.jsonl cannot be updated"
        return 1
    fi

    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")" \
        "Rollback should rename the history folders back" || return 1
    if [[ "$history_before" != "$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")" ]]; then
        echo "  Assertion failed: history.jsonl should be restored"
        return 1
    fi
}

# ============================================================================
# OVERLAPPING HISTORY FOLDERS, ROLLBACK JOURNAL, ESCAPING, GUARDS
# ============================================================================

# /w/proj with sessions in /w/proj and /w/proj/sub. Moving it to /w/proj-sub
# makes the new root name equal the old child's name.
setup_root_overlaps_child() {
    local proj="$TEST_DIR/proj"
    mkdir -p "$proj/sub"
    add_session "$(encode_path "$proj")" "$proj" root.jsonl
    add_session "$(encode_path "$proj/sub")" "$proj/sub" sub.jsonl
    index_project "$proj"
    index_project "$proj/sub"
}

assert_root_overlaps_child_migrated() {
    local new="$TEST_DIR/proj-sub"
    local p="$MOCK_CLAUDE_DIR/projects"
    assert_exists "$p/$(encode_path "$new")/root.jsonl" "Root session should be at the new root" || return 1
    assert_not_exists "$p/$(encode_path "$new")/sub.jsonl" "Child session must not be mixed into the new root" || return 1
    assert_exists "$p/$(encode_path "$new/sub")/sub.jsonl" "Child session should be at the new child folder" || return 1
    assert_not_exists "$p/$(encode_path "$new/sub")/root.jsonl" "Root session must not be in the child folder" || return 1
    assert_not_exists "$p/$(encode_path "$TEST_DIR/proj")" "Old root folder should be gone" || return 1
    assert_no_staging_left || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new\"," || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new/sub\"," || return 1
}

test_move_root_overlaps_child() {
    setup_root_overlaps_child
    local before output
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")

    # The preview must show a rename, not a merge into the child's folder
    output=$("$SCRIPT" "$TEST_DIR/proj" "$TEST_DIR/proj-sub" --dry-run 2>&1)
    if echo "$output" | grep -q "will be merged"; then
        echo "  Assertion failed: preview must not report a merge into a moving folder"
        echo "$output" | sed 's/^/    /'
        return 1
    fi
    if ! echo "$output" | grep -qF -- "$(encode_path "$TEST_DIR/proj-sub/sub")/"; then
        echo "  Assertion failed: preview should list the child's new folder"
        echo "$output" | sed 's/^/    /'
        return 1
    fi
    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")" \
        "Dry run must not change history folders" || return 1

    "$SCRIPT" "$TEST_DIR/proj" "$TEST_DIR/proj-sub" -f
    assert_root_overlaps_child_migrated
}

test_fix_root_overlaps_child() {
    setup_root_overlaps_child
    mv "$TEST_DIR/proj" "$TEST_DIR/proj-sub"
    "$SCRIPT" --fix --from "$TEST_DIR/proj" --to "$TEST_DIR/proj-sub" -f
    assert_root_overlaps_child_migrated
}

# /w/proj with nested projects /w/proj/sub and /w/proj/v2/sub. Moving it to
# /w/proj-v2 makes the first child's new name equal the second child's old one.
setup_child_overlaps_child() {
    local proj="$TEST_DIR/proj"
    mkdir -p "$proj/sub" "$proj/v2/sub"
    add_session "$(encode_path "$proj")" "$proj" root.jsonl
    add_session "$(encode_path "$proj/sub")" "$proj/sub" sub.jsonl
    add_session "$(encode_path "$proj/v2/sub")" "$proj/v2/sub" v2sub.jsonl
    index_project "$proj"
    index_project "$proj/sub"
    index_project "$proj/v2/sub"
}

assert_child_overlaps_child_migrated() {
    local new="${1:-$TEST_DIR/proj-v2}"
    local p="$MOCK_CLAUDE_DIR/projects"
    assert_exists "$p/$(encode_path "$new")/root.jsonl" "Root session should be at the new root" || return 1
    assert_exists "$p/$(encode_path "$new/sub")/sub.jsonl" "proj/sub session should follow its project" || return 1
    assert_not_exists "$p/$(encode_path "$new/sub")/v2sub.jsonl" "proj/v2/sub session must not be mixed into proj-v2/sub" || return 1
    assert_exists "$p/$(encode_path "$new/v2/sub")/v2sub.jsonl" "proj/v2/sub session should follow its project" || return 1
    assert_not_exists "$p/$(encode_path "$new/v2/sub")/sub.jsonl" "proj/sub session must not be in proj-v2/v2/sub" || return 1
    assert_not_exists "$p/$(encode_path "$TEST_DIR/proj/sub")" "Old proj/sub folder should be gone" || return 1
    assert_no_staging_left || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new/sub\"," || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new/v2/sub\"," || return 1
}

test_move_child_overlaps_child() {
    setup_child_overlaps_child
    "$SCRIPT" "$TEST_DIR/proj" "$TEST_DIR/proj-v2" -f
    assert_child_overlaps_child_migrated
}

test_fix_child_overlaps_child() {
    setup_child_overlaps_child
    mv "$TEST_DIR/proj" "$TEST_DIR/proj-v2"
    "$SCRIPT" --fix --from "$TEST_DIR/proj" --to "$TEST_DIR/proj-v2" -f
    assert_child_overlaps_child_migrated
}

test_fix_rollback_overlapping_children() {
    setup_child_overlaps_child
    mv "$TEST_DIR/proj" "$TEST_DIR/proj-v2"
    local before history_before failbin output
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")
    history_before=$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")
    failbin=$(make_failing_sed)

    if output=$(PATH="$failbin:$PATH" "$SCRIPT" --fix --from "$TEST_DIR/proj" --to "$TEST_DIR/proj-v2" -f 2>&1); then
        echo "  Assertion failed: fix should fail when history.jsonl cannot be updated"
        return 1
    fi

    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")" \
        "Rollback should restore overlapping folders byte for byte" || return 1
    if [[ "$history_before" != "$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")" ]]; then
        echo "  Assertion failed: history.jsonl should be restored"
        return 1
    fi
    if ! echo "$output" | grep -q "Rollback complete"; then
        echo "  Assertion failed: a clean rollback should report completion"
        echo "$output" | sed 's/^/    /'
        return 1
    fi
}

test_fix_rollback_preserves_dir_mode() {
    # A private empty directory emptied by the merge must come back with its
    # own mode, not with a fresh directory's default (umask 022 -> 0755)
    local old_abs="$TEST_DIR/old-location"
    local new_abs="$TEST_DIR/new-location"
    local old_enc new_enc
    old_enc="$(encode_path "$old_abs")"
    new_enc="$(encode_path "$new_abs")"
    mkdir -p "$new_abs"
    create_mock_history_folder "$old_enc" "$old_abs"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$old_enc/memory/empty" "$MOCK_CLAUDE_DIR/projects/$new_enc/memory/empty"
    local private_dir="$MOCK_CLAUDE_DIR/projects/$old_enc/memory/empty"
    if [[ "$MSYS_HOST" != true ]]; then
        chmod 700 "$private_dir" || return 1
    fi
    local expected_mode
    expected_mode=$(path_mode "$private_dir")
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/$new_enc/session2.jsonl"

    local before failbin
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")
    failbin=$(make_failing_sed)

    if (umask 022; PATH="$failbin:$PATH" "$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f); then
        echo "  Assertion failed: fix should fail when history.jsonl cannot be updated"
        return 1
    fi

    assert_eq "$(path_mode "$private_dir")" "$expected_mode" "memory/empty should keep its original mode" || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")" \
        "Rollback should restore paths, bytes and modes" || return 1
}

test_fix_rollback_reports_incomplete() {
    # When an undo step cannot be performed the rollback must say so instead
    # of claiming success. The sed wrapper deletes a merged session first.
    local old_abs="$TEST_DIR/old-location"
    local new_abs="$TEST_DIR/new-location"
    local old_enc new_enc
    old_enc="$(encode_path "$old_abs")"
    new_enc="$(encode_path "$new_abs")"
    mkdir -p "$new_abs"
    create_mock_history_folder "$old_enc" "$old_abs"
    printf '%s\n' '{"data":"untouched"}' > "$MOCK_CLAUDE_DIR/projects/$old_enc/session1.jsonl"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$new_enc"
    echo '{"type":"session","data":"new"}' > "$MOCK_CLAUDE_DIR/projects/$new_enc/session2.jsonl"

    local bin="$TEST_DIR/failbin" real_sed output
    real_sed=$(command -v sed)
    mkdir -p "$bin"
    cat > "$bin/sed" <<WRAPPER
#!/bin/sh
for last do :; done
for arg in "\$@"; do
    if [ "\$arg" = "-i" ] && [ "\$last" = "$MOCK_CLAUDE_DIR/history.jsonl" ]; then
        rm -f "$MOCK_CLAUDE_DIR/projects/$new_enc/session1.jsonl"
        exit 1
    fi
done
exec "$real_sed" "\$@"
WRAPPER
    chmod +x "$bin/sed"

    if output=$(PATH="$bin:$PATH" "$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f 2>&1); then
        echo "  Assertion failed: fix should fail when history.jsonl cannot be updated"
        return 1
    fi
    if ! echo "$output" | grep -q "Rollback incomplete (1 error(s))"; then
        echo "  Assertion failed: rollback should report one error"
        echo "$output" | sed 's/^/    /'
        return 1
    fi
    if echo "$output" | grep -q "Rollback complete"; then
        echo "  Assertion failed: rollback must not claim completion"
        return 1
    fi
}

# Destination with characters that are special in a sed replacement
AMP_DEST_NAME='destination & work|v2'
if [[ "$MSYS_HOST" == true ]]; then
    AMP_DEST_NAME='destination & work [v2]'
fi

assert_ampersand_history() {
    local old="$1"
    local new="$2"
    local expected
    expected=$(printf '%s\n%s' \
        "{\"project\":\"$new\",\"session\":\"s\"}" \
        "{\"project\":\"$new/sub\",\"session\":\"s\"}")
    if [[ "$(cat "$MOCK_CLAUDE_DIR/history.jsonl")" != "$expected" ]]; then
        echo "  Assertion failed: history.jsonl should hold exactly the new paths"
        diff <(printf '%s\n' "$expected") "$MOCK_CLAUDE_DIR/history.jsonl" | sed 's/^/    /'
        return 1
    fi
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$old" || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new/sub")/sub.jsonl" \
        "Nested session should follow the project" || return 1
}

setup_ampersand_source() {
    local src="$TEST_DIR/source"
    mkdir -p "$src/sub"
    add_session "$(encode_path "$src")" "$src" root.jsonl
    add_session "$(encode_path "$src/sub")" "$src/sub" sub.jsonl
    index_project "$src"
    index_project "$src/sub"
}

test_move_ampersand_destination() {
    setup_ampersand_source
    "$SCRIPT" "$TEST_DIR/source" "$TEST_DIR/$AMP_DEST_NAME" -f
    assert_ampersand_history "$TEST_DIR/source" "$TEST_DIR/$AMP_DEST_NAME"
}

test_fix_ampersand_destination() {
    setup_ampersand_source
    mv "$TEST_DIR/source" "$TEST_DIR/$AMP_DEST_NAME"
    "$SCRIPT" --fix --from "$TEST_DIR/source" --to "$TEST_DIR/$AMP_DEST_NAME" -f
    assert_ampersand_history "$TEST_DIR/source" "$TEST_DIR/$AMP_DEST_NAME"
}

test_move_skips_competing_outside_owner() {
    # proj-api and proj/api share an encoding. The folder's sessions record
    # both, but history.jsonl and the disk say it belongs to the sibling.
    create_mock_project "$TEST_DIR/proj"
    mkdir -p "$TEST_DIR/proj/api" "$TEST_DIR/proj-api"
    local shared_enc
    shared_enc="$(encode_path "$TEST_DIR/proj-api")"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$shared_enc"
    {
        echo "{\"type\":\"session\",\"cwd\":\"$TEST_DIR/proj-api\"}"
        echo "{\"type\":\"session\",\"cwd\":\"$TEST_DIR/proj/api\"}"
    } > "$MOCK_CLAUDE_DIR/projects/$shared_enc/session1.jsonl"
    index_project "$TEST_DIR/proj-api"

    local output
    output=$("$SCRIPT" "$TEST_DIR/proj" "$TEST_DIR/other" -f 2>&1)

    assert_exists "$MOCK_CLAUDE_DIR/projects/$shared_enc/session1.jsonl" \
        "Folder shared with an outside project must stay in place" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$TEST_DIR/other/api")" \
        "Shared folder must not be renamed with the moved project" || return 1
    if ! echo "$output" | grep -F -- "[WARN]" | grep -qF -- "$shared_enc"; then
        echo "  Assertion failed: skipping the shared folder should be warned about"
        echo "$output" | sed 's/^/    /'
        return 1
    fi
}

test_move_twice_same_encoding_keeps_nested() {
    # my_app -> my-app renames nothing and leaves cwd at my_app/sub. That
    # stale cwd lies outside my-app and encodes to the nested folder's name,
    # but it is no live project, so the next move must still take the folder.
    create_mock_project "$TEST_DIR/my_app"
    mkdir -p "$TEST_DIR/my_app/sub"
    create_mock_history_folder "$(encode_path "$TEST_DIR/my_app")-sub" "$TEST_DIR/my_app/sub"

    "$SCRIPT" "$TEST_DIR/my_app" "$TEST_DIR/my-app" -f
    "$SCRIPT" "$TEST_DIR/my-app" "$TEST_DIR/final" -f

    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$TEST_DIR/final/sub")/session1.jsonl" \
        "Nested session should follow the second move" || return 1
}

# Point the new root history folder at a directory outside the projects dir
setup_symlinked_destination() {
    local old_abs="$1"
    local new_abs="$2"
    mkdir -p "$TEST_DIR/external"
    make_test_symlink "$TEST_DIR/external" "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new_abs")"
}

assert_symlink_rejected() {
    local old_abs="$1"
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$old_abs")/session1.jsonl" \
        "Source session must stay in place" || return 1
    if [[ -n "$(ls -A "$TEST_DIR/external")" ]]; then
        echo "  Assertion failed: nothing may be written through the symlink"
        ls -A "$TEST_DIR/external" | sed 's/^/    /'
        return 1
    fi
}

test_fix_rejects_symlinked_destination() {
    local old_abs="$TEST_DIR/old-location"
    local new_abs="$TEST_DIR/new-location"
    mkdir -p "$new_abs"
    create_mock_history_folder "$(encode_path "$old_abs")" "$old_abs"
    setup_symlinked_destination "$old_abs" "$new_abs" || return $?

    if "$SCRIPT" --fix --from "$old_abs" --to "$new_abs" -f; then
        echo "  Assertion failed: fix should refuse a symlinked history folder"
        return 1
    fi
    assert_symlink_rejected "$old_abs"
}

test_move_rejects_symlinked_destination() {
    create_mock_project "$TEST_DIR/proj"
    setup_symlinked_destination "$TEST_DIR/proj" "$TEST_DIR/dest" || return $?

    if "$SCRIPT" "$TEST_DIR/proj" "$TEST_DIR/dest" -f; then
        echo "  Assertion failed: move should refuse a symlinked history folder"
        return 1
    fi
    assert_symlink_rejected "$TEST_DIR/proj" || return 1
    assert_dir_exists "$TEST_DIR/proj" "Project must not be moved" || return 1
}

test_fix_auto_unique_backups() {
    # Two automatic fixes in the same second must not share a backup file:
    # the first backup has to keep the history from before the run
    mkdir -p "$TEST_DIR/found/alpha-proj" "$TEST_DIR/found/beta-proj"
    create_mock_history_folder "$(encode_path "$TEST_DIR/gone/alpha-proj")" "$TEST_DIR/gone/alpha-proj"
    create_mock_history_folder "$(encode_path "$TEST_DIR/gone/beta-proj")" "$TEST_DIR/gone/beta-proj"
    local history_before
    history_before=$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")

    local bin="$TEST_DIR/datebin" real_date
    real_date=$(command -v date)
    mkdir -p "$bin"
    cat > "$bin/date" <<WRAPPER
#!/bin/sh
if [ "\$1" = "+%Y%m%d-%H%M%S" ]; then
    echo "20260101-000000"
    exit 0
fi
exec "$real_date" "\$@"
WRAPPER
    chmod +x "$bin/date"

    PATH="$bin:$PATH" "$SCRIPT" --fix -f

    local backups
    backups=$(find "$MOCK_CLAUDE_DIR" -maxdepth 1 -name 'history.jsonl.backup.*' | wc -l | tr -d ' ')
    if [[ "$backups" != "2" ]]; then
        echo "  Assertion failed: expected 2 backups, found $backups"
        ls "$MOCK_CLAUDE_DIR" | sed 's/^/    /'
        return 1
    fi
    if [[ "$history_before" != "$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl.backup.20260101-000000")" ]]; then
        echo "  Assertion failed: the first backup must hold the history from before the run"
        return 1
    fi
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/found/beta-proj" || return 1
}

# ============================================================================
# BACKSLASHES, CASE ALIASES, SHARED OWNERS, PARENTS, AUTO DRY RUN, NON-DIRS
# ============================================================================

# Names with a literal backslash (plus sed and glob specials). The JSON
# index stores each backslash doubled; the folder names encode it as "-".
BS_SRC_NAME='old & \q | [v2]'
BS_DEST_NAME='new & \q | [v3]'
BS_SUB='sub\1'

setup_backslash_source() {
    local src="$TEST_DIR/$BS_SRC_NAME"
    mkdir -p "$src/$BS_SUB"
    add_session "$(encode_path "$src")" "$src" root.jsonl
    add_session "$(encode_path "$src/$BS_SUB")" "$src/$BS_SUB" sub.jsonl
    index_project "$src"
    index_project "$src/$BS_SUB"
}

# Assert that a file holds one valid JSON document (skipped without Python).
assert_valid_json() {
    local file="$1"
    local python
    python=$(test_python) || return 0
    if ! PYTHONUTF8=1 "$python" -c 'import json,sys; json.load(sys.stdin)' < "$file"; then
        echo "  Assertion failed: $file is not valid JSON"
        sed 's/^/    /' "$file"
        return 1
    fi
}

assert_backslash_migrated() {
    local old="$TEST_DIR/$BS_SRC_NAME"
    local new="$TEST_DIR/$BS_DEST_NAME"
    local p="$MOCK_CLAUDE_DIR/projects"
    local expected
    expected=$(printf '%s\n%s' \
        "{\"project\":\"$(json_esc "$new")\",\"session\":\"s\"}" \
        "{\"project\":\"$(json_esc "$new/$BS_SUB")\",\"session\":\"s\"}")
    if [[ "$(cat "$MOCK_CLAUDE_DIR/history.jsonl")" != "$expected" ]]; then
        echo "  Assertion failed: history.jsonl should hold exactly the JSON-escaped new paths"
        diff <(printf '%s\n' "$expected") "$MOCK_CLAUDE_DIR/history.jsonl" | sed 's/^/    /'
        return 1
    fi
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    assert_exists "$p/$(encode_path "$new")/root.jsonl" "Root session should be at the new root" || return 1
    assert_exists "$p/$(encode_path "$new/$BS_SUB")/sub.jsonl" "Nested session should follow the project" || return 1
    assert_not_exists "$p/$(encode_path "$old")" "Old root folder should be gone" || return 1
    assert_not_exists "$p/$(encode_path "$old/$BS_SUB")" "Old nested folder should be gone" || return 1
    assert_no_staging_left || return 1

    "$SCRIPT" --list --json > "$TEST_DIR/list.json"
    assert_valid_json "$TEST_DIR/list.json" || return 1
}

# Assert that command output contains a fixed string
assert_output_has() {
    local output="$1"
    local needle="$2"
    local msg="$3"
    if ! grep -qF -- "$needle" <<< "$output"; then
        echo "  Assertion failed: $msg"
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    fi
}

test_move_backslash_paths() {
    if [[ "$MSYS_HOST" == true ]]; then
        log_skip "Windows filenames cannot contain literal backslashes or pipes"
        return 0
    fi
    setup_backslash_source
    local output
    output=$("$SCRIPT" "$TEST_DIR/$BS_SRC_NAME" "$TEST_DIR/$BS_DEST_NAME" --dry-run 2>&1)
    assert_output_has "$output" "Entries to update: 1 reference(s)" \
        "Preview should count the JSON-escaped root entry" || return 1
    assert_output_has "$output" "Nested entries to update: 1 reference(s)" \
        "Preview should count the JSON-escaped nested entry" || return 1
    assert_output_has "$output" "$(encode_path "$TEST_DIR/$BS_DEST_NAME/$BS_SUB")/" \
        "Preview should list the nested folder" || return 1

    "$SCRIPT" "$TEST_DIR/$BS_SRC_NAME" "$TEST_DIR/$BS_DEST_NAME" -f
    assert_dir_exists "$TEST_DIR/$BS_DEST_NAME/$BS_SUB" "Project should be moved" || return 1
    assert_backslash_migrated
}

test_fix_backslash_paths() {
    if [[ "$MSYS_HOST" == true ]]; then
        log_skip "Windows filenames cannot contain literal backslashes or pipes"
        return 0
    fi
    setup_backslash_source
    mv "$TEST_DIR/$BS_SRC_NAME" "$TEST_DIR/$BS_DEST_NAME"
    local output
    output=$("$SCRIPT" --fix --from "$TEST_DIR/$BS_SRC_NAME" --to "$TEST_DIR/$BS_DEST_NAME" -f 2>&1)
    assert_output_has "$output" "Nested history entries to update: 1" \
        "Fix should count the JSON-escaped nested entry" || return 1
    assert_backslash_migrated
}

test_pack_unpack_backslash_paths() {
    if [[ "$MSYS_HOST" == true ]]; then
        log_skip "Windows filenames cannot contain literal backslashes or pipes"
        return 0
    fi
    local src="$TEST_DIR/$BS_SRC_NAME"
    local new="$TEST_DIR/$BS_DEST_NAME"
    mkdir -p "$src"
    add_session "$(encode_path "$src")" "$src" root.jsonl
    index_project "$src"

    "$SCRIPT" --pack "$src" "$TEST_DIR/bs.claudepack" -f
    : > "$MOCK_CLAUDE_DIR/history.jsonl"
    "$SCRIPT" --unpack "$TEST_DIR/bs.claudepack" "$new" -f

    local expected
    expected="{\"project\":\"$(json_esc "$new")\",\"session\":\"s\"}"
    if [[ "$(cat "$MOCK_CLAUDE_DIR/history.jsonl")" != "$expected" ]]; then
        echo "  Assertion failed: unpack should append the JSON-escaped new path"
        diff <(printf '%s\n' "$expected") "$MOCK_CLAUDE_DIR/history.jsonl" | sed 's/^/    /'
        return 1
    fi
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new")/root.jsonl" \
        "\"cwd\":\"$(json_esc "$new")\"" "Session cwd should be rewritten to the new path" || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new")/root.jsonl" || return 1
}

# Succeed on a case-insensitive filesystem (macOS APFS default)
fs_is_case_insensitive() {
    local probe="$TEST_DIR/CaSeProbe" result=1
    mkdir -p "$probe"
    if [[ -d "$TEST_DIR/caseprobe" ]]; then
        result=0
    fi
    rmdir "$probe"
    return $result
}

test_move_case_alias_child_overlaps_child() {
    # proj -> proj-V2: proj/sub moves to the name proj-V2/sub, which on a
    # case-insensitive filesystem is the folder of proj/v2/sub
    if ! fs_is_case_insensitive; then
        log_skip "Filesystem is case-sensitive, skipping"
        return 0
    fi
    setup_child_overlaps_child
    local before output
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR")
    output=$("$SCRIPT" "$TEST_DIR/proj" "$TEST_DIR/proj-V2" --dry-run 2>&1)
    if grep -q "will be merged" <<< "$output"; then
        echo "  Assertion failed: preview must not report a merge into a moving folder"
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    fi
    assert_output_has "$output" "temporary staging name" \
        "Preview should report staging for the aliased folder" || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR")" \
        "Dry run must not change anything" || return 1

    "$SCRIPT" "$TEST_DIR/proj" "$TEST_DIR/proj-V2" -f
    assert_child_overlaps_child_migrated "$TEST_DIR/proj-V2"
}

test_fix_case_alias_child_overlaps_child() {
    if ! fs_is_case_insensitive; then
        log_skip "Filesystem is case-sensitive, skipping"
        return 0
    fi
    setup_child_overlaps_child
    mv "$TEST_DIR/proj" "$TEST_DIR/proj-V2"
    "$SCRIPT" --fix --from "$TEST_DIR/proj" --to "$TEST_DIR/proj-V2" -f
    assert_child_overlaps_child_migrated "$TEST_DIR/proj-V2"
}

# Run a command that must fail before any write: the whole Claude config
# dir and the given project paths must be unchanged afterwards
assert_refused_before_writes() {
    local msg="$1"
    shift
    local before after output
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR"; snapshot_tree "$TEST_DIR/work")
    if output=$("$@" 2>&1); then
        echo "  Assertion failed: $msg (exit 0)"
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    fi
    after=$(snapshot_tree "$MOCK_CLAUDE_DIR"; snapshot_tree "$TEST_DIR/work")
    assert_same_snapshot "$before" "$after" "$msg: nothing may change" || return 1
}

test_fix_refuses_new_root_session_in_shared_folder() {
    # After a manual mv proj -> proj-sub, Claude was opened in proj-sub: the
    # shared folder now holds the old proj/sub session and a genuine
    # proj-sub session that the index points to. Moving the folder to
    # proj-sub/sub would take the new root's session with it.
    local w="$TEST_DIR/work"
    mkdir -p "$w/proj/sub"
    add_session "$(encode_path "$w/proj")" "$w/proj" root.jsonl
    add_session "$(encode_path "$w/proj/sub")" "$w/proj/sub" sub.jsonl
    index_project "$w/proj"
    index_project "$w/proj/sub"
    mv "$w/proj" "$w/proj-sub"
    add_session "$(encode_path "$w/proj-sub")" "$w/proj-sub" newroot.jsonl
    index_project "$w/proj-sub"

    assert_refused_before_writes "fix must refuse a folder shared with the new root" \
        "$SCRIPT" --fix --from "$w/proj" --to "$w/proj-sub" -f
}

# proj-api (a live sibling) and proj/api share a folder, and the index
# lists both: rewriting proj/api in the index while leaving the folder
# behind would break it, so the whole migration is refused
setup_indexed_shared_child() {
    local w="$TEST_DIR/work"
    mkdir -p "$w/proj/api" "$w/proj-api"
    add_session "$(encode_path "$w/proj")" "$w/proj" root.jsonl
    add_session "$(encode_path "$w/proj-api")" "$w/proj-api" sibling.jsonl
    echo "{\"type\":\"session\",\"cwd\":\"$w/proj/api\"}" > "$MOCK_CLAUDE_DIR/projects/$(encode_path "$w/proj-api")/child.jsonl"
    index_project "$w/proj"
    index_project "$w/proj-api"
    index_project "$w/proj/api"
}

test_move_refuses_indexed_child_in_shared_folder() {
    setup_indexed_shared_child
    assert_refused_before_writes "move must refuse an indexed child in a shared folder" \
        "$SCRIPT" "$TEST_DIR/work/proj" "$TEST_DIR/work/other" -f
}

test_fix_refuses_indexed_child_in_shared_folder() {
    setup_indexed_shared_child
    mv "$TEST_DIR/work/proj" "$TEST_DIR/work/other"
    assert_refused_before_writes "fix must refuse an indexed child in a shared folder" \
        "$SCRIPT" --fix --from "$TEST_DIR/work/proj" --to "$TEST_DIR/work/other" -f
}

test_parents_not_created_when_plan_refused() {
    create_mock_project "$TEST_DIR/proj"
    local dest="$TEST_DIR/new-parent/deep/dest"
    setup_symlinked_destination "$TEST_DIR/proj" "$dest" || return $?

    if "$SCRIPT" -p "$TEST_DIR/proj" "$dest" -f; then
        echo "  Assertion failed: move should refuse a symlinked history folder"
        return 1
    fi
    assert_not_exists "$TEST_DIR/new-parent" "Parent directories must not be created before validation" || return 1
    assert_dir_exists "$TEST_DIR/proj" "Project must not be moved" || return 1
    assert_symlink_rejected "$TEST_DIR/proj"
}

test_fix_auto_dry_run_shows_nested_plan() {
    local old="$TEST_DIR/gone/proj"
    local new="$TEST_DIR/found/proj"
    mkdir -p "$new/sub"
    add_session "$(encode_path "$old")" "$old" root.jsonl
    add_session "$(encode_path "$old/sub")" "$old/sub" sub.jsonl
    add_session "$(encode_path "$new/sub")" "$new/sub" existing.jsonl
    index_project "$old"
    index_project "$old/sub"
    index_project "$new/sub"

    local before output
    before=$(snapshot_tree "$TEST_DIR")
    output=$("$SCRIPT" --fix --dry-run -f 2>&1)
    assert_output_has "$output" "$(encode_path "$old/sub")/" \
        "Automatic dry run should list the nested folder" || return 1
    assert_output_has "$output" "$(encode_path "$new/sub")/ (exists, contents will be merged)" \
        "Automatic dry run should show the nested merge" || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
        "Automatic dry run must not change anything" || return 1
}

test_move_refuses_regular_file_history() {
    mkdir -p "$TEST_DIR/work/proj"
    echo "not a folder" > "$MOCK_CLAUDE_DIR/projects/$(encode_path "$TEST_DIR/work/proj")"
    index_project "$TEST_DIR/work/proj"
    assert_refused_before_writes "move must refuse a regular file at the old history path" \
        "$SCRIPT" "$TEST_DIR/work/proj" "$TEST_DIR/work/dest" -f
}

test_fix_refuses_regular_file_history() {
    mkdir -p "$TEST_DIR/work/dest"
    echo "not a folder" > "$MOCK_CLAUDE_DIR/projects/$(encode_path "$TEST_DIR/work/proj")"
    index_project "$TEST_DIR/work/proj"
    assert_refused_before_writes "fix must refuse a regular file at the old history path" \
        "$SCRIPT" --fix --from "$TEST_DIR/work/proj" --to "$TEST_DIR/work/dest" -f
}

run_case_aliased_dest_root_fixture() {
    local shared_folder_spelling="$1"
    local w="$TEST_DIR/work"
    mkdir -p "$w/proj/sub"
    add_session "$(encode_path "$w/proj")" "$w/proj" root.jsonl
    if [[ "$shared_folder_spelling" == "lower" ]]; then
        add_session "$(encode_path "$w/proj/sub")" "$w/proj/sub" sub.jsonl
        add_session "$(encode_path "$w/proj-Sub")" "$w/proj-Sub" newroot.jsonl
    else
        add_session "$(encode_path "$w/proj-Sub")" "$w/proj-Sub" newroot.jsonl
        add_session "$(encode_path "$w/proj/sub")" "$w/proj/sub" sub.jsonl
    fi
    index_project "$w/proj"
    index_project "$w/proj/sub"
    mv "$w/proj" "$w/proj-sub"
    index_project "$w/proj-Sub"

    assert_refused_before_writes "fix must refuse case-aliased destination root ($shared_folder_spelling)" \
        "$SCRIPT" --fix --from "$w/proj" --to "$w/proj-sub" -f
}

test_fix_refuses_case_aliased_destination_root() {
    if ! fs_is_case_insensitive; then
        log_skip "Filesystem is case-sensitive, skipping"
        return 0
    fi
    run_case_aliased_dest_root_fixture lower || return 1
    cleanup_test_env
    setup_test_env || return 1
    run_case_aliased_dest_root_fixture upper
}

test_move_parents_with_dotdot_after_missing_ancestor() {
    local w="$TEST_DIR/work"
    mkdir -p "$w/old/child" "$w/real-dest"
    add_session "$(encode_path "$w/old")" "$w/old" root.jsonl
    add_session "$(encode_path "$w/old/child")" "$w/old/child" child.jsonl
    index_project "$w/old"
    index_project "$w/old/child"

    "$SCRIPT" --parents -f "$w/old" "$w/missing/../new-parent/proj"

    local expected_dest="$w/new-parent/proj"
    assert_dir_exists "$expected_dest/child" "Project should be placed at normalized destination" || return 1
    assert_not_exists "$w/missing" "Unneeded missing ancestor must not be created" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$expected_dest")/root.jsonl" \
        "Root session should be in normalized encoded history folder" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$expected_dest/child")/child.jsonl" \
        "Nested session should be in normalized encoded history folder" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "missing" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$expected_dest\"" \
        "Index should record canonical destination path" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$expected_dest/child\"" \
        "Index should record canonical nested path" || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1

    # Also verify symlink resolution past missing/../dest-link (same as dest-link/proj2)
    make_test_symlink "$w/real-dest" "$w/dest-link" || return $?
    "$SCRIPT" --parents -f "$expected_dest" "$w/missing2/../dest-link/proj2"
    local expected_link_dest
    expected_link_dest="$(cd "$w/dest-link" && pwd)/proj2"
    assert_dir_exists "$w/real-dest/proj2/child" "Project should follow symlinked parent after .." || return 1
    assert_not_exists "$w/missing2" "Unneeded missing ancestor before symlink must not be created" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$expected_link_dest")/root.jsonl" \
        "Root session should resolve through symlinked parent" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$expected_link_dest/child")/child.jsonl" \
        "Nested session should resolve through symlinked parent" || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1

    # Also verify missing/../ after an existing symlinked parent
    "$SCRIPT" --parents -f "$expected_link_dest" "$w/dest-link/missing3/../nested/proj3"
    local expected_sub_dest
    expected_sub_dest="$(cd "$w/dest-link" && pwd)/nested/proj3"
    assert_dir_exists "$w/real-dest/nested/proj3/child" "Project should resolve symlink/missing/../nested" || return 1
    assert_not_exists "$w/real-dest/missing3" "Unneeded missing dir under symlink must not be created" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$expected_sub_dest")/root.jsonl" \
        "Root session should follow symlink/missing/.." || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$expected_sub_dest/child")/child.jsonl" \
        "Nested session should follow symlink/missing/.." || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl"
}

test_move_same_encoding_refuses_file_at_root() {
    mkdir -p "$TEST_DIR/work/my_app"
    echo "not a folder" > "$MOCK_CLAUDE_DIR/projects/$(encode_path "$TEST_DIR/work/my_app")"
    index_project "$TEST_DIR/work/my_app"
    assert_refused_before_writes "same-encoding move must refuse a regular file at old history path" \
        "$SCRIPT" "$TEST_DIR/work/my_app" "$TEST_DIR/work/my-app" -f
}

test_fix_same_encoding_refuses_file_at_root() {
    mkdir -p "$TEST_DIR/work/my-app"
    echo "not a folder" > "$MOCK_CLAUDE_DIR/projects/$(encode_path "$TEST_DIR/work/my_app")"
    index_project "$TEST_DIR/work/my_app"
    assert_refused_before_writes "same-encoding fix must refuse a regular file at old history path" \
        "$SCRIPT" --fix --from "$TEST_DIR/work/my_app" --to "$TEST_DIR/work/my-app" -f
}

# WINDOWS PATH HANDLING - HELPER TESTS
# ============================================================================

test_encode_path_posix_basic() {
    PATH_ENCODING="posix"
    assert_eq "$(encode_path /home/me/foo)" "-home-me-foo"
}

test_encode_path_windows_git_bash_form() {
    PATH_ENCODING="windows"
    assert_eq "$(encode_path /d/projects/foo)" "D--projects-foo"
}

test_encode_path_windows_forward_slash() {
    PATH_ENCODING="windows"
    assert_eq "$(encode_path D:/projects/foo)" "D--projects-foo"
}

test_encode_path_windows_backslash() {
    PATH_ENCODING="windows"
    assert_eq "$(encode_path 'D:\projects\foo')" "D--projects-foo"
}

test_encode_path_windows_lowercase_drive() {
    PATH_ENCODING="windows"
    assert_eq "$(encode_path /c/users/me)" "C--users-me"
}

test_encode_path_windows_deep_multi_segment() {
    PATH_ENCODING="windows"
    assert_eq "$(encode_path /d/dev/example/some-deep-project)" \
        "D--dev-example-some-deep-project"
}

test_encode_path_hyphen_collision_documented() {
    # Lossy encoding: different paths can produce the same encoded form.
    PATH_ENCODING="windows"
    local a b
    a=$(encode_path 'D:/my-cool-project')
    b=$(encode_path 'D:/my/cool/project')
    assert_eq "$a" "$b" "Both paths should encode identically (documented collision)"
}

test_to_history_form_posix_identity() {
    PATH_ENCODING="posix"
    assert_eq "$(to_history_form /home/me/foo)" "/home/me/foo"
}

test_to_history_form_windows() {
    PATH_ENCODING="windows"
    assert_eq "$(to_history_form 'D:/projects/foo')" 'D:\\projects\\foo'
}

test_to_history_form_windows_byte_exact() {
    # Verify byte-for-byte that to_history_form produces 2 backslash bytes per separator.
    PATH_ENCODING="windows"
    local got_hex
    got_hex=$(printf '%s' "$(to_history_form 'D:/projects/foo')" | LC_ALL=C od -An -tx1 | tr -d ' \n')
    # Expected: D:\\projects\\foo as raw bytes — 5c5c per separator
    assert_eq "$got_hex" "443a5c5c70726f6a656374735c5c666f6f"
}

test_from_history_form_posix_identity() {
    PATH_ENCODING="posix"
    assert_eq "$(from_history_form /home/me/foo)" "/home/me/foo"
}

test_from_history_form_windows() {
    PATH_ENCODING="windows"
    assert_eq "$(from_history_form 'D:\\projects\\foo')" "D:/projects/foo"
}

test_from_history_form_windows_byte_exact() {
    PATH_ENCODING="windows"
    local got_hex
    got_hex=$(printf '%s' "$(from_history_form 'D:\\projects\\foo')" | LC_ALL=C od -An -tx1 | tr -d ' \n')
    # Expected: D:/projects/foo as raw bytes — 2f per separator
    assert_eq "$got_hex" "443a2f70726f6a656374732f666f6f"
}

test_to_from_roundtrip_basic() {
    PATH_ENCODING="windows"
    local sample="D:/projects/foo"
    assert_eq "$(from_history_form "$(to_history_form "$sample")")" "$sample"
}

test_to_from_roundtrip_non_ascii() {
    PATH_ENCODING="windows"
    local sample='D:/Документы/foo'
    assert_eq "$(from_history_form "$(to_history_form "$sample")")" "$sample"
}

test_to_from_roundtrip_with_spaces() {
    PATH_ENCODING="windows"
    local sample='D:/My Projects/cool app'
    assert_eq "$(from_history_form "$(to_history_form "$sample")")" "$sample"
}

test_to_from_roundtrip_with_parens() {
    PATH_ENCODING="windows"
    local sample='D:/foo (copy)/bar'
    assert_eq "$(from_history_form "$(to_history_form "$sample")")" "$sample"
}

test_is_absolute_path_posix_relative_rejected() {
    PATH_ENCODING="posix"
    if is_absolute_path "rel/path"; then
        echo "  rel/path should not be absolute"
        return 1
    fi
}

test_is_absolute_path_windows_forms_accepted() {
    PATH_ENCODING="windows"
    is_absolute_path "D:/foo"   || { echo "  D:/foo should be absolute"; return 1; }
    is_absolute_path 'D:\foo'   || { echo "  D:\\foo should be absolute"; return 1; }
    is_absolute_path "/d/foo"   || { echo "  /d/foo should be absolute"; return 1; }
}

test_encode_path_unc_documented() {
    # UNC handling is out of scope; encoded form indistinguishable.
    # Test pins this behavior as baseline for improvement.
    PATH_ENCODING="windows"
    local back fwd
    back=$(encode_path '\\server\share\foo')
    fwd=$(encode_path '//server/share/foo')
    assert_eq "$back" "--server-share-foo"
    assert_eq "$fwd"  "--server-share-foo"
}

# ============================================================================
# WINDOWS MODE - INTEGRATION TESTS
# ============================================================================

test_win_list_with_real_projects() {
    create_mock_windows_project "$TEST_DIR/proj-a"
    create_mock_windows_project "$TEST_DIR/proj-b"

    PATH_ENCODING="windows"
    local proj_a_win proj_b_win
    proj_a_win=$(get_absolute_path "$TEST_DIR/proj-a") || return 1
    proj_b_win=$(get_absolute_path "$TEST_DIR/proj-b") || return 1

    if [[ "$MSYS_HOST" == true && ! "$proj_a_win" =~ ^[ABCDEFGHIJKLMNOPQRSTUVWXYZ]:/ ]]; then
        echo "  Expected a native drive path, got $proj_a_win"
        return 1
    fi
    local output
    output=$("$SCRIPT" --encoding windows --list 2>&1) || return 1

    if ! echo "$output" | grep -qF -- "$proj_a_win"; then
        echo "  Expected proj-a in Windows form in output"
        echo "  Output: $output"
        return 1
    fi
    if ! echo "$output" | grep -qF -- "$proj_b_win"; then
        echo "  Expected proj-b in Windows form in output"
        echo "  Output: $output"
        return 1
    fi
    # User-facing output should be in filesystem form, not history form.
    if echo "$output" | grep -qE '\\\\'; then
        echo "  Output should not contain double-backslash JSON-escape form"
        echo "  Output: $output"
        return 1
    fi
}

test_win_verify_broken() {
    create_mock_windows_project "$TEST_DIR/broken-proj"

    PATH_ENCODING="windows"
    local proj_win
    proj_win=$(get_absolute_path "$TEST_DIR/broken-proj") || return 1

    rm -rf "$TEST_DIR/broken-proj"

    local output
    output=$("$SCRIPT" --encoding windows --verify 2>&1) || return 1

    if ! echo "$output" | grep -qF -- "$proj_win"; then
        echo "  Expected broken path (Windows form) in verify output"
        echo "  Output: $output"
        return 1
    fi
    if echo "$output" | grep -qE '\\\\'; then
        echo "  Output should not contain double-backslash JSON-escape form"
        echo "  Output: $output"
        return 1
    fi
}

test_win_move_basic() {
    create_mock_windows_project "$TEST_DIR/source-proj"

    PATH_ENCODING="windows"
    local source_win dest_win source_encoded dest_encoded
    source_win=$(get_absolute_path "$TEST_DIR/source-proj") || return 1
    dest_win=$(get_absolute_path "$TEST_DIR/dest-proj") || return 1
    source_encoded=$(encode_path "$source_win")
    dest_encoded=$(encode_path "$dest_win")

    "$SCRIPT" --encoding windows "$source_win" "$dest_win" -f || return 1

    assert_not_exists "$TEST_DIR/source-proj"           "Source folder should be gone" || return 1
    assert_dir_exists "$TEST_DIR/dest-proj"             "Destination folder should exist" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$source_encoded" \
        "Old encoded session folder should be gone" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$dest_encoded" \
        "New encoded session folder should exist" || return 1

    local source_hist dest_hist
    source_hist=$(to_history_form "$source_win")
    dest_hist=$(to_history_form "$dest_win")
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$source_hist" \
        "History should not contain old path" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$dest_hist" \
        "History should contain new path" || return 1

    # Session JSONL's embedded path reference should be updated too.
    local jsonl="$MOCK_CLAUDE_DIR/projects/$dest_encoded/session1.jsonl"
    assert_contains "$jsonl" "$dest_hist" \
        "Session JSONL should contain new path" || return 1
    assert_not_contains "$jsonl" "$source_hist" \
        "Session JSONL should not contain old path" || return 1
}

test_win_fix_explicit() {
    create_mock_windows_project "$TEST_DIR/old-loc"

    PATH_ENCODING="windows"
    local old_win
    old_win=$(get_absolute_path "$TEST_DIR/old-loc") || return 1

    # Move project outside of clamp (history.jsonl will reference missing path).
    mkdir -p "$TEST_DIR/new-loc"
    cp -R "$TEST_DIR/old-loc/." "$TEST_DIR/new-loc/"
    rm -rf "$TEST_DIR/old-loc"

    local new_win old_encoded new_encoded
    new_win=$(get_absolute_path "$TEST_DIR/new-loc") || return 1
    old_encoded=$(encode_path "$old_win")
    new_encoded=$(encode_path "$new_win")

    "$SCRIPT" --encoding windows --fix --from "$old_win" --to "$new_win" -f || return 1

    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_encoded" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$new_encoded" || return 1

    local new_hist old_hist
    new_hist=$(to_history_form "$new_win")
    old_hist=$(to_history_form "$old_win")
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$new_hist" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$old_hist" || return 1

    local jsonl="$MOCK_CLAUDE_DIR/projects/$new_encoded/session1.jsonl"
    assert_contains "$jsonl" "$new_hist" \
        "Session JSONL should contain new path" || return 1
}

test_win_fix_auto_find_no_posix_leak() {
    create_mock_windows_project "$TEST_DIR/auto-proj"

    PATH_ENCODING="windows"
    local old_win
    old_win=$(get_absolute_path "$TEST_DIR/auto-proj") || return 1

    # Manual mv to a location find can discover (under $HOME = $TEST_DIR)
    mkdir -p "$TEST_DIR/new-home"
    mv "$TEST_DIR/auto-proj" "$TEST_DIR/new-home/auto-proj"

    local new_win
    new_win=$(get_absolute_path "$TEST_DIR/new-home/auto-proj") || return 1

    "$SCRIPT" --encoding windows --fix -f || return 1

    local new_hist
    new_hist=$(to_history_form "$new_win")
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$new_hist" \
        "History should contain new Windows-form path after auto-fix" || return 1

    # Regression check: no POSIX-mounted /c/... leak in history.jsonl.
    if grep -qE '"project":"/[a-z]/' "$MOCK_CLAUDE_DIR/history.jsonl"; then
        echo "  history.jsonl contains a POSIX-mounted-form path"
        echo "  Indicates cd && pwd POSIX-form leak regression"
        cat "$MOCK_CLAUDE_DIR/history.jsonl"
        return 1
    fi
}

test_win_move_with_spaces() {
    create_mock_windows_project "$TEST_DIR/my proj"

    PATH_ENCODING="windows"
    local source_win dest_win dest_encoded
    source_win=$(get_absolute_path "$TEST_DIR/my proj") || return 1
    dest_win=$(get_absolute_path "$TEST_DIR/new proj") || return 1
    dest_encoded=$(encode_path "$dest_win")

    "$SCRIPT" --encoding windows "$source_win" "$dest_win" -f || return 1

    assert_not_exists "$TEST_DIR/my proj"           "Source with space should be gone" || return 1
    assert_dir_exists "$TEST_DIR/new proj"          "Destination with space should exist" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$dest_encoded" \
        "New encoded session folder should exist" || return 1

    local dest_hist
    dest_hist=$(to_history_form "$dest_win")
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$dest_hist" \
        "History should contain new Windows-form path (with spaces)" || return 1
}

test_encoding_flag_validation() {
    if ! "$SCRIPT" --encoding posix --list > /dev/null 2>&1; then
        echo "  --encoding posix should be accepted"
        return 1
    fi
    if ! "$SCRIPT" --encoding windows --list > /dev/null 2>&1; then
        echo "  --encoding windows should be accepted"
        return 1
    fi
    assert_fails "Invalid --encoding value should be rejected" \
        "$SCRIPT" --encoding invalid --list || return 1
    assert_fails "--encoding with no argument should be rejected" \
        "$SCRIPT" --encoding || return 1
}

test_windows_native_drive_and_ascii_encoding() {
    PATH_ENCODING=windows
    assert_eq "$(encode_path /d)" 'D--' || return 1
    assert_eq "$(encode_path 'd:/projects/foo')" 'D--projects-foo' || return 1
    assert_eq "$(encode_path 'c:\Users\angel\Claude Projects\foo')"         'C--Users-angel-Claude-Projects-foo' || return 1
    assert_eq "$(encode_path 'c:/foo_bar.v2')" 'C--foo-bar-v2'
}

test_posix_rejects_windows_absolute_paths() {
    PATH_ENCODING=posix
    # Return 1 when the helper itself is unavailable.
    local status=0
    is_absolute_path 'C:/app' || status=$?
    assert_eq "$status" 1 || return 1
    status=0
    is_absolute_path 'C:\app' || status=$?
    assert_eq "$status" 1
}

test_win_custom_config_dir() {
    local default_dir="$MOCK_CLAUDE_DIR"
    export CLAUDE_CONFIG_DIR="$TEST_DIR/custom config"
    MOCK_CLAUDE_DIR="$CLAUDE_CONFIG_DIR"
    create_mock_windows_project "$TEST_DIR/src" || return 1
    PATH_ENCODING=windows
    local dest dest_encoded
    dest=$(get_absolute_path "$TEST_DIR/dst") || return 1
    dest_encoded=$(encode_path "$dest") || return 1
    "$SCRIPT" --encoding windows "$TEST_DIR/src" "$dest" -f || return 1
    assert_exists "$CLAUDE_CONFIG_DIR/projects/$dest_encoded/session1.jsonl" || return 1
    assert_contains "$CLAUDE_CONFIG_DIR/history.jsonl" "$(to_history_form "$dest")" || return 1
    assert_eq "$(ls -A "$default_dir/projects")" "" || return 1
    assert_eq "$(cat "$default_dir/history.jsonl")" ""
}

test_win_move_nested_history() {
    create_mock_windows_project "$TEST_DIR/src" || return 1
    create_mock_windows_project "$TEST_DIR/src/sub" || return 1
    PATH_ENCODING=windows
    local dest old_nested new_nested new_hist output
    dest=$(get_absolute_path "$TEST_DIR/dest") || return 1
    old_nested=$(encode_path "$(get_absolute_path "$TEST_DIR/src/sub")")
    new_nested=$(encode_path "$dest/sub")
    new_hist=$(to_history_form "$dest/sub")
    output=$("$SCRIPT" --encoding windows "$TEST_DIR/src" "$dest" --dry-run) || return 1
    assert_output_has "$output" 'Nested entries to update: 1' 'Preview must count the nested Windows entry' || return 1
    "$SCRIPT" --encoding windows "$TEST_DIR/src" "$dest" -f || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_nested" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new_hist\"" || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/projects/$new_nested/session1.jsonl" "\"cwd\":\"$new_hist\"" || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/projects/$new_nested/session1.jsonl"
}

test_win_fix_nested_history() {
    create_mock_windows_project "$TEST_DIR/src" || return 1
    create_mock_windows_project "$TEST_DIR/src/sub" || return 1
    mv "$TEST_DIR/src" "$TEST_DIR/dest" || return 1
    PATH_ENCODING=windows
    local old dest output
    old=$(to_history_form "$(get_absolute_path "$TEST_DIR/src")")
    dest=$(get_absolute_path "$TEST_DIR/dest")
    output=$("$SCRIPT" --encoding windows --fix --from "$(printf '%s\n' "$old" | sed 's/\\\\/\\/g')" --to "$dest" -f) || return 1
    assert_output_has "$output" 'Nested history entries to update: 1' 'Fix must count Windows nested entries' || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$(to_history_form "$dest/sub")" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$dest/sub")/session1.jsonl"
}

test_move_reads_piped_confirmation() {
    create_mock_project "$TEST_DIR/src"
    echo y | "$SCRIPT" "$TEST_DIR/src" "$TEST_DIR/dst" || return 1
    assert_dir_exists "$TEST_DIR/dst"
}

test_fix_auto_reads_piped_answers() {
    create_mock_project "$TEST_DIR/old/a-project"
    create_mock_project "$TEST_DIR/old/b-project"
    mkdir -p "$TEST_DIR/new"
    mv "$TEST_DIR/old/a-project" "$TEST_DIR/old/b-project" "$TEST_DIR/new/"
    local output
    output=$(printf 'n\ny\n' | "$SCRIPT" --fix) || return 1
    assert_output_has "$output" 'Fixed 1 of 2 broken reference(s).' 'Each candidate must consume one answer' || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/old/a-project" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/new/b-project"
}

# Produce a transcript with lookalikes, escaped quotes, and a memory path.
transcript_fixture() {
    local path="$1" prior="$2" encoded="$3" prior_encoded="$4"
    printf '{"cwd":"%s","file_path":"%s/file","spacedFile":"%s/src/file with spaces.txt","hyphen":"%s-other","long":"%slication","spaceSibling":"%s 2/x","dotSibling":"%s.bak/x","underscoreSibling":"%s_old/x","prefix":"/other%s","nonAsciiPrefix":"/mnt/café%s/x","tildePrefix":"/backup~%s/x","parenPrefix":"/Volumes/Backup (1)%s/x","memory":"/config/projects/%s/memory","encodedText":"%s","memorySibling":"/config/projects/%s-other/memory","quoted":"say \\"%s\\""}\n' \
        "$(json_esc "$path")" "$(json_esc "$path")" "$(json_esc "$path")" "$(json_esc "$prior")" "$(json_esc "$prior")" \
        "$(json_esc "$prior")" "$(json_esc "$prior")" "$(json_esc "$prior")" \
        "$(json_esc "$prior")" "$(json_esc "$prior")" "$(json_esc "$prior")" "$(json_esc "$prior")" \
        "$encoded" "$prior_encoded" "$prior_encoded" "$(json_esc "$path")"
}

# Optional arguments name the old project, the new project and the archive
# (relative to $TEST_DIR), so the same checks run on paths with spaces.
run_anchored_transcript_test() {
    local operation="$1"
    local old="$TEST_DIR/${2:-app}" new="$TEST_DIR/${3:-new & [v2]}" archive="$TEST_DIR/${4:-app.claudepack}"
    local old_encoded new_encoded old_session new_session output
    create_mock_project "$old"
    old_encoded=$(encode_path "$old")
    new_encoded=$(encode_path "$new")
    old_session="$MOCK_CLAUDE_DIR/projects/$old_encoded"
    new_session="$MOCK_CLAUDE_DIR/projects/$new_encoded"
    transcript_fixture "$old" "$old" "$old_encoded" "$old_encoded" > "$old_session/session1.jsonl"
    touch -t 200001010000 "$old_session/session1.jsonl"
    cp -p "$old_session/session1.jsonl" "$TEST_DIR/original.jsonl"
    printf '{"lookalike":"%s-other"}\n' "$old" > "$old_session/lookalike.jsonl"
    touch -t 200001010000 "$old_session/lookalike.jsonl"
    touch -t 200001020000 "$TEST_DIR/mtime-probe"

    local args
    case "$operation" in
        move) args=("$old" "$new") ;;
        fix)
            mv "$old" "$new" || return 1
            args=(--fix --from "$old" --to "$new")
            ;;
        unpack)
            "$SCRIPT" --pack "$old" "$archive" -f || return 1
            args=(--unpack "$archive" "$new")
            ;;
    esac
    output=$("$SCRIPT" "${args[@]}" --dry-run) || return 1
    cmp "$TEST_DIR/original.jsonl" "$old_session/session1.jsonl" || return 1
    "$SCRIPT" "${args[@]}" -f || return 1
    transcript_fixture "$new" "$old" "$new_encoded" "$old_encoded" > "$TEST_DIR/expected.jsonl"
    assert_valid_jsonl "$new_session/session1.jsonl" || return 1
    diff -u "$TEST_DIR/expected.jsonl" "$new_session/session1.jsonl" || return 1
    assert_output_has "$output" 'Session transcript paths will be updated' 'Dry run must mention transcript updates' || return 1
    if [[ "$operation" != unpack && "$new_session/lookalike.jsonl" -nt "$TEST_DIR/mtime-probe" ]]; then
        echo '  Assertion failed: a transcript without any matching path was edited'
        return 1
    fi
}

test_move_anchors_transcript_paths() { run_anchored_transcript_test move; }
test_fix_anchors_transcript_paths() { run_anchored_transcript_test fix; }
test_unpack_anchors_transcript_paths() { run_anchored_transcript_test unpack; }

test_move_rewrites_nested_transcripts() {
    local old="$TEST_DIR/app" new="$TEST_DIR/new" old_enc new_enc nested
    mkdir -p "$old/sub"
    old_enc=$(encode_path "$old/sub")
    new_enc=$(encode_path "$new/sub")
    # cwd-only nested folder, including its own encoded memory path.
    add_session "$old_enc" "$old/sub" nested.jsonl
    printf '{"memory":"/config/projects/%s/memory"}\n' "$old_enc" >> "$MOCK_CLAUDE_DIR/projects/$old_enc/nested.jsonl"
    "$SCRIPT" "$old" "$new" -f || return 1
    nested="$MOCK_CLAUDE_DIR/projects/$new_enc/nested.jsonl"
    assert_contains "$nested" "\"cwd\":\"$new/sub\"" || return 1
    assert_contains "$nested" "/projects/$new_enc/memory" || return 1
    assert_valid_jsonl "$nested" || return 1
    "$SCRIPT" "$new" "$TEST_DIR/final" -f || return 1
    nested="$MOCK_CLAUDE_DIR/projects/$(encode_path "$TEST_DIR/final/sub")/nested.jsonl"
    assert_contains "$nested" "\"cwd\":\"$TEST_DIR/final/sub\"" || return 1
    assert_valid_jsonl "$nested"
}

# Optional arguments name the old and new project (relative to $TEST_DIR).
run_transcript_rollback_test() {
    local operation="$1"
    local old="$TEST_DIR/${2:-src}" new="$TEST_DIR/${3:-dest}" old_encoded new_encoded before before_project failbin output
    mkdir -p "$old/sub"
    old_encoded=$(encode_path "$old")
    new_encoded=$(encode_path "$new")
    add_session "$old_encoded" "$old" root.jsonl
    add_session "$(encode_path "$old/sub")" "$old/sub" nested.jsonl
    add_session "$new_encoded" "$old" existing.jsonl
    index_project "$old"
    index_project "$old/sub"

    local args project
    if [[ "$operation" == move ]]; then
        args=("$old" "$new")
        project="$old"
    else
        mv "$old" "$new"
        args=(--fix --from "$old" --to "$new")
        project="$new"
    fi
    before=$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")
    before_project=$(snapshot_tree "$project")
    cp "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/index-before"
    failbin=$(make_failing_sed "$MOCK_CLAUDE_DIR/history.jsonl" \
        "\"cwd\":\"$new\"" "$MOCK_CLAUDE_DIR/projects/$new_encoded/root.jsonl")
    if output=$(PATH="$failbin:$PATH" "$SCRIPT" "${args[@]}" -f 2>&1); then
        echo '  Assertion failed: operation should fail after editing transcripts'
        return 1
    fi
    assert_output_has "$output" 'sed: transcript rewritten before forced index failure' \
        'Failure injection must observe the rewritten transcript' || return 1
    assert_output_has "$output" 'Rollback complete' 'Rollback must finish' || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR/projects")" \
        "Transcript bytes, names and modes must be restored" || return 1
    assert_same_snapshot "$before_project" "$(snapshot_tree "$project")" \
        "Project must be restored to its original state" || return 1
    cmp "$TEST_DIR/index-before" "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    if [[ "$operation" == move ]]; then
        assert_not_exists "$new"
    fi
}

test_move_rolls_back_transcript_edits() { run_transcript_rollback_test move; }
test_fix_rolls_back_transcript_edits() { run_transcript_rollback_test fix; }

test_fix_reports_partial_transcript_restore() {
    local old="$TEST_DIR/src" new="$TEST_DIR/dest" old_encoded new_encoded failbin output real_cp
    mkdir -p "$new"
    old_encoded=$(encode_path "$old")
    new_encoded=$(encode_path "$new")
    add_session "$old_encoded" "$old" good.jsonl
    add_session "$old_encoded" "$old" blocked.jsonl
    index_project "$old"

    failbin=$(make_failing_sed "$MOCK_CLAUDE_DIR/history.jsonl")
    real_cp=$(command -v cp)
    cat > "$failbin/cp" <<WRAPPER
#!/bin/sh
case "\${2:-}" in
    */originals/*/blocked.jsonl) exit 1 ;;
esac
exec "$real_cp" "\$@"
WRAPPER
    chmod +x "$failbin/cp"

    if output=$(TMPDIR="$TEST_DIR" PATH="$failbin:$PATH" "$SCRIPT" --fix --from "$old" --to "$new" -f 2>&1); then
        echo '  Assertion failed: index update should fail'
        return 1
    fi
    assert_output_has "$output" 'Rollback: could not restore session transcript' \
        'Failed transcript restore must be reported' || return 1
    assert_output_has "$output" 'Rollback incomplete (1 error(s))' \
        'Failed transcript restore must be counted' || return 1
    assert_contains "$MOCK_CLAUDE_DIR/projects/$old_encoded/good.jsonl" "\"cwd\":\"$old\"" || return 1
    local backup_dir result=0
    backup_dir=$(printf '%s\n' "$output" | sed -n 's/^.*Kept transcript backups at: //p')
    assert_dir_exists "$backup_dir" || return 1
    assert_contains "$backup_dir/originals/$new_encoded/blocked.jsonl" "\"cwd\":\"$old\"" || result=1
    rm -rf "$backup_dir"
    return "$result"
}

test_win_here_with_backslash_argument() {
    create_mock_windows_project "$TEST_DIR/old/app" || return 1
    mkdir -p "$TEST_DIR/current"
    cd "$TEST_DIR/current" || return 1
    PATH_ENCODING=windows
    local source_native
    source_native=$(to_history_form "$(get_absolute_path "$TEST_DIR/old/app")" | sed 's/\\\\/\\/g')
    "$SCRIPT" --encoding windows --here "$source_native" -f || return 1
    assert_dir_exists "$TEST_DIR/current/app"
}

test_win_info_remove_and_prune() {
    create_mock_windows_project "$TEST_DIR/src" || return 1
    local output
    output=$("$SCRIPT" --encoding windows --info "$TEST_DIR/src") || return 1
    assert_output_has "$output" "History entries: 1" 'Info must count the Windows history entry' || return 1

    mkdir -p "$MOCK_CLAUDE_DIR/projects/orphan"
    "$SCRIPT" --encoding windows --prune -f || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/orphan" || return 1

    PATH_ENCODING=windows
    local encoded
    encoded=$(encode_path "$(get_absolute_path "$TEST_DIR/src")")
    assert_exists "$MOCK_CLAUDE_DIR/projects/$encoded/session1.jsonl" || return 1
    "$SCRIPT" --encoding windows --remove "$TEST_DIR/src" -f || return 1
    assert_not_exists "$TEST_DIR/src" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$encoded" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/history.jsonl")" ""
}

test_win_pack_unpack_transcript_forms() {
    create_mock_windows_project "$TEST_DIR/src" || return 1
    PATH_ENCODING=windows
    local old new old_enc new_enc transcript
    old=$(get_absolute_path "$TEST_DIR/src")
    new=$(get_absolute_path "$TEST_DIR/dst")
    old_enc=$(encode_path "$old")
    new_enc=$(encode_path "$new")
    transcript="$MOCK_CLAUDE_DIR/projects/$old_enc/session1.jsonl"
    local native_path native_sibling native_memory forward_path
    native_path=$(to_history_form "$old/child")
    native_sibling=$(to_history_form "$old-other/child")
    native_memory=$(to_history_form "C:/claude/projects/$old_enc/memory")
    forward_path=$(json_esc "$old/child")
    printf '{"native":"%s","forward":"%s","sibling":"%s","memory":"%s"}\n' \
        "$native_path" "$forward_path" "$native_sibling" "$native_memory" >> "$transcript"

    "$SCRIPT" --encoding windows --pack "$old" "$TEST_DIR/test.claudepack" -f || return 1
    : > "$MOCK_CLAUDE_DIR/history.jsonl"
    "$SCRIPT" --encoding windows --unpack "$TEST_DIR/test.claudepack" "$new" -f || return 1

    transcript="$MOCK_CLAUDE_DIR/projects/$new_enc/session1.jsonl"
    assert_contains "$transcript" "\"native\":\"$(to_history_form "$new/child")\"" || return 1
    assert_contains "$transcript" "\"forward\":\"$(json_esc "$new/child")\"" || return 1
    assert_contains "$transcript" "\"sibling\":\"$native_sibling\"" || return 1
    assert_contains "$transcript" "\"memory\":\"$(to_history_form "C:/claude/projects/$new_enc/memory")\"" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$(to_history_form "$new")\"" || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    assert_valid_jsonl "$transcript"
}

test_move_rewrites_overlapping_memory_paths_once() {
    local old="$TEST_DIR/app" new="$TEST_DIR/app-sub" root_enc child_enc new_child_enc
    mkdir -p "$old/sub"
    root_enc=$(encode_path "$old")
    child_enc=$(encode_path "$old/sub")
    new_child_enc=$(encode_path "$new/sub")
    add_session "$root_enc" "$old" root.jsonl
    add_session "$child_enc" "$old/sub" child.jsonl
    printf '{"root":"/config/projects/%s/memory","child":"/config/projects/%s/memory"}\n' \
        "$root_enc" "$child_enc" >> "$MOCK_CLAUDE_DIR/projects/$root_enc/root.jsonl"

    "$SCRIPT" "$old" "$new" -f || return 1
    local transcript="$MOCK_CLAUDE_DIR/projects/$child_enc/root.jsonl"
    assert_contains "$transcript" "\"root\":\"/config/projects/$child_enc/memory\"" || return 1
    assert_contains "$transcript" "\"child\":\"/config/projects/$new_child_enc/memory\"" || return 1
    assert_valid_jsonl "$transcript"
}

# ============================================================================
# ISSUE #11: SPACES, UNDERSCORES AND DOTS IN PATHS
# ============================================================================

# Fixture paths from Issue #11 and its comments: spaces in parents and
# basenames, consecutive spaces, underscores, dots and .claude/worktrees.
issue11_paths() {
    I11_DEMO="$TEST_DIR/Documents/My Project/demo"
    I11_WORKTREE="$I11_DEMO/.claude/worktrees/my feature"
    I11_APP="$TEST_DIR/My  Projects/My_App.v1/sub dir"
}

# Record one call of a stubbed command: its name, argument count and every
# argument in brackets, so empty and trailing arguments stay visible.
hint_call() {
    local name="$1" arg
    shift
    printf 'call %s argc=%s\n' "$name" "$#"
    for arg in "$@"; do
        printf '  [%s]\n' "$arg"
    done
}

# Run a printed shell command line against stubs and print every call it
# makes (hint_call format), then "status=<exit status>". Only cd, clamp,
# mkdir and claude are stubbed and PATH is emptied, so any other command is
# not found. Placeholders are replaced only at the fixed positions clamp
# prints them (a leading "--from <old-path>", a trailing "<new-path>" or
# "<destination>"), never inside quoted text. Returns 1, without running
# anything, for a line that does not start with a stubbed command.
hint_args() {
    local cmd="$1"
    cmd="${cmd#"${cmd%%[! ]*}"}"
    cmd="${cmd/#clamp --fix --from <old-path> /clamp --fix --from PLACEHOLDER }"
    cmd="${cmd/% --to <new-path>/ --to PLACEHOLDER}"
    cmd="${cmd/% <destination>/ PLACEHOLDER}"
    case "$cmd" in
        'cd '*|'clamp '*|'mkdir '*) ;;
        *)
            printf 'unexpected command line: %s\n' "$cmd"
            return 1
            ;;
    esac
    (
        cd() { hint_call cd "$@"; }
        clamp() { hint_call clamp "$@"; }
        mkdir() { hint_call mkdir "$@"; }
        claude() { hint_call claude "$@"; }
        PATH=/nonexistent
        status=0
        eval "$cmd" || status=$?
        printf 'status=%s\n' "$status"
    )
}

# Assert that printed command line $1 makes exactly the calls described by
# the remaining arguments, one "name arg..." word list per call, joined
# with ";;" (e.g. cd /x ";;" claude --continue), and exits 0.
assert_hint() {
    local line="$1" msg="$2" actual expected="" call=()
    shift 2
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == ";;" ]]; then
            expected="$expected$(hint_call "${call[@]}")"$'\n'
            call=()
        else
            call+=("$1")
        fi
        shift
    done
    if [[ ${#call[@]} -gt 0 ]]; then
        expected="$expected$(hint_call "${call[@]}")"$'\n'
    fi
    expected="${expected}status=0"
    if ! actual=$(hint_args "$line"); then
        echo "  Assertion failed: $msg"
        printf '    %s\n' "$actual"
        return 1
    fi
    if [[ "$actual" != "$expected" ]]; then
        echo "  Assertion failed: $msg"
        echo "    Command line: $line"
        diff <(printf '%s\n' "$expected") <(printf '%s\n' "$actual") | sed 's/^/    /'
        return 1
    fi
}

# Assert that output $1 has a line equal to $2 once colors and leading
# spaces are removed. $2 must be a single line.
assert_output_line() {
    local output="$1"
    local line="$2"
    local msg="$3"
    if [[ "$line" == *$'\n'* ]]; then
        echo "  Assertion failed: $msg"
        echo "    Expected line contains a newline: $line"
        return 1
    fi
    if ! grep -qFx -- "$line" <<< "$(printf '%s\n' "$output" | sed -e "s/$(printf '\033')\\[[0-9;]*m//g" -e 's/^ *//')"; then
        echo "  Assertion failed: $msg"
        echo "    Missing line: $line"
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    fi
}

# Print the line that follows the first line containing $2 in output $1.
line_after() {
    printf '%s\n' "$1" | grep -F -A1 -- "$2" | sed -n 2p
}

# Print the rest of the first output line containing $2, after the first
# occurrence of $2.
text_after() {
    local line
    line=$(printf '%s\n' "$1" | grep -F -- "$2" | head -1)
    printf '%s\n' "${line#*"$2"}"
}

# Bug: printed command lines left paths with spaces and shell characters
# unquoted, so pasting "cd <dest> && claude --continue" failed.
test_printed_commands_quote_paths() {
    local base="$TEST_DIR/My  Projects/it's \$HOME_dir.v1"
    local src="$base/demo app" dest="$base/moved app" archive="$base/my pack.claudepack" output
    create_mock_project "$src"

    output=$("$SCRIPT" "$src" "$dest" -f) || return 1
    assert_hint "$(line_after "$output" 'Resume your session with:')" \
        'Move must print a cd command that reaches the destination and resumes' \
        cd "$dest" ';;' claude --continue || return 1

    mv "$dest" "$src"
    output=$("$SCRIPT" --fix --from "$dest" --to "$src" -f) || return 1
    assert_hint "$(line_after "$output" 'Resume your session with:')" \
        'Fix must print a cd command that reaches the project and resumes' \
        cd "$src" ';;' claude --continue || return 1

    output=$("$SCRIPT" --pack "$src" "$archive" -f) || return 1
    assert_hint "$(line_after "$output" 'To unpack on another machine:')" \
        'Pack must print an unpack command with the archive as one argument' \
        clamp --unpack "$archive" PLACEHOLDER || return 1

    output=$("$SCRIPT" --unpack "$archive" "$base/restored app" -f) || return 1
    assert_hint "$(line_after "$output" 'Resume your session with:')" \
        'Unpack must print a cd command that reaches the restored project and resumes' \
        cd "$base/restored app" ';;' claude --continue || return 1

    if output=$("$SCRIPT" "$src" "$base/missing dir/x" -f 2>&1); then
        echo '  Assertion failed: move into a missing parent should fail'
        return 1
    fi
    assert_hint "$(text_after "$output" 'Create it first with: ')" \
        'The mkdir hint must create the missing parent' \
        mkdir -p "$base/missing dir" || return 1

    mkdir -p "$base/new home/lonely app"
    if output=$("$SCRIPT" --fix "$base/new home/lonely app" 2>&1); then
        echo '  Assertion failed: --fix without a candidate should fail'
        return 1
    fi
    assert_hint "$(text_after "$output" 'Try: ')" \
        'The --fix hint must name the new path as one argument' \
        clamp --fix --from PLACEHOLDER --to "$base/new home/lonely app" || return 1

    index_project "$base/gone app"
    output=$("$SCRIPT" --fix --dry-run) || return 1
    assert_hint "$(line_after "$output" 'No matching directory found. Use:')" \
        'The automatic --fix hint must name the broken path as one argument' \
        clamp --fix --from "$base/gone app" --to PLACEHOLDER
}

# Bug: automatic --fix passed the project name to find -name as a glob, so
# "My App [v1]" was never found and a decoy "My App v" matched instead.
test_fix_auto_escapes_glob_in_name() {
    local old="$TEST_DIR/old place/My App [v1]" new="$TEST_DIR/new place/My App [v1]"
    create_mock_project "$old"
    mkdir -p "$TEST_DIR/new place/My App v"
    mv "$old" "$TEST_DIR/new place/"
    local output
    output=$("$SCRIPT" --fix -f) || return 1
    assert_output_has "$output" "Possible match: $new" 'The bracketed name must be matched literally' || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new\"" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "My App v\"" 'The decoy must not be chosen' || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new")"
}

# Bug: --list, --verify and log lines used echo -e, which turned "\n" and
# "\t" inside a path into a newline and a tab.
test_paths_printed_verbatim() {
    local gone="$TEST_DIR/gone\\new\\table dir" output
    index_project "$gone"
    output=$("$SCRIPT" --list) || return 1
    assert_output_line "$output" "● $gone (missing)" '--list must print the path verbatim' || return 1
    output=$("$SCRIPT" --verify) || return 1
    assert_output_line "$output" "✗ $gone" '--verify must print the path verbatim' || return 1
    if [[ "$MSYS_HOST" == true ]]; then
        return 0
    fi
    mkdir -p "$TEST_DIR/here"
    output=$("$SCRIPT" --fix --from "$gone" --to "$TEST_DIR/here" --dry-run) || return 1
    assert_output_line "$output" "[INFO] Fixing: $gone → $TEST_DIR/here" 'Log lines must print the path verbatim'
}

# Bug: --list, --info, previews, hints and candidate lists printed paths with
# plain echo, so under "bash -O xpg_echo" a "\n", "\t" or "\c" in a path was
# expanded (or cut the line short).
test_paths_verbatim_under_xpg_echo() {
    if [[ "$MSYS_HOST" == true ]]; then
        log_skip "Windows file names cannot hold backslashes"
        return 77
    fi
    local dir="$TEST_DIR/odd\\new\\table\\cend dir" dest="$TEST_DIR/to\\new\\cend dir"
    local gone="$TEST_DIR/gone\\new\\cend" stale="$TEST_DIR/old\\cplace/odd\\new\\table\\cend dir"
    local shell_opts output
    mkdir -p "$dir"
    add_session "$(encode_path "$dir")" "$dir" s.jsonl
    index_project "$dir"
    index_project "$gone"
    index_project "$stale"
    for shell_opts in '+O xpg_echo' '-O xpg_echo'; do
        # shellcheck disable=SC2086 # the options are two words on purpose
        output=$(bash $shell_opts "$SCRIPT" --info "$dir") || return 1
        assert_output_line "$output" "Path: $dir" "--info must print the path verbatim ($shell_opts)" || return 1

        # shellcheck disable=SC2086
        output=$(bash $shell_opts "$SCRIPT" "$dir" "$dest" --dry-run) || return 1
        assert_output_line "$output" "From: $dir" "The move preview must print the source verbatim ($shell_opts)" || return 1
        assert_output_line "$output" "To:   $dest" "The move preview must print the destination verbatim ($shell_opts)" || return 1

        # shellcheck disable=SC2086
        if output=$(bash $shell_opts "$SCRIPT" "$dir" "$TEST_DIR/no\\tparent/x" 2>&1); then
            echo "  Assertion failed: move into a missing parent should fail ($shell_opts)"
            return 1
        fi
        assert_hint "$(text_after "$output" 'Create it first with: ')" \
            "The mkdir hint must keep the path verbatim ($shell_opts)" \
            mkdir -p "$TEST_DIR/no\\tparent" || return 1

        # shellcheck disable=SC2086
        output=$(bash $shell_opts "$SCRIPT" --fix --dry-run) || return 1
        assert_hint "$(line_after "$output" 'No matching directory found. Use:')" \
            "The candidate hint must keep the broken path verbatim ($shell_opts)" \
            clamp --fix --from "$gone" --to PLACEHOLDER || return 1
        assert_output_line "$output" "Possible match: $dir" "The candidate list must print the match verbatim ($shell_opts)" || return 1
        assert_output_line "$output" "Would fix: $stale → $dir" "The fix preview must print both paths verbatim ($shell_opts)" || return 1
    done

    output=$(bash -O xpg_echo "$SCRIPT" "$dir" "$dest" -f) || return 1
    assert_hint "$(line_after "$output" 'Resume your session with:')" \
        'The resume hint must keep the path verbatim under xpg_echo' \
        cd "$dest" ';;' claude --continue
}

# Bug: a relative --from that starts with "-" reached dirname and basename
# as an option, resolved to the working directory, and --fix rewrote every
# history entry under it, including unrelated siblings.
test_fix_from_dash_leading_relative_missing() {
    local old="$TEST_DIR/-proj space" dest="$TEST_DIR/dest" other="$TEST_DIR/another"
    local history="$MOCK_CLAUDE_DIR/history.jsonl" before output expected
    mkdir -p "$dest" "$other"
    create_mock_history_folder "$(encode_path "$old")" "$old"
    create_mock_history_folder "$(encode_path "$other")" "$other"
    before=$(cat "$history")
    cd "$TEST_DIR" || return 1

    if ! output=$("$SCRIPT" --fix --from '-proj space' --to dest --dry-run 2>&1); then
        echo '  Assertion failed: the dry run should succeed'
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    fi
    assert_output_line "$output" "[INFO] Fixing: $old → $dest" \
        'The dry run must resolve the relative source under the working directory' || return 1
    assert_output_line "$output" 'History entries to update: 1' 'The dry run must plan exactly one entry' || return 1
    if grep -qE 'dirname|basename|option' <<< "$output"; then
        echo '  Assertion failed: path utilities must not see the name as an option'
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    fi
    assert_same_snapshot "$before" "$(cat "$history")" 'The dry run must not write' || return 1

    "$SCRIPT" --fix --from '-proj space' --to dest -f >/dev/null 2>&1 || return 1
    expected=$(printf '%s\n%s' \
        "{\"project\":\"$dest\",\"session\":\"session1\"}" \
        "{\"project\":\"$other\",\"session\":\"session1\"}")
    assert_same_snapshot "$expected" "$(cat "$history")" 'Only the named entry may change' || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$old")" 'The old session folder should be gone' || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$dest")" 'The session folder should follow the project' || return 1
    assert_contains "$MOCK_CLAUDE_DIR/projects/$(encode_path "$other")/session1.jsonl" "\"cwd\":\"$other\"" \
        'The unrelated sibling session must stay unchanged'
}

# Bug: a relative --to that starts with "-" reached cd as an option and
# resolved to an empty path.
test_fix_to_dash_leading_relative() {
    local old="$TEST_DIR/old app" new="$TEST_DIR/-new app" output
    create_mock_project "$old"
    mv "$old" "$new"
    cd "$TEST_DIR" || return 1
    output=$("$SCRIPT" --fix --from "$old" --to '-new app' -f 2>&1) || {
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    }
    assert_same_snapshot "{\"project\":\"$new\",\"session\":\"session1\"}" "$(cat "$MOCK_CLAUDE_DIR/history.jsonl")" \
        'History must point to the resolved new path' || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new")" 'The session folder should follow the project' || return 1
    assert_hint "$(line_after "$output" 'Resume your session with:')" \
        'The resume hint must reach the new path' \
        cd "$new" ';;' claude --continue
}

# Relative paths that start with "-" resolve like any other relative path,
# an empty path is refused, and printed commands can create and enter them.
test_dash_leading_relative_paths() {
    local name quoted
    mkdir -p "$TEST_DIR/-exists dir"
    touch "$TEST_DIR/-file"
    cd "$TEST_DIR" || return 1
    assert_eq "$(get_absolute_path '-exists dir')" "$TEST_DIR/-exists dir" || return 1
    assert_eq "$(get_absolute_path '-file')" "$TEST_DIR/-file" || return 1
    assert_eq "$(get_absolute_path '-missing/child')" "$TEST_DIR/-missing/child" || return 1
    assert_eq "$(get_absolute_path '-')" "$TEST_DIR/-" || return 1
    assert_eq "$(get_absolute_path '-n')" "$TEST_DIR/-n" || return 1
    assert_fails 'An empty path must not resolve' get_absolute_path '' || return 1
    for name in '-proj space' '-' '-n' '-e x'; do
        quoted=$(clamp_helper shell_quote_path "$name") || return 1
        (cd "$TEST_DIR" && eval "mkdir -p $quoted") || {
            echo "  Assertion failed: mkdir -p $quoted should succeed"
            return 1
        }
        assert_dir_exists "$TEST_DIR/$name" || return 1
        assert_eq "$(cd "$TEST_DIR" && eval "cd $quoted" && pwd)" "$TEST_DIR/$name" \
            "cd $quoted must enter the directory" || return 1
    done
    assert_eq "$(clamp_helper shell_quote_path '/abs/-x')" '/abs/-x' 'Absolute paths are printed unchanged'
}

# Bug: encode_path used echo, which reads "-n", "-e" and "-E" as options, so
# /n and /e encoded to an empty name.
test_encode_path_option_like_names() {
    local path
    for path in /n /e /E /ne /neE; do
        assert_eq "$(clamp_helper encode_path "$path")" "-${path#/}" "clamp must encode $path literally" || return 1
        assert_eq "$(encode_path "$path")" "-${path#/}" "The test mirror must encode $path literally" || return 1
    done
    assert_fails 'An empty path must not encode' clamp_helper encode_path ''
}

# Bug: --prune encoded the indexed paths /n and /e to an empty name, took
# their session folders for orphans and deleted them.
test_prune_keeps_option_like_encoded_sessions() {
    local n output projects="$MOCK_CLAUDE_DIR/projects"
    for n in n e ne; do
        create_mock_history_folder "-$n" "/$n"
    done
    mkdir -p "$projects/-orphan-folder"
    echo '{"type":"session"}' > "$projects/-orphan-folder/s.jsonl"

    output=$("$SCRIPT" --list) || return 1
    for n in n e ne; do
        if grep -qF -- "(orphaned session: -$n)" <<< "$output"; then
            echo "  Assertion failed: --list must not call -$n orphaned"
            return 1
        fi
    done

    output=$("$SCRIPT" --prune --dry-run) || return 1
    assert_output_has "$output" "$projects/-orphan-folder/" 'The real orphan should be listed' || return 1
    for n in n e ne; do
        if grep -qF -- "$projects/-$n/" <<< "$output"; then
            echo "  Assertion failed: --prune --dry-run must not list indexed -$n"
            printf '%s\n' "$output" | sed 's/^/    /'
            return 1
        fi
    done

    "$SCRIPT" --prune -f >/dev/null || return 1
    for n in n e ne; do
        assert_exists "$projects/-$n/session1.jsonl" "--prune -f must keep the indexed -$n session" || return 1
    done
    assert_not_exists "$projects/-orphan-folder" 'The real orphan should be pruned'
}

# The assertion helpers above have exact contracts: one expected line, text
# after the first delimiter, and command lines that must run to the end.
test_assertion_helper_contracts() {
    if assert_output_line 'wrong' $'wrong\nright' 'multi-line' >/dev/null; then
        echo '  Assertion failed: assert_output_line must reject a multi-line expectation'
        return 1
    fi
    assert_output_line $'  first\n\033[0;32mright\033[0m' 'right' 'Colors and indentation are stripped' >/dev/null || return 1
    assert_eq "$(text_after "Try: cd 'Try: me'" 'Try: ')" "cd 'Try: me'" \
        'text_after must strip through the first delimiter only' || return 1
    if hint_args 'pushd /x' >/dev/null; then
        echo '  Assertion failed: hint_args must refuse an unstubbed command'
        return 1
    fi
    if assert_hint "cd '/a b' && false" 'stopped' cd '/a b' ';;' claude --continue >/dev/null; then
        echo '  Assertion failed: a command line that stops early must fail'
        return 1
    fi
    if assert_hint "cd '/a b' '' && claude --continue" 'extra' cd '/a b' ';;' claude --continue >/dev/null; then
        echo '  Assertion failed: an extra empty argument must fail'
        return 1
    fi
    assert_hint "  cd '/a b <destination>' && claude --continue" 'Quoted placeholders stay literal' \
        cd '/a b <destination>' ';;' claude --continue
}

test_encode_path_issue11_examples() {
    local encoding
    for encoding in posix windows; do
        PATH_ENCODING=$encoding
        assert_eq "$(clamp_helper encode_path '/Users/me/Documents/My Project/demo')" \
            '-Users-me-Documents-My-Project-demo' || return 1
        assert_eq "$(clamp_helper encode_path '/work/My  Projects/My_App.v1/sub dir/.claude/worktrees/my feature')" \
            '-work-My--Projects-My-App-v1-sub-dir--claude-worktrees-my-feature' || return 1
    done
    assert_eq "$(clamp_helper encode_path 'C:\Users\My Name\My Project')" 'C--Users-My-Name-My-Project' || return 1
    assert_eq "$(clamp_helper encode_path 'C:\Users\My  Name\My_App.v1\sub dir')" 'C--Users-My--Name-My-App-v1-sub-dir'
}

# Healthy projects with spaces, underscores and dots are listed as healthy,
# pass --verify and survive --prune; a real orphan is reported and pruned.
test_spaces_list_verify_prune() {
    issue11_paths
    create_mock_project "$I11_DEMO"
    create_mock_project "$I11_WORKTREE"
    create_mock_project "$I11_APP"
    local orphan p output
    orphan=$(encode_path "$TEST_DIR/Gone Project/x_y.z")
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$orphan"
    echo '{}' > "$MOCK_CLAUDE_DIR/projects/$orphan/s.jsonl"

    output=$("$SCRIPT" --list) || return 1
    assert_output_has "$output" "Total: 4 projects (3 healthy, 1 broken)" 'Only the orphan may be broken' || return 1
    for p in "$I11_DEMO" "$I11_WORKTREE" "$I11_APP"; do
        assert_output_line "$output" "● $p" "Healthy project must be listed without (missing): $p" || return 1
        if grep -qF -- "orphaned session: $(encode_path "$p")" <<< "$output"; then
            echo "  Assertion failed: healthy session folder listed as orphaned: $p"
            return 1
        fi
    done
    assert_output_has "$output" "(orphaned session: $orphan)" 'The real orphan must be listed' || return 1

    "$SCRIPT" --list --json > "$TEST_DIR/list.json" || return 1
    assert_valid_json "$TEST_DIR/list.json" || return 1
    for p in "$I11_DEMO" "$I11_WORKTREE" "$I11_APP"; do
        assert_contains "$TEST_DIR/list.json" "{\"path\":\"$(json_esc "$p")\",\"exists\":true,\"sessions\":1," || return 1
    done

    output=$("$SCRIPT" --verify) || return 1
    assert_output_has "$output" 'All history references are valid' 'Space paths are valid references' || return 1
    assert_output_has "$output" 'Found 1 orphaned session folder(s)' 'Only the real orphan is orphaned' || return 1
    assert_output_has "$output" 'All projects have matching session folders' 'Space paths have session folders' || return 1
    assert_output_has "$output" 'Found 1 issue(s).' 'Exactly one issue' || return 1

    output=$("$SCRIPT" --prune --dry-run) || return 1
    assert_output_has "$output" 'Found 1 orphaned session folder(s)' 'Prune dry run must find only the orphan' || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$orphan" || return 1
    "$SCRIPT" --prune -f > /dev/null || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$orphan" 'The orphan must be pruned' || return 1
    for p in "$I11_DEMO" "$I11_WORKTREE" "$I11_APP"; do
        assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$p")/session1.jsonl" "Prune must keep: $p" || return 1
    done
    output=$("$SCRIPT" --verify) || return 1
    assert_output_has "$output" 'All checks passed! No issues found.' 'Healthy space paths give 0 issues' || return 1

    mv "$I11_DEMO" "$TEST_DIR/Documents/My Project/demo moved"
    output=$("$SCRIPT" --verify) || return 1
    assert_output_has "$output" 'Found 2 broken history reference(s)' 'The moved project and its worktree are broken' || return 1
    assert_output_line "$output" "✗ $I11_DEMO" 'The broken path is printed exactly' || return 1
    assert_output_line "$output" "✗ $I11_WORKTREE" 'The broken worktree path is printed exactly' || return 1
    output=$("$SCRIPT" --list) || return 1
    assert_output_line "$output" "● $I11_DEMO (missing)" '--list must mark the moved project missing' || return 1
    assert_output_line "$output" "● $I11_APP" '--list must keep the other project healthy'
}

# Move with --parents takes the .claude/worktrees history along, rewrites
# transcripts and keeps look-alike paths; --dry-run changes nothing.
test_spaces_move_nested_worktree() {
    issue11_paths
    create_mock_project "$I11_DEMO"
    create_mock_project "$I11_WORKTREE"
    local new="$TEST_DIR/Moved  Here/My_App.v2/demo"
    local new_wt="$new/.claude/worktrees/my feature"
    local old_enc wt_enc new_enc new_wt_enc before output
    old_enc=$(encode_path "$I11_DEMO")
    wt_enc=$(encode_path "$I11_WORKTREE")
    new_enc=$(encode_path "$new")
    new_wt_enc=$(encode_path "$new_wt")
    printf '{"cwd":"%s","file_path":"%s/src/file with spaces.txt","sibling":"%s 2/x","memory":"/c/projects/%s/memory/notes.md"}\n' \
        "$(json_esc "$I11_WORKTREE")" "$(json_esc "$I11_WORKTREE")" "$(json_esc "$I11_DEMO")" "$wt_enc" \
        > "$MOCK_CLAUDE_DIR/projects/$wt_enc/session1.jsonl"

    before=$(snapshot_tree "$TEST_DIR")
    output=$("$SCRIPT" "$I11_DEMO" "$new" -p --dry-run) || return 1
    assert_output_has "$output" "$wt_enc/" 'Dry run must list the worktree history' || return 1
    assert_output_has "$output" 'Nested entries to update: 1 reference(s)' 'Dry run must count the worktree entry' || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" 'Dry run must not change anything' || return 1

    "$SCRIPT" "$I11_DEMO" "$new" -p -f > /dev/null || return 1
    assert_not_exists "$I11_DEMO" || return 1
    assert_exists "$new/README.md" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_enc" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$wt_enc" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_enc/session1.jsonl" || return 1
    local transcript="$MOCK_CLAUDE_DIR/projects/$new_wt_enc/session1.jsonl"
    assert_eq "$(cat "$transcript")" \
        "$(printf '{"cwd":"%s","file_path":"%s/src/file with spaces.txt","sibling":"%s 2/x","memory":"/c/projects/%s/memory/notes.md"}' \
            "$(json_esc "$new_wt")" "$(json_esc "$new_wt")" "$(json_esc "$I11_DEMO")" "$new_wt_enc")" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new\"" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new_wt\"" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "$I11_DEMO" || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    output=$("$SCRIPT" --verify) || return 1
    assert_output_has "$output" 'All checks passed! No issues found.' 'The moved projects must be healthy'
}

# --here into a directory with spaces, and a merge into an existing
# history folder of a space path.
test_spaces_move_here_and_merge() {
    local old="$TEST_DIR/Old  Place/My App.v1" target="$TEST_DIR/Target Dir_x.y"
    create_mock_project "$old"
    mkdir -p "$target"
    local new="$target/My App.v1" new_enc
    new_enc=$(encode_path "$new")
    add_session "$new_enc" "$new" opened-here.jsonl
    (cd "$target" && "$SCRIPT" --here "$old" -f > /dev/null) || return 1
    assert_dir_exists "$new" || return 1
    assert_not_exists "$old" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_enc/session1.jsonl" 'Old session must be merged' || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_enc/opened-here.jsonl" 'Existing session must stay' || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$old")" 'Emptied folder must be removed' || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new\""
}

# --fix with a new path (old path auto-detected) and full auto-detect, with
# --dry-run first, for projects with spaces, underscores and dots.
test_spaces_fix_detect_and_auto() {
    issue11_paths
    create_mock_project "$I11_DEMO"
    create_mock_project "$I11_APP"
    local new_demo="$TEST_DIR/Projects/My Work/demo" new_app="$TEST_DIR/New  Stuff/sub dir" output
    mkdir -p "$TEST_DIR/Projects/My Work" "$TEST_DIR/New  Stuff"
    mv "$I11_DEMO" "$new_demo"
    "$SCRIPT" --fix "$new_demo" -f > /dev/null || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new_demo\"" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new_demo")/session1.jsonl" || return 1

    mv "$I11_APP" "$new_app"
    cp "$MOCK_CLAUDE_DIR/history.jsonl" "$TEST_DIR/index-before"
    output=$("$SCRIPT" --fix --dry-run) || return 1
    assert_output_has "$output" "Would fix: $I11_APP → $new_app" 'Dry run must find the moved project' || return 1
    cmp "$TEST_DIR/index-before" "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$I11_APP")" || return 1
    output=$("$SCRIPT" --fix -f) || return 1
    assert_output_has "$output" 'Fixed 1 of 1 broken reference(s).' 'Auto fix must repair the project' || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new_app\"" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new_app")/session1.jsonl" || return 1
    output=$("$SCRIPT" --verify) || return 1
    assert_output_has "$output" 'All checks passed! No issues found.' 'Fixed projects must be healthy'
}

test_spaces_info_and_remove() {
    issue11_paths
    create_mock_project "$I11_DEMO"
    create_mock_project "$I11_DEMO 2"
    local output
    output=$("$SCRIPT" --info "$I11_DEMO") || return 1
    assert_output_line "$output" "Path: $I11_DEMO" 'Info must show the path' || return 1
    assert_output_has "$output" "Encoded: $(encode_path "$I11_DEMO")" 'Info must show the encoded name' || return 1
    assert_output_has "$output" 'Sessions: 1 JSONL file(s)' 'Info must find the session folder' || return 1
    assert_output_has "$output" 'History entries: 1' 'Info must count the history entry' || return 1

    "$SCRIPT" --remove "$I11_DEMO" -f > /dev/null || return 1
    assert_not_exists "$I11_DEMO" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$I11_DEMO")" || return 1
    assert_not_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$I11_DEMO\"" || return 1
    assert_dir_exists "$I11_DEMO 2" 'The look-alike project must stay' || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$I11_DEMO 2")/session1.jsonl" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$I11_DEMO 2\""
}

# Project and archive paths with spaces; the manifest keeps the original
# path and the unpacked history and transcripts use the new one.
test_spaces_pack_unpack() {
    issue11_paths
    create_mock_project "$I11_DEMO"
    local archive_dir="$TEST_DIR/My  Archives_v1.0" new="$TEST_DIR/Restored Here/demo copy.v2" output
    mkdir -p "$archive_dir"
    "$SCRIPT" --pack "$I11_DEMO" "$archive_dir/demo pack" -f > /dev/null || return 1
    local archive="$archive_dir/demo pack.claudepack"
    assert_exists "$archive" || return 1
    mkdir -p "$TEST_DIR/manifest"
    tar -xzf "$archive" -C "$TEST_DIR/manifest" manifest.json || return 1
    assert_valid_json "$TEST_DIR/manifest/manifest.json" || return 1
    assert_contains "$TEST_DIR/manifest/manifest.json" "\"original_path\": \"$(json_esc "$I11_DEMO")\"" || return 1
    assert_contains "$TEST_DIR/manifest/manifest.json" "\"encoded_path\": \"$(encode_path "$I11_DEMO")\"" || return 1
    assert_contains "$TEST_DIR/manifest/manifest.json" '"project_name": "demo"' || return 1

    (cd "$archive_dir" && "$SCRIPT" --pack "$I11_DEMO" -f > /dev/null) || return 1
    assert_exists "$archive_dir/demo.claudepack" 'Default archive name must land in the current directory' || return 1

    output=$("$SCRIPT" --unpack "$archive" "$new" -p --dry-run) || return 1
    assert_output_has "$output" "Original Location: $I11_DEMO" 'Preview must read the original path' || return 1
    assert_not_exists "$new" || return 1
    "$SCRIPT" --unpack "$archive" "$new" -p -f > /dev/null || return 1
    assert_exists "$new/README.md" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new")/session1.jsonl" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new\"" || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$I11_DEMO\"" 'Packing must keep the source entry' || return 1
    assert_valid_jsonl "$MOCK_CLAUDE_DIR/history.jsonl" || return 1
    output=$("$SCRIPT" --verify) || return 1
    assert_output_has "$output" 'All checks passed! No issues found.' 'Both copies must be healthy'
}

# Bounded transcript rewriting and rollback with spaces, underscores and dots.
test_spaces_move_anchors_transcript_paths() {
    run_anchored_transcript_test move 'My  Project_v1.0 demo' 'Moved Here_v2.0 demo'
}
test_spaces_fix_anchors_transcript_paths() {
    run_anchored_transcript_test fix 'My  Project_v1.0 demo' 'Moved Here_v2.0 demo'
}
test_spaces_unpack_anchors_transcript_paths() {
    run_anchored_transcript_test unpack 'My  Project_v1.0 demo' 'Moved Here_v2.0 demo' 'my pack.claudepack'
}
test_spaces_move_rolls_back_transcript_edits() {
    run_transcript_rollback_test move 'My  Src_dir.v1' 'Dest Dir.v2'
}
test_spaces_fix_rolls_back_transcript_edits() {
    run_transcript_rollback_test fix 'My  Src_dir.v1' 'Dest Dir.v2'
}

# Windows history entries with spaces: listed with their session folder,
# reported as broken, kept by --prune and repaired by --fix --from/--to.
test_win_spaces_list_verify_prune_fix() {
    PATH_ENCODING=windows
    local old='C:\Users\My  Name\My_App.v1' old_enc='C--Users-My--Name-My-App-v1'
    local new new_enc new_hist output
    mkdir -p "$TEST_DIR/New Home/My_App.v1"
    new=$(get_absolute_path "$TEST_DIR/New Home/My_App.v1") || return 1
    new_enc=$(encode_path "$new")
    new_hist=$(to_history_form "$new")
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$old_enc"
    printf '{"cwd":"%s","sibling":"%s 2\\\\x"}\n' "$(json_esc "$old")" "$(json_esc "$old")" \
        > "$MOCK_CLAUDE_DIR/projects/$old_enc/s.jsonl"
    index_project "$old"

    output=$("$SCRIPT" --encoding windows --list) || return 1
    assert_output_line "$output" "● C:/Users/My  Name/My_App.v1 (missing)" 'Windows path must be listed as one project' || return 1
    assert_output_has "$output" 'Sessions: 1' 'Its session folder must be found' || return 1
    "$SCRIPT" --encoding windows --list --json > "$TEST_DIR/list.json" || return 1
    assert_valid_json "$TEST_DIR/list.json" || return 1
    assert_contains "$TEST_DIR/list.json" '{"path":"C:/Users/My  Name/My_App.v1","exists":false,"sessions":1,' || return 1
    output=$("$SCRIPT" --encoding windows --verify) || return 1
    assert_output_has "$output" 'Found 1 broken history reference(s)' 'The Windows path is broken here' || return 1
    assert_output_has "$output" 'No orphaned session folders' 'Its folder is not orphaned' || return 1
    "$SCRIPT" --encoding windows --prune -f > /dev/null || return 1
    assert_dir_exists "$MOCK_CLAUDE_DIR/projects/$old_enc" 'Prune must keep the folder' || return 1

    "$SCRIPT" --encoding windows --fix --from "$old" --to "$TEST_DIR/New Home/My_App.v1" -f > /dev/null || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$old_enc" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/s.jsonl")" \
        "$(printf '{"cwd":"%s","sibling":"%s 2\\\\x"}' "$new_hist" "$(json_esc "$old")")" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/history.jsonl")" "{\"project\":\"$new_hist\",\"session\":\"s\"}" || return 1
    output=$("$SCRIPT" --encoding windows --verify) || return 1
    assert_output_has "$output" 'All checks passed! No issues found.' 'The fixed Windows project must be healthy'
}

# ============================================================================
# Issue #11 QA v2: large known lists, empty operands, missing history
# ============================================================================

# Assert that command output does not contain a fixed string
assert_not_contains_text() {
    local output="$1"
    local needle="$2"
    local msg="$3"
    if grep -qF -- "$needle" <<< "$output"; then
        echo "  Assertion failed: $msg"
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    fi
}

# Print every path under $1, with size and checksum for files, so a second
# snapshot shows any write, rename, deletion or new backup file.
tree_snapshot() {
    (
        cd "$1" || exit 1
        find . -print | LC_ALL=C sort | while IFS= read -r entry; do
            if [[ -f "$entry" ]]; then
                printf '%s %s\n' "$entry" "$(cksum < "$entry")"
            else
                printf '%s\n' "$entry"
            fi
        done
    )
}

# Bug: _list_has piped the known-encoding list into grep -q. With a list
# larger than a pipe buffer, grep exits at an early match, the writer gets
# SIGPIPE and pipefail turns the match into a failure, so --prune -f took
# every indexed session folder for an orphan and deleted it.
test_prune_large_known_list_keeps_indexed_sessions() {
    local n output projects="$MOCK_CLAUDE_DIR/projects" early_enc
    early_enc=$(encode_path '/a/My App')
    create_mock_history_folder "$early_enc" '/a/My App'
    for n in n e ne; do
        create_mock_history_folder "-$n" "/$n"
    done
    # 1,200 distinct projects that sort after the early matches push the
    # encoded list well past any pipe buffer (about 160 KB).
    awk 'BEGIN {
        for (i = 0; i < 1200; i++)
            printf "{\"project\":\"/z/Some long project folder with spaces/development workspace/long name/feature name/apps/test fixtures/packages/another component/%04d\",\"session\":\"s\"}\n", i
    }' >> "$MOCK_CLAUDE_DIR/history.jsonl"
    mkdir -p "$projects/-orphan"
    echo '{"type":"session"}' > "$projects/-orphan/s.jsonl"

    output=$("$SCRIPT" --list 2>&1) || { printf '%s\n' "$output" | tail -5 | sed 's/^/    /'; return 1; }
    assert_output_has "$output" '(orphaned session: -orphan)' '--list must report the real orphan' || return 1
    for n in "$early_enc" -n -e -ne; do
        if grep -qF -- "(orphaned session: $n)" <<< "$output"; then
            echo "  Assertion failed: --list must not call indexed $n orphaned"
            return 1
        fi
    done

    output=$("$SCRIPT" --verify 2>&1) || { printf '%s\n' "$output" | tail -5 | sed 's/^/    /'; return 1; }
    assert_output_has "$output" 'Found 1 orphaned session folder(s):' '--verify must find exactly one orphan' || return 1
    assert_output_has "$output" "$projects/-orphan (" '--verify must name the real orphan' || return 1

    output=$("$SCRIPT" --prune --dry-run 2>&1) || return 1
    assert_output_has "$output" 'Would remove 1 orphaned session folder(s).' \
        '--prune --dry-run must plan exactly one removal' || return 1
    assert_output_has "$output" "$projects/-orphan/" 'The real orphan should be listed' || return 1
    assert_not_contains_text "$output" 'Broken pipe' 'The lookup must not write into a closed pipe' || return 1

    output=$("$SCRIPT" --prune -f 2>&1) || { printf '%s\n' "$output" | tail -5 | sed 's/^/    /'; return 1; }
    for n in "$early_enc" -n -e -ne; do
        assert_exists "$projects/$n/session1.jsonl" "--prune -f must keep the indexed $n session" || return 1
    done
    assert_not_exists "$projects/-orphan" 'The real orphan should be pruned'
}

# A membership lookup that fails (any status but 0 or 1) must stop list,
# verify, prune and automatic fix rather than count the folder an orphan.
test_known_list_lookup_error_fails_closed() {
    local op before projects="$MOCK_CLAUDE_DIR/projects"
    create_mock_history_folder -n /n
    mkdir -p "$projects/-orphan"
    echo '{"type":"session"}' > "$projects/-orphan/s.jsonl"
    before=$(tree_snapshot "$MOCK_CLAUDE_DIR") || return 1
    for op in --list --verify --prune --fix; do
        if (
            unset -f encode_path to_history_form from_history_form get_absolute_path is_absolute_path
            # shellcheck source=clamp
            source "$SCRIPT"
            _list_has() { return 2; }
            main "$op" -f
        ) >/dev/null 2>&1; then
            echo "  Assertion failed: $op must fail when a known-list lookup fails"
            return 1
        fi
        assert_same_snapshot "$before" "$(tree_snapshot "$MOCK_CLAUDE_DIR")" \
            "$op must not change anything after a failed lookup" || return 1
    done

    # In-shell _list_has must survive ulimit -f 1 on large lists, stay
    # case-sensitive under nocasematch, and treat glob characters literally.
    (
        unset -f encode_path to_history_form from_history_form get_absolute_path is_absolute_path
        # shellcheck source=clamp
        source "$SCRIPT"
        local big
        big=$(awk 'BEGIN{for(i=0;i<1200;i++) printf "-z-proj-%04d\n", i}')
        big=$'-a-My-App\n-n\n-a*b\n-d[a-z]\n-q?x\n'"$big"
        (
            trap '' XFSZ
            ulimit -f 1
            _list_has "$big" '-a-My-App' &&
            _list_has "$big" '-n' &&
            ! _list_has "$big" '-a-My' &&
            _list_has "$big" '-a*b' &&
            ! _list_has "$big" '-axb' &&
            _list_has "$big" '-d[a-z]' &&
            ! _list_has "$big" '-dx' &&
            _list_has "$big" '-q?x' &&
            ! _list_has "$big" '-qyx'
        ) || exit 1
        shopt -s nocasematch
        _list_has "$big" '-n' || exit 1
        if _list_has "$big" '-N'; then exit 1; fi
        shopt -q nocasematch || exit 1
    ) || {
        echo "  Assertion failed: _list_has failed ulimit/nocasematch/glob checks"
        return 1
    }
}

# Bug: an empty --from/--to/--fix operand, or --from without --to, fell back
# to automatic repair and rewrote unrelated projects. A new path given both
# as an argument and with --to silently replaced the --to value.
test_fix_rejects_empty_or_partial_operands() {
    local name mode flag output before expected history="$MOCK_CLAUDE_DIR/history.jsonl"
    for name in 'My App' other; do
        create_mock_history_folder "$(encode_path "$TEST_DIR/old/$name")" "$TEST_DIR/old/$name"
        mkdir -p "$TEST_DIR/new/$name"
    done
    cd "$TEST_DIR" || return 1
    before=$(tree_snapshot "$MOCK_CLAUDE_DIR") || return 1
    for mode in blank_to from_only blank_fix blank_from blank_to_only to_and_arg; do
        case "$mode" in
            blank_to) set -- --from 'old/My App' --to '' ;;
            from_only) set -- --from 'old/My App' ;;
            blank_fix) set -- '' ;;
            blank_from) set -- --from '' --to 'new/My App' ;;
            blank_to_only) set -- --to '' ;;
            to_and_arg) set -- --from 'old/My App' --to 'new/My App' 'new/other' ;;
        esac
        for flag in --dry-run -f; do
            if output=$("$SCRIPT" --fix "$@" "$flag" 2>&1); then
                echo "  Assertion failed: --fix $mode $flag must fail"
                printf '%s\n' "$output" | sed 's/^/    /'
                return 1
            fi
            assert_not_contains_text "$output" 'Scanning for broken' "--fix $mode $flag must not start automatic repair" || return 1
            assert_not_contains_text "$output" 'Fixing:' "--fix $mode $flag must not plan a fix" || return 1
            assert_same_snapshot "$before" "$(tree_snapshot "$MOCK_CLAUDE_DIR")" \
                "--fix $mode $flag must not change history or sessions" || return 1
        done
    done

    # The documented modes still work: one destination, then no operands.
    output=$("$SCRIPT" --fix 'new/My App' -f 2>&1) || { printf '%s\n' "$output" | sed 's/^/    /'; return 1; }
    expected=$(printf '{"project":"%s","session":"session1"}\n' "$TEST_DIR/new/My App" "$TEST_DIR/old/other")
    assert_same_snapshot "$expected" "$(cat "$history")" \
        'Single-destination mode must fix only the named project' || return 1
    output=$("$SCRIPT" --fix -f 2>&1) || { printf '%s\n' "$output" | sed 's/^/    /'; return 1; }
    expected=$(printf '{"project":"%s","session":"session1"}\n' "$TEST_DIR/new/My App" "$TEST_DIR/new/other")
    assert_same_snapshot "$expected" "$(cat "$history")" \
        'Automatic mode must still fix the remaining project' || return 1

    # Positional newline destination in --encoding windows normalizes to empty
    # and must be refused instead of entering automatic repair.
    local win_before
    (
        unset -f encode_path to_history_form from_history_form get_absolute_path is_absolute_path
        # shellcheck source=clamp
        source "$SCRIPT"
        PATH_ENCODING=windows
        for name in 'My App' other; do
            printf '{"project":"%s"}\n' "$(to_history_form "$TEST_DIR/old/$name")"
        done
    ) > "$history" || return 1
    win_before=$(cat "$history") || return 1
    for flag in --dry-run -f; do
        if output=$("$SCRIPT" --encoding windows --fix $'\n' "$flag" 2>&1); then
            echo "  Assertion failed: windows positional newline --fix $flag must fail"
            printf '%s\n' "$output" | sed 's/^/    /'
            return 1
        fi
        assert_not_contains_text "$output" 'Scanning for broken' "windows positional newline --fix $flag must not start automatic repair" || return 1
        assert_same_snapshot "$win_before" "$(cat "$history")" \
            "windows positional newline --fix $flag must leave history unchanged" || return 1
    done
}

# Empty path arguments are refused before anything is read or written.
test_empty_path_arguments_rejected() {
    local mode output before
    create_mock_project "$TEST_DIR/src"
    "$SCRIPT" --pack "$TEST_DIR/src" "$TEST_DIR/src.claudepack" -f >/dev/null 2>&1 || return 1
    cd "$TEST_DIR" || return 1
    before=$(tree_snapshot "$TEST_DIR") || return 1
    for mode in move_src move_dest remove pack_src pack_archive unpack_archive unpack_dest info here; do
        case "$mode" in
            move_src) set -- '' dest ;;
            move_dest) set -- src '' ;;
            remove) set -- --remove '' ;;
            pack_src) set -- --pack '' ;;
            pack_archive) set -- --pack src '' ;;
            unpack_archive) set -- --unpack '' dest ;;
            unpack_dest) set -- --unpack src.claudepack '' ;;
            info) set -- --info '' ;;
            here) set -- --here '' ;;
        esac
        if output=$("$SCRIPT" "$@" -f 2>&1); then
            echo "  Assertion failed: $mode with an empty path must fail"
            printf '%s\n' "$output" | sed 's/^/    /'
            return 1
        fi
        assert_output_has "$output" 'Empty path argument' "$mode must name the empty argument" || return 1
        assert_same_snapshot "$before" "$(tree_snapshot "$TEST_DIR")" \
            "$mode with an empty path must not change anything" || return 1
    done
}

# Bug: automatic --fix read an unset variable when history.jsonl was absent.
test_fix_auto_without_history_file() {
    local output projects="$MOCK_CLAUDE_DIR/projects"
    rm -f "$MOCK_CLAUDE_DIR/history.jsonl"
    output=$("$SCRIPT" --fix --dry-run 2>&1) || { printf '%s\n' "$output" | sed 's/^/    /'; return 1; }
    assert_output_has "$output" 'No broken references found' 'An empty setup has nothing to fix' || return 1
    output=$("$SCRIPT" --fix -f 2>&1) || { printf '%s\n' "$output" | sed 's/^/    /'; return 1; }
    assert_not_contains_text "$output" 'unbound variable' 'No variable may be unset' || return 1

    mkdir -p "$projects/-orphan"
    echo '{"type":"session"}' > "$projects/-orphan/s.jsonl"
    output=$("$SCRIPT" --fix --dry-run 2>&1) || { printf '%s\n' "$output" | sed 's/^/    /'; return 1; }
    assert_output_has "$output" 'Orphaned session folders (no matching history entry):' 'Orphaned folders should have their own heading' || return 1
    assert_output_has "$output" "$projects/-orphan" 'The session folder should be reported' || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/history.jsonl" 'A dry run must not create history.jsonl' || return 1
    assert_exists "$projects/-orphan/s.jsonl" 'A dry run must not remove sessions'
}

# ============================================================================
# MAIN
# ============================================================================

main() {
    echo ""
    echo "clamp Test Suite"
    echo "==============================="
    echo ""

    # Check script exists
    if [[ ! -x "$SCRIPT" ]]; then
        echo "Error: Script not found or not executable: $SCRIPT"
        exit 1
    fi

    # List of all tests
    local all_tests=(
        test_basic_move
        test_relative_source
        test_relative_dest
        test_dest_is_directory
        test_special_chars_brackets
        test_special_chars_spaces
        test_special_chars_dots
        test_special_chars_underscore
        test_symlink_source
        test_dry_run
        test_nonexistent_source
        test_dest_exists
        test_dest_file_exists
        test_missing_parent
        test_no_history
        test_verbose_output
        test_backup_created
        test_no_backup_flag
        test_same_source_dest
        # v1.2.0 tests
        test_list_basic
        test_list_json
        test_list_empty
        test_list_broken_project
        test_here_mode
        test_parents_flag
        test_parents_flag_not_set
        test_verify_healthy
        test_verify_broken
        test_info_basic
        test_fix_explicit
        test_fix_auto_detect
        test_fix_auto_missing_history
        test_fix_auto_orphan_only
        test_fix_auto_mixed_references
        test_fix_invalid_selection
        test_fix_auto_invalid_selection
        test_missing_config_location
        test_fix_auto_without_home
        test_fix_nothing_broken
        # prune tests
        test_prune_orphaned
        test_prune_nothing
        test_prune_dry_run
        # case-sensitivity tests
        test_case_insensitive_path
        test_move_same_encoding
        # CLAUDE_CONFIG_DIR tests
        test_claude_config_dir_move
        test_claude_config_dir_list
        test_claude_config_dir_fix
        # nested project history tests
        test_move_nested_project_history
        test_move_nested_worktree_history
        test_move_skips_lookalike_sibling
        test_move_nested_dry_run
        test_fix_nested_project_history
        test_move_nested_multi_cwd_history
        test_move_merges_existing_history_folder
        test_fix_merges_existing_history_folder
        test_move_twice_keeps_nested_history
        test_fix_nested_with_stale_cwd
        test_move_prefix_extending_name
        test_move_same_encoding_with_nested
        test_fix_same_encoding_with_nested
        test_move_skips_sibling_with_stray_cwd
        test_move_merges_colliding_memory_dir
        test_move_rollback_restores_memory_merge
        test_fix_rollback_restores_merge_and_nested
        test_fix_rollback_restores_rename
        # overlapping folders, rollback journal, escaping, guards
        test_move_root_overlaps_child
        test_fix_root_overlaps_child
        test_move_child_overlaps_child
        test_fix_child_overlaps_child
        test_fix_rollback_overlapping_children
        test_fix_rollback_preserves_dir_mode
        test_fix_rollback_reports_incomplete
        test_move_ampersand_destination
        test_fix_ampersand_destination
        test_move_skips_competing_outside_owner
        test_move_twice_same_encoding_keeps_nested
        test_fix_rejects_symlinked_destination
        test_move_rejects_symlinked_destination
        test_fix_auto_unique_backups
        # backslashes, case aliases, shared owners, parents, dry run, non-dirs
        test_move_backslash_paths
        test_fix_backslash_paths
        test_pack_unpack_backslash_paths
        test_move_case_alias_child_overlaps_child
        test_fix_case_alias_child_overlaps_child
        test_fix_refuses_new_root_session_in_shared_folder
        test_move_refuses_indexed_child_in_shared_folder
        test_fix_refuses_indexed_child_in_shared_folder
        test_parents_not_created_when_plan_refused
        test_fix_auto_dry_run_shows_nested_plan
        test_move_refuses_regular_file_history
        test_fix_refuses_regular_file_history
        test_fix_refuses_case_aliased_destination_root
        test_move_parents_with_dotdot_after_missing_ancestor
        test_move_same_encoding_refuses_file_at_root
        test_fix_same_encoding_refuses_file_at_root
        # Windows path handling — helper tests
        test_encode_path_posix_basic
        test_encode_path_windows_git_bash_form
        test_encode_path_windows_forward_slash
        test_encode_path_windows_backslash
        test_encode_path_windows_lowercase_drive
        test_encode_path_windows_deep_multi_segment
        test_encode_path_hyphen_collision_documented
        test_to_history_form_posix_identity
        test_to_history_form_windows
        test_to_history_form_windows_byte_exact
        test_from_history_form_posix_identity
        test_from_history_form_windows
        test_from_history_form_windows_byte_exact
        test_to_from_roundtrip_basic
        test_to_from_roundtrip_non_ascii
        test_to_from_roundtrip_with_spaces
        test_to_from_roundtrip_with_parens
        test_is_absolute_path_posix_relative_rejected
        test_is_absolute_path_windows_forms_accepted
        test_encode_path_unc_documented
        # Windows mode — integration tests
        test_win_list_with_real_projects
        test_win_verify_broken
        test_win_move_basic
        test_win_fix_explicit
        test_win_fix_auto_find_no_posix_leak
        test_win_move_with_spaces
        test_encoding_flag_validation
        test_windows_native_drive_and_ascii_encoding
        test_posix_rejects_windows_absolute_paths
        test_win_custom_config_dir
        test_move_reads_piped_confirmation
        test_fix_auto_reads_piped_answers
        test_win_move_nested_history
        test_win_fix_nested_history
        test_move_anchors_transcript_paths
        test_fix_anchors_transcript_paths
        test_unpack_anchors_transcript_paths
        test_move_rewrites_nested_transcripts
        test_move_rolls_back_transcript_edits
        test_fix_rolls_back_transcript_edits
        test_win_pack_unpack_transcript_forms
        test_move_rewrites_overlapping_memory_paths_once
        test_fix_reports_partial_transcript_restore
        test_win_here_with_backslash_argument
        test_win_info_remove_and_prune
        # Issue #11: spaces, underscores and dots in paths
        test_printed_commands_quote_paths
        test_fix_auto_escapes_glob_in_name
        test_paths_printed_verbatim
        test_paths_verbatim_under_xpg_echo
        test_fix_from_dash_leading_relative_missing
        test_fix_to_dash_leading_relative
        test_dash_leading_relative_paths
        test_encode_path_option_like_names
        test_prune_keeps_option_like_encoded_sessions
        test_assertion_helper_contracts
        test_encode_path_issue11_examples
        test_spaces_list_verify_prune
        test_spaces_move_nested_worktree
        test_spaces_move_here_and_merge
        test_spaces_fix_detect_and_auto
        test_spaces_info_and_remove
        test_spaces_pack_unpack
        test_spaces_move_anchors_transcript_paths
        test_spaces_fix_anchors_transcript_paths
        test_spaces_unpack_anchors_transcript_paths
        test_spaces_move_rolls_back_transcript_edits
        test_spaces_fix_rolls_back_transcript_edits
        test_win_spaces_list_verify_prune_fix
        # Issue #11 QA v2: large known lists, empty operands, missing history
        test_prune_large_known_list_keeps_indexed_sessions
        test_known_list_lookup_error_fails_closed
        test_fix_rejects_empty_or_partial_operands
        test_empty_path_arguments_rejected
        test_fix_auto_without_history_file
    )

    # Run specific test or all tests
    if [[ $# -ge 1 ]]; then
        # Run specific test
        local test_name="$1"
        if declare -f "$test_name" > /dev/null; then
            run_test "$test_name"
        else
            echo "Error: Unknown test: $test_name"
            echo "Available tests:"
            for t in "${all_tests[@]}"; do
                echo "  $t"
            done
            exit 1
        fi
    else
        # Run all tests
        for test in "${all_tests[@]}"; do
            run_test "$test" || true
        done
    fi

    # Summary
    echo ""
    echo "==============================="
    echo "Results:"
    echo -e "  ${GREEN}Passed:${NC}  $TESTS_PASSED"
    echo -e "  ${RED}Failed:${NC}  $TESTS_FAILED"
    echo -e "  ${YELLOW}Skipped:${NC} $TESTS_SKIPPED"
    echo ""

    if [[ $TESTS_FAILED -gt 0 ]]; then
        exit 1
    fi
}

main "$@"
