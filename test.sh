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
        find . -print0 | while IFS= read -r -d '' p; do
            if [[ -L "$p" ]]; then
                printf '%q %s -> %q\n' "$p" "$(path_mode "$p")" "$(readlink "$p")"
            elif [[ -f "$p" ]]; then
                printf '%q %s %s\n' "$p" "$(path_mode "$p")" "$(cksum < "$p")"
            else
                printf '%q/ %s\n' "$p" "$(path_mode "$p")"
            fi
        done | LC_ALL=C sort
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

# Return 0 only if the filesystem folds U+017F (ſ) to ASCII 's' (APFS does;
# Linux ext4 and Windows NTFS do not).
fs_folds_long_s() {
    local long_s probe result=1
    long_s=$(printf '\305\277')
    probe="$TEST_DIR/.clamp-fs-s"
    : > "$probe" || return 1
    if [[ -e "$TEST_DIR/.clamp-fs-${long_s}" && "$probe" -ef "$TEST_DIR/.clamp-fs-${long_s}" ]]; then
        result=0
    fi
    rm -f "$probe"
    return $result
}

# Return 0 only if the filesystem normalizes NFC (U+00E9) and NFD (e + U+0301)
# to one entry (APFS does; Linux ext4 and Windows NTFS do not).
fs_normalizes_nfc_nfd() {
    local nfc nfd probe result=1
    nfc=$(printf '\303\251')
    nfd=$(printf 'e\314\201')
    probe="$TEST_DIR/.clamp-fs-${nfc}"
    : > "$probe" || return 1
    if [[ -e "$TEST_DIR/.clamp-fs-${nfd}" && "$probe" -ef "$TEST_DIR/.clamp-fs-${nfd}" ]]; then
        result=0
    fi
    rm -f "$probe"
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
src=""
for arg in "\$@"; do
    case "\$arg" in
        -p|--) continue ;;
        *) src="\$arg"; break ;;
    esac
done
case "\$src" in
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

# ============================================================================
# ADDITIONAL CONTEXT DIRECTORIES (issue #5)
# Modern Claude Code keys file-history/, todos/, tasks/, debug/ and
# session-env/ entries by session ID. Older tools keep entries named after
# the encoded project path under file-history/, todos/, shell-snapshots/ and
# debug/. shell-snapshots/snapshot-*.sh files are global.
# ============================================================================

CTX_A="0a1b2c3d-1111-4222-8333-444455556666"
CTX_B="0a1b2c3d-7777-4888-9999-aaaabbbbcccc"
CTX_C="0a1b2c3d-dddd-4eee-8fff-000011112222"
LEGACY_EXTRA_DIRS="file-history todos shell-snapshots debug"
GLOBAL_SNAPSHOT="snapshot-zsh-1767225600000-abc123.sh"
CTX_PROJ=""
CTX_ENC=""

# Create a legacy encoded-path entry in every legacy extra directory
add_legacy_extras() {
    local encoded="$1" tag="$2" extra
    for extra in $LEGACY_EXTRA_DIRS; do
        mkdir -p "$MOCK_CLAUDE_DIR/$extra/$encoded"
        printf '%s %s\n' "$tag" "$extra" > "$MOCK_CLAUDE_DIR/$extra/$encoded/data.txt"
    done
}

assert_legacy_extras() {
    local encoded="$1" tag="$2" extra
    for extra in $LEGACY_EXTRA_DIRS; do
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/$extra/$encoded/data.txt" 2>/dev/null)" "$tag $extra" \
            "$extra/$encoded/data.txt should hold the '$tag' data" || return 1
    done
}

assert_no_legacy_extras() {
    local encoded="$1" extra
    for extra in $LEGACY_EXTRA_DIRS; do
        assert_not_exists "$MOCK_CLAUDE_DIR/$extra/$encoded" || return 1
    done
}

# Create the session-linked context Claude Code writes for one session
add_session_context() {
    local id="$1" tag="$2" c="$MOCK_CLAUDE_DIR"
    mkdir -p "$c/file-history/$id" "$c/todos" "$c/tasks/$id" "$c/debug" "$c/session-env/$id"
    printf '%s backup\n' "$tag" > "$c/file-history/$id/0123abcd@v1"
    printf '[{"content":"%s"}]\n' "$tag" > "$c/todos/$id.json"
    printf '[]\n' > "$c/todos/$id-agent-$id.json"
    printf '{"id":"1","subject":"%s"}\n' "$tag" > "$c/tasks/$id/1.json"
    printf '%s debug\n' "$tag" > "$c/debug/$id.txt"
    printf 'export TAG=%s\n' "$tag" > "$c/session-env/$id/hook-0.sh"
}

# Print the context entries of one session, relative to the Claude dir
session_context_paths() {
    local id="$1"
    printf '%s\n' "file-history/$id" "todos/$id.json" "todos/$id-agent-$id.json" \
        "tasks/$id" "debug/$id.txt" "session-env/$id"
}

assert_session_context() {
    local id="$1" want="$2" rel
    while IFS= read -r rel; do
        if [[ "$want" == present ]]; then
            assert_exists "$MOCK_CLAUDE_DIR/$rel" "Session context should exist: $rel" || return 1
        elif [[ -e "$MOCK_CLAUDE_DIR/$rel" || -L "$MOCK_CLAUDE_DIR/$rel" ]]; then
            echo "  Assertion failed: session context should be deleted: $rel"
            return 1
        fi
    done < <(session_context_paths "$id")
}

add_global_snapshot() {
    mkdir -p "$MOCK_CLAUDE_DIR/shell-snapshots"
    printf '# global shell snapshot\n' > "$MOCK_CLAUDE_DIR/shell-snapshots/$GLOBAL_SNAPSHOT"
}

# Paths, modes and checksums of the given sessions' context entries plus
# the global shell snapshot
snapshot_session_context() {
    local id rel path
    for id in "$@"; do
        while IFS= read -r rel; do
            path="$MOCK_CLAUDE_DIR/$rel"
            if [[ -d "$path" ]]; then
                printf '%s/ %s\n' "$rel" "$(path_mode "$path")"
                snapshot_tree "$path"
            elif [[ -e "$path" ]]; then
                printf '%s %s %s\n' "$rel" "$(path_mode "$path")" "$(cksum < "$path")"
            else
                printf '%s missing\n' "$rel"
            fi
        done < <(session_context_paths "$id")
    done
    if [[ -f "$MOCK_CLAUDE_DIR/shell-snapshots/$GLOBAL_SNAPSHOT" ]]; then
        printf 'global %s\n' "$(cksum < "$MOCK_CLAUDE_DIR/shell-snapshots/$GLOBAL_SNAPSHOT")"
    else
        echo "global missing"
    fi
}

# Snapshot the whole mock Claude dir except history.jsonl backups
snapshot_claude() {
    snapshot_tree "$MOCK_CLAUDE_DIR" | grep -v '^\./history\.jsonl\.backup' || true
}

# /work/proj with sessions A and B, their session-linked context and a
# global shell snapshot
setup_context_project() {
    CTX_PROJ="$TEST_DIR/work/proj"
    mkdir -p "$CTX_PROJ"
    CTX_ENC=$(encode_path "$CTX_PROJ")
    add_session "$CTX_ENC" "$CTX_PROJ" "$CTX_A.jsonl"
    add_session "$CTX_ENC" "$CTX_PROJ" "$CTX_B.jsonl"
    index_project "$CTX_PROJ"
    add_session_context "$CTX_A" a
    add_session_context "$CTX_B" b
    add_global_snapshot
}

# List a .claudepack archive (relative path: GNU tar on MSYS)
list_archive() {
    (cd "$(dirname "$1")" && tar -tzf "$(basename "$1")")
}

# Write the manifest.json of a staged archive
write_manifest() {
    local stage="$1" original="$2"
    cat > "$stage/manifest.json" <<EOF
{
  "version": "1.4.2",
  "pack_date": "2026-01-01T00:00:00Z",
  "original_path": "$(json_esc "$original")",
  "encoded_path": "$(encode_path "$original")",
  "project_name": "$(basename "$original")"
}
EOF
}

# Write a .claudepack archive from a staging directory
write_archive() {
    local stage="$1" archive="$2" original="$3" built
    write_manifest "$stage" "$original"
    local members=(manifest.json project sessions history-entries.jsonl)
    [[ -d "$stage/session-context" ]] && members+=(session-context)
    [[ -d "$stage/extra-dirs" ]] && members+=(extra-dirs)
    (cd "$stage" && tar -czf "../$(basename "$archive")" "${members[@]}") || return 1
    built="$(dirname "$stage")/$(basename "$archive")"
    if [[ ! "$built" -ef "$archive" ]]; then
        mv "$built" "$archive" || return 1
    fi
}

# Stage the minimal parts of a pre-context archive for session A
stage_minimal_archive() {
    local stage="$1" original="$2"
    mkdir -p "$stage/project" "$stage/sessions" "$(dirname "$original")"
    echo "# packed" > "$stage/project/README.md"
    printf '{"cwd":"%s"}\n' "$(json_esc "$original")" > "$stage/sessions/$CTX_A.jsonl"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$original")" > "$stage/history-entries.jsonl"
}

test_extra_dirs_move() {
    setup_context_project
    local new="$TEST_DIR/work/dest" new_enc ctx_before
    new_enc=$(encode_path "$new")
    add_legacy_extras "$CTX_ENC" old
    ctx_before=$(snapshot_session_context "$CTX_A" "$CTX_B")

    "$SCRIPT" "$CTX_PROJ" "$new" -f || return 1

    assert_legacy_extras "$new_enc" old || return 1
    assert_no_legacy_extras "$CTX_ENC" || return 1
    assert_same_snapshot "$ctx_before" "$(snapshot_session_context "$CTX_A" "$CTX_B")" \
        "Session-linked context and the global snapshot must stay in place" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" || return 1
    assert_no_staging_left || return 1
    if [[ -n "$(find "$MOCK_CLAUDE_DIR" -name '.clamp-*' -print)" ]]; then
        echo "  Assertion failed: staging entries left behind"
        return 1
    fi
}

test_extra_dirs_move_dry_run() {
    setup_context_project
    local new="$TEST_DIR/work/dest" new_enc before output
    new_enc=$(encode_path "$new")
    add_legacy_extras "$CTX_ENC" old
    before=$(snapshot_tree "$TEST_DIR")

    output=$("$SCRIPT" "$CTX_PROJ" "$new" --dry-run 2>&1) || return 1

    assert_output_has "$output" "todos/$CTX_ENC/" "Dry run should list the legacy todos entry" || return 1
    assert_output_has "$output" "→ debug/$new_enc/" "Dry run should show the legacy destination" || return 1
    assert_output_has "$output" "12 item(s) for 2 session(s)" "Dry run should count session-linked context" || return 1
    assert_output_has "$output" "stay linked" "Dry run should say session-linked context stays linked" || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" "Dry run must not change anything" || return 1
}

test_extra_dirs_move_rollback() {
    setup_context_project
    local new="$TEST_DIR/work/dest"
    add_legacy_extras "$CTX_ENC" old
    mkdir -p "$MOCK_CLAUDE_DIR/file-history/$CTX_ENC/private/deep"
    echo deep > "$MOCK_CLAUDE_DIR/file-history/$CTX_ENC/private/deep/f"
    if [[ "$MSYS_HOST" != true ]]; then
        chmod 700 "$MOCK_CLAUDE_DIR/file-history/$CTX_ENC/private" || return 1
    fi

    local before history_before failbin
    before=$(snapshot_claude)
    history_before=$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")
    failbin=$(make_failing_sed)

    if PATH="$failbin:$PATH" "$SCRIPT" "$CTX_PROJ" "$new" -f; then
        echo "  Assertion failed: move should fail when sed -i fails"
        return 1
    fi

    assert_same_snapshot "$before" "$(snapshot_claude)" \
        "Rollback should restore every context directory byte for byte" || return 1
    assert_eq "$(cksum < "$MOCK_CLAUDE_DIR/history.jsonl")" "$history_before" "history.jsonl should be restored" || return 1
    assert_dir_exists "$CTX_PROJ" "Project folder should be moved back" || return 1
    assert_not_exists "$new" || return 1
}

test_extra_dirs_merge_and_rollback() {
    setup_context_project
    local new="$TEST_DIR/work/dest" new_enc
    new_enc=$(encode_path "$new")
    add_legacy_extras "$CTX_ENC" old
    local todos="$MOCK_CLAUDE_DIR/todos"
    mkdir -p "$todos/$CTX_ENC/shared/empty" "$todos/$new_enc/shared/empty"
    echo "old item" > "$todos/$CTX_ENC/shared/old.json"
    echo "new item" > "$todos/$new_enc/shared/new.json"
    echo "new data" > "$todos/$new_enc/data.txt"
    if [[ "$MSYS_HOST" != true ]]; then
        chmod 700 "$todos/$CTX_ENC/shared/empty" || return 1
    fi

    local before failbin output
    before=$(snapshot_claude)
    failbin=$(make_failing_sed)
    if PATH="$failbin:$PATH" "$SCRIPT" "$CTX_PROJ" "$new" -f; then
        echo "  Assertion failed: move should fail when sed -i fails"
        return 1
    fi
    assert_same_snapshot "$before" "$(snapshot_claude)" \
        "Rollback should undo the legacy merge (paths, bytes and modes)" || return 1
    assert_dir_exists "$CTX_PROJ" || return 1

    output=$("$SCRIPT" "$CTX_PROJ" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "→ todos/$new_enc/ (exists, contents will be merged)" \
        "Preview should announce the merge" || return 1
    assert_eq "$(cat "$todos/$new_enc/data.txt")" "new data" "The destination copy wins a collision" || return 1
    assert_eq "$(cat "$todos/$CTX_ENC/data.txt")" "old todos" "The colliding source file stays in place" || return 1
    assert_exists "$todos/$new_enc/shared/old.json" || return 1
    assert_exists "$todos/$new_enc/shared/new.json" || return 1
    assert_not_exists "$todos/$CTX_ENC/shared" "Emptied merged directories are removed on commit" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$new_enc/data.txt")" "old debug" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_ENC" || return 1
}

test_extra_dirs_fix_explicit_and_rollback() {
    setup_context_project
    local new="$TEST_DIR/work/moved" new_enc
    new_enc=$(encode_path "$new")
    add_legacy_extras "$CTX_ENC" old
    mv "$CTX_PROJ" "$new"

    local before failbin
    before=$(snapshot_claude)
    failbin=$(make_failing_sed)
    if PATH="$failbin:$PATH" "$SCRIPT" --fix --from "$CTX_PROJ" --to "$new" -f; then
        echo "  Assertion failed: fix should fail when sed -i fails"
        return 1
    fi
    assert_same_snapshot "$before" "$(snapshot_claude)" \
        "Fix rollback should restore every context directory byte for byte" || return 1

    "$SCRIPT" --fix --from "$CTX_PROJ" --to "$new" -f || return 1
    assert_legacy_extras "$new_enc" old || return 1
    assert_no_legacy_extras "$CTX_ENC" || return 1
    assert_session_context "$CTX_A" present || return 1
    assert_session_context "$CTX_B" present || return 1
}

test_extra_dirs_fix_only_extras() {
    # A project with legacy entries but no history folder still needs a fix
    local old="$TEST_DIR/work/old" new="$TEST_DIR/work/new"
    mkdir -p "$new"
    add_legacy_extras "$(encode_path "$old")" old

    "$SCRIPT" --fix --from "$old" --to "$new" -f || return 1
    assert_legacy_extras "$(encode_path "$new")" old || return 1
    assert_no_legacy_extras "$(encode_path "$old")" || return 1
}

test_extra_dirs_fix_auto() {
    local old="$TEST_DIR/gone/proj" new="$TEST_DIR/found/proj"
    local old_enc new_enc before output
    old_enc=$(encode_path "$old")
    new_enc=$(encode_path "$new")
    mkdir -p "$new"
    create_mock_history_folder "$old_enc" "$old"
    add_legacy_extras "$old_enc" old

    before=$(snapshot_tree "$TEST_DIR")
    output=$("$SCRIPT" --fix --dry-run -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "shell-snapshots/$old_enc/" "Automatic dry run should list legacy entries" || return 1
    assert_output_has "$output" "→ shell-snapshots/$new_enc/" "Automatic dry run should show their destination" || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" "Automatic dry run must not change anything" || return 1

    "$SCRIPT" --fix -f || return 1
    assert_legacy_extras "$new_enc" old || return 1
    assert_no_legacy_extras "$old_enc" || return 1
}

test_extra_dirs_refuse_symlinks_and_collisions() {
    setup_context_project
    local new="$TEST_DIR/work/dest" new_enc outside="$TEST_DIR/outside"
    local todos="$MOCK_CLAUDE_DIR/todos"
    new_enc=$(encode_path "$new")
    mkdir -p "$outside/target" "$todos"
    echo keep > "$outside/target/data.txt"

    make_test_symlink "$outside/target" "$todos/$CTX_ENC" || return $?
    assert_refused_before_writes "move must refuse a symlinked legacy source" \
        "$SCRIPT" "$CTX_PROJ" "$new" -f || return 1
    rm "$todos/$CTX_ENC"

    mkdir -p "$todos/$CTX_ENC"
    echo old > "$todos/$CTX_ENC/data.txt"
    make_test_symlink "$outside/target" "$todos/$new_enc" || return $?
    assert_refused_before_writes "move must refuse a symlinked legacy destination" \
        "$SCRIPT" "$CTX_PROJ" "$new" -f || return 1
    rm "$todos/$new_enc"

    echo file > "$todos/$new_enc"
    assert_refused_before_writes "move must refuse a directory colliding with a file" \
        "$SCRIPT" "$CTX_PROJ" "$new" -f || return 1

    mv "$CTX_PROJ" "$new.real"
    rm "$todos/$new_enc"
    rm -rf "${todos:?}/$CTX_ENC"
    echo file > "$todos/$CTX_ENC"
    mkdir -p "$todos/$(encode_path "$new.real")"
    assert_refused_before_writes "fix must refuse a file colliding with a directory" \
        "$SCRIPT" --fix --from "$CTX_PROJ" --to "$new.real" -f || return 1
    assert_eq "$(cat "$outside/target/data.txt")" keep "The symlink target must be untouched" || return 1
}

test_extra_dirs_nested_project() {
    local proj="$TEST_DIR/work/proj" new="$TEST_DIR/work/dest"
    mkdir -p "$proj/sub"
    add_session "$(encode_path "$proj")" "$proj" root.jsonl
    add_session "$(encode_path "$proj/sub")" "$proj/sub" sub.jsonl
    index_project "$proj"
    index_project "$proj/sub"
    add_legacy_extras "$(encode_path "$proj")" root
    add_legacy_extras "$(encode_path "$proj/sub")" sub
    # A lookalike sibling without history evidence stays where it is
    add_legacy_extras "$(encode_path "$TEST_DIR/work/proj-other")" other

    "$SCRIPT" "$proj" "$new" -f || return 1

    assert_legacy_extras "$(encode_path "$new")" root || return 1
    assert_legacy_extras "$(encode_path "$new/sub")" sub || return 1
    assert_no_legacy_extras "$(encode_path "$proj")" || return 1
    assert_no_legacy_extras "$(encode_path "$proj/sub")" || return 1
    assert_legacy_extras "$(encode_path "$TEST_DIR/work/proj-other")" other || return 1
}

test_extra_dirs_root_overlaps_child() {
    setup_root_overlaps_child
    local proj="$TEST_DIR/proj" new="$TEST_DIR/proj-sub"
    add_legacy_extras "$(encode_path "$proj")" root
    add_legacy_extras "$(encode_path "$proj/sub")" sub

    "$SCRIPT" "$proj" "$new" -f || return 1

    assert_root_overlaps_child_migrated || return 1
    assert_legacy_extras "$(encode_path "$new")" root || return 1
    assert_legacy_extras "$(encode_path "$new/sub")" sub || return 1
    assert_no_legacy_extras "$(encode_path "$proj")" || return 1
    if [[ -n "$(find "$MOCK_CLAUDE_DIR" -name '.clamp-*' -print)" ]]; then
        echo "  Assertion failed: staging entries left behind"
        return 1
    fi
}

test_context_remove() {
    setup_context_project
    add_legacy_extras "$CTX_ENC" old
    # Session B is also referenced by another project's folder: its context
    # must survive. Context of an unrelated session stays too.
    local other="$TEST_DIR/work/other" output
    mkdir -p "$other"
    add_session "$(encode_path "$other")" "$other" "$CTX_B.jsonl"
    index_project "$other"
    add_session_context "$CTX_C" c
    add_legacy_extras "$(encode_path "$other")" other

    output=$("$SCRIPT" --remove "$CTX_PROJ" --dry-run 2>&1) || return 1
    assert_output_has "$output" "6 item(s) for 1 session(s)" "Preview should count deletable context" || return 1
    assert_output_has "$output" "Kept: 1 session(s)" "Preview should report shared sessions" || return 1
    assert_output_has "$output" "todos/$CTX_ENC/" "Preview should list legacy entries" || return 1
    assert_session_context "$CTX_A" present || return 1

    "$SCRIPT" --remove "$CTX_PROJ" -f || return 1

    assert_not_exists "$CTX_PROJ" || return 1
    assert_session_context "$CTX_A" absent || return 1
    assert_session_context "$CTX_B" present || return 1
    assert_session_context "$CTX_C" present || return 1
    assert_no_legacy_extras "$CTX_ENC" || return 1
    assert_legacy_extras "$(encode_path "$other")" other || return 1
    assert_exists "$MOCK_CLAUDE_DIR/shell-snapshots/$GLOBAL_SNAPSHOT" "Global shell snapshots must never be deleted" || return 1
}

test_context_rejects_unsafe_session_ids() {
    if [[ "$MSYS_HOST" == true ]]; then
        log_skip "Windows filenames cannot contain * or brackets"
        return 0
    fi
    setup_context_project
    add_session "$CTX_ENC" "$CTX_PROJ" '*.jsonl'
    add_session "$CTX_ENC" "$CTX_PROJ" 'a[b].jsonl'
    add_session_context "$CTX_C" c
    echo keep > "$MOCK_CLAUDE_DIR/todos/ab-agent-x.json"
    echo keep > "$MOCK_CLAUDE_DIR/debug/ab.txt"

    "$SCRIPT" --remove "$CTX_PROJ" -f || return 1

    assert_session_context "$CTX_A" absent || return 1
    assert_session_context "$CTX_C" present || return 1
    assert_exists "$MOCK_CLAUDE_DIR/todos/ab-agent-x.json" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/debug/ab.txt" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/shell-snapshots/$GLOBAL_SNAPSHOT" || return 1
}

test_context_pack_unpack() {
    setup_context_project
    add_legacy_extras "$CTX_ENC" old
    local new="$TEST_DIR/work/restored" new_enc archive="$TEST_DIR/ctx.claudepack"
    local ctx_before listing before output
    new_enc=$(encode_path "$new")
    ctx_before=$(snapshot_session_context "$CTX_A" "$CTX_B")

    "$SCRIPT" --pack "$CTX_PROJ" "$archive" -f || return 1

    listing=$(list_archive "$archive")
    assert_output_has "$listing" "session-context/file-history/$CTX_A/0123abcd@v1" "Archive should hold file-history" || return 1
    assert_output_has "$listing" "session-context/todos/$CTX_B-agent-$CTX_B.json" "Archive should hold agent todos" || return 1
    assert_output_has "$listing" "session-context/session-env/$CTX_B/hook-0.sh" "Archive should hold session-env" || return 1
    assert_output_has "$listing" "extra-dirs/todos/$CTX_ENC/data.txt" "Archive should hold legacy entries" || return 1
    if printf '%s\n' "$listing" | grep -qF -- "$GLOBAL_SNAPSHOT"; then
        echo "  Assertion failed: global shell snapshots must not be packed"
        return 1
    fi
    assert_output_has "$(cd "$TEST_DIR" && tar -xzOf ctx.claudepack manifest.json)" '"session_context"' \
        "Manifest should summarize session context" || return 1

    # A fresh machine: no context directories, one colliding debug log
    rm -rf "$MOCK_CLAUDE_DIR/file-history" "$MOCK_CLAUDE_DIR/todos" "$MOCK_CLAUDE_DIR/tasks" \
        "$MOCK_CLAUDE_DIR/debug" "$MOCK_CLAUDE_DIR/session-env"
    mkdir -p "$MOCK_CLAUDE_DIR/debug"
    echo local > "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt"

    before=$(snapshot_tree "$MOCK_CLAUDE_DIR")
    output=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "11 item(s) to restore" "Unpack preview should count restorable context" || return 1
    assert_output_has "$output" "1 already present" "Unpack preview should report collisions" || return 1
    assert_output_has "$output" "todos/$new_enc/" "Unpack preview should list legacy destinations" || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$MOCK_CLAUDE_DIR")" "Unpack dry run must not change anything" || return 1

    output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "already exists, kept" "Unpack should warn about the collision" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt")" local "An existing entry must not be clobbered" || return 1
    printf 'a debug\n' > "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt"
    assert_same_snapshot "$ctx_before" "$(snapshot_session_context "$CTX_A" "$CTX_B")" \
        "Unpacked context should match the packed bytes and modes" || return 1
    assert_legacy_extras "$new_enc" old || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" || return 1
}

test_context_unpack_old_archive() {
    local stage="$TEST_DIR/oldpack" old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored" d
    stage_minimal_archive "$stage" "$old"
    write_archive "$stage" "$TEST_DIR/old.claudepack" "$old"

    "$SCRIPT" --unpack "$TEST_DIR/old.claudepack" "$new" -f || return 1

    assert_exists "$new/README.md" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new")/$CTX_A.jsonl" || return 1
    for d in file-history todos tasks debug session-env shell-snapshots; do
        assert_not_exists "$MOCK_CLAUDE_DIR/$d" "An old archive must not create $d/" || return 1
    done
}

test_context_unpack_refuses_unsafe_entries() {
    local stage="$TEST_DIR/evilpack" old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored"
    local sc="$TEST_DIR/evilpack/session-context"
    stage_minimal_archive "$stage" "$old"
    echo secret > "$TEST_DIR/secret"
    mkdir -p "$sc/file-history/$CTX_A" "$sc/todos" "$sc/tasks/$CTX_A" "$sc/debug" "$sc/evil" "$TEST_DIR/elsewhere"
    echo ok > "$sc/file-history/$CTX_A/ok@v1"
    make_test_symlink "$TEST_DIR/secret" "$sc/todos/$CTX_A.json" || return $?
    make_test_symlink "$TEST_DIR/secret" "$sc/tasks/$CTX_A/link" || return $?
    echo x > "$sc/evil/$CTX_A"
    echo x > "$sc/todos/$CTX_C.json"
    echo x > "$sc/debug/$CTX_A.txt"
    write_archive "$stage" "$TEST_DIR/evil.claudepack" "$old"
    # A symlinked context directory is never written through
    make_test_symlink "$TEST_DIR/elsewhere" "$MOCK_CLAUDE_DIR/debug" || return $?

    "$SCRIPT" --unpack "$TEST_DIR/evil.claudepack" "$new" -f || return 1

    assert_exists "$MOCK_CLAUDE_DIR/file-history/$CTX_A/ok@v1" "A safe entry should be restored" || return 1
    if [[ -e "$MOCK_CLAUDE_DIR/todos/$CTX_A.json" || -L "$MOCK_CLAUDE_DIR/todos/$CTX_A.json" ]]; then
        echo "  Assertion failed: a symlinked entry must not be restored"
        return 1
    fi
    assert_not_exists "$MOCK_CLAUDE_DIR/tasks/$CTX_A" "An entry containing a symlink must not be restored" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/evil" "Unknown directories must not be restored" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/todos/$CTX_C.json" "Entries of sessions not in the archive must not be restored" || return 1
    assert_not_exists "$TEST_DIR/elsewhere/$CTX_A.txt" "Nothing may be written through a symlinked directory" || return 1
}

test_context_info() {
    setup_context_project
    add_legacy_extras "$CTX_ENC" old
    local output needle
    output=$("$SCRIPT" --info "$CTX_PROJ" 2>&1) || return 1
    for needle in "Session-linked context (2 session(s)" "file-history: 2 item(s)" "todos: 4 item(s)" \
        "tasks: 2 item(s)" "debug: 2 item(s)" "session-env: 2 item(s)" \
        "Legacy per-project directories" "shell-snapshots/$CTX_ENC/"; do
        assert_output_has "$output" "$needle" "Info should report: $needle" || return 1
    done
}

test_prune_keeps_context_dirs() {
    setup_context_project
    local orphan="-orphaned-folder" before
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$orphan"
    echo '{}' > "$MOCK_CLAUDE_DIR/projects/$orphan/$CTX_C.jsonl"
    add_session_context "$CTX_C" c
    add_legacy_extras "$orphan" orphan
    before=$(for d in file-history todos tasks debug session-env shell-snapshots; do snapshot_tree "$MOCK_CLAUDE_DIR/$d"; done)

    "$SCRIPT" --prune -f || return 1

    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$orphan" || return 1
    assert_same_snapshot "$before" \
        "$(for d in file-history todos tasks debug session-env shell-snapshots; do snapshot_tree "$MOCK_CLAUDE_DIR/$d"; done)" \
        "Prune must never touch context directories" || return 1
}

# Assert that command output does not contain a fixed string
assert_output_lacks() {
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

# /work/proj/api and /work/proj-api share one encoded name. Only the sibling
# is indexed and owns the legacy entries; no history folder exists.
test_context_shared_root_legacy_only() {
    local nested="$TEST_DIR/work/proj/api" sibling="$TEST_DIR/work/proj-api"
    local dest="$TEST_DIR/work/dest" archive="$TEST_DIR/api.claudepack" enc output
    mkdir -p "$nested" "$sibling"
    enc=$(encode_path "$sibling")
    assert_eq "$(encode_path "$nested")" "$enc" "Fixture: both paths must share one encoded name" || return 1
    index_project "$sibling"
    add_legacy_extras "$enc" sibling

    assert_refused_before_writes "remove must refuse a root shared with a live sibling" \
        "$SCRIPT" --remove "$nested" -f || return 1
    assert_refused_before_writes "move must refuse a root shared with a live sibling" \
        "$SCRIPT" "$nested" "$dest" -f || return 1
    assert_refused_before_writes "pack must refuse a root shared with a live sibling" \
        "$SCRIPT" --pack "$nested" "$archive" -f || return 1
    assert_not_exists "$archive" "No archive may be written for an ambiguous root" || return 1
    mv "$nested" "$dest"
    assert_refused_before_writes "fix must refuse a root shared with a live sibling" \
        "$SCRIPT" --fix --from "$nested" --to "$dest" -f || return 1
    mv "$dest" "$nested"

    output=$("$SCRIPT" --info "$nested" 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "ambiguous owner" "Info should flag the shared encoded name" || return 1
    assert_output_has "$output" "$sibling" "Info should name the competing project" || return 1
    assert_legacy_extras "$enc" sibling || return 1
    assert_dir_exists "$sibling" || return 1

    # Without a competing live owner the nested path moves cleanly
    rm -rf "$sibling"
    : > "$MOCK_CLAUDE_DIR/history.jsonl"
    "$SCRIPT" "$nested" "$dest" -f || return 1
    assert_legacy_extras "$(encode_path "$dest")" sibling || return 1
    assert_no_legacy_extras "$enc" || return 1
}

# Both paths are indexed and both have transcripts in the one shared folder
test_context_shared_root_dual_indexed() {
    local nested="$TEST_DIR/work/proj/api" sibling="$TEST_DIR/work/proj-api"
    local dest="$TEST_DIR/work/dest" archive="$TEST_DIR/api.claudepack" enc output
    mkdir -p "$nested" "$sibling"
    enc=$(encode_path "$sibling")
    add_session "$enc" "$nested" "$CTX_A.jsonl"
    add_session "$enc" "$sibling" "$CTX_B.jsonl"
    index_project "$nested"
    index_project "$sibling"
    add_session_context "$CTX_A" a
    add_session_context "$CTX_B" b
    add_legacy_extras "$enc" sibling

    assert_refused_before_writes "remove must refuse a shared history folder" \
        "$SCRIPT" --remove "$nested" -f || return 1
    assert_refused_before_writes "move must refuse a shared history folder" \
        "$SCRIPT" "$nested" "$dest" -f || return 1
    assert_refused_before_writes "pack must refuse a shared history folder" \
        "$SCRIPT" --pack "$nested" "$archive" -f || return 1
    assert_not_exists "$archive" "No archive may be written for an ambiguous root" || return 1
    mv "$nested" "$dest"
    assert_refused_before_writes "fix must refuse a shared history folder" \
        "$SCRIPT" --fix --from "$nested" --to "$dest" -f || return 1
    mv "$dest" "$nested"

    output=$("$SCRIPT" --info "$nested" 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "ambiguous owner" "Info should flag the shared history folder" || return 1
    assert_session_context "$CTX_A" present || return 1
    assert_session_context "$CTX_B" present || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$enc/$CTX_B.jsonl" || return 1
    assert_legacy_extras "$enc" sibling || return 1
}

# A same-encoding rename (my_app -> my-app) has no competing owner: the
# destination itself never competes
test_context_same_encoding_fix_not_refused() {
    local old="$TEST_DIR/work/my_app" new="$TEST_DIR/work/my-app" enc
    mkdir -p "$old"
    enc=$(encode_path "$old")
    add_session "$enc" "$old" "$CTX_A.jsonl"
    index_project "$old"
    add_legacy_extras "$enc" same
    mv "$old" "$new"

    "$SCRIPT" --fix --from "$old" --to "$new" -f || return 1
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$new\"" "The index should follow the rename" || return 1
    assert_legacy_extras "$enc" same || return 1
}

# More session IDs than a pipe buffer holds, with the context's session
# sorting first: membership checks must not die of SIGPIPE under pipefail
test_context_unpack_large_session_list() {
    local proj="$TEST_DIR/work/proj" new="$TEST_DIR/work/restored"
    local archive="$TEST_DIR/big.claudepack" enc i id output
    mkdir -p "$proj"
    enc=$(encode_path "$proj")
    add_session "$enc" "$proj" "$CTX_A.jsonl"
    index_project "$proj"
    for ((i = 0; i < 3000; i++)); do
        printf -v id 'f%07d-aaaa-4bbb-8ccc-000000000001' "$i"
        printf '{}\n' > "$MOCK_CLAUDE_DIR/projects/$enc/$id.jsonl"
    done
    mkdir -p "$MOCK_CLAUDE_DIR/debug"
    echo roundtrip > "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt"

    "$SCRIPT" --pack "$proj" "$archive" -f > /dev/null 2>&1 || return 1
    assert_output_has "$(list_archive "$archive")" "session-context/debug/$CTX_A.txt" "The log should be packed" || return 1
    rm "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt"

    output=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "1 item(s) to restore" "Preview should count the log" || return 1
    assert_output_lacks "$output" "unexpected" "Preview must not call the log unexpected" || return 1

    output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_lacks "$output" "unexpected" "Unpack must not call the log unexpected" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" roundtrip "The log should be restored" || return 1
}

# Top-level session-context/ and extra-dirs/ members that are symlinks are
# never followed, in the preview or the restore
test_context_unpack_refuses_symlinked_roots() {
    local stage="$TEST_DIR/linkpack" old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored"
    local output new_enc
    new_enc=$(encode_path "$new")
    stage_minimal_archive "$stage" "$old"
    mkdir -p "$TEST_DIR/outside-ctx/debug" "$TEST_DIR/outside-legacy/debug"
    echo outside > "$TEST_DIR/outside-ctx/debug/$CTX_A.txt"
    echo outside > "$TEST_DIR/outside-legacy/debug/$(encode_path "$old")"
    make_test_symlink "$TEST_DIR/outside-ctx" "$stage/session-context" || return $?
    make_test_symlink "$TEST_DIR/outside-legacy" "$stage/extra-dirs" || return $?
    write_archive "$stage" "$TEST_DIR/link.claudepack" "$old"

    output=$("$SCRIPT" --unpack "$TEST_DIR/link.claudepack" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_lacks "$output" "to restore" "Preview must not count context behind a symlinked root" || return 1
    assert_output_lacks "$output" "debug/$new_enc" "Preview must not list legacy entries behind a symlinked root" || return 1

    output=$("$SCRIPT" --unpack "$TEST_DIR/link.claudepack" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "symlink" "Unpack should warn about the symlinked root" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" "Context behind a symlinked root must not be restored" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/debug/$new_enc" "Legacy entries behind a symlinked root must not be restored" || return 1
    assert_exists "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" "The rest of the archive should unpack" || return 1
}

# Replace a staged or local <id>.jsonl with a directory or a dangling symlink
make_fake_transcript() {
    local kind="$1" path="$2"
    rm -rf "$path"
    if [[ "$kind" == dir ]]; then
        mkdir -p "$path"
    else
        make_test_symlink absent "$path"
    fi
}

# Only a regular transcript proves that a session belongs to the project
test_context_fake_transcripts_not_evidence() {
    local proj="$TEST_DIR/work/proj" old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored"
    local kind enc stage output rc
    enc=$(encode_path "$proj")
    for kind in dir link; do
        # Local history folder: info, pack and remove
        mkdir -p "$proj" "$MOCK_CLAUDE_DIR/projects/$enc" "$MOCK_CLAUDE_DIR/debug"
        index_project "$proj"
        rc=0
        make_fake_transcript "$kind" "$MOCK_CLAUDE_DIR/projects/$enc/$CTX_A.jsonl" || rc=$?
        [[ $rc -eq 0 ]] || return $rc
        echo local > "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt"

        output=$("$SCRIPT" --info "$proj" 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_has "$output" "Session-linked context: none found" "Info must not count a fake $kind transcript" || return 1
        "$SCRIPT" --pack "$proj" "$TEST_DIR/$kind.claudepack" -f > /dev/null 2>&1 || return 1
        assert_output_lacks "$(list_archive "$TEST_DIR/$kind.claudepack")" "session-context/" \
            "Pack must not include context for a fake $kind transcript" || return 1
        "$SCRIPT" --remove "$proj" -f > /dev/null 2>&1 || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" local \
            "Remove must keep context of a fake $kind transcript" || return 1
        rm -f "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt"

        # Archive: a fake transcript does not authorize a restore
        stage="$TEST_DIR/fake-$kind"
        stage_minimal_archive "$stage" "$old"
        rc=0
        make_fake_transcript "$kind" "$stage/sessions/$CTX_A.jsonl" || rc=$?
        [[ $rc -eq 0 ]] || return $rc
        mkdir -p "$stage/session-context/debug"
        echo archived > "$stage/session-context/debug/$CTX_A.txt"
        write_archive "$stage" "$TEST_DIR/fake-$kind.claudepack" "$old"
        output=$("$SCRIPT" --unpack "$TEST_DIR/fake-$kind.claudepack" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_lacks "$output" "1 item(s) to restore" "Preview must not count context of a fake $kind transcript" || return 1
        output=$("$SCRIPT" --unpack "$TEST_DIR/fake-$kind.claudepack" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" "Unpack must not restore context of a fake $kind transcript" || return 1
        rm -rf "$new" "$MOCK_CLAUDE_DIR/projects/$(encode_path "$new")"
    done
}

# A session also referenced from a folder whose name starts with two dots
# keeps its context on remove (transcript and subagent folder forms)
test_context_remove_keeps_dotdot_shared_session() {
    local form owner
    for form in transcript subdir; do
        setup_context_project
        owner="$MOCK_CLAUDE_DIR/projects/..other"
        rm -rf "$owner"
        mkdir -p "$owner"
        if [[ "$form" == transcript ]]; then
            echo '{}' > "$owner/$CTX_A.jsonl"
        else
            mkdir -p "$owner/$CTX_A"
        fi
        "$SCRIPT" --remove "$CTX_PROJ" -f > /dev/null 2>&1 || return 1
        assert_session_context "$CTX_A" present || { echo "  ($form form in ..other)"; return 1; }
        assert_session_context "$CTX_B" absent || return 1
        assert_dir_exists "$owner" || return 1
        rm -rf "$owner"
    done
}

# Entries that contain a symlink are skipped already in the pack plan, so
# the preview counts exactly what the archive will hold
test_context_pack_preview_skips_symlinks() {
    setup_context_project
    local archive="$TEST_DIR/ctx.claudepack" output
    make_test_symlink 1.json "$MOCK_CLAUDE_DIR/tasks/$CTX_A/link" || return $?

    output=$("$SCRIPT" --pack "$CTX_PROJ" "$archive" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "contains a symlink" "Preview should warn about the skipped entry" || return 1
    assert_output_has "$output" "11 item(s) for 2 session(s)" "Preview should not count the skipped entry" || return 1
    assert_output_has "$output" "tasks: 1 item(s)" "Preview should count only the safe tasks entry" || return 1

    "$SCRIPT" --pack "$CTX_PROJ" "$archive" -f > /dev/null 2>&1 || return 1
    assert_output_has "$(cd "$TEST_DIR" && tar -xzOf ctx.claudepack manifest.json)" '"entries": 11' \
        "The manifest should match the preview" || return 1
}

# A failed unpack removes the context it restored and the context parent
# directories it created, and nothing else
test_context_unpack_rollback_removes_new_parents() {
    setup_context_project
    add_legacy_extras "$CTX_ENC" old
    local archive="$TEST_DIR/ctx.claudepack" new="$TEST_DIR/work/restored" before
    "$SCRIPT" --pack "$CTX_PROJ" "$archive" -f > /dev/null 2>&1 || return 1

    # Pre-existing parents (debug/, shell-snapshots/) with entries to keep;
    # file-history/, todos/, tasks/ and session-env/ do not exist yet
    rm -rf "$MOCK_CLAUDE_DIR/file-history" "$MOCK_CLAUDE_DIR/todos" "$MOCK_CLAUDE_DIR/tasks" \
        "$MOCK_CLAUDE_DIR/session-env" "$MOCK_CLAUDE_DIR/debug/$CTX_ENC" \
        "$MOCK_CLAUDE_DIR/shell-snapshots/$CTX_ENC" "$MOCK_CLAUDE_DIR/debug/$CTX_B.txt"
    echo local > "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt"
    # Force a failure after the context restore: appending to the history
    # index fails when it is a directory (also as root)
    rm "$MOCK_CLAUDE_DIR/history.jsonl"
    mkdir "$MOCK_CLAUDE_DIR/history.jsonl"
    before=$(snapshot_claude)

    if "$SCRIPT" --unpack "$archive" "$new" -f; then
        echo "  Assertion failed: unpack should fail when the history index cannot be written"
        return 1
    fi
    assert_same_snapshot "$before" "$(snapshot_claude)" \
        "Rollback should restore the Claude dir byte for byte, without new empty parents" || return 1
    assert_not_exists "$new" || return 1
}

# The unpack preview shows a regular legacy file without a trailing slash
test_context_unpack_preview_regular_legacy_file() {
    setup_context_project
    local archive="$TEST_DIR/ctx.claudepack" new="$TEST_DIR/work/restored" new_enc output
    new_enc=$(encode_path "$new")
    echo "legacy log" > "$MOCK_CLAUDE_DIR/debug/$CTX_ENC"
    "$SCRIPT" --pack "$CTX_PROJ" "$archive" -f > /dev/null 2>&1 || return 1
    rm "$MOCK_CLAUDE_DIR/debug/$CTX_ENC"

    output=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
    if ! grep -qx -- "  debug/$new_enc" <<< "$output"; then
        echo "  Assertion failed: a regular legacy file must be shown without a trailing slash"
        printf '%s\n' "$output" | sed 's/^/    /'
        return 1
    fi
    "$SCRIPT" --unpack "$archive" "$new" -f > /dev/null 2>&1 || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$new_enc" 2>/dev/null)" "legacy log" "The legacy file should be restored" || return 1
}

# QA v2: on a case-insensitive filesystem /work/proj/api and /work/Proj-api
# encode to -...-proj-api and -...-Proj-api, two names that address the same
# legacy entries. No history folder exists, so only the legacy entries
# prove that the live sibling owns them.
setup_case_alias_legacy() {
    CASE_NESTED="$TEST_DIR/work/proj/api"
    CASE_SIBLING="$TEST_DIR/work/Proj-api"
    mkdir -p "$CASE_NESTED" "$CASE_SIBLING"
    CASE_SIB_ENC=$(encode_path "$CASE_SIBLING")
    index_project "$CASE_SIBLING"
    add_legacy_extras "$CASE_SIB_ENC" sibling
}

# Refusals for both case-alias variants: nothing may change, no archive
assert_case_alias_refusals() {
    local dest="$TEST_DIR/work/dest" archive="$TEST_DIR/api.claudepack" output
    assert_refused_before_writes "remove must refuse case-aliased legacy entries of a live sibling" \
        "$SCRIPT" --remove "$CASE_NESTED" -f || return 1
    assert_refused_before_writes "move must refuse case-aliased legacy entries of a live sibling" \
        "$SCRIPT" "$CASE_NESTED" "$dest" -f || return 1
    assert_refused_before_writes "pack must refuse case-aliased legacy entries of a live sibling" \
        "$SCRIPT" --pack "$CASE_NESTED" "$archive" -f || return 1
    assert_not_exists "$archive" "No archive may be written for an ambiguous root" || return 1
    mv "$CASE_NESTED" "$dest"
    assert_refused_before_writes "fix must refuse case-aliased legacy entries of a live sibling" \
        "$SCRIPT" --fix --from "$CASE_NESTED" --to "$dest" -f || return 1
    mv "$dest" "$CASE_NESTED"

    output=$("$SCRIPT" --info "$CASE_NESTED" 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "ambiguous owner" "Info should flag the case-aliased legacy entries" || return 1
    assert_output_has "$output" "$CASE_SIBLING" "Info should name the competing project" || return 1
    assert_legacy_extras "$CASE_SIB_ENC" sibling || return 1
    assert_dir_exists "$CASE_SIBLING" || return 1
}

test_context_case_alias_legacy_only() {
    if ! fs_is_case_insensitive; then
        log_skip "Filesystem is case-sensitive, skipping"
        return 0
    fi
    setup_case_alias_legacy
    assert_eq "$(encode_path "$CASE_NESTED")" "$(encode_path "$TEST_DIR/work/proj-api")" \
        "Fixture: the nested path must encode to the lower-case name" || return 1
    assert_case_alias_refusals
}

test_context_case_alias_dual_indexed() {
    if ! fs_is_case_insensitive; then
        log_skip "Filesystem is case-sensitive, skipping"
        return 0
    fi
    setup_case_alias_legacy
    index_project "$CASE_NESTED"
    assert_case_alias_refusals || return 1

    # Automatic fix: the nested project moved to /work/new/api, the only
    # match; the sibling's entries must not follow it
    mkdir -p "$TEST_DIR/work/new"
    mv "$CASE_NESTED" "$TEST_DIR/work/new/api"
    assert_refused_before_writes "automatic fix must refuse case-aliased legacy entries of a live sibling" \
        "$SCRIPT" --fix -f || return 1
    assert_legacy_extras "$CASE_SIB_ENC" sibling || return 1
    assert_no_legacy_extras "$(encode_path "$TEST_DIR/work/new/api")" || return 1
}

# On a case-sensitive filesystem the two names are different entries: the
# nested project's own legacy entries move and the sibling's stay
test_context_case_names_distinct_when_case_sensitive() {
    if fs_is_case_insensitive; then
        log_skip "Filesystem is case-insensitive, skipping"
        return 0
    fi
    local nested="$TEST_DIR/work/proj/api" sibling="$TEST_DIR/work/Proj-api" dest="$TEST_DIR/work/dest"
    mkdir -p "$nested" "$sibling"
    index_project "$sibling"
    index_project "$nested"
    add_legacy_extras "$(encode_path "$sibling")" sibling
    add_legacy_extras "$(encode_path "$nested")" nested
    "$SCRIPT" "$nested" "$dest" -f || return 1
    assert_legacy_extras "$(encode_path "$sibling")" sibling || return 1
    assert_legacy_extras "$(encode_path "$dest")" nested || return 1
}

# QA v2: moving or fixing /work/dest to /work/proj/api must not merge its
# legacy entries into those of the unrelated live project /work/proj-api
setup_destination_owner() {
    DST_SOURCE="$TEST_DIR/work/dest"
    DST_TARGET="$TEST_DIR/work/proj/api"
    DST_OWNER="$TEST_DIR/work/proj-api"
    mkdir -p "$DST_SOURCE" "$DST_OWNER" "$TEST_DIR/work/proj"
    index_project "$DST_OWNER"
    index_project "$DST_SOURCE"
    DST_OWNER_ENC=$(encode_path "$DST_OWNER")
    mkdir -p "$MOCK_CLAUDE_DIR/debug/$DST_OWNER_ENC" "$MOCK_CLAUDE_DIR/debug/$(encode_path "$DST_SOURCE")"
    echo other > "$MOCK_CLAUDE_DIR/debug/$DST_OWNER_ENC/other"
    echo own > "$MOCK_CLAUDE_DIR/debug/$(encode_path "$DST_SOURCE")/own"
}

test_extra_dirs_refuse_third_party_destination_owner() {
    local output
    setup_destination_owner
    assert_refused_before_writes "move must refuse to merge into a live third party's legacy entry" \
        "$SCRIPT" "$DST_SOURCE" "$DST_TARGET" -f || return 1
    output=$("$SCRIPT" "$DST_SOURCE" "$DST_TARGET" -f 2>&1) || true
    assert_output_has "$output" "$DST_OWNER" "The refusal should name the live owner" || return 1

    mv "$DST_SOURCE" "$DST_TARGET"
    assert_refused_before_writes "fix must refuse to merge into a live third party's legacy entry" \
        "$SCRIPT" --fix --from "$DST_SOURCE" --to "$DST_TARGET" -f || return 1
    assert_eq "$(ls "$MOCK_CLAUDE_DIR/debug/$DST_OWNER_ENC")" other "The owner's entry must stay its own" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$(encode_path "$DST_SOURCE")/own")" own "The source entry must stay" || return 1
}

# Controls: a destination legacy entry that belongs to the destination path
# itself (an earlier project at that path) is merged as before, also when
# no third party is involved
test_extra_dirs_destination_own_entry_merges() {
    local op src="$TEST_DIR/work/src" dest="$TEST_DIR/work/dest" dest_enc
    dest_enc=$(encode_path "$dest")
    for op in move fix; do
        rm -rf "$TEST_DIR/work" "$MOCK_CLAUDE_DIR/debug"
        : > "$MOCK_CLAUDE_DIR/history.jsonl"
        mkdir -p "$src" "$MOCK_CLAUDE_DIR/debug/$dest_enc" "$MOCK_CLAUDE_DIR/debug/$(encode_path "$src")"
        index_project "$src"
        index_project "$dest"
        echo earlier > "$MOCK_CLAUDE_DIR/debug/$dest_enc/earlier"
        echo own > "$MOCK_CLAUDE_DIR/debug/$(encode_path "$src")/own"
        if [[ "$op" == move ]]; then
            "$SCRIPT" "$src" "$dest" -f || return 1
        else
            mv "$src" "$dest"
            "$SCRIPT" --fix --from "$src" --to "$dest" -f || return 1
        fi
        assert_eq "$(ls "$MOCK_CLAUDE_DIR/debug/$dest_enc" | tr '\n' ' ')" "earlier own " \
            "$op should merge into the destination's own legacy entry" || return 1
    done
}

# QA v2: a crafted archive whose sessions/<id>.jsonl is a hard link record
# (tar type h) is not a regular transcript; preview and restore must agree
test_context_unpack_hardlink_transcript() {
    local stage="$TEST_DIR/hardpack" old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored"
    local archive="$TEST_DIR/hard.claudepack" preview output
    stage_minimal_archive "$stage" "$old"
    rm "$stage/sessions/$CTX_A.jsonl"
    if ! ln "$stage/project/README.md" "$stage/sessions/$CTX_A.jsonl" 2>/dev/null; then
        log_skip "Hard links are unavailable, skipping"
        return 0
    fi
    mkdir -p "$stage/session-context/debug"
    echo archived > "$stage/session-context/debug/$CTX_A.txt"
    write_archive "$stage" "$archive" "$old"
    if ! (cd "$TEST_DIR" && tar -tvzf hard.claudepack) | grep -q "^h.*sessions/$CTX_A\.jsonl"; then
        log_skip "tar did not store a hard link record, skipping"
        return 0
    fi

    preview=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$preview"; return 1; }
    assert_output_lacks "$preview" "to restore" "Preview must not count context of a hard-linked transcript" || return 1
    assert_output_has "$preview" "unexpected archive entry: session-context/debug/$CTX_A.txt" \
        "Preview should call the log unexpected" || return 1

    output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "unexpected archive entry: session-context/debug/$CTX_A.txt" \
        "Unpack should call the log unexpected, like the preview" || return 1
    assert_output_has "$output" "Restored 0 session-linked context item(s)" \
        "Unpack should restore what the preview announced" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" "The log of a hard-linked transcript must not be restored" || return 1
}

# Control: a native pack of two locally hard-linked transcripts stores
# regular members and restores the context of both sessions
test_context_pack_unpack_local_hardlinks() {
    setup_context_project
    local archive="$TEST_DIR/ctx.claudepack" new="$TEST_DIR/work/restored" output
    rm "$MOCK_CLAUDE_DIR/projects/$CTX_ENC/$CTX_B.jsonl"
    if ! ln "$MOCK_CLAUDE_DIR/projects/$CTX_ENC/$CTX_A.jsonl" "$MOCK_CLAUDE_DIR/projects/$CTX_ENC/$CTX_B.jsonl" 2>/dev/null; then
        log_skip "Hard links are unavailable, skipping"
        return 0
    fi
    "$SCRIPT" --pack "$CTX_PROJ" "$archive" -f > /dev/null 2>&1 || return 1
    rm "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" "$MOCK_CLAUDE_DIR/debug/$CTX_B.txt"

    output=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "2 item(s) to restore" "Preview should count both logs" || return 1
    output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "Restored 2 session-linked context item(s)" "Unpack should restore both logs" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" "a debug" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_B.txt" 2>/dev/null)" "b debug" || return 1
}

# QA v3 Case A: moving or fixing /work/proj to /work/dest maps the nested
# project proj/api/service to dest/api/service, whose encoded name is that
# of the unrelated live project dest/api-service. Its legacy entry must not
# take the nested project's data, although it lies in the destination tree.
setup_nested_destination_sibling() {
    local w="$TEST_DIR/work"
    NDS_SOURCE="$w/proj"
    NDS_DEST="$w/dest"
    NDS_NESTED="$w/proj/api/service"
    NDS_SIBLING="$w/dest/api-service"
    mkdir -p "$NDS_NESTED" "$w/proj/api-service"
    index_project "$NDS_SOURCE"
    index_project "$NDS_NESTED"
    index_project "$NDS_SIBLING"
    add_session "$(encode_path "$NDS_NESTED")" "$NDS_NESTED" "$CTX_A.jsonl"
    NDS_NESTED_ENC=$(encode_path "$NDS_NESTED")
    NDS_SIBLING_ENC=$(encode_path "$NDS_SIBLING")
    add_legacy_extras "$NDS_NESTED_ENC" nested
    add_legacy_extras "$NDS_SIBLING_ENC" sibling
}

test_extra_dirs_refuse_nested_destination_sibling_owner() {
    local output
    setup_nested_destination_sibling
    assert_eq "$(encode_path "$NDS_DEST/api/service")" "$NDS_SIBLING_ENC" \
        "Fixture: the mapped nested destination must share the sibling's encoded name" || return 1
    assert_refused_before_writes "move must refuse to merge a nested entry into a live sibling's legacy entry" \
        "$SCRIPT" "$NDS_SOURCE" "$NDS_DEST" -f || return 1
    output=$("$SCRIPT" "$NDS_SOURCE" "$NDS_DEST" -f 2>&1) || true
    assert_output_has "$output" "$NDS_SIBLING" "The move refusal should name the live owner" || return 1

    mv "$NDS_SOURCE" "$NDS_DEST"
    assert_dir_exists "$NDS_SIBLING" "Fixture: the sibling must be a live directory for the fix" || return 1
    assert_refused_before_writes "fix must refuse to merge a nested entry into a live sibling's legacy entry" \
        "$SCRIPT" --fix --from "$NDS_SOURCE" --to "$NDS_DEST" -f || return 1
    output=$("$SCRIPT" --fix --from "$NDS_SOURCE" --to "$NDS_DEST" -f 2>&1) || true
    assert_output_has "$output" "$NDS_SIBLING" "The fix refusal should name the live owner" || return 1
    assert_legacy_extras "$NDS_NESTED_ENC" nested || return 1
    assert_legacy_extras "$NDS_SIBLING_ENC" sibling || return 1
}

# QA v3 Case B: /work/proj and its child /work/proj/api are both indexed
# with legacy entries but have no history folders, so the child is not part
# of the plan and its entry stays. Moving or fixing proj to proj-api would
# merge the root's entry into the child's (same encoded name).
setup_unmigrated_child_at_new_root() {
    UCR_SOURCE="$TEST_DIR/work/proj"
    UCR_CHILD="$TEST_DIR/work/proj/api"
    UCR_DEST="$TEST_DIR/work/proj-api"
    mkdir -p "$UCR_CHILD"
    index_project "$UCR_SOURCE"
    index_project "$UCR_CHILD"
    UCR_SOURCE_ENC=$(encode_path "$UCR_SOURCE")
    UCR_CHILD_ENC=$(encode_path "$UCR_CHILD")
    add_legacy_extras "$UCR_SOURCE_ENC" root
    add_legacy_extras "$UCR_CHILD_ENC" child
}

test_extra_dirs_refuse_unmigrated_child_at_new_root() {
    local output
    setup_unmigrated_child_at_new_root
    assert_eq "$(encode_path "$UCR_DEST")" "$UCR_CHILD_ENC" \
        "Fixture: the new root must share the child's encoded name" || return 1
    assert_refused_before_writes "move must refuse to merge the root entry into an unmigrated child's entry" \
        "$SCRIPT" "$UCR_SOURCE" "$UCR_DEST" -f || return 1
    output=$("$SCRIPT" "$UCR_SOURCE" "$UCR_DEST" -f 2>&1) || true
    assert_output_has "$output" "$UCR_CHILD" "The move refusal should name the child" || return 1

    mv "$UCR_SOURCE" "$UCR_DEST"
    assert_refused_before_writes "fix must refuse to merge the root entry into an unmigrated child's entry" \
        "$SCRIPT" --fix --from "$UCR_SOURCE" --to "$UCR_DEST" -f || return 1
    output=$("$SCRIPT" --fix --from "$UCR_SOURCE" --to "$UCR_DEST" -f 2>&1) || true
    assert_output_has "$output" "$UCR_CHILD" "The fix refusal should name the child" || return 1
    assert_legacy_extras "$UCR_SOURCE_ENC" root || return 1
    assert_legacy_extras "$UCR_CHILD_ENC" child || return 1
}

# Control: a nested project whose mapped destination already has its own
# legacy entry (an earlier project at exactly that path) merges into it
test_extra_dirs_nested_destination_own_entry_merges() {
    local op w="$TEST_DIR/work" src nested dest target nested_enc target_enc
    src="$w/proj"
    nested="$w/proj/api/service"
    dest="$w/dest"
    target="$w/dest/api/service"
    nested_enc=$(encode_path "$nested")
    target_enc=$(encode_path "$target")
    for op in move fix; do
        rm -rf "$w" "$MOCK_CLAUDE_DIR/debug" "$MOCK_CLAUDE_DIR/projects"
        mkdir -p "$MOCK_CLAUDE_DIR/projects"
        : > "$MOCK_CLAUDE_DIR/history.jsonl"
        mkdir -p "$nested" "$MOCK_CLAUDE_DIR/debug/$nested_enc" "$MOCK_CLAUDE_DIR/debug/$target_enc"
        index_project "$src"
        index_project "$nested"
        index_project "$target"
        add_session "$nested_enc" "$nested" "$CTX_A.jsonl"
        echo incoming > "$MOCK_CLAUDE_DIR/debug/$nested_enc/own"
        echo earlier > "$MOCK_CLAUDE_DIR/debug/$target_enc/earlier"
        if [[ "$op" == move ]]; then
            "$SCRIPT" "$src" "$dest" -f || return 1
        else
            mv "$src" "$dest"
            "$SCRIPT" --fix --from "$src" --to "$dest" -f || return 1
        fi
        assert_eq "$(ls "$MOCK_CLAUDE_DIR/debug/$target_enc" | tr '\n' ' ')" "earlier own " \
            "$op should merge the nested entry into its own mapped destination entry" || return 1
        assert_not_exists "$MOCK_CLAUDE_DIR/debug/$nested_enc" "$op should migrate the nested entry" || return 1
    done
}

# QA v3: an unrelated regular member whose name ends in " sessions/<id>.jsonl"
# must not make a hard link record sessions/<id>.jsonl count as a regular
# transcript. Preview and restore must behave like the plain hard link case.
test_context_unpack_hardlink_transcript_name_suffix() {
    local variant stage old="$TEST_DIR/work/orig" new archive preview output w
    for variant in "project/example sessions" "sessions/sub sessions"; do
        rm -rf "$TEST_DIR/hardpack" "$TEST_DIR/work" "$MOCK_CLAUDE_DIR/debug" "$MOCK_CLAUDE_DIR/projects"
        mkdir -p "$MOCK_CLAUDE_DIR/projects"
        : > "$MOCK_CLAUDE_DIR/history.jsonl"
        stage="$TEST_DIR/hardpack"
        new="$TEST_DIR/work/restored"
        archive="$TEST_DIR/hard.claudepack"
        rm -f "$archive"
        stage_minimal_archive "$stage" "$old"
        echo '{}' > "$stage/project/marker"
        rm "$stage/sessions/$CTX_A.jsonl"
        if ! ln "$stage/project/marker" "$stage/sessions/$CTX_A.jsonl" 2>/dev/null; then
            log_skip "Hard links are unavailable, skipping"
            return 0
        fi
        mkdir -p "$stage/$variant" "$stage/session-context/debug"
        echo unrelated > "$stage/$variant/$CTX_A.jsonl"
        echo archived > "$stage/session-context/debug/$CTX_A.txt"
        write_archive "$stage" "$archive" "$old"
        if ! (cd "$TEST_DIR" && tar -tvzf hard.claudepack) | grep -q "^h.* sessions/$CTX_A\.jsonl link to"; then
            log_skip "tar did not store a hard link record, skipping"
            return 0
        fi
        if ! (cd "$TEST_DIR" && tar -tzf hard.claudepack) | grep -qxF -- "$variant/$CTX_A.jsonl"; then
            echo "  Assertion failed: fixture must hold the regular member $variant/$CTX_A.jsonl"
            return 1
        fi

        preview=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$preview"; return 1; }
        w="unexpected archive entry: session-context/debug/$CTX_A.txt"
        assert_output_lacks "$preview" "to restore" "[$variant] Preview must not count context of a hard-linked transcript" || return 1
        assert_output_has "$preview" "$w" "[$variant] Preview should call the log unexpected" || return 1

        output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_eq "$(grep -cF -- "$w" <<< "$output")" "2" \
            "[$variant] Unpack should warn in its preview and its restore, like the plain case" || return 1
        assert_output_has "$output" "Restored 0 session-linked context item(s)" \
            "[$variant] Unpack should restore what the preview announced" || return 1
        assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" \
            "[$variant] The log of a hard-linked transcript must not be restored" || return 1
    done
}

# Empty the mock Claude dir's history, index and legacy entries, and the
# work tree, between the cases of one test
reset_extra_dirs_fixture() {
    local extra
    rm -rf "$TEST_DIR/work" "$MOCK_CLAUDE_DIR/projects"
    for extra in $LEGACY_EXTRA_DIRS; do
        rm -rf "${MOCK_CLAUDE_DIR:?}/$extra"
    done
    mkdir -p "$MOCK_CLAUDE_DIR/projects"
    : > "$MOCK_CLAUDE_DIR/history.jsonl"
}

# QA v4: the live nested project proj/api/service (on disk and indexed)
# also records the obsolete cwd proj/api-service (gone and unindexed), in
# the same transcript ($1 = same) or in another one ($1 = separate). Both
# encode to the nested history folder. Moving or fixing proj to dest maps
# the obsolete path to the live, indexed sibling dest/api-service.
setup_stale_cwd_sibling() {
    local layout="$1" w="$TEST_DIR/work"
    SCS_SOURCE="$w/proj"
    SCS_DEST="$w/dest"
    SCS_NESTED="$w/proj/api/service"
    SCS_STALE="$w/proj/api-service"
    SCS_SIBLING="$w/dest/api-service"
    mkdir -p "$SCS_NESTED"
    index_project "$SCS_SOURCE"
    index_project "$SCS_NESTED"
    index_project "$SCS_SIBLING"
    SCS_NESTED_ENC=$(encode_path "$SCS_NESTED")
    SCS_SIBLING_ENC=$(encode_path "$SCS_SIBLING")
    add_session "$SCS_NESTED_ENC" "$SCS_NESTED" "$CTX_A.jsonl"
    if [[ "$layout" == same ]]; then
        printf '{"type":"session","cwd":"%s"}\n' "$(json_esc "$SCS_STALE")" \
            >> "$MOCK_CLAUDE_DIR/projects/$SCS_NESTED_ENC/$CTX_A.jsonl"
    else
        add_session "$SCS_NESTED_ENC" "$SCS_STALE" "$CTX_B.jsonl"
    fi
    add_legacy_extras "$SCS_NESTED_ENC" nested
    add_legacy_extras "$SCS_SIBLING_ENC" sibling
}

# The stale cwd must not exempt the sibling from the destination owner
# check: current evidence (the indexed, existing proj/api/service) names
# the only project of the pair
test_extra_dirs_refuse_stale_cwd_sibling_exemption() {
    local layout op output
    for layout in same separate; do
        for op in move fix; do
            reset_extra_dirs_fixture
            setup_stale_cwd_sibling "$layout"
            assert_eq "$(encode_path "$SCS_STALE")" "$SCS_NESTED_ENC" \
                "Fixture: the stale cwd must encode to the nested history folder" || return 1
            assert_eq "$(encode_path "$SCS_DEST/api/service")" "$SCS_SIBLING_ENC" \
                "Fixture: the mapped nested destination must share the sibling's encoded name" || return 1
            if [[ "$op" == move ]]; then
                assert_refused_before_writes "[$layout] move must not let a stale cwd exempt a live sibling" \
                    "$SCRIPT" "$SCS_SOURCE" "$SCS_DEST" -f || return 1
                output=$("$SCRIPT" "$SCS_SOURCE" "$SCS_DEST" -f 2>&1) || true
            else
                mv "$SCS_SOURCE" "$SCS_DEST"
                mkdir -p "$SCS_SIBLING"
                assert_refused_before_writes "[$layout] fix must not let a stale cwd exempt a live sibling" \
                    "$SCRIPT" --fix --from "$SCS_SOURCE" --to "$SCS_DEST" -f || return 1
                output=$("$SCRIPT" --fix --from "$SCS_SOURCE" --to "$SCS_DEST" -f 2>&1) || true
            fi
            assert_output_has "$output" "$SCS_SIBLING" "[$layout] The $op refusal should name the live owner" || return 1
            assert_legacy_extras "$SCS_NESTED_ENC" nested || return 1
            assert_legacy_extras "$SCS_SIBLING_ENC" sibling || return 1
        done
    done
}

# After a manual mv only cwd evidence is left. One unindexed cwd
# (proj/api/service) identifies the pair and merges into its mapped
# destination entry; two distinct unindexed cwd values (plus
# proj/api-service, same encoded name) are ambiguous and refused before
# any write.
test_extra_dirs_fix_cwd_only_nested_pair() {
    local kind w="$TEST_DIR/work" src nested stale dest target nested_enc target_enc output
    src="$w/proj"
    nested="$w/proj/api/service"
    stale="$w/proj/api-service"
    dest="$w/dest"
    target="$w/dest/api/service"
    nested_enc=$(encode_path "$nested")
    target_enc=$(encode_path "$target")
    for kind in single ambiguous; do
        reset_extra_dirs_fixture
        mkdir -p "$nested" "$MOCK_CLAUDE_DIR/debug/$nested_enc" "$MOCK_CLAUDE_DIR/debug/$target_enc"
        index_project "$src"
        add_session "$nested_enc" "$nested" "$CTX_A.jsonl"
        if [[ "$kind" == ambiguous ]]; then
            printf '{"type":"session","cwd":"%s"}\n' "$(json_esc "$stale")" \
                >> "$MOCK_CLAUDE_DIR/projects/$nested_enc/$CTX_A.jsonl"
        fi
        echo incoming > "$MOCK_CLAUDE_DIR/debug/$nested_enc/own"
        echo earlier > "$MOCK_CLAUDE_DIR/debug/$target_enc/earlier"
        mv "$src" "$dest"
        if [[ "$kind" == single ]]; then
            "$SCRIPT" --fix --from "$src" --to "$dest" -f || return 1
            assert_eq "$(ls "$MOCK_CLAUDE_DIR/debug/$target_enc" | tr '\n' ' ')" "earlier own " \
                "A single cwd-only pair should merge into its mapped destination entry" || return 1
            assert_not_exists "$MOCK_CLAUDE_DIR/debug/$nested_enc" "The nested entry should be migrated" || return 1
        else
            assert_refused_before_writes "fix must refuse an ambiguous cwd-only nested pair" \
                "$SCRIPT" --fix --from "$src" --to "$dest" -f || return 1
            output=$("$SCRIPT" --fix --from "$src" --to "$dest" -f 2>&1) || true
            assert_output_has "$output" "Cannot attribute legacy context entry" \
                "The refusal should say the pair cannot be attributed" || return 1
            assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$nested_enc/own")" incoming "The source entry must stay" || return 1
            assert_eq "$(ls "$MOCK_CLAUDE_DIR/debug/$target_enc")" earlier "The destination entry must stay" || return 1
        fi
    done
}

# QA v4: a directory "<id>.jsonl copy/" beside a regular transcript is
# another member, not a record of the transcript: a native pack and unpack
# must still restore the session's context
test_context_pack_unpack_transcript_name_sibling_dir() {
    setup_context_project
    local archive="$TEST_DIR/ctx.claudepack" new="$TEST_DIR/work/restored" output
    mkdir "$MOCK_CLAUDE_DIR/projects/$CTX_ENC/$CTX_A.jsonl copy"
    echo notes > "$MOCK_CLAUDE_DIR/projects/$CTX_ENC/$CTX_A.jsonl copy/notes"
    "$SCRIPT" --pack "$CTX_PROJ" "$archive" -f > /dev/null 2>&1 || return 1
    assert_output_has "$(list_archive "$archive")" "sessions/$CTX_A.jsonl copy/notes" \
        "Fixture: the archive should hold the sibling directory" || return 1
    rm "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" "$MOCK_CLAUDE_DIR/debug/$CTX_B.txt"

    output=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "2 item(s) to restore" "Preview should count both logs" || return 1
    assert_output_lacks "$output" "unexpected archive entry" "Preview must not call a log unexpected" || return 1
    output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "Restored 2 session-linked context item(s)" "Unpack should restore both logs" || return 1
    assert_output_lacks "$output" "unexpected archive entry" "Unpack must not call a log unexpected" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" "a debug" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_B.txt" 2>/dev/null)" "b debug" || return 1
}

# QA v4: neither a symlink "<id>.jsonl backup" nor a directory
# "<id>.jsonl copy/" beside the regular transcript suppresses its context
test_context_unpack_transcript_name_siblings() {
    local variant stage old="$TEST_DIR/work/orig" new archive verbose output
    for variant in symlink directory; do
        rm -rf "$TEST_DIR/sibpack" "$TEST_DIR/work" "$MOCK_CLAUDE_DIR/debug" "$MOCK_CLAUDE_DIR/projects"
        mkdir -p "$MOCK_CLAUDE_DIR/projects"
        : > "$MOCK_CLAUDE_DIR/history.jsonl"
        stage="$TEST_DIR/sibpack"
        new="$TEST_DIR/work/restored"
        archive="$TEST_DIR/sib.claudepack"
        rm -f "$archive"
        stage_minimal_archive "$stage" "$old"
        mkdir -p "$stage/session-context/debug"
        echo archived > "$stage/session-context/debug/$CTX_A.txt"
        if [[ "$variant" == symlink ]]; then
            if ! ln -s ../project/README.md "$stage/sessions/$CTX_A.jsonl backup" 2>/dev/null || \
                [[ ! -L "$stage/sessions/$CTX_A.jsonl backup" ]]; then
                log_skip "Symlinks are unavailable, skipping"
                return 0
            fi
        else
            mkdir "$stage/sessions/$CTX_A.jsonl copy"
            echo notes > "$stage/sessions/$CTX_A.jsonl copy/notes"
        fi
        write_archive "$stage" "$archive" "$old"
        verbose=$(cd "$TEST_DIR" && LC_ALL=C tar -tvzf sib.claudepack)
        if [[ "$variant" == symlink ]] && ! grep -q "^l.* sessions/$CTX_A\.jsonl backup -> " <<< "$verbose"; then
            echo "  Assertion failed: fixture must hold the symlink sessions/$CTX_A.jsonl backup"
            return 1
        fi
        if [[ "$variant" == directory ]] && ! grep -q "^d.* sessions/$CTX_A\.jsonl copy/\$" <<< "$verbose"; then
            echo "  Assertion failed: fixture must hold the directory sessions/$CTX_A.jsonl copy/"
            return 1
        fi

        output=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_has "$output" "1 item(s) to restore" "[$variant] Preview should count the log" || return 1
        assert_output_lacks "$output" "unexpected archive entry" "[$variant] Preview must not call the log unexpected" || return 1
        output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_has "$output" "Restored 1 session-linked context item(s)" "[$variant] Unpack should restore the log" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" archived \
            "[$variant] The restored log should hold the archived bytes" || return 1
    done
}

# Run tar mode $2 on archive $3 with the members $4... recorded under the
# owner name $1 (GNU tar --owner, bsdtar --uname)
tar_as_owner() {
    local owner="$1" mode="$2" archive="$3"
    shift 3
    if [[ "$(tar --version 2>/dev/null)" == *"GNU tar"* ]]; then
        tar "$mode" "$archive" --owner="$owner:4242" "$@"
    else
        tar "$mode" "$archive" --uname "$owner" "$@"
    fi
}

# QA v4: the owner name of a record may hold a space ("QA User"). A
# duplicate hard link record sessions/<id>.jsonl with that owner after the
# regular transcript must exclude the session like any duplicate; a regular
# transcript with that owner is a transcript.
test_context_unpack_spaced_owner_records() {
    local kind stage old="$TEST_DIR/work/orig" new archive tarball verbose preview output w
    w="unexpected archive entry: session-context/debug/$CTX_A.txt"
    for kind in duplicate regular; do
        rm -rf "$TEST_DIR/ownpack" "$TEST_DIR/work" "$MOCK_CLAUDE_DIR/debug" "$MOCK_CLAUDE_DIR/projects"
        mkdir -p "$MOCK_CLAUDE_DIR/projects"
        : > "$MOCK_CLAUDE_DIR/history.jsonl"
        stage="$TEST_DIR/ownpack"
        new="$TEST_DIR/work/restored"
        archive="$TEST_DIR/own.claudepack"
        tarball="$TEST_DIR/own.tar"
        rm -f "$archive" "$tarball"
        stage_minimal_archive "$stage" "$old"
        echo '{}' > "$stage/project/marker"
        mkdir -p "$stage/session-context/debug"
        echo archived > "$stage/session-context/debug/$CTX_A.txt"
        write_archive "$stage" "$archive" "$old"
        if [[ "$kind" == duplicate ]]; then
            gzip -dc "$archive" > "$tarball"
            rm "$stage/sessions/$CTX_A.jsonl"
            if ! ln "$stage/project/marker" "$stage/sessions/$CTX_A.jsonl" 2>/dev/null; then
                log_skip "Hard links are unavailable, skipping"
                return 0
            fi
            (cd "$stage" && tar_as_owner "QA User" -rf ../own.tar project/marker "sessions/$CTX_A.jsonl") || return 1
        else
            (cd "$stage" && tar_as_owner "QA User" -cf ../own.tar manifest.json project sessions \
                history-entries.jsonl session-context) || return 1
        fi
        gzip -c "$tarball" > "$archive"
        rm "$tarball"
        verbose=$(cd "$TEST_DIR" && LC_ALL=C tar -tvzf own.claudepack)
        if [[ "$kind" == duplicate ]]; then
            if ! grep -q "^h.*QA User.* sessions/$CTX_A\.jsonl link to project/marker\$" <<< "$verbose"; then
                log_skip "tar did not store a hard link record with the spaced owner, skipping"
                return 0
            fi
            assert_eq "$(grep -c "^-.* sessions/$CTX_A\.jsonl\$" <<< "$verbose")" 1 \
                "Fixture: the regular transcript must precede the hard link" || return 1
        elif ! grep -q "^-.*QA User.* sessions/$CTX_A\.jsonl\$" <<< "$verbose"; then
            echo "  Assertion failed: fixture must hold a regular transcript owned by 'QA User'"
            return 1
        fi

        preview=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$preview"; return 1; }
        output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        if [[ "$kind" == duplicate ]]; then
            assert_output_lacks "$preview" "to restore" "Preview must not count context of a duplicate hard link" || return 1
            assert_output_has "$preview" "$w" "Preview should call the log unexpected" || return 1
            assert_eq "$(grep -cF -- "$w" <<< "$output")" "2" \
                "Unpack should warn in its preview and its restore" || return 1
            assert_output_has "$output" "Restored 0 session-linked context item(s)" \
                "Unpack should restore what the preview announced" || return 1
            assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" \
                "The log of a hard-linked duplicate must not be restored" || return 1
        else
            assert_output_has "$preview" "1 item(s) to restore" "Preview should count the log" || return 1
            assert_output_lacks "$preview" "unexpected archive entry" "Preview must not call the log unexpected" || return 1
            assert_output_has "$output" "Restored 1 session-linked context item(s)" "Unpack should restore the log" || return 1
            assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" archived \
                "The restored log should hold the archived bytes" || return 1
        fi
    done
}

# The case-sensitivity check of a destination directory writes nothing: it
# looks up an existing entry (or the directory's own name) with its ASCII
# case toggled, from the nearest existing directory
test_dir_is_case_insensitive_read_only() {
    local d="$TEST_DIR/ci" expect=1 path status before
    if fs_is_case_insensitive; then
        expect=0
    fi
    mkdir -p "$d/empty" "$d/full" "$d/digits"
    echo x > "$d/full/Data.txt"
    echo x > "$d/digits/123"
    before=$(snapshot_tree "$TEST_DIR")
    for path in "$d/full" "$d/empty" "$d/empty/missing/deeper" "$d/digits"; do
        status=0
        clamp_helper dir_is_case_insensitive "$path" || status=$?
        assert_eq "$status" "$expect" "Case-insensitivity of $path" || return 1
    done
    assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" "The read-only check must not write" || return 1
    status=0
    clamp_helper dir_is_case_insensitive "$d/empty" probe || status=$?
    assert_eq "$status" "$expect" "The probe should agree with the read-only check" || return 1
    assert_eq "$(ls -A "$d/empty")" "" "The probe should remove its marker" || return 1
}

# QA v5 fixtures: empty the mock Claude dir, the work tree and the staging
# area between the cases of one test
reset_unpack_fixture() {
    rm -rf "$TEST_DIR/work" "$TEST_DIR/stage" "$TEST_DIR/fixture.tar" "$TEST_DIR/fixture.claudepack"
    rm -rf "${MOCK_CLAUDE_DIR:?}"/*
    mkdir -p "$MOCK_CLAUDE_DIR/projects"
    : > "$MOCK_CLAUDE_DIR/history.jsonl"
}

# Run tar mode $1 ($2... are its arguments) inside the staging area on
# $TEST_DIR/fixture.tar
stage_tar() {
    local mode="$1"
    shift
    (cd "$TEST_DIR/stage" && tar "$mode" ../fixture.tar "$@")
}

# Compress $TEST_DIR/fixture.tar into $TEST_DIR/fixture.claudepack
finish_fixture_archive() {
    gzip -c "$TEST_DIR/fixture.tar" > "$TEST_DIR/fixture.claudepack" || return 1
    rm "$TEST_DIR/fixture.tar"
}

# Assert that unpacking archive $1 to $2 (whose parents are missing) is
# refused, as a dry run and for real, both with --parents, because of the
# case collision $3, and that nothing at all changed
assert_case_collision_refused() {
    local archive="$1" new="$2" pair="$3" before mode output status
    before=$(snapshot_tree "$TEST_DIR")
    for mode in --dry-run -f; do
        status=0
        output=$("$SCRIPT" --unpack "$archive" "$new" -p "$mode" 2>&1) || status=$?
        if [[ "$status" -ne 1 ]]; then
            printf '%s\n' "$output"
            echo "  Assertion failed: [$mode] unpack of a case-colliding archive should exit 1, got $status"
            return 1
        fi
        assert_output_has "$output" "collide on a case-insensitive filesystem: $pair" \
            "[$mode] The refusal should name both colliding paths" || return 1
        assert_output_has "$output" "Refusing to unpack: nothing was changed" \
            "[$mode] The refusal should say nothing changed" || return 1
        assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
            "[$mode] A refused unpack must not change anything" || return 1
        assert_not_exists "$TEST_DIR/work/deep" "[$mode] --parents must not create parents on refusal" || return 1
    done
}

# QA v5 P2-1: a pack from a case-sensitive filesystem may hold transcripts
# whose IDs differ only in case. A case-insensitive filesystem cannot hold
# both, so the unpack is refused before any write; a case-sensitive one
# restores both sessions and their context.
test_context_unpack_case_distinct_transcripts() {
    local variant old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" up
    local archive="$TEST_DIR/fixture.claudepack" listing verbose output new_enc pair
    up=$(printf '%s\n' "$CTX_A" | tr 'a-z' 'A-Z')
    new_enc=$(encode_path "$new")
    for variant in regular hardlink; do
        reset_unpack_fixture
        stage_minimal_archive "$TEST_DIR/stage" "$old"
        printf '{"lower":true}\n' > "$TEST_DIR/stage/sessions/$CTX_A.jsonl"
        echo '{}' > "$TEST_DIR/stage/project/marker"
        mkdir -p "$TEST_DIR/stage/session-context/debug" "$TEST_DIR/stage/session-context/todos"
        echo lower > "$TEST_DIR/stage/session-context/debug/$CTX_A.txt"
        write_manifest "$TEST_DIR/stage" "$old"
        if [[ "$variant" == regular ]]; then
            echo upper > "$TEST_DIR/stage/session-context/todos/$up.json"
            stage_tar -cf manifest.json project sessions history-entries.jsonl session-context || return 1
            # Built in two steps so a case-insensitive filesystem can stage it
            rm "$TEST_DIR/stage/sessions/$CTX_A.jsonl"
            printf '{"upper":true}\n' > "$TEST_DIR/stage/sessions/$up.jsonl"
            stage_tar -rf "sessions/$up.jsonl" || return 1
            pair="sessions/$CTX_A.jsonl and sessions/$up.jsonl"
        else
            stage_tar -cf manifest.json project sessions history-entries.jsonl session-context || return 1
            rm "$TEST_DIR/stage/sessions/$CTX_A.jsonl"
            if ! ln "$TEST_DIR/stage/project/marker" "$TEST_DIR/stage/sessions/$CTX_A.JSONL" 2>/dev/null; then
                log_skip "Hard links are unavailable, skipping"
                return 0
            fi
            stage_tar -rf project/marker "sessions/$CTX_A.JSONL" || return 1
            pair="sessions/$CTX_A.jsonl and sessions/$CTX_A.JSONL"
        fi
        finish_fixture_archive || return 1
        listing=$(list_archive "$archive")
        verbose=$(cd "$TEST_DIR" && LC_ALL=C tar -tvzf fixture.claudepack)
        assert_eq "$(grep -cxF -- "sessions/$CTX_A.jsonl" <<< "$listing")" 1 \
            "[$variant] Fixture: the archive should hold the lowercase transcript" || return 1
        if [[ "$variant" == regular ]]; then
            assert_eq "$(grep -cxF -- "sessions/$up.jsonl" <<< "$listing")" 1 \
                "[$variant] Fixture: the archive should hold the uppercase transcript" || return 1
        elif ! grep -q "^h.* sessions/$CTX_A\.JSONL link to project/marker\$" <<< "$verbose"; then
            log_skip "tar did not store a hard link record, skipping"
            return 0
        fi

        if fs_is_case_insensitive; then
            assert_case_collision_refused "$archive" "$new" "$pair" || return 1
            continue
        fi
        output=$("$SCRIPT" --unpack "$archive" "$new" -p --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
        if [[ "$variant" == regular ]]; then
            assert_output_has "$output" "2 item(s) to restore" "[$variant] Preview should count both sessions' context" || return 1
        else
            assert_output_has "$output" "1 item(s) to restore" "[$variant] Preview should count the regular transcript's log" || return 1
        fi
        assert_output_lacks "$output" "unexpected archive entry" "[$variant] Preview must not call context unexpected" || return 1
        output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" lower \
            "[$variant] The lowercase session's log should hold its archived bytes" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" 2>/dev/null)" '{"lower":true}' \
            "[$variant] The lowercase transcript should be restored" || return 1
        if [[ "$variant" == regular ]]; then
            assert_output_has "$output" "Restored 2 session-linked context item(s)" "[$variant] Unpack should restore both" || return 1
            assert_eq "$(cat "$MOCK_CLAUDE_DIR/todos/$up.json" 2>/dev/null)" upper \
                "[$variant] The uppercase session's todo should hold its archived bytes" || return 1
            assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$up.jsonl" 2>/dev/null)" '{"upper":true}' \
                "[$variant] The uppercase transcript should be restored" || return 1
        else
            assert_output_has "$output" "Restored 1 session-linked context item(s)" "[$variant] Unpack should restore the log" || return 1
        fi
    done
}

# QA v5 P2-2: a hard link "Sessions/<id>.jsonl" differs from the regular
# "sessions/<id>.jsonl" only in the case of its directory. On a
# case-insensitive filesystem the two are one file, so the unpack is
# refused before any write, in either record order; a case-sensitive one
# keeps the regular transcript and restores its context.
test_context_unpack_case_changed_sessions_hardlink() {
    local order old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" verbose output pair
    for order in regular-first link-first; do
        reset_unpack_fixture
        stage_minimal_archive "$st" "$old"
        echo '{}' > "$st/project/marker"
        mkdir -p "$st/session-context/debug"
        echo archived > "$st/session-context/debug/$CTX_A.txt"
        write_manifest "$st" "$old"
        if [[ "$order" == regular-first ]]; then
            printf '{"regular":true}\n' > "$st/sessions/$CTX_A.jsonl"
            stage_tar -cf manifest.json project sessions history-entries.jsonl session-context || return 1
            rm -rf "$st/sessions"
            mkdir "$st/Sessions"
            if ! ln "$st/project/marker" "$st/Sessions/$CTX_A.jsonl" 2>/dev/null; then
                log_skip "Hard links are unavailable, skipping"
                return 0
            fi
            stage_tar -rf project/marker "Sessions/$CTX_A.jsonl" || return 1
            pair="sessions and Sessions"
        else
            rm -rf "$st/sessions"
            mkdir "$st/Sessions"
            if ! ln "$st/project/marker" "$st/Sessions/$CTX_A.jsonl" 2>/dev/null; then
                log_skip "Hard links are unavailable, skipping"
                return 0
            fi
            stage_tar -cf manifest.json project Sessions || return 1
            rm -rf "$st/Sessions"
            mkdir "$st/sessions"
            printf '{"regular":true}\n' > "$st/sessions/$CTX_A.jsonl"
            stage_tar -rf sessions history-entries.jsonl session-context || return 1
            pair="sessions and Sessions"
        fi
        finish_fixture_archive || return 1
        verbose=$(cd "$TEST_DIR" && LC_ALL=C tar -tvzf fixture.claudepack)
        if ! grep -q "^h.* Sessions/$CTX_A\.jsonl link to project/marker\$" <<< "$verbose"; then
            log_skip "tar did not store a hard link record, skipping"
            return 0
        fi
        assert_eq "$(grep -c "^-.* sessions/$CTX_A\.jsonl\$" <<< "$verbose")" 1 \
            "[$order] Fixture: the archive should hold the regular transcript" || return 1

        if fs_is_case_insensitive; then
            assert_case_collision_refused "$archive" "$new" "$pair" || return 1
            continue
        fi
        output=$("$SCRIPT" --unpack "$archive" "$new" -p --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_has "$output" "1 item(s) to restore" "[$order] Preview should count the log" || return 1
        output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_has "$output" "Restored 1 session-linked context item(s)" "[$order] Unpack should restore the log" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" archived \
            "[$order] The restored log should hold the archived bytes" || return 1
    done
}

# QA v5 P2-3: a hard link record inside session-context/ or extra-dirs/ is
# refused by the preview and the restore alike, wherever it sits
test_context_unpack_hardlinked_context_entry() {
    local variant old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" rel key gone verbose preview output w new_enc
    new_enc=$(encode_path "$new")
    for variant in debug file-history extra-dirs; do
        reset_unpack_fixture
        stage_minimal_archive "$st" "$old"
        echo '{}' > "$st/project/marker"
        case "$variant" in
            debug)
                rel="session-context/debug/$CTX_A.txt"
                key="$rel"
                gone="$MOCK_CLAUDE_DIR/debug/$CTX_A.txt"
                ;;
            file-history)
                mkdir -p "$st/session-context/file-history/$CTX_A"
                echo ok > "$st/session-context/file-history/$CTX_A/ok@v1"
                rel="session-context/file-history/$CTX_A/sub"
                key="session-context/file-history/$CTX_A"
                gone="$MOCK_CLAUDE_DIR/file-history/$CTX_A"
                ;;
            extra-dirs)
                rel="extra-dirs/debug/$(encode_path "$old")"
                key="$rel"
                gone="$MOCK_CLAUDE_DIR/debug/$new_enc"
                ;;
        esac
        mkdir -p "$(dirname "$st/$rel")"
        if ! ln "$st/project/marker" "$st/$rel" 2>/dev/null; then
            log_skip "Hard links are unavailable, skipping"
            return 0
        fi
        write_archive "$st" "$archive" "$old"
        verbose=$(cd "$TEST_DIR" && LC_ALL=C tar -tvzf fixture.claudepack)
        if ! grep -q "^h.* $rel link to project/marker\$" <<< "$verbose"; then
            log_skip "tar did not store a hard link record, skipping"
            return 0
        fi

        w="Not restoring archive entry that is or contains a link or special file: $key"
        preview=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$preview"; return 1; }
        assert_output_has "$preview" "$w" "[$variant] Preview should refuse the hard link" || return 1
        assert_output_lacks "$preview" "to restore" "[$variant] Preview must not count a hard-linked entry" || return 1
        assert_output_lacks "$preview" "Legacy Per-Project Directories" "[$variant] Preview must not list a hard-linked legacy entry" || return 1
        output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_eq "$(grep -cF -- "$w" <<< "$output")" "2" \
            "[$variant] Unpack should refuse the hard link in its preview and its restore" || return 1
        assert_output_has "$output" "Restored 0 session-linked context item(s) and 0 legacy context entr(ies)" \
            "[$variant] Unpack should restore what the preview announced" || return 1
        assert_not_exists "$gone" "[$variant] A hard-linked entry must not be restored" || return 1
    done
}

# QA v5 APFS hardening: capitalized context roots without a lowercase twin
# (e.g. Session-Context/debug/<id>.txt) must be refused on case-insensitive
# filesystems, and case-variant legacy entry names in extra-dirs/ must be
# ignored by exact basename match on both platforms.
test_context_unpack_case_variant_context_hardlink() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" old_enc upper_enc new_enc verbose output
    old_enc=$(encode_path "$old")
    upper_enc=$(printf '%s\n' "$old_enc" | tr 'a-z' 'A-Z')
    new_enc=$(encode_path "$new")

    # Case 1: Session-Context/debug/<A>.txt hard link with no lowercase session-context/
    reset_unpack_fixture
    stage_minimal_archive "$st" "$old"
    printf '{"regular":true}\n' > "$st/sessions/$CTX_A.jsonl"
    echo '{}' > "$st/project/marker"
    mkdir -p "$st/Session-Context/debug"
    if ! ln "$st/project/marker" "$st/Session-Context/debug/$CTX_A.txt" 2>/dev/null; then
        log_skip "Hard links are unavailable, skipping"
        return 0
    fi
    write_manifest "$st" "$old"
    stage_tar -cf manifest.json project sessions history-entries.jsonl Session-Context || return 1
    finish_fixture_archive || return 1
    verbose=$(cd "$TEST_DIR" && LC_ALL=C tar -tvzf fixture.claudepack)
    if ! grep -q "^h.* Session-Context/debug/$CTX_A\.txt link to project/marker\$" <<< "$verbose"; then
        log_skip "tar did not store a hard link record, skipping"
        return 0
    fi
    if fs_is_case_insensitive; then
        assert_case_collision_refused "$archive" "$new" "session-context and Session-Context" || return 1
    else
        output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" \
            "[Session-Context] Hard-linked log must not be restored" || return 1
    fi

    # Case 2: extra-dirs/debug/<UPPER_ENCODED> hard link when manifest has lowercase encoded_path
    if [[ "$upper_enc" == "$old_enc" ]]; then
        return 0
    fi
    reset_unpack_fixture
    stage_minimal_archive "$st" "$old"
    printf '{"regular":true}\n' > "$st/sessions/$CTX_A.jsonl"
    echo '{}' > "$st/project/marker"
    mkdir -p "$st/extra-dirs/debug"
    if ! ln "$st/project/marker" "$st/extra-dirs/debug/$upper_enc" 2>/dev/null; then
        log_skip "Hard links are unavailable, skipping"
        return 0
    fi
    write_manifest "$st" "$old"
    stage_tar -cf manifest.json project sessions history-entries.jsonl extra-dirs || return 1
    finish_fixture_archive || return 1
    verbose=$(cd "$TEST_DIR" && LC_ALL=C tar -tvzf fixture.claudepack)
    if ! grep -q "^h.* extra-dirs/debug/$upper_enc link to project/marker\$" <<< "$verbose"; then
        log_skip "tar did not store a hard link record, skipping"
        return 0
    fi
    output=$("$SCRIPT" --unpack "$archive" "$new" -p --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_lacks "$output" "Legacy Per-Project Directories" \
        "[extra-dirs upper] Preview must ignore case-variant legacy entry" || return 1
    output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "Restored 0 session-linked context item(s) and 0 legacy context entr(ies)" \
        "[extra-dirs upper] Unpack must not restore case-variant legacy entry" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/debug/$new_enc" \
        "[extra-dirs upper] Case-variant legacy hard link must not be restored" || return 1
}

# QA v5 P2-3: GNU tar does not match "./session-context/..." members with
# the selector "session-context". Preview and restore read the same fully
# extracted archive, so both count and restore such an entry.
test_context_unpack_dot_prefixed_context() {
    local layout old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" output
    for layout in member subtree; do
        reset_unpack_fixture
        stage_minimal_archive "$st" "$old"
        mkdir -p "$st/session-context/debug"
        echo archived > "$st/session-context/debug/$CTX_A.txt"
        write_manifest "$st" "$old"
        if [[ "$layout" == member ]]; then
            stage_tar -cf manifest.json project sessions history-entries.jsonl || return 1
            stage_tar -rf "./session-context/debug/$CTX_A.txt" || return 1
        else
            stage_tar -cf manifest.json project sessions history-entries.jsonl ./session-context || return 1
        fi
        finish_fixture_archive || return 1
        assert_eq "$(list_archive "$archive" | grep -cxF -- "./session-context/debug/$CTX_A.txt")" 1 \
            "[$layout] Fixture: the log member should start with ./" || return 1

        output=$("$SCRIPT" --unpack "$archive" "$new" --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_has "$output" "1 item(s) to restore" "[$layout] Preview should count the log" || return 1
        output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_has "$output" "1 item(s) to restore" "[$layout] Unpack's preview should count the log" || return 1
        assert_output_has "$output" "Restored 1 session-linked context item(s)" "[$layout] Unpack should restore the log" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" archived \
            "[$layout] The restored log should hold the archived bytes" || return 1
    done
}

# QA v6 P2-1: validate, preview, confirmation and execute must all bind to
# one immutable snapshot (swapping the archive path after preview cannot mix
# preview bytes with another archive's link metadata), and --force must refuse
# an archive located inside a directory it would delete.
test_context_unpack_immutable_snapshot_and_archive_in_dest() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/archive.claudepack" a2="$TEST_DIR/other.claudepack"
    local in_fifo="$TEST_DIR/in.fifo" out_fifo="$TEST_DIR/out.fifo"
    local pid swapped line output status before

    # Sub-case A: swap regular-context archive over hard-linked archive at preview
    reset_unpack_fixture
    stage_minimal_archive "$st" "$old"
    printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
    echo marker > "$st/project/marker"
    mkdir -p "$st/session-context/debug"
    if ! ln "$st/project/marker" "$st/session-context/debug/$CTX_A.txt" 2>/dev/null; then
        log_skip "Hard links are unavailable, skipping"
        return 0
    fi
    write_archive "$st" "$archive" "$old"
    if ! (cd "$TEST_DIR" && LC_ALL=C tar -tvzf archive.claudepack) | grep -q "^h.* session-context/debug/$CTX_A\.txt link to project/marker\$"; then
        log_skip "tar did not store a hard link record, skipping"
        return 0
    fi
    rm -f "$st/session-context/debug/$CTX_A.txt"
    echo low > "$st/session-context/debug/$CTX_A.txt"
    write_archive "$st" "$a2" "$old"

    mkfifo "$in_fifo" "$out_fifo" || return 1
    exec 3<>"$in_fifo"
    "$SCRIPT" --unpack "$archive" "$new" < "$in_fifo" > "$out_fifo" 2>&1 &
    pid=$!
    swapped=false
    output=""
    status=0
    while IFS= read -r line; do
        output="${output}${line}"$'\n'
        if [[ "$swapped" == false && "$line" == *"Backup will be created at:"* ]]; then
            mv -f "$a2" "$archive" || { kill "$pid" 2>/dev/null || true; exec 3>&-; return 1; }
            swapped=true
            printf 'y\n' >&3
        fi
    done < "$out_fifo"
    exec 3>&-
    wait "$pid" || status=$?
    rm -f "$in_fifo" "$out_fifo"
    assert_eq "$swapped" true "[swap] Preview should reach the backup line before confirmation" || return 1
    assert_eq "$status" 0 "[swap] Unpack should complete using its snapshot" || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "Not restoring archive entry that is or contains a link or special file: session-context/debug/$CTX_A.txt" \
        "[swap] Preview and execute should both refuse the hard link from the snapshot" || return 1
    assert_output_has "$output" "Restored 0 session-linked context item(s)" \
        "[swap] Execute must not restore context from the swapped archive listing" || return 1
    assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" \
        "[swap] Refused hard link bytes must never be written" || return 1

    # Sub-case B: archive living inside destination removed by --force
    reset_unpack_fixture
    mkdir -p "$TEST_DIR/work/new"
    echo keep > "$TEST_DIR/work/new/keep.txt"
    stage_minimal_archive "$st" "$old"
    printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
    mkdir -p "$st/session-context/debug"
    echo low > "$st/session-context/debug/$CTX_A.txt"
    write_archive "$st" "$TEST_DIR/work/new/archive.claudepack" "$old"
    before=$(snapshot_tree "$TEST_DIR")
    status=0
    output=$("$SCRIPT" --unpack "$TEST_DIR/work/new/archive.claudepack" "$TEST_DIR/work/new" -f 2>&1) || status=$?
    if [[ "$status" -ne 1 ]]; then
        printf '%s\n' "$output"
        echo "  Assertion failed: [in-dest] --force unpack of archive inside destination should exit 1, got $status"
        return 1
    fi
    assert_output_has "$output" "--force" "[in-dest] Refusal should explain the --force conflict" || return 1
    assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
        "[in-dest] Refused unpack must leave destination and archive intact" || return 1
}

# QA v6 P2-2: APFS folds U+017F (LATIN SMALL LETTER LONG S) onto ASCII "s".
# Hard links under "ſession-context/", "session-context/taſks/" or
# "ſessions/" must never claim context on APFS, and must not corrupt the
# lowercase regular transcript.
test_context_unpack_unicode_long_s_aliases() {
    local long_s old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" variant output before status verbose new_enc
    long_s=$(printf '\305\277')
    new_enc=$(encode_path "$new")

    for variant in root-ctx sub-tasks dup-sessions; do
        reset_unpack_fixture
        stage_minimal_archive "$st" "$old"
        printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
        echo marker > "$st/project/marker"
        write_manifest "$st" "$old"
        case "$variant" in
            root-ctx)
                mkdir -p "$st/${long_s}ession-context/debug"
                if ! ln "$st/project/marker" "$st/${long_s}ession-context/debug/$CTX_A.txt" 2>/dev/null; then
                    log_skip "Hard links are unavailable, skipping"
                    return 0
                fi
                stage_tar -cf manifest.json project sessions history-entries.jsonl "${long_s}ession-context" || return 1
                ;;
            sub-tasks)
                mkdir -p "$st/session-context/ta${long_s}ks/$CTX_A"
                if ! ln "$st/project/marker" "$st/session-context/ta${long_s}ks/$CTX_A/sub" 2>/dev/null; then
                    log_skip "Hard links are unavailable, skipping"
                    return 0
                fi
                stage_tar -cf manifest.json project sessions history-entries.jsonl session-context || return 1
                ;;
            dup-sessions)
                mkdir -p "$st/session-context/debug"
                echo low > "$st/session-context/debug/$CTX_A.txt"
                stage_tar -cf manifest.json project sessions history-entries.jsonl session-context || return 1
                rm -rf "$st/sessions"
                mkdir "$st/${long_s}essions"
                if ! ln "$st/project/marker" "$st/${long_s}essions/$CTX_A.jsonl" 2>/dev/null; then
                    log_skip "Hard links are unavailable, skipping"
                    return 0
                fi
                stage_tar -rf project/marker "${long_s}essions/$CTX_A.jsonl" || return 1
                ;;
        esac
        finish_fixture_archive || return 1
        verbose=$(cd "$TEST_DIR" && LC_ALL=C tar -tvzf fixture.claudepack)
        if ! grep -q '^h.* link to project/marker$' <<< "$verbose"; then
            log_skip "tar did not store a hard link record, skipping"
            return 0
        fi

        if [[ "$variant" == dup-sessions ]]; then
            if fs_folds_long_s; then
                before=$(snapshot_tree "$TEST_DIR")
                for mode in --dry-run -f; do
                    status=0
                    output=$("$SCRIPT" --unpack "$archive" "$new" -p "$mode" 2>&1) || status=$?
                    if [[ "$status" -ne 1 ]]; then
                        printf '%s\n' "$output"
                        echo "  Assertion failed: [$variant $mode] expected exit 1 on case-insensitive FS, got $status"
                        return 1
                    fi
                    assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
                        "[$variant $mode] Refused unpack must not change anything" || return 1
                    assert_not_exists "$TEST_DIR/work/deep" \
                        "[$variant $mode] --parents must not create parents on refusal" || return 1
                done
            else
                output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" 2>/dev/null)" '{"lower":true}' \
                    "[$variant] Linux must keep the lowercase regular transcript" || return 1
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" low \
                    "[$variant] Linux must restore the lowercase session debug log" || return 1
            fi
        else
            output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
            assert_not_exists "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" \
                "[$variant] Aliased hard-linked debug entry must not be restored" || return 1
            assert_not_exists "$MOCK_CLAUDE_DIR/tasks/$CTX_A" \
                "[$variant] Aliased hard-linked tasks entry must not be restored" || return 1
        fi
    done
}

# QA v6 P2-3: NFC (U+00E9) and NFD (e + U+0301) filenames inside valid
# session context are distinct on Linux but collapse onto one entry on APFS.
test_context_unpack_unicode_nfc_nfd_collision() {
    local nfc nfd old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" output before status mode
    nfc=$(printf '\303\251')
    nfd=$(printf 'e\314\201')

    reset_unpack_fixture
    stage_minimal_archive "$st" "$old"
    printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
    mkdir -p "$st/session-context/file-history/$CTX_A"
    echo one > "$st/session-context/file-history/$CTX_A/$nfc"
    write_manifest "$st" "$old"
    stage_tar -cf manifest.json project sessions history-entries.jsonl session-context || return 1
    rm -f "$st/session-context/file-history/$CTX_A/$nfc"
    echo two > "$st/session-context/file-history/$CTX_A/$nfd"
    stage_tar -rf "session-context/file-history/$CTX_A/$nfd" || return 1
    finish_fixture_archive || return 1

    if fs_normalizes_nfc_nfd; then
        before=$(snapshot_tree "$TEST_DIR")
        for mode in --dry-run -f; do
            status=0
            output=$("$SCRIPT" --unpack "$archive" "$new" -p "$mode" 2>&1) || status=$?
            if [[ "$status" -ne 1 ]]; then
                printf '%s\n' "$output"
                echo "  Assertion failed: [nfc/nfd $mode] expected exit 1 on APFS, got $status"
                return 1
            fi
            assert_output_has "$output" "Refusing to unpack: nothing was changed" \
                "[nfc/nfd $mode] Refusal should report nothing changed" || return 1
            assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
                "[nfc/nfd $mode] Refused unpack must leave everything intact" || return 1
            assert_not_exists "$TEST_DIR/work/deep" \
                "[nfc/nfd $mode] --parents must not create parents on refusal" || return 1
        done
    else
        output=$("$SCRIPT" --unpack "$archive" "$new" -p --dry-run 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_has "$output" "1 item(s) to restore" "[nfc/nfd] Preview should count the context directory" || return 1
        output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/file-history/$CTX_A/$nfc" 2>/dev/null)" one \
            "[nfc/nfd] Linux should restore the NFC file intact" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/file-history/$CTX_A/$nfd" 2>/dev/null)" two \
            "[nfc/nfd] Linux should restore the NFD file intact" || return 1
    fi
}

# QA v6 P3: on a case-sensitive filesystem, two hard-linked entries named
# "a" and "A" satisfy -ef, so dir_is_case_insensitive must skip them when
# both spellings exist in readdir instead of falsely triggering refusal.
test_dir_is_case_insensitive_ignores_hardlinks() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored" up
    local archive="$TEST_DIR/fixture.claudepack" status=0 output new_enc
    if fs_is_case_insensitive; then
        log_skip "Requires a case-sensitive filesystem"
        return 0
    fi
    reset_unpack_fixture
    printf 'data\n' > "$MOCK_CLAUDE_DIR/projects/a"
    ln "$MOCK_CLAUDE_DIR/projects/a" "$MOCK_CLAUDE_DIR/projects/A" || return 1
    clamp_helper dir_is_case_insensitive "$MOCK_CLAUDE_DIR/projects" || status=$?
    assert_eq "$status" 1 "Hard-linked a/A pair must not be misread as case-insensitive" || return 1

    up=$(printf '%s\n' "$CTX_A" | tr 'a-z' 'A-Z')
    new_enc=$(encode_path "$new")
    stage_minimal_archive "$TEST_DIR/stage" "$old"
    printf '{"lower":true}\n' > "$TEST_DIR/stage/sessions/$CTX_A.jsonl"
    write_manifest "$TEST_DIR/stage" "$old"
    stage_tar -cf manifest.json project sessions history-entries.jsonl || return 1
    rm "$TEST_DIR/stage/sessions/$CTX_A.jsonl"
    printf '{"upper":true}\n' > "$TEST_DIR/stage/sessions/$up.jsonl"
    stage_tar -rf "sessions/$up.jsonl" || return 1
    finish_fixture_archive || return 1

    output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" 2>/dev/null)" '{"lower":true}' \
        "Both transcripts should restore despite hard-linked projects/a and projects/A" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$up.jsonl" 2>/dev/null)" '{"upper":true}' \
        "Both transcripts should restore despite hard-linked projects/a and projects/A" || return 1
}

# QA v7 P2-1: --force must refuse an archive located inside a destination or
# replaced session folder even when reached through a file or directory symlink.
test_context_unpack_force_symlink_archive_guard() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/new" st="$TEST_DIR/stage"
    local new_enc variant real_arc link_input before status output
    new_enc=$(encode_path "$new")
    for variant in file-symlink dir-symlink session-dir-symlink; do
        rm -rf "$TEST_DIR/input.claudepack" "$TEST_DIR/input-dir"
        reset_unpack_fixture
        mkdir -p "$new/sub" "$MOCK_CLAUDE_DIR/projects/$new_enc/sub"
        echo keep-dest > "$new/keep.txt"
        echo keep-sess > "$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt"
        stage_minimal_archive "$st" "$old"
        printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
        mkdir -p "$st/session-context/debug"
        echo low > "$st/session-context/debug/$CTX_A.txt"
        case "$variant" in
            file-symlink)
                real_arc="$new/sub/archive.claudepack"
                write_archive "$st" "$real_arc" "$old"
                link_input="$TEST_DIR/input.claudepack"
                make_test_symlink "$real_arc" "$link_input" || return $?
                ;;
            dir-symlink)
                real_arc="$new/sub/archive.claudepack"
                write_archive "$st" "$real_arc" "$old"
                make_test_symlink "$new/sub" "$TEST_DIR/input-dir" || return $?
                link_input="$TEST_DIR/input-dir/archive.claudepack"
                ;;
            session-dir-symlink)
                real_arc="$MOCK_CLAUDE_DIR/projects/$new_enc/sub/archive.claudepack"
                write_archive "$st" "$real_arc" "$old"
                make_test_symlink "$MOCK_CLAUDE_DIR/projects/$new_enc/sub" "$TEST_DIR/input-dir" || return $?
                link_input="$TEST_DIR/input-dir/archive.claudepack"
                ;;
        esac
        before=$(snapshot_tree "$TEST_DIR")
        status=0
        output=$("$SCRIPT" --unpack "$link_input" "$new" -f 2>&1) || status=$?
        if [[ "$status" -ne 1 ]]; then
            printf '%s\n' "$output"
            echo "  Assertion failed: [$variant] expected exit 1, got $status"
            return 1
        fi
        assert_output_has "$output" "--force" "[$variant] Refusal should mention --force" || return 1
        assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
            "[$variant] Refused unpack must keep archive, symlink and sentinels intact" || return 1
    done
}

# QA v7 P2-2: PAX NFC/NFD collisions inside nested sessions/ paths and
# context directory prefixes (both with and without explicit dir records)
# must be refused before writes on APFS, while Linux restores all entries.
test_context_unpack_pax_nested_sessions_and_dir_prefix_collisions() {
    local nfc nfd old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" variant output before status mode new_enc
    nfc=$(printf '\303\251')
    nfd=$(printf 'e\314\201')
    new_enc=$(encode_path "$new")

    for variant in nested-sessions explicit-dirs leaf-only-prefixes; do
        reset_unpack_fixture
        stage_minimal_archive "$st" "$old"
        printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
        write_manifest "$st" "$old"
        case "$variant" in
            nested-sessions)
                mkdir -p "$st/sessions/$CTX_A/subagents"
                printf '{"one":1}\n' > "$st/sessions/$CTX_A/subagents/agent-$nfc.jsonl"
                (cd "$st" && tar --format=pax -cf ../fixture.tar manifest.json project sessions history-entries.jsonl) || return 1
                rm -f "$st/sessions/$CTX_A/subagents/agent-$nfc.jsonl"
                printf '{"two":2}\n' > "$st/sessions/$CTX_A/subagents/agent-$nfd.jsonl"
                (cd "$st" && tar --format=pax -rf ../fixture.tar "sessions/$CTX_A/subagents/agent-$nfd.jsonl") || return 1
                ;;
            explicit-dirs)
                mkdir -p "$st/session-context/file-history/$CTX_A/$nfc"
                echo one > "$st/session-context/file-history/$CTX_A/$nfc/a"
                (cd "$st" && tar --format=pax -cf ../fixture.tar manifest.json project sessions history-entries.jsonl session-context) || return 1
                rm -rf "$st/session-context/file-history/$CTX_A/$nfc"
                mkdir -p "$st/session-context/file-history/$CTX_A/$nfd"
                echo two > "$st/session-context/file-history/$CTX_A/$nfd/b"
                (cd "$st" && tar --format=pax -rf ../fixture.tar "session-context/file-history/$CTX_A/$nfd") || return 1
                ;;
            leaf-only-prefixes)
                mkdir -p "$st/session-context/file-history/$CTX_A/$nfc"
                echo one > "$st/session-context/file-history/$CTX_A/$nfc/a"
                (cd "$st" && tar --format=pax -cf ../fixture.tar manifest.json project sessions history-entries.jsonl "session-context/file-history/$CTX_A/$nfc/a") || return 1
                rm -rf "$st/session-context/file-history/$CTX_A/$nfc"
                mkdir -p "$st/session-context/file-history/$CTX_A/$nfd"
                echo two > "$st/session-context/file-history/$CTX_A/$nfd/b"
                (cd "$st" && tar --format=pax -rf ../fixture.tar "session-context/file-history/$CTX_A/$nfd/b") || return 1
                ;;
        esac
        finish_fixture_archive || return 1

        if fs_normalizes_nfc_nfd; then
            before=$(snapshot_tree "$TEST_DIR")
            for mode in --dry-run -f; do
                status=0
                output=$("$SCRIPT" --unpack "$archive" "$new" -p "$mode" 2>&1) || status=$?
                if [[ "$status" -ne 1 ]]; then
                    printf '%s\n' "$output"
                    echo "  Assertion failed: [$variant $mode] expected exit 1 on APFS, got $status"
                    return 1
                fi
                assert_output_has "$output" "Refusing to unpack: nothing was changed" \
                    "[$variant $mode] Refusal should report nothing changed" || return 1
                assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
                    "[$variant $mode] Refused unpack must leave everything intact" || return 1
                assert_not_exists "$TEST_DIR/work/deep" \
                    "[$variant $mode] --parents must not create parents on refusal" || return 1
            done
        else
            output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
            if [[ "$variant" == nested-sessions ]]; then
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A/subagents/agent-$nfc.jsonl" 2>/dev/null)" '{"one":1}' \
                    "[$variant] Linux should restore NFC subagent transcript" || return 1
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A/subagents/agent-$nfd.jsonl" 2>/dev/null)" '{"two":2}' \
                    "[$variant] Linux should restore NFD subagent transcript" || return 1
            else
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/file-history/$CTX_A/$nfc/a" 2>/dev/null)" one \
                    "[$variant] Linux should restore NFC dir file" || return 1
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/file-history/$CTX_A/$nfd/b" 2>/dev/null)" two \
                    "[$variant] Linux should restore NFD dir file" || return 1
            fi
        fi
    done
}

# QA v7 P2-3: missing or capitalized Project/ root must fail during snapshot
# validation before --force removes an existing destination or creates parents.
test_context_unpack_missing_or_capitalized_project_root() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/dest" missing_new="$TEST_DIR/work/deep/er/new"
    local st="$TEST_DIR/stage" archive="$TEST_DIR/fixture.claudepack" variant mode before status output
    for variant in missing capitalized; do
        reset_unpack_fixture
        mkdir -p "$new"
        echo keep > "$new/keep.txt"
        stage_minimal_archive "$st" "$old"
        printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
        mkdir -p "$st/session-context/debug"
        echo low > "$st/session-context/debug/$CTX_A.txt"
        write_manifest "$st" "$old"
        rm -rf "$st/project"
        if [[ "$variant" == missing ]]; then
            stage_tar -cf manifest.json sessions history-entries.jsonl session-context || return 1
        else
            mkdir -p "$st/Project"
            echo marker > "$st/Project/marker"
            stage_tar -cf manifest.json Project sessions history-entries.jsonl session-context || return 1
        fi
        finish_fixture_archive || return 1

        before=$(snapshot_tree "$TEST_DIR")
        for mode in --dry-run -f; do
            status=0
            output=$("$SCRIPT" --unpack "$archive" "$new" -f "$mode" 2>&1) || status=$?
            if [[ "$status" -ne 1 ]]; then
                printf '%s\n' "$output"
                echo "  Assertion failed: [$variant $mode] expected exit 1, got $status"
                return 1
            fi
            assert_output_has "$output" "missing project/ directory" \
                "[$variant $mode] Refusal should report missing project/ directory" || return 1
            assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
                "[$variant $mode] Existing destination must survive intact" || return 1
        done
        status=0
        output=$("$SCRIPT" --unpack "$archive" "$missing_new" -p -f 2>&1) || status=$?
        assert_eq "$status" 1 "[$variant -p] expected exit 1" || return 1
        assert_not_exists "$TEST_DIR/work/deep" "[$variant -p] --parents must not create dirs on refusal" || return 1
    done
}

# QA v7 P3: an archive with an empty sessions/ directory will not replace the
# existing session folder under --force, so storing it there must still succeed.
test_context_unpack_force_empty_sessions_keeps_session_folder_archive() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/restored" st="$TEST_DIR/stage"
    local new_enc archive sentinel output arc_before sent_before
    new_enc=$(encode_path "$new")
    reset_unpack_fixture
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$new_enc"
    sentinel="$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt"
    echo stay > "$sentinel"
    archive="$MOCK_CLAUDE_DIR/projects/$new_enc/empty.claudepack"
    stage_minimal_archive "$st" "$old"
    rm -f "$st/sessions/$CTX_A.jsonl"
    echo hello > "$st/project/hello.txt"
    write_archive "$st" "$archive" "$old"
    arc_before=$(cksum < "$archive")
    sent_before=$(cat "$sentinel")

    output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_eq "$(cat "$new/hello.txt" 2>/dev/null)" hello "Project should unpack normally" || return 1
    assert_eq "$(cksum < "$archive")" "$arc_before" "Archive inside untouched session folder must survive intact" || return 1
    assert_eq "$(cat "$sentinel" 2>/dev/null)" "$sent_before" "Sentinel inside untouched session folder must survive intact" || return 1
}

# QA v8 P2-1: two distinct filenames ("escaped<LF>" and literal "escaped\n")
# must not collapse during raw-name escaping and offset a lost APFS collision.
test_context_unpack_escaped_newline_pair_does_not_mask_collision() {
    local long_s old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" output before status mode new_enc
    long_s=$(printf '\305\277')
    new_enc=$(encode_path "$new")

    reset_unpack_fixture
    stage_minimal_archive "$st" "$old"
    printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
    echo abc > "$st/sessions/"$'escaped\n'
    if ! echo xyz > "$st/sessions/"'escaped\n' 2>/dev/null; then
        log_skip "Filesystem forbids backslash in filenames"
        return 0
    fi
    mkdir -p "$st/sessions/$CTX_A/subagents"
    printf '{"one":1}\n' > "$st/sessions/$CTX_A/subagents/agent-s.jsonl"
    write_manifest "$st" "$old"
    (cd "$st" && tar --format=pax -cf ../fixture.tar manifest.json project sessions history-entries.jsonl) || return 1
    rm -f "$st/sessions/$CTX_A/subagents/agent-s.jsonl"
    printf '{"two":2}\n' > "$st/sessions/$CTX_A/subagents/agent-${long_s}.jsonl"
    (cd "$st" && tar --format=pax -rf ../fixture.tar "sessions/$CTX_A/subagents/agent-${long_s}.jsonl") || return 1
    finish_fixture_archive || return 1

    if fs_folds_long_s; then
        before=$(snapshot_tree "$TEST_DIR")
        for mode in --dry-run -f; do
            status=0
            output=$("$SCRIPT" --unpack "$archive" "$new" -p "$mode" 2>&1) || status=$?
            if [[ "$status" -ne 1 ]]; then
                printf '%s\n' "$output"
                echo "  Assertion failed: [escaped-nl $mode] expected exit 1 on APFS, got $status"
                return 1
            fi
            assert_output_has "$output" "Refusing to unpack: nothing was changed" \
                "[escaped-nl $mode] Refusal should report nothing changed" || return 1
            assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
                "[escaped-nl $mode] Refused unpack must leave everything intact" || return 1
            assert_not_exists "$TEST_DIR/work/deep" \
                "[escaped-nl $mode] --parents must not create parents on refusal" || return 1
        done
    else
        output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A/subagents/agent-s.jsonl" 2>/dev/null)" '{"one":1}' \
            "Linux should restore agent-s.jsonl" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A/subagents/agent-${long_s}.jsonl" 2>/dev/null)" '{"two":2}' \
            "Linux should restore agent-long-s.jsonl" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/"$'escaped\n' 2>/dev/null)" abc \
            "Linux should restore LF-ending filename" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/"'escaped\n' 2>/dev/null)" xyz \
            "Linux should restore literal backslash-n filename" || return 1
    fi
}

# QA v8 P2-2: a PAX size= override with legacy header size 0 and zero-filled
# payload before colliding members must not stop raw header inspection early.
test_context_unpack_pax_size_override_does_not_truncate_raw_check() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored"
    local archive="$TEST_DIR/fixture.claudepack" variant output before status mode new_enc size_len
    local long_s nfc nfd
    command -v perl >/dev/null 2>&1 || { log_skip "perl unavailable"; return 0; }
    long_s=$(printf '\305\277')
    nfc=$(printf '\303\251')
    nfd=$(printf 'e\314\201')
    new_enc=$(encode_path "$new")

    for variant in nested-sessions leaf-only-prefixes; do
        reset_unpack_fixture
        mkdir -p "$TEST_DIR/work"
        perl -e '
            use strict;
            use warnings;
            binmode(STDOUT);
            my ($orig, $aid, $variant) = @ARGV;
            sub hdr {
                my ($name, $size, $type) = @_;
                my $h = "\0" x 512;
                substr($h, 0, length($name)) = $name;
                substr($h, 100, 8) = sprintf("%07o\0", $type eq "5" ? 0755 : 0644);
                substr($h, 108, 8) = sprintf("%07o\0", 0);
                substr($h, 116, 8) = sprintf("%07o\0", 0);
                substr($h, 124, 12) = sprintf("%011o\0", $size);
                substr($h, 136, 12) = sprintf("%011o\0", 1700000000);
                substr($h, 148, 8) = "        ";
                substr($h, 156, 1) = $type;
                substr($h, 257, 6) = "ustar\0";
                substr($h, 263, 2) = "00";
                my $sum = 0;
                $sum += ord($_) for split //, $h;
                substr($h, 148, 8) = sprintf("%06o\0 ", $sum);
                return $h;
            }
            sub emit {
                my ($name, $data, $type) = @_;
                $type = "0" unless defined $type;
                $data = "" unless defined $data;
                my $pad = (512 - (length($data) % 512)) % 512;
                print hdr($name, length($data), $type), $data, ("\0" x $pad);
            }
            sub emit_pax {
                my ($hdr_name, $kv, $legacy_size, $data) = @_;
                my $pax = "";
                for my $pair (@$kv) {
                    my $rec = "$pair\n";
                    my $len = length($rec) + 2;
                    while (length("$len $rec") != $len) { $len = length("$len $rec"); }
                    $pax .= "$len $rec";
                }
                emit("PaxHeaders.0/item", $pax, "x");
                my $pad = (512 - (length($data) % 512)) % 512;
                print hdr($hdr_name, $legacy_size, "0"), $data, ("\0" x $pad);
            }
            my $manifest = "{\"version\":\"1.4.2\",\"original_path\":\"$orig\",\"encoded_path\":\"-orig\",\"pack_date\":\"2026\",\"project_name\":\"orig\"}\n";
            emit("manifest.json", $manifest);
            emit("project/", "", "5");
            emit("project/marker", "ok\n");
            emit_pax("project/size", ["size=800"], 0, ("\0" x 800));
            emit("history-entries.jsonl", "");
            emit("sessions/$aid.jsonl", "{\"lower\":true}\n");
            if ($variant eq "nested-sessions") {
                emit_pax("sessions/$aid/subagents/agent-s.jsonl", ["path=sessions/$aid/subagents/agent-s.jsonl"], 10, "{\"one\":1}\n");
                emit_pax("sessions/$aid/subagents/agent-x.jsonl", ["path=sessions/$aid/subagents/agent-\xc5\xbf.jsonl"], 10, "{\"two\":2}\n");
            } else {
                emit_pax("session-context/file-history/$aid/n1/a", ["path=session-context/file-history/$aid/\xc3\xa9/a"], 4, "one\n");
                emit_pax("session-context/file-history/$aid/n2/b", ["path=session-context/file-history/$aid/e\xcc\x81/b"], 4, "two\n");
            }
            print "\0" x 1024;
        ' "$old" "$CTX_A" "$variant" | gzip -c > "$archive" || return 1

        if { [[ "$variant" == nested-sessions ]] && fs_folds_long_s; } || { [[ "$variant" != nested-sessions ]] && fs_normalizes_nfc_nfd; }; then
            before=$(snapshot_tree "$TEST_DIR")
            for mode in --dry-run -f; do
                status=0
                output=$("$SCRIPT" --unpack "$archive" "$new" -p "$mode" 2>&1) || status=$?
                if [[ "$status" -ne 1 ]]; then
                    printf '%s\n' "$output"
                    echo "  Assertion failed: [pax-size $variant $mode] expected exit 1 on APFS, got $status"
                    return 1
                fi
                assert_output_has "$output" "Refusing to unpack: nothing was changed" \
                    "[pax-size $variant $mode] Refusal should report nothing changed" || return 1
                assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
                    "[pax-size $variant $mode] Refused unpack must leave everything intact" || return 1
                assert_not_exists "$TEST_DIR/work/deep" \
                    "[pax-size $variant $mode] --parents must not create parents on refusal" || return 1
            done
        else
            output=$("$SCRIPT" --unpack "$archive" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
            size_len=$(wc -c < "$new/size" | tr -d ' ')
            assert_eq "$size_len" 800 "[pax-size $variant] 800-byte project/size should be restored" || return 1
            if [[ "$variant" == nested-sessions ]]; then
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A/subagents/agent-s.jsonl" 2>/dev/null)" '{"one":1}' \
                    "[pax-size $variant] Linux should restore agent-s.jsonl" || return 1
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A/subagents/agent-${long_s}.jsonl" 2>/dev/null)" '{"two":2}' \
                    "[pax-size $variant] Linux should restore agent-long-s.jsonl" || return 1
            else
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/file-history/$CTX_A/$nfc/a" 2>/dev/null)" one \
                    "[pax-size $variant] Linux should restore NFC file" || return 1
                assert_eq "$(cat "$MOCK_CLAUDE_DIR/file-history/$CTX_A/$nfd/b" 2>/dev/null)" two \
                    "[pax-size $variant] Linux should restore NFD file" || return 1
            fi
        fi
    done
}

# QA v8 P2-3: --force must refuse when TMPDIR places the extracted TEMP_DIR
# inside the destination or a replaced session folder.
test_context_unpack_force_refuses_tmpdir_inside_targets() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/new" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" new_enc variant scratch probe before mode status output
    new_enc=$(encode_path "$new")

    for variant in dest-tmp session-tmp; do
        reset_unpack_fixture
        mkdir -p "$new/scratch" "$MOCK_CLAUDE_DIR/projects/$new_enc/scratch"
        echo keep-dest > "$new/keep.txt"
        echo keep-sess > "$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt"
        stage_minimal_archive "$st" "$old"
        printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
        echo ok > "$st/project/ok.txt"
        write_archive "$st" "$archive" "$old"
        if [[ "$variant" == dest-tmp ]]; then
            scratch="$new/scratch"
        else
            scratch="$MOCK_CLAUDE_DIR/projects/$new_enc/scratch"
        fi
        probe=$(TMPDIR="$scratch" mktemp -d)
        rmdir "$probe" 2>/dev/null || rm -rf "$probe"
        if [[ "$probe" != "$scratch"/* ]]; then
            log_skip "Platform mktemp ignored TMPDIR override"
            return 0
        fi
        before=$(snapshot_tree "$TEST_DIR")
        for mode in --dry-run -f; do
            status=0
            output=$(TMPDIR="$scratch" "$SCRIPT" --unpack "$archive" "$new" -f "$mode" 2>&1) || status=$?
            if [[ "$status" -ne 1 ]]; then
                printf '%s\n' "$output"
                echo "  Assertion failed: [$variant $mode] expected exit 1, got $status"
                return 1
            fi
            assert_output_has "$output" "TMPDIR" "[$variant $mode] Refusal should mention TMPDIR" || return 1
            assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
                "[$variant $mode] Refused unpack must leave targets and sentinels intact" || return 1
        done
    done
}

run_clamp_without_perl() {
    local safe_bin="$1"
    shift
    if [[ "$MSYS_HOST" == true ]]; then
        "$BASH" -c '
            script="$1"
            shift
            command() {
                if [[ "${1:-}" == -v && "${2:-}" == perl ]]; then
                    return 1
                fi
                builtin command "$@"
            }
            perl() { return 127; }
            source "$script"
            trap cleanup EXIT
            main "$@"
        ' _ "$SCRIPT" "$@"
    else
        PATH="$safe_bin" "$BASH" "$SCRIPT" "$@"
    fi
}

# QA v8 P3: without perl (raw tar header reader), a case-insensitive FS must
# refuse archives with non-ASCII or escaped paths outside project/ before writes.
test_context_unpack_missing_perl_refuses_non_ascii_on_case_insensitive_fs() {
    local nfc nfd old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" st="$TEST_DIR/stage"
    local pax_arc="$TEST_DIR/pax.claudepack" ascii_arc="$TEST_DIR/ascii.claudepack"
    local safe_bin="$TEST_DIR/no-perl-bin" tool bin_path before mode status output
    nfc=$(printf '\303\251')
    nfd=$(printf 'e\314\201')

    reset_unpack_fixture
    if [[ "$MSYS_HOST" != true ]]; then
        rm -rf "$safe_bin"
        mkdir -p "$safe_bin"
        for tool in bash sh tar gzip sed awk grep cat cp mv rm mkdir rmdir mktemp find wc tr cut paste comm sort head tail basename dirname readlink du ls date ln chmod env stat touch xargs sleep uname cygpath; do
            bin_path=$(command -v "$tool" 2>/dev/null || true)
            if [[ -n "$bin_path" && "$bin_path" == /* ]]; then
                if ! ln -s "$bin_path" "$safe_bin/$tool" 2>/dev/null; then
                    printf '#!%s\nexec "%s" "$@"\n' "$BASH" "$bin_path" > "$safe_bin/$tool"
                    chmod +x "$safe_bin/$tool"
                fi
            fi
        done
    fi

    stage_minimal_archive "$st" "$old"
    printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
    mkdir -p "$st/session-context/file-history/$CTX_A/$nfc"
    echo one > "$st/session-context/file-history/$CTX_A/$nfc/a"
    write_manifest "$st" "$old"
    (cd "$st" && tar --format=pax -cf ../fixture.tar manifest.json project sessions history-entries.jsonl "session-context/file-history/$CTX_A/$nfc/a") || return 1
    rm -rf "$st/session-context/file-history/$CTX_A/$nfc"
    mkdir -p "$st/session-context/file-history/$CTX_A/$nfd"
    echo two > "$st/session-context/file-history/$CTX_A/$nfd/b"
    (cd "$st" && tar --format=pax -rf ../fixture.tar "session-context/file-history/$CTX_A/$nfd/b") || return 1
    gzip -c "$TEST_DIR/fixture.tar" > "$pax_arc" || return 1
    rm -f "$TEST_DIR/fixture.tar"

    rm -rf "$st/session-context"
    mkdir -p "$st/session-context/debug"
    echo plain > "$st/session-context/debug/$CTX_A.txt"
    write_archive "$st" "$ascii_arc" "$old"

    if fs_is_case_insensitive; then
        before=$(snapshot_tree "$TEST_DIR")
        for mode in --dry-run -f; do
            status=0
            output=$(run_clamp_without_perl "$safe_bin" --unpack "$pax_arc" "$new" -p "$mode" 2>&1) || status=$?
            if [[ "$status" -ne 1 ]]; then
                printf '%s\n' "$output"
                echo "  Assertion failed: [no-perl pax $mode] expected exit 1 on APFS, got $status"
                return 1
            fi
            assert_output_has "$output" "perl" "[no-perl pax $mode] Diagnostic should mention perl" || return 1
            assert_same_snapshot "$before" "$(snapshot_tree "$TEST_DIR")" \
                "[no-perl pax $mode] Refused unpack must leave everything intact" || return 1
            assert_not_exists "$TEST_DIR/work/deep" \
                "[no-perl pax $mode] --parents must not create parents on refusal" || return 1
        done
        output=$(run_clamp_without_perl "$safe_bin" --unpack "$ascii_arc" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" plain \
            "[no-perl ascii] Plain ASCII archive should still unpack without perl" || return 1
    else
        output=$(run_clamp_without_perl "$safe_bin" --unpack "$pax_arc" "$new" -p -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/file-history/$CTX_A/$nfc/a" 2>/dev/null)" one \
            "[no-perl linux] Should restore NFC file" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/file-history/$CTX_A/$nfd/b" 2>/dev/null)" two \
            "[no-perl linux] Should restore NFD file" || return 1
    fi
}

# QA v9 P2-1: when extraction runs on a case-sensitive temp dir for a
# case-insensitive destination, non-ASCII paths outside project/ must be
# refused conservatively before any write while pure ASCII archives pass.
test_context_unpack_mixed_fs_non_ascii_guard() {
    local long_s old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/er/restored" st="$TEST_DIR/stage"
    local u_arc="$TEST_DIR/unicode.claudepack" a_arc="$TEST_DIR/ascii.claudepack" output status
    long_s=$(printf '\305\277')
    reset_unpack_fixture

    # Helper unit checks (literal backslash is ASCII when check_bs=0, flagged when check_bs=1)
    status=0
    clamp_helper _listing_has_non_ascii_non_project $'sessions/escaped\\n\nproject/caf\303\251' 0 || status=$?
    assert_eq "$status" 1 "ASCII backslash and project/ non-ASCII must pass raw check" || return 1
    status=0
    clamp_helper _listing_has_non_ascii_non_project "sessions/agent-${long_s}.jsonl" 0 || status=$?
    assert_eq "$status" 0 "Non-ASCII session path must be detected" || return 1
    status=0
    clamp_helper _listing_has_non_ascii_non_project 'session-context/debug/\303\251' 1 || status=$?
    assert_eq "$status" 0 "Escaped tar -tzf non-project path must be detected when check_bs=1" || return 1

    # Build a non-ASCII archive and a pure ASCII control
    stage_minimal_archive "$st" "$old"
    printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
    mkdir -p "$st/sessions/$CTX_A/subagents"
    printf '{"one":1}\n' > "$st/sessions/$CTX_A/subagents/agent-s.jsonl"
    write_manifest "$st" "$old"
    (cd "$st" && tar --format=pax -cf ../fixture.tar manifest.json project sessions history-entries.jsonl) || return 1
    rm -f "$st/sessions/$CTX_A/subagents/agent-s.jsonl"
    printf '{"two":2}\n' > "$st/sessions/$CTX_A/subagents/agent-${long_s}.jsonl"
    (cd "$st" && tar --format=pax -rf ../fixture.tar "sessions/$CTX_A/subagents/agent-${long_s}.jsonl") || return 1
    gzip -c "$TEST_DIR/fixture.tar" > "$u_arc" || return 1
    rm -f "$TEST_DIR/fixture.tar"

    rm -rf "$st/sessions/$CTX_A"
    mkdir -p "$st/session-context/debug"
    echo plain > "$st/session-context/debug/$CTX_A.txt"
    write_archive "$st" "$a_arc" "$old" || return 1

    # Simulate case-sensitive temp probe + case-insensitive destination
    status=0
    output=$(bash -c '
        source "$1"
        CLAUDE_DIR="$2"
        PROJECTS_DIR="$2/projects"
        HISTORY_FILE="$2/history.jsonl"
        ARCHIVE_PATH="$3"
        DESTINATION="$4"
        PARENTS=true
        FORCE=true
        dir_is_case_insensitive() {
            [[ "${2:-}" == probe ]] && return 1
            return 0
        }
        trap cleanup EXIT
        prepare_unpack_snapshot
    ' _ "$SCRIPT" "$MOCK_CLAUDE_DIR" "$u_arc" "$new" 2>&1) || status=$?
    assert_eq "$status" 1 "Mixed-FS non-ASCII archive must be refused" || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "case-sensitive temp directory and a case-insensitive destination" \
        "Refusal should explain the mixed-filesystem guard" || return 1
    assert_not_exists "$TEST_DIR/work/deep" "No parent directory may be created on refusal" || return 1

    status=0
    output=$(bash -c '
        source "$1"
        CLAUDE_DIR="$2"
        PROJECTS_DIR="$2/projects"
        HISTORY_FILE="$2/history.jsonl"
        ARCHIVE_PATH="$3"
        DESTINATION="$4"
        PARENTS=true
        FORCE=true
        dir_is_case_insensitive() {
            [[ "${2:-}" == probe ]] && return 1
            return 0
        }
        trap cleanup EXIT
        prepare_unpack_snapshot
    ' _ "$SCRIPT" "$MOCK_CLAUDE_DIR" "$a_arc" "$new" 2>&1) || status=$?
    assert_eq "$status" 0 "Mixed-FS pure ASCII control must still pass" || { printf '%s\n' "$output"; return 1; }
}

# QA v9 P2-2: indirect TMPDIR paths ("$new/../scratch" or via an intermediate
# symlink inside a target deleted by --force) must be canonicalized so unpack
# completes without breaking TEMP_DIR or leaking extracted trees.
test_context_unpack_force_resolves_indirect_tmpdir() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/new" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" new_enc variant probe output scratch leaked
    new_enc=$(encode_path "$new")

    reset_unpack_fixture
    mkdir -p "$TEST_DIR/scratch" "$TEST_DIR/outside"
    probe=$(TMPDIR="$TEST_DIR/scratch" mktemp -d)
    rmdir "$probe" 2>/dev/null || rm -rf "$probe"
    if [[ "$probe" != "$TEST_DIR/scratch"/* ]]; then
        log_skip "Platform mktemp ignored TMPDIR override"
        return 0
    fi

    for variant in dotdot-dest link-in-dest link-in-session outward-link-in-dest outward-lf-sibling; do
        reset_unpack_fixture
        rm -rf "$TEST_DIR/scratch" "$TEST_DIR/outside" "$TEST_DIR/tmp-link" "$new"$'\n'
        mkdir -p "$new" "$MOCK_CLAUDE_DIR/projects/$new_enc" "$TEST_DIR/scratch" "$TEST_DIR/outside"
        echo keep-dest > "$new/keep.txt"
        echo keep-sess > "$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt"
        stage_minimal_archive "$st" "$old"
        printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$st/sessions/$CTX_A.jsonl"
        echo ok > "$st/project/ok.txt"
        mkdir -p "$st/session-context/debug"
        echo low > "$st/session-context/debug/$CTX_A.txt"
        write_archive "$st" "$archive" "$old" || return 1

        case "$variant" in
            dotdot-dest)
                mkdir -p "$TEST_DIR/work/scratch"
                scratch="$new/../scratch"
                ;;
            link-in-dest)
                make_test_symlink "$TEST_DIR/outside" "$new/link" || return $?
                make_test_symlink "$new/link" "$TEST_DIR/tmp-link" || return $?
                scratch="$TEST_DIR/tmp-link"
                ;;
            link-in-session)
                make_test_symlink "$TEST_DIR/outside" "$MOCK_CLAUDE_DIR/projects/$new_enc/link" || return $?
                make_test_symlink "$MOCK_CLAUDE_DIR/projects/$new_enc/link" "$TEST_DIR/tmp-link" || return $?
                scratch="$TEST_DIR/tmp-link"
                ;;
            outward-link-in-dest)
                make_test_symlink "$TEST_DIR/outside" "$new/link" || return $?
                scratch="$new/link"
                ;;
            outward-lf-sibling)
                mkdir -p "$new"$'\n'
                make_test_symlink "$new"$'\n' "$new/link" || return $?
                scratch="$new/link"
                ;;
        esac
        output=$(TMPDIR="$scratch" "$SCRIPT" --unpack "$archive" "$new" --dry-run -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_eq "$(cat "$new/keep.txt" 2>/dev/null)" keep-dest "[$variant] Dry run must keep destination sentinel" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt" 2>/dev/null)" keep-sess "[$variant] Dry run must keep session sentinel" || return 1
        output=$(TMPDIR="$scratch" "$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
        assert_output_lacks "$output" "Rollback" "[$variant] Successful unpack must not trigger rollback" || return 1
        assert_eq "$(cat "$new/ok.txt" 2>/dev/null)" ok "[$variant] Project should unpack cleanly" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" low "[$variant] Context should restore cleanly" || return 1
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$new")\"}" "[$variant] Transcript should rewrite cleanly" || return 1
        leaked=$(find "$TEST_DIR/work/scratch" "$TEST_DIR/scratch" "$TEST_DIR/outside" -mindepth 1 -maxdepth 1 2>/dev/null)
        if [[ -d "$new"$'\n' ]]; then
            leaked="${leaked}$(find "$new"$'\n' -mindepth 1 -maxdepth 1 2>/dev/null)"
        fi
        assert_eq "$leaked" "" "[$variant] No extracted TEMP_DIR should leak" || return 1
    done
    rm -rf "$new"$'\n'
}

# QA v10 P2-1: trailing LF in TMPDIR's physical directory must survive when
# creating TRANSCRIPT_BACKUP_DIR so --force transcript rewriting never fails
# after deleting the existing destination and session directories.
test_context_unpack_force_lf_tmpdir_transcript_rewrite() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/new" st="$TEST_DIR/stage"
    local archive="$TEST_DIR/fixture.claudepack" new_enc probe output scratch tmp_link leaked
    new_enc=$(encode_path "$new")

    # Part A: helper contract runs on all platforms
    output=$(bash -c '
        source "$1"
        check() {
            parent_dir_exact "$1"
            if [[ "$REPLY" != "$2" ]]; then
                printf "FAIL %q: got %q want %q\n" "$1" "$REPLY" "$2"
                exit 1
            fi
        }
        check "$2" "$3"
        check "/tmp.XXXXXX" "/"
        check "/" "/"
        check "C:/tmp.XXXXXX" "C:/"
        check "C:/" "C:/"
    ' _ "$SCRIPT" $'/home/nl/scratch\n/tmp.XXXXXX' $'/home/nl/scratch\n' 2>&1) || { printf '%s\n' "$output"; return 1; }

    # Part B: end-to-end CLI check wherever mktemp honors TMPDIR
    reset_unpack_fixture
    scratch="$TEST_DIR/"$'scratch\n'
    tmp_link="$TEST_DIR/tmp-lf"
    rm -rf "$scratch" "$tmp_link"
    mkdir -p "$scratch"
    probe=$(TMPDIR="$scratch" mktemp -d)
    rmdir "$probe" 2>/dev/null || rm -rf "$probe"
    if [[ "$probe" != "$scratch"/* ]]; then
        log_skip "Platform mktemp ignored TMPDIR override"
        return 0
    fi

    mkdir -p "$new" "$MOCK_CLAUDE_DIR/projects/$new_enc"
    echo keep-dest > "$new/keep.txt"
    echo keep-sess > "$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt"
    make_test_symlink "$scratch" "$tmp_link" || return $?
    stage_minimal_archive "$st" "$old"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$st/sessions/$CTX_A.jsonl"
    echo ok > "$st/project/ok.txt"
    mkdir -p "$st/session-context/debug"
    echo low > "$st/session-context/debug/$CTX_A.txt"
    write_archive "$st" "$archive" "$old" || return 1

    output=$(TMPDIR="$tmp_link" "$SCRIPT" --unpack "$archive" "$new" --dry-run -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_eq "$(cat "$new/keep.txt" 2>/dev/null)" keep-dest "Dry run must keep destination sentinel" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt" 2>/dev/null)" keep-sess "Dry run must keep session sentinel" || return 1

    output=$(TMPDIR="$tmp_link" "$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_lacks "$output" "Rollback" "LF TMPDIR unpack must not trigger rollback" || return 1
    assert_eq "$(cat "$new/ok.txt" 2>/dev/null)" ok "Project should unpack cleanly with LF TMPDIR" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/debug/$CTX_A.txt" 2>/dev/null)" low "Context should restore cleanly with LF TMPDIR" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$new")\"}" "Transcript cwd should rewrite cleanly with LF TMPDIR" || return 1
    leaked=$(find "$scratch" -mindepth 1 2>/dev/null)
    assert_eq "$leaked" "" "No temporary directories should leak in LF scratch dir" || return 1
}

# QA v10 P2-2: AppleDouble sidecars (._s and ._ſ) materialized on a
# case-sensitive temp dir must be caught by the mixed-filesystem guard before
# preview completes or any target write occurs.
test_context_unpack_mixed_fs_appledouble_sidecars() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/deep/new" st="$TEST_DIR/stage"
    local u_arc="$TEST_DIR/apple-unicode.claudepack" a_arc="$TEST_DIR/apple-ascii.claudepack"
    local probe_out="$TEST_DIR/probe-out" sample_u="$TEST_DIR/sample-u" sample_a="$TEST_DIR/sample-a"
    local long_s status output
    long_s=$(printf '\305\277')
    reset_unpack_fixture

    # Part A: helper contract runs on all platforms
    rm -rf "$sample_u" "$sample_a"
    mkdir -p "$sample_u/project" "$sample_u/sessions/$CTX_A/subagents"
    echo ok > "$sample_u/project/README.md"
    printf '\000\005\026\007stub' > "$sample_u/sessions/$CTX_A/subagents/._${long_s}"
    mkdir -p "$sample_a/project" "$sample_a/sessions/$CTX_A/subagents"
    printf 'ok\n' > "$sample_a/project/caf$(printf '\303\251').txt"
    printf '\000\005\026\007stub' > "$sample_a/sessions/$CTX_A/subagents/._s"
    echo ok > "$sample_a/sessions/$CTX_A/subagents/"$'line\nbreak'

    status=0
    output=$(bash -c 'source "$1"; _extracted_has_non_ascii_non_project "$2"' _ "$SCRIPT" "$sample_u" 2>&1) || status=$?
    assert_eq "$status" 0 "Extracted non-ASCII AppleDouble sidecar must be detected" || { printf '%s\n' "$output"; return 1; }
    status=0
    output=$(bash -c 'source "$1"; _extracted_has_non_ascii_non_project "$2"' _ "$SCRIPT" "$sample_a" 2>&1) || status=$?
    assert_eq "$status" 1 "Pure ASCII non-project entries (with project/ non-ASCII and LF name) must pass" || { printf '%s\n' "$output"; return 1; }

    # Part B: simulated mixed-FS prepare_unpack_snapshot check when tar materializes AppleDouble
    stage_minimal_archive "$st" "$old"
    printf '{"lower":true}\n' > "$st/sessions/$CTX_A.jsonl"
    mkdir -p "$st/sessions/$CTX_A/subagents"
    printf '\000\005\026\007stub1' > "$st/sessions/$CTX_A/subagents/._s"
    write_manifest "$st" "$old"
    (cd "$st" && tar --format=pax -czf "$a_arc" manifest.json project sessions history-entries.jsonl) || return 1
    printf '\000\005\026\007stub2' > "$st/sessions/$CTX_A/subagents/._${long_s}"
    (cd "$st" && tar --format=pax -czf "$u_arc" manifest.json project sessions history-entries.jsonl) || return 1

    rm -rf "$probe_out"
    mkdir -p "$probe_out"
    tar -xzf "$u_arc" -C "$probe_out" || return 1
    if [[ -z "$(find "$probe_out/sessions/$CTX_A/subagents" -type f 2>/dev/null)" ]]; then
        log_skip "Platform tar did not materialize AppleDouble sidecars"
        return 0
    fi

    status=0
    output=$(bash -c '
        source "$1"
        CLAUDE_DIR="$2"
        PROJECTS_DIR="$2/projects"
        HISTORY_FILE="$2/history.jsonl"
        ARCHIVE_PATH="$3"
        DESTINATION="$4"
        PARENTS=true
        FORCE=true
        dir_is_case_insensitive() {
            [[ "${2:-}" == probe ]] && return 1
            return 0
        }
        trap cleanup EXIT
        prepare_unpack_snapshot
    ' _ "$SCRIPT" "$MOCK_CLAUDE_DIR" "$u_arc" "$new" 2>&1) || status=$?
    assert_eq "$status" 1 "Mixed-FS AppleDouble Unicode sidecars must be refused" || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "case-sensitive temp directory and a case-insensitive destination" \
        "Refusal should explain the mixed-filesystem guard" || return 1
    assert_not_exists "$TEST_DIR/work/deep" "No parent directory may be created on AppleDouble refusal" || return 1

    status=0
    output=$(bash -c '
        source "$1"
        CLAUDE_DIR="$2"
        PROJECTS_DIR="$2/projects"
        HISTORY_FILE="$2/history.jsonl"
        ARCHIVE_PATH="$3"
        DESTINATION="$4"
        PARENTS=true
        FORCE=true
        dir_is_case_insensitive() {
            [[ "${2:-}" == probe ]] && return 1
            return 0
        }
        trap cleanup EXIT
        prepare_unpack_snapshot
    ' _ "$SCRIPT" "$MOCK_CLAUDE_DIR" "$a_arc" "$new" 2>&1) || status=$?
    assert_eq "$status" 0 "Mixed-FS pure-ASCII AppleDouble control must still pass" || { printf '%s\n' "$output"; return 1; }
}

# QA v11 P2: transcript backup under originals/ must preserve a trailing LF
# in the transcript parent directory so --force unpack never fails after
# deleting both existing target directories.
test_context_unpack_force_lf_transcript_parent_dir() {
    local old="$TEST_DIR/work/orig" new="$TEST_DIR/work/new"
    local old_enc new_enc archive="$TEST_DIR/nested-lf.claudepack" sub output nested_file
    old_enc=$(encode_path "$old")
    new_enc=$(encode_path "$new")

    reset_unpack_fixture
    rm -f "$archive"
    mkdir -p "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A/subagents/"$'nested\n'
    echo orig-marker > "$old/README.md"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/history.jsonl"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl"
    sub="$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A/subagents/"$'nested\n'
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$sub/entry.jsonl"

    output=$("$SCRIPT" --pack "$old" "$archive" -f 2>&1) || { printf '%s\n' "$output"; return 1; }

    rm -rf "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"
    mkdir -p "$new" "$MOCK_CLAUDE_DIR/projects/$new_enc"
    echo keep-dest > "$new/keep.txt"
    echo keep-sess > "$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt"

    output=$("$SCRIPT" --unpack "$archive" "$new" --dry-run -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_eq "$(cat "$new/keep.txt" 2>/dev/null)" keep-dest "Dry run must keep destination sentinel" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/keep.txt" 2>/dev/null)" keep-sess "Dry run must keep session sentinel" || return 1

    output=$("$SCRIPT" --unpack "$archive" "$new" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_output_lacks "$output" "Rollback" "LF transcript parent unpack must not trigger rollback" || return 1
    assert_eq "$(cat "$new/README.md" 2>/dev/null)" orig-marker "Project marker should unpack cleanly" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$new")\"}" "Root transcript cwd should rewrite cleanly" || return 1
    nested_file="$MOCK_CLAUDE_DIR/projects/$new_enc/$CTX_A/subagents/"$'nested\n'"/entry.jsonl"
    assert_eq "$(cat "$nested_file" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$new")\"}" "LF-parent nested transcript cwd should rewrite cleanly" || return 1
}

# QA v11 P3: path_is_or_under and resolve_absolute_path must preserve a
# trailing LF in a sibling directory name so it is never confused with the
# non-LF directory.
test_path_is_or_under_preserves_lf_sibling() {
    local sib="$TEST_DIR/sib" sib_lf="$TEST_DIR/"$'sib\n' output status
    rm -rf "$sib" "$sib_lf"
    mkdir -p "$sib" "$sib_lf"
    if [[ "$sib" -ef "$sib_lf" ]]; then
        rm -rf "$sib" "$sib_lf"
        echo "  Assertion failed: sib and sib+LF unexpectedly share an inode"
        return 1
    fi
    : > "$sib_lf/arc.claudepack"

    status=0
    output=$(bash -c 'source "$1"; path_is_or_under "$2" "$3"' _ "$SCRIPT" "$sib_lf/tmp.XXXXXX" "$sib" 2>&1) || status=$?
    assert_eq "$status" 1 "Child of LF sibling must not match non-LF dir" || { printf '%s\n' "$output"; rm -rf "$sib" "$sib_lf"; return 1; }

    status=0
    output=$(bash -c 'source "$1"; path_is_or_under "$2" "$3"' _ "$SCRIPT" "$sib/tmp.XXXXXX" "$sib" 2>&1) || status=$?
    assert_eq "$status" 0 "Child of target dir must match target dir" || { printf '%s\n' "$output"; rm -rf "$sib" "$sib_lf"; return 1; }

    output=$(bash -c 'source "$1"; resolve_absolute_path "$2"' _ "$SCRIPT" "$sib_lf/arc.claudepack" 2>&1) || {
        printf '%s\n' "$output"; rm -rf "$sib" "$sib_lf"; return 1
    }
    assert_eq "$output" "$sib_lf/arc.claudepack" "resolve_absolute_path must preserve LF in file parent dir" || { rm -rf "$sib" "$sib_lf"; return 1; }
    rm -rf "$sib" "$sib_lf"
}

# QA v12 P1 + P2-1: project destinations containing a literal newline must be
# refused before any write (including when the archive sits inside the selected
# LF directory or when the child directory does not exist yet), while unpacking
# an archive from an LF sibling into the plain sibling still succeeds.
test_unpack_rejects_lf_destination_and_preserves_siblings() {
    local old="$TEST_DIR/work/orig" plain="$TEST_DIR/work/new"
    local selected old_enc plain_enc selected_enc child_enc archive neutral_arc output status
    selected="${plain}"$'\n'
    old_enc=$(encode_path "$old")
    plain_enc=$(encode_path "$plain")
    selected_enc=$(encode_path "$selected")
    child_enc=$(encode_path "$plain/child")
    archive="$selected/a.claudepack"
    neutral_arc="$TEST_DIR/neutral.claudepack"

    reset_unpack_fixture
    rm -rf "$plain" "$selected" "$neutral_arc"
    mkdir -p "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"
    echo orig-marker > "$old/README.md"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/history.jsonl"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl"

    output=$("$SCRIPT" --pack "$old" "$neutral_arc" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    mkdir -p "$selected"
    cp "$neutral_arc" "$archive" || return 1
    rm -f "$neutral_arc"
    rm -rf "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"

    mkdir -p "$plain" "$MOCK_CLAUDE_DIR/projects/$plain_enc" "$MOCK_CLAUDE_DIR/projects/$selected_enc"
    echo keep-plain > "$plain/keep.txt"
    echo keep-selected > "$selected/keep.txt"
    echo keep-plain-sess > "$MOCK_CLAUDE_DIR/projects/$plain_enc/keep.txt"
    echo keep-selected-sess > "$MOCK_CLAUDE_DIR/projects/$selected_enc/keep.txt"

    # P1 reverse case: archive inside selected LF dir, destination is selected LF dir
    for mode in --dry-run ""; do
        status=0
        if [[ -n "$mode" ]]; then
            output=$("$SCRIPT" --unpack "$archive" "$selected" "$mode" -f 2>&1) || status=$?
        else
            output=$("$SCRIPT" --unpack "$archive" "$selected" -f 2>&1) || status=$?
        fi
        assert_eq "$status" 1 "LF destination ($mode) must be refused" || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
        assert_output_has "$output" "cannot contain a newline" "LF destination ($mode) refusal must mention newline" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$plain/keep.txt" 2>/dev/null)" keep-plain "Plain sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$selected/keep.txt" 2>/dev/null)" keep-selected "Selected sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$plain_enc/keep.txt" 2>/dev/null)" keep-plain-sess "Plain session sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$selected_enc/keep.txt" 2>/dev/null)" keep-selected-sess "Selected session sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_exists "$archive" "Archive inside LF dir must stay intact" || { rm -rf "$selected"; return 1; }
    done

    # P2-1 unpack: absent child under LF dir must not touch plain/child decoy
    mkdir -p "$plain/child" "$MOCK_CLAUDE_DIR/projects/$child_enc"
    echo keep-child > "$plain/child/keep.txt"
    echo keep-child-sess > "$MOCK_CLAUDE_DIR/projects/$child_enc/keep.txt"
    for mode in --dry-run ""; do
        status=0
        if [[ -n "$mode" ]]; then
            output=$("$SCRIPT" --unpack "$archive" "$selected/child" "$mode" -f 2>&1) || status=$?
        else
            output=$("$SCRIPT" --unpack "$archive" "$selected/child" -f 2>&1) || status=$?
        fi
        assert_eq "$status" 1 "Absent LF-parent unpack ($mode) must be refused" || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
        assert_output_has "$output" "cannot contain a newline" "Absent LF-parent unpack ($mode) refusal must mention newline" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$plain/child/keep.txt" 2>/dev/null)" keep-child "Plain child sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$child_enc/keep.txt" 2>/dev/null)" keep-child-sess "Plain child session sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_not_exists "$selected/child" "Absent LF child must not be created" || { rm -rf "$selected"; return 1; }
    done

    # Control: archive inside LF sibling unpacked to plain sibling must succeed
    output=$("$SCRIPT" --unpack "$archive" "$plain" --dry-run -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
    assert_eq "$(cat "$plain/keep.txt" 2>/dev/null)" keep-plain "Control dry-run must keep plain sentinel" || { rm -rf "$selected"; return 1; }
    output=$("$SCRIPT" --unpack "$archive" "$plain" -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
    assert_eq "$(cat "$plain/README.md" 2>/dev/null)" orig-marker "Control unpack must restore plain marker" || { rm -rf "$selected"; return 1; }
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$plain_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$plain")\"}" "Control unpack must rewrite plain cwd" || { rm -rf "$selected"; return 1; }
    assert_eq "$(cat "$selected/keep.txt" 2>/dev/null)" keep-selected "Control unpack must leave LF sibling intact" || { rm -rf "$selected"; return 1; }
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$selected_enc/keep.txt" 2>/dev/null)" keep-selected-sess "Control unpack must leave LF session intact" || { rm -rf "$selected"; return 1; }
    assert_exists "$archive" "Control unpack must leave archive in LF sibling intact" || { rm -rf "$selected"; return 1; }
    rm -rf "$selected"
}

# QA v12 P2-1 pack: --pack -f to an absent file under an LF-ending parent
# directory must write the LF output file and leave a decoy under the plain
# sibling untouched.
test_pack_force_absent_lf_parent_preserves_plain_decoy() {
    local old="$TEST_DIR/work/orig" plain="$TEST_DIR/work/out" lf_dir old_enc output listing
    lf_dir="${plain}"$'\n'
    old_enc=$(encode_path "$old")

    reset_unpack_fixture
    rm -rf "$plain" "$lf_dir"
    mkdir -p "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc" "$plain" "$lf_dir"
    echo orig-data > "$old/README.md"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/history.jsonl"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl"
    echo decoy-sentinel > "$plain/output.claudepack"

    output=$("$SCRIPT" --pack "$old" "$lf_dir/output.claudepack" -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$lf_dir"; return 1; }
    assert_exists "$lf_dir/output.claudepack" "Packed archive must be created under LF parent" || { rm -rf "$lf_dir"; return 1; }
    listing=$(tar -tzf "$lf_dir/output.claudepack" 2>&1) || { printf '%s\n' "$listing"; rm -rf "$lf_dir"; return 1; }
    assert_output_has "$listing" "manifest.json" "Packed archive must contain manifest.json" || { rm -rf "$lf_dir"; return 1; }
    assert_output_has "$listing" "project/README.md" "Packed archive must contain project/README.md" || { rm -rf "$lf_dir"; return 1; }
    assert_eq "$(cat "$plain/output.claudepack" 2>/dev/null)" decoy-sentinel "Plain sibling decoy file must stay untouched" || { rm -rf "$lf_dir"; return 1; }
    rm -rf "$lf_dir"
}

# QA v12 P2-2: dir_is_case_insensitive must preserve trailing LF bytes when
# toggling ASCII case on the first eligible entry and on the directory name,
# while still skipping ambiguous hard-linked pairs on case-sensitive filesystems.
test_dir_is_case_insensitive_preserves_lf_names() {
    local base="$TEST_DIR/ci-lf" want got
    rm -rf "$base"
    mkdir -p "$base/only-lf" "$base/"$'empty\n'
    : > "$base/only-lf/"$'!a\n'

    want=0
    bash -c 'source "$1"; dir_is_case_insensitive "$2" probe' _ "$SCRIPT" "$base" || want=$?

    got=0
    bash -c 'source "$1"; dir_is_case_insensitive "$2"' _ "$SCRIPT" "$base/only-lf" || got=$?
    assert_eq "$got" "$want" "Single LF-ending entry must match filesystem case sensitivity" || { rm -rf "$base"; return 1; }

    got=0
    bash -c 'source "$1"; dir_is_case_insensitive "$2"' _ "$SCRIPT" "$base/"$'empty\n' || got=$?
    assert_eq "$got" "$want" "Empty LF-ending dir must match filesystem case sensitivity" || { rm -rf "$base"; return 1; }

    if [[ "$want" -eq 1 ]]; then
        mkdir -p "$base/hl-lf"
        : > "$base/hl-lf/"$'!a\n'
        ln "$base/hl-lf/"$'!a\n' "$base/hl-lf/"$'!A\n'
        got=0
        bash -c 'source "$1"; dir_is_case_insensitive "$2"' _ "$SCRIPT" "$base/hl-lf" || got=$?
        assert_eq "$got" 1 "Hard-linked LF pair on case-sensitive FS must be skipped as ambiguous" || { rm -rf "$base"; return 1; }
    fi
    rm -rf "$base"
}

# QA v13 P1-1: --unpack --force must refuse when the archive sits inside the
# destination behind an LF-ending symlink hop or an LF-ending archive basename
# beside a plain decoy symlink pointing outside the destination.
test_unpack_force_lf_symlink_chain_archive_guard() {
    local old="$TEST_DIR/work/orig" dest="$TEST_DIR/work/dest"
    local old_enc dest_enc base_arc target_arc mid link outside_arc chain mode output status
    old_enc=$(encode_path "$old")
    dest_enc=$(encode_path "$dest")
    base_arc="$TEST_DIR/base.claudepack"
    outside_arc="$TEST_DIR/outside.claudepack"

    reset_unpack_fixture
    rm -f "$base_arc" "$outside_arc"
    mkdir -p "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"
    echo orig-marker > "$old/README.md"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/history.jsonl"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl"
    output=$("$SCRIPT" --pack "$old" "$base_arc" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    rm -rf "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"

    for chain in lf-mid lf-basename plain-mid; do
        rm -rf "$dest" "$MOCK_CLAUDE_DIR/projects/$dest_enc" "$TEST_DIR/mid" "$TEST_DIR/mid"$'\n' \
            "$TEST_DIR/link" "$TEST_DIR/link-lf" "$TEST_DIR/link-plain" "$outside_arc"
        mkdir -p "$dest" "$MOCK_CLAUDE_DIR/projects/$dest_enc"
        echo keep-dest > "$dest/keep.txt"
        echo keep-sess > "$MOCK_CLAUDE_DIR/projects/$dest_enc/keep.txt"
        cp "$base_arc" "$outside_arc" || return 1

        case "$chain" in
            lf-mid)
                target_arc="$dest/a.claudepack"
                cp "$base_arc" "$target_arc" || return 1
                mid="$TEST_DIR/mid"$'\n'
                link="$TEST_DIR/link"
                make_test_symlink "$target_arc" "$mid" || return $?
                make_test_symlink "$mid" "$link" || return $?
                ;;
            lf-basename)
                target_arc="$dest/a.claudepack"$'\n'
                cp "$base_arc" "$target_arc" || return 1
                make_test_symlink "$outside_arc" "$dest/a.claudepack" || return $?
                link="$TEST_DIR/link-lf"
                make_test_symlink "$target_arc" "$link" || return $?
                ;;
            plain-mid)
                target_arc="$dest/a.claudepack"
                cp "$base_arc" "$target_arc" || return 1
                mid="$TEST_DIR/mid"
                link="$TEST_DIR/link-plain"
                make_test_symlink "$target_arc" "$mid" || return $?
                make_test_symlink "$mid" "$link" || return $?
                ;;
        esac

        for mode in --dry-run ""; do
            status=0
            if [[ -n "$mode" ]]; then
                output=$("$SCRIPT" --unpack "$link" "$dest" "$mode" -f 2>&1) || status=$?
            else
                output=$("$SCRIPT" --unpack "$link" "$dest" -f 2>&1) || status=$?
            fi
            assert_eq "$status" 1 "[$chain $mode] Must refuse archive inside --force destination" || { printf '%s\n' "$output"; return 1; }
            assert_output_has "$output" "would remove" "[$chain $mode] Refusal should explain deletion guard" || return 1
            assert_exists "$target_arc" "[$chain $mode] Target archive must stay intact" || return 1
            if [[ ! "$link" -ef "$target_arc" ]]; then
                echo "  Assertion failed: [$chain $mode] Symlink no longer matches target archive"
                return 1
            fi
            cmp -s "$base_arc" "$target_arc" || { echo "  Assertion failed: [$chain $mode] Archive bytes changed"; return 1; }
            assert_eq "$(cat "$dest/keep.txt" 2>/dev/null)" keep-dest "[$chain $mode] Destination sentinel must stay intact" || return 1
            assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$dest_enc/keep.txt" 2>/dev/null)" keep-sess "[$chain $mode] Session sentinel must stay intact" || return 1
        done
    done
    rm -f "$base_arc" "$outside_arc" "$TEST_DIR/mid" "$TEST_DIR/mid"$'\n' \
        "$TEST_DIR/link" "$TEST_DIR/link-lf" "$TEST_DIR/link-plain"
}

# QA v13 P1-2: explicitly empty destination "" must be refused before any write
# in both LF-ending and plain CWDs, while explicit "." and omitted --pack output
# continue to work.
test_unpack_force_rejects_empty_destination() {
    local old="$TEST_DIR/work/orig" plain="$TEST_DIR/work/new"
    local selected old_enc plain_enc selected_enc ext_arc sel_arc mode output status
    selected="${plain}"$'\n'
    old_enc=$(encode_path "$old")
    plain_enc=$(encode_path "$plain")
    selected_enc=$(encode_path "$selected")
    ext_arc="$TEST_DIR/ext.claudepack"
    sel_arc="$selected/a.claudepack"

    reset_unpack_fixture
    rm -rf "$plain" "$selected" "$ext_arc"
    mkdir -p "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"
    echo orig-marker > "$old/README.md"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/history.jsonl"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl"
    output=$("$SCRIPT" --pack "$old" "$ext_arc" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    rm -rf "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"

    mkdir -p "$plain" "$selected" "$MOCK_CLAUDE_DIR/projects/$plain_enc" "$MOCK_CLAUDE_DIR/projects/$selected_enc"
    cp "$ext_arc" "$sel_arc" || return 1
    echo keep-plain > "$plain/keep.txt"
    echo keep-selected > "$selected/keep.txt"
    echo keep-plain-sess > "$MOCK_CLAUDE_DIR/projects/$plain_enc/keep.txt"
    echo keep-selected-sess > "$MOCK_CLAUDE_DIR/projects/$selected_enc/keep.txt"

    # Empty destination from LF-ending CWD
    for mode in --dry-run ""; do
        status=0
        if [[ -n "$mode" ]]; then
            output=$(cd "$selected" && "$SCRIPT" --unpack "$sel_arc" "" "$mode" -f 2>&1) || status=$?
        else
            output=$(cd "$selected" && "$SCRIPT" --unpack "$sel_arc" "" -f 2>&1) || status=$?
        fi
        assert_eq "$status" 1 "[lf-cwd $mode] Empty destination must be refused" || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$plain/keep.txt" 2>/dev/null)" keep-plain "[lf-cwd $mode] Plain sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$selected/keep.txt" 2>/dev/null)" keep-selected "[lf-cwd $mode] Selected sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$plain_enc/keep.txt" 2>/dev/null)" keep-plain-sess "[lf-cwd $mode] Plain session sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$selected_enc/keep.txt" 2>/dev/null)" keep-selected-sess "[lf-cwd $mode] Selected session sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        cmp -s "$ext_arc" "$sel_arc" || { echo "  Assertion failed: [lf-cwd $mode] Archive bytes changed"; rm -rf "$selected"; return 1; }
    done

    # Empty destination from plain CWD
    for mode in --dry-run ""; do
        status=0
        if [[ -n "$mode" ]]; then
            output=$(cd "$plain" && "$SCRIPT" --unpack "$ext_arc" "" "$mode" -f 2>&1) || status=$?
        else
            output=$(cd "$plain" && "$SCRIPT" --unpack "$ext_arc" "" -f 2>&1) || status=$?
        fi
        assert_eq "$status" 1 "[plain-cwd $mode] Empty destination must be refused" || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$plain/keep.txt" 2>/dev/null)" keep-plain "[plain-cwd $mode] Plain sentinel must stay intact" || { rm -rf "$selected"; return 1; }
        assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$plain_enc/keep.txt" 2>/dev/null)" keep-plain-sess "[plain-cwd $mode] Plain session sentinel must stay intact" || { rm -rf "$selected"; return 1; }
    done

    # Explicit "." control still restores to plain CWD
    output=$(cd "$plain" && "$SCRIPT" --unpack "$ext_arc" . -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
    assert_eq "$(cat "$plain/README.md" 2>/dev/null)" orig-marker "Explicit dot destination must unpack into CWD" || { rm -rf "$selected"; return 1; }
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$plain_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$plain")\"}" "Explicit dot destination must rewrite cwd" || { rm -rf "$selected"; return 1; }

    # Explicit empty --pack output rejected; omitted output still creates default archive
    status=0
    output=$("$SCRIPT" --pack "$plain" "" 2>&1) || status=$?
    assert_eq "$status" 1 "Explicit empty --pack output must be refused" || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
    rm -f "$TEST_DIR/new.claudepack"
    output=$(cd "$TEST_DIR" && "$SCRIPT" --pack "$plain" -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$selected"; return 1; }
    assert_exists "$TEST_DIR/new.claudepack" "Omitted --pack output must create default archive" || { rm -rf "$selected"; return 1; }
    rm -rf "$selected" "$ext_arc" "$TEST_DIR/new.claudepack"
}

# QA v13 P2: automatic --fix discovery must use NUL-delimited find and skip
# LF-bearing candidates instead of truncating them onto an unrelated sibling.
test_fix_auto_skips_lf_candidate_preserves_plain_sibling() {
    local old="$TEST_DIR/old/project" old_enc plain="$TEST_DIR/new" plain_enc lf_dir="$TEST_DIR/"$'new\n' found="$TEST_DIR/found/project" found_enc output
    old_enc=$(encode_path "$old")
    plain_enc=$(encode_path "$plain")
    found_enc=$(encode_path "$found")

    reset_unpack_fixture
    rm -rf "$plain" "$lf_dir" "$TEST_DIR/found"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$old_enc" "$plain" "$lf_dir/project"
    echo keep-new > "$plain/keep.txt"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/history.jsonl"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl"

    output=$(HOME="$TEST_DIR" "$SCRIPT" --fix --dry-run -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$lf_dir"; return 1; }
    assert_output_has "$output" "containing a newline character" "Dry-run auto-fix must warn about skipped LF candidate" || { rm -rf "$lf_dir"; return 1; }
    assert_output_has "$output" "No matching directory found" "Dry-run auto-fix must not pick truncated plain sibling" || { rm -rf "$lf_dir"; return 1; }
    assert_eq "$(cat "$plain/keep.txt" 2>/dev/null)" keep-new "Dry-run must keep plain sibling intact" || { rm -rf "$lf_dir"; return 1; }
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$plain_enc" "Dry-run must not create plain sibling session folder" || { rm -rf "$lf_dir"; return 1; }

    output=$(HOME="$TEST_DIR" "$SCRIPT" --fix -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$lf_dir"; return 1; }
    assert_output_has "$output" "containing a newline character" "Auto-fix must warn about skipped LF candidate" || { rm -rf "$lf_dir"; return 1; }
    assert_output_has "$output" "No matching directory found" "Auto-fix must not pick truncated plain sibling" || { rm -rf "$lf_dir"; return 1; }
    assert_eq "$(cat "$plain/keep.txt" 2>/dev/null)" keep-new "Auto-fix must keep plain sibling intact" || { rm -rf "$lf_dir"; return 1; }
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$plain_enc" "Auto-fix must not move sessions to plain sibling" || { rm -rf "$lf_dir"; return 1; }
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$old\"" || { rm -rf "$lf_dir"; return 1; }
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$old")\"}" "Broken transcript must stay intact" || { rm -rf "$lf_dir"; return 1; }

    # Control: valid ordinary directory is still found and repaired while LF candidate is skipped
    mkdir -p "$found"
    output=$(HOME="$TEST_DIR" "$SCRIPT" --fix -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$lf_dir" "$TEST_DIR/found"; return 1; }
    assert_output_has "$output" "containing a newline character" "Control auto-fix should still warn about skipped LF candidate" || { rm -rf "$lf_dir" "$TEST_DIR/found"; return 1; }
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$found\"" || { rm -rf "$lf_dir" "$TEST_DIR/found"; return 1; }
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$found_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$found")\"}" "Control auto-fix must rewrite transcript to real match" || { rm -rf "$lf_dir" "$TEST_DIR/found"; return 1; }
    assert_eq "$(cat "$plain/keep.txt" 2>/dev/null)" keep-new "Control auto-fix must keep plain sibling intact" || { rm -rf "$lf_dir" "$TEST_DIR/found"; return 1; }
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$plain_enc" "Control auto-fix must leave plain sibling session folder absent" || { rm -rf "$lf_dir" "$TEST_DIR/found"; return 1; }
    rm -rf "$lf_dir" "$TEST_DIR/found"
}

# QA v14 P1: --unpack --force must fail closed when readlink fails on any hop,
# when symlink resolution hits the depth limit, or when resolve_physical_path
# returns an unresolved symlink, while an ordinary external link chain succeeds.
test_unpack_force_refuses_readlink_failure_and_unresolved_symlink() {
    local old="$TEST_DIR/work/orig" dest="$TEST_DIR/work/dest"
    local old_enc dest_enc base_arc target_arc mid link ext_arc ext_mid ext_link
    local badbin real_readlink fault mode output status
    old_enc=$(encode_path "$old")
    dest_enc=$(encode_path "$dest")
    base_arc="$TEST_DIR/base.claudepack"
    ext_arc="$TEST_DIR/ext.claudepack"
    target_arc="$dest/a.claudepack"
    mid="$TEST_DIR/mid"
    link="$TEST_DIR/link"
    ext_mid="$TEST_DIR/ext-mid"
    ext_link="$TEST_DIR/ext-link"
    badbin="$TEST_DIR/badbin"
    real_readlink=$(command -v readlink)

    reset_unpack_fixture
    rm -rf "$dest" "$MOCK_CLAUDE_DIR/projects/$dest_enc" "$base_arc" "$ext_arc" \
        "$mid" "$link" "$ext_mid" "$ext_link" "$badbin" "$TEST_DIR/loop-a" "$TEST_DIR/loop-b"
    mkdir -p "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"
    echo orig-marker > "$old/README.md"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/history.jsonl"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl"
    output=$("$SCRIPT" --pack "$old" "$base_arc" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    rm -rf "$old" "$MOCK_CLAUDE_DIR/projects/$old_enc"

    mkdir -p "$dest" "$MOCK_CLAUDE_DIR/projects/$dest_enc" "$badbin"
    cp "$base_arc" "$target_arc" || return 1
    echo keep-dest > "$dest/keep.txt"
    echo keep-sess > "$MOCK_CLAUDE_DIR/projects/$dest_enc/keep.txt"
    make_test_symlink "$target_arc" "$mid" || return $?
    make_test_symlink "$mid" "$link" || return $?

    for fault in fail-hop1 fail-hop2 fail-all; do
        case "$fault" in
            fail-hop1)
                cat > "$badbin/readlink" <<EOF
#!/bin/bash
if [[ "\${1:-}" == -n && "\${2:-}" == "$link" ]]; then exit 1; fi
exec "$real_readlink" "\$@"
EOF
                ;;
            fail-hop2)
                cat > "$badbin/readlink" <<EOF
#!/bin/bash
if [[ "\${1:-}" == -n && "\${2:-}" == "$mid" ]]; then exit 1; fi
exec "$real_readlink" "\$@"
EOF
                ;;
            fail-all)
                cat > "$badbin/readlink" <<EOF
#!/bin/bash
exit 127
EOF
                ;;
        esac
        chmod +x "$badbin/readlink"
        for mode in --dry-run ""; do
            status=0
            if [[ -n "$mode" ]]; then
                output=$(PATH="$badbin:$PATH" "$SCRIPT" --unpack "$link" "$dest" "$mode" -f 2>&1) || status=$?
            else
                output=$(PATH="$badbin:$PATH" "$SCRIPT" --unpack "$link" "$dest" -f 2>&1) || status=$?
            fi
            assert_eq "$status" 1 "[$fault $mode] Must fail closed on readlink failure" || { printf '%s\n' "$output"; return 1; }
            assert_output_has "$output" "Could not verify physical path of archive" \
                "[$fault $mode] Refusal should explain archive physical-path verification failure" || return 1
            cmp -s "$base_arc" "$target_arc" || { echo "  Assertion failed: [$fault $mode] Archive bytes changed"; return 1; }
            if [[ ! "$link" -ef "$target_arc" ]]; then
                echo "  Assertion failed: [$fault $mode] Symlink no longer matches target archive"
                return 1
            fi
            assert_eq "$(cat "$dest/keep.txt" 2>/dev/null)" keep-dest "[$fault $mode] Destination sentinel must stay intact" || return 1
            assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$dest_enc/keep.txt" 2>/dev/null)" keep-sess "[$fault $mode] Session sentinel must stay intact" || return 1
        done
    done

    # Depth-limit symlink loop must fail resolve_physical_path
    make_test_symlink "$TEST_DIR/loop-b" "$TEST_DIR/loop-a" || return $?
    make_test_symlink "$TEST_DIR/loop-a" "$TEST_DIR/loop-b" || return $?
    status=0
    output=$(bash -c 'source "$1"; resolve_physical_path "$2"' _ "$SCRIPT" "$TEST_DIR/loop-a" 2>&1) || status=$?
    assert_eq "$status" 1 "Symlink loop must fail resolve_physical_path" || { printf '%s\n' "$output"; return 1; }

    # Unresolved symlink returned by resolve_physical_path must be rejected by validate_unpack
    status=0
    output=$(bash -c '
        source "$1"
        CLAUDE_DIR="$2"
        PROJECTS_DIR="$2/projects"
        HISTORY_FILE="$2/history.jsonl"
        ARCHIVE_PATH="$3"
        DESTINATION="$4"
        FORCE=true
        trap cleanup EXIT
        real_rpp=$(declare -f resolve_physical_path)
        eval "${real_rpp/resolve_physical_path/__real_resolve_physical_path}"
        resolve_physical_path() {
            if [[ "$1" == "$ARCHIVE_PATH" ]]; then
                printf "%s\n" "$ARCHIVE_PATH"
                return 0
            fi
            __real_resolve_physical_path "$@"
        }
        validate_unpack
    ' _ "$SCRIPT" "$MOCK_CLAUDE_DIR" "$link" "$dest" 2>&1) || status=$?
    assert_eq "$status" 1 "Unresolved symlink from resolve_physical_path must be refused" || { printf '%s\n' "$output"; return 1; }
    assert_output_has "$output" "Could not verify physical path of archive" \
        "Unresolved symlink refusal should mention archive physical-path verification" || return 1
    assert_eq "$(cat "$dest/keep.txt" 2>/dev/null)" keep-dest "Destination sentinel must stay intact after unresolved-link refusal" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$dest_enc/keep.txt" 2>/dev/null)" keep-sess "Session sentinel must stay intact after unresolved-link refusal" || return 1

    # Ordinary external symlink chain control must still succeed
    cp "$base_arc" "$ext_arc" || return 1
    make_test_symlink "$ext_arc" "$ext_mid" || return $?
    make_test_symlink "$ext_mid" "$ext_link" || return $?
    output=$("$SCRIPT" --unpack "$ext_link" "$dest" -f 2>&1) || { printf '%s\n' "$output"; return 1; }
    assert_eq "$(cat "$dest/README.md" 2>/dev/null)" orig-marker "External symlink chain should unpack cleanly" || return 1
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$dest_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$dest")\"}" \
        "External symlink chain should rewrite transcript cwd" || return 1
    rm -rf "$base_arc" "$ext_arc" "$mid" "$link" "$ext_mid" "$ext_link" "$badbin" "$TEST_DIR/loop-a" "$TEST_DIR/loop-b"
}

# QA v14 P2: automatic --fix must compare basenames literally so skipping an
# LF candidate with a glob metacharacter (like demo?) never leaves a wildcard
# match (demoX) as the sole candidate.
test_fix_auto_literal_basename_ignores_wildcards_with_lf() {
    local old="$TEST_DIR/old/demo?" old_enc lf_dir="$TEST_DIR/"$'new\n'
    local demox="$TEST_DIR/unrelated/demoX" demox_enc found="$TEST_DIR/found/demo?" found_enc output
    old_enc=$(encode_path "$old")
    demox_enc=$(encode_path "$demox")
    found_enc=$(encode_path "$found")

    reset_unpack_fixture
    rm -rf "$TEST_DIR/new" "$lf_dir" "$TEST_DIR/unrelated" "$TEST_DIR/found"
    mkdir -p "$MOCK_CLAUDE_DIR/projects/$old_enc" "$TEST_DIR/new" "$lf_dir/demo?" "$demox"
    echo keep-demox > "$demox/keep.txt"
    printf '{"project":"%s","session":"s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/history.jsonl"
    printf '{"cwd":"%s"}\n' "$(json_esc "$old")" > "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl"

    output=$(HOME="$TEST_DIR" "$SCRIPT" --fix --dry-run -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_output_has "$output" "containing a newline character" "Dry-run auto-fix must warn about skipped LF literal match" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_output_has "$output" "No matching directory found" "Dry-run auto-fix must not treat demoX as a match for demo?" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_output_lacks "$output" "demoX" "Dry-run auto-fix must not propose wildcard match demoX" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_eq "$(cat "$demox/keep.txt" 2>/dev/null)" keep-demox "Dry-run must keep demoX intact" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$demox_enc" "Dry-run must not create demoX session folder" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }

    output=$(HOME="$TEST_DIR" "$SCRIPT" --fix -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_output_has "$output" "containing a newline character" "Auto-fix must warn about skipped LF literal match" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_output_has "$output" "No matching directory found" "Auto-fix must not treat demoX as a match for demo?" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_output_lacks "$output" "demoX" "Auto-fix must not propose wildcard match demoX" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_eq "$(cat "$demox/keep.txt" 2>/dev/null)" keep-demox "Auto-fix must keep demoX intact" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$demox_enc" "Auto-fix must not move session to demoX" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$old\"" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$old_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$old")\"}" \
        "Broken transcript must stay intact when only LF and wildcard directories exist" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated"; return 1; }

    # Valid literal control alongside both LF literal and wildcard decoy
    mkdir -p "$found"
    output=$(HOME="$TEST_DIR" "$SCRIPT" --fix -f 2>&1) || { printf '%s\n' "$output"; rm -rf "$lf_dir" "$TEST_DIR/unrelated" "$TEST_DIR/found"; return 1; }
    assert_output_has "$output" "containing a newline character" "Control auto-fix should still warn about skipped LF candidate" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated" "$TEST_DIR/found"; return 1; }
    assert_contains "$MOCK_CLAUDE_DIR/history.jsonl" "\"project\":\"$found\"" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated" "$TEST_DIR/found"; return 1; }
    assert_eq "$(cat "$MOCK_CLAUDE_DIR/projects/$found_enc/$CTX_A.jsonl" 2>/dev/null)" "{\"cwd\":\"$(json_esc "$found")\"}" \
        "Control auto-fix must rewrite transcript to literal demo?" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated" "$TEST_DIR/found"; return 1; }
    assert_eq "$(cat "$demox/keep.txt" 2>/dev/null)" keep-demox "Control auto-fix must keep demoX intact" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated" "$TEST_DIR/found"; return 1; }
    assert_not_exists "$MOCK_CLAUDE_DIR/projects/$demox_enc" "Control auto-fix must leave demoX session folder absent" || { rm -rf "$lf_dir" "$TEST_DIR/unrelated" "$TEST_DIR/found"; return 1; }
    rm -rf "$lf_dir" "$TEST_DIR/unrelated" "$TEST_DIR/found"
}

# QA v9 P3: snapshot_tree must detect content changes inside filenames ending
# with a literal newline and produce zero stderr.
test_snapshot_tree_detects_lf_filename_change() {
    local d="$TEST_DIR/lf-snap" err_file="$TEST_DIR/lf-snap.err" s1 s2
    rm -rf "$d" "$err_file"
    mkdir -p "$d"
    echo abc > "$d/"$'file\n'
    s1=$(snapshot_tree "$d" 2> "$err_file")
    assert_eq "$(cat "$err_file")" "" "snapshot_tree must emit no stderr on LF filenames" || return 1
    echo xyz > "$d/"$'file\n'
    s2=$(snapshot_tree "$d" 2> "$err_file")
    assert_eq "$(cat "$err_file")" "" "snapshot_tree must emit no stderr on second run" || return 1
    if [[ "$s1" == "$s2" ]]; then
        echo "  Assertion failed: snapshot_tree treated abc and xyz in LF filename as equal"
        return 1
    fi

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
        # additional context directories (issue #5)
        test_extra_dirs_move
        test_extra_dirs_move_dry_run
        test_extra_dirs_move_rollback
        test_extra_dirs_merge_and_rollback
        test_extra_dirs_fix_explicit_and_rollback
        test_extra_dirs_fix_only_extras
        test_extra_dirs_fix_auto
        test_extra_dirs_refuse_symlinks_and_collisions
        test_extra_dirs_nested_project
        test_extra_dirs_root_overlaps_child
        test_context_remove
        test_context_rejects_unsafe_session_ids
        test_context_pack_unpack
        test_context_unpack_old_archive
        test_context_unpack_refuses_unsafe_entries
        test_context_info
        test_prune_keeps_context_dirs
        # QA v1 regressions (issue #5)
        test_context_shared_root_legacy_only
        test_context_shared_root_dual_indexed
        test_context_same_encoding_fix_not_refused
        test_context_unpack_large_session_list
        test_context_unpack_refuses_symlinked_roots
        test_context_fake_transcripts_not_evidence
        test_context_remove_keeps_dotdot_shared_session
        test_context_pack_preview_skips_symlinks
        test_context_unpack_rollback_removes_new_parents
        test_context_unpack_preview_regular_legacy_file
        # QA v2 regressions (issue #5)
        test_context_case_alias_legacy_only
        test_context_case_alias_dual_indexed
        test_context_case_names_distinct_when_case_sensitive
        test_extra_dirs_refuse_third_party_destination_owner
        test_extra_dirs_destination_own_entry_merges
        test_context_unpack_hardlink_transcript
        test_context_pack_unpack_local_hardlinks
        # QA v3 regressions (issue #5)
        test_extra_dirs_refuse_nested_destination_sibling_owner
        test_extra_dirs_refuse_unmigrated_child_at_new_root
        test_extra_dirs_nested_destination_own_entry_merges
        test_context_unpack_hardlink_transcript_name_suffix
        # QA v4 regressions (issue #5)
        test_extra_dirs_refuse_stale_cwd_sibling_exemption
        test_extra_dirs_fix_cwd_only_nested_pair
        test_context_pack_unpack_transcript_name_sibling_dir
        test_context_unpack_transcript_name_siblings
        test_context_unpack_spaced_owner_records
        # QA v5 regressions (issue #5)
        test_context_unpack_case_distinct_transcripts
        test_context_unpack_case_changed_sessions_hardlink
        test_context_unpack_hardlinked_context_entry
        test_context_unpack_case_variant_context_hardlink
        test_context_unpack_dot_prefixed_context
        test_dir_is_case_insensitive_read_only
        # QA v6 regressions (issue #5)
        test_context_unpack_immutable_snapshot_and_archive_in_dest
        test_context_unpack_unicode_long_s_aliases
        test_context_unpack_unicode_nfc_nfd_collision
        test_dir_is_case_insensitive_ignores_hardlinks
        # QA v7 regressions (issue #5)
        test_context_unpack_force_symlink_archive_guard
        test_context_unpack_pax_nested_sessions_and_dir_prefix_collisions
        test_context_unpack_missing_or_capitalized_project_root
        test_context_unpack_force_empty_sessions_keeps_session_folder_archive
        # QA v8 regressions (issue #5)
        test_context_unpack_escaped_newline_pair_does_not_mask_collision
        test_context_unpack_pax_size_override_does_not_truncate_raw_check
        test_context_unpack_force_refuses_tmpdir_inside_targets
        test_context_unpack_missing_perl_refuses_non_ascii_on_case_insensitive_fs
        # QA v9 regressions (issue #5)
        test_context_unpack_mixed_fs_non_ascii_guard
        test_context_unpack_force_resolves_indirect_tmpdir
        test_snapshot_tree_detects_lf_filename_change
        # QA v10 regressions (issue #5)
        test_context_unpack_force_lf_tmpdir_transcript_rewrite
        test_context_unpack_mixed_fs_appledouble_sidecars
        # QA v11 regressions (issue #5)
        test_context_unpack_force_lf_transcript_parent_dir
        test_path_is_or_under_preserves_lf_sibling
        # QA v12 regressions (issue #5)
        test_unpack_rejects_lf_destination_and_preserves_siblings
        test_pack_force_absent_lf_parent_preserves_plain_decoy
        test_dir_is_case_insensitive_preserves_lf_names
        # QA v13 regressions (issue #5)
        test_unpack_force_lf_symlink_chain_archive_guard
        test_unpack_force_rejects_empty_destination
        test_fix_auto_skips_lf_candidate_preserves_plain_sibling
        # QA v14 regressions (issue #5)
        test_unpack_force_refuses_readlink_failure_and_unresolved_symlink
        test_fix_auto_literal_basename_ignores_wildcards_with_lf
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
