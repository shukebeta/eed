#!/bin/bash
# eed_git.sh - Git-specific operations for eed

# Source guard to prevent multiple inclusion
if [ "${EED_GIT_LOADED:-}" = "1" ]; then
    return 0
fi
EED_GIT_LOADED=1

# Normalize git repository root path for cross-platform compatibility
# On Windows/gitbash, git returns Windows-style paths but other commands use Unix-style
normalize_git_root() {
    local git_root="$1"
    if [ -z "$git_root" ]; then
        echo ""
        return
    fi

    # On Windows with gitbash, convert Windows path to Unix format
    if command -v cygpath >/dev/null 2>&1; then
        cygpath -u "$git_root"
    else
        echo "$git_root"
    fi
}

# Auto-save any uncommitted work in progress before making new edits
# Assumes we're already in a git repository
auto_save_work_in_progress() {
    local file_path="$1"

    # Find the git repository root containing the target file
    local repo_root
    repo_root=$(git -C "$(dirname "$file_path")" rev-parse --show-toplevel 2>/dev/null)
    if [ -z "$repo_root" ]; then return 0; fi # Not in a git repository
    repo_root=$(normalize_git_root "$repo_root")

    # Normalize repo_root to match file_path format (resolve symlinks)
    # Use pwd -P to resolve symlinks (more reliable than realpath on GitBash)
    repo_root=$(cd "$repo_root" && pwd -P)

    # Auto-save if there are ANY uncommitted changes (working directory OR index)
    # Critical fix: Check both unstaged (working directory) AND staged (index) changes
    if ! git -C "$repo_root" diff --quiet || ! git -C "$repo_root" diff --cached --quiet; then
        echo "Auto-saving work in progress..." >&2
        # Add ALL changes from repo root, commit from repo root
        git -C "$repo_root" add -u && git -C "$repo_root" commit -m "eed-history: WIP auto-save before new edit" --no-verify --quiet
    fi
}

# Show compact diff: summarize large hunks to focus on boundaries
show_compact_diff() {
    local repo_root="${1:-.}"
    local commit="${2:-HEAD}"
    local head_lines=3    # Show first N lines of a large hunk
    local tail_lines=3    # Show last N lines of a large hunk
    local threshold=7     # Truncate if hunk has more than this many lines

    git -C "$repo_root" show --color=always --no-ext-diff "$commit" | awk -v head="$head_lines" -v tail="$tail_lines" -v threshold="$threshold" '
    BEGIN {
        in_hunk = 0
        hunk_count = 0
        # ANSI escape code pattern (color codes at line start)
        ansi = "(\033[[][0-9;]*m)*"
    }

    # Detect hunk header
    $0 ~ "^" ansi "@@" {
        if (in_hunk && hunk_count > 0) {
            flush_hunk()
        }
        print
        in_hunk = 1
        hunk_count = 0
        delete hunk_lines
        next
    }

    # Collect hunk lines (additions/deletions)
    # Collect hunk lines (additions/deletions) - skip ANSI color codes at line start
    in_hunk && $0 ~ "^" ansi "[+-]" {
        hunk_count++
        hunk_lines[hunk_count] = $0
        next
    }

    # Non-hunk line encountered - flush if needed
    # Context lines within diff (do not flush, just print and continue)
    # Match space or ANSI codes followed by space
    in_hunk && $0 ~ "^" ansi "[[:space:]]" {
        # First flush any accumulated changes
        if (hunk_count > 0) {
            flush_hunk()
        }
        print
        next
    }

    # Non-diff line - exit hunk mode
    in_hunk {
        flush_hunk()
        in_hunk = 0
        print
        next
    }

    # Default: print non-diff lines
    !in_hunk {
        print
    }

    END {
        if (in_hunk && hunk_count > 0) {
            flush_hunk()
        }
    }

    function flush_hunk() {
        if (hunk_count <= threshold) {
            # Small hunk: show all lines
            for (i = 1; i <= hunk_count; i++) {
                print hunk_lines[i]
            }
        } else {
            # Large hunk: show head, summary, tail
            for (i = 1; i <= head; i++) {
                print hunk_lines[i]
            }
            printf "   ... [%d more lines] ...\n", hunk_count - head - tail
            for (i = hunk_count - tail + 1; i <= hunk_count; i++) {
                print hunk_lines[i]
            }
        }
        hunk_count = 0
    }
    '
}

# Execute git mode: Direct file editing with auto-commit
# Parameters: file_path, ed_script, repo_root, commit_message, debug_mode
execute_git_mode() {
    local file_path="$1"
    local ed_script="$2"
    local repo_root="$3"
    local commit_message="$4"
    local debug_mode="$5"
    # Normalize file path to absolute path FIRST (resolve symlinks like /tmp)
    # This must happen before any git operations to ensure consistent paths
    # Use pwd -P to resolve symlinks (more reliable than realpath on GitBash)
    if [ -e "$file_path" ]; then
        file_path=$(cd "$(dirname "$file_path")" && pwd -P)/$(basename "$file_path")
    elif [ -e "$(dirname "$file_path")" ]; then
        file_path=$(cd "$(dirname "$file_path")" && pwd -P)/$(basename "$file_path")
    fi
    repo_root=$(cd "$repo_root" && pwd -P)

    # Create file if it doesn't exist (needed before path normalization)
    if [ ! -f "$file_path" ]; then
        mkdir -p "$(dirname "$file_path")"
        echo "" > "$file_path"
        echo "Creating new file: $file_path" >&2
    fi

    # Normalize file path to absolute path (resolve symlinks like /tmp)
    # This ensures file_path and repo_root are in compatible formats for get_relative_path
    if command -v realpath >/dev/null 2>&1; then
        file_path=$(realpath "$file_path")
    else
        file_path=$(cd "$(dirname "$file_path")" && pwd)/$(basename "$file_path")
    fi

    # Auto-save work in progress if there are uncommitted changes
    auto_save_work_in_progress "$file_path"

    # Store the original file as a byte-preserving copy for rollback and comparison.
    local original_file
    if ! original_file=$(mktemp); then
        echo "✗ Failed to create a temporary backup file." >&2
        exit 1
    fi
    if ! cp -- "$file_path" "$original_file"; then
        rm -f -- "$original_file"
        echo "✗ Failed to create a temporary backup of the original file." >&2
        exit 1
    fi

    # Execute ed commands directly on the file
    if [ "$debug_mode" = true ]; then
        echo "Debug mode: executing ed on file directly" >&2
    fi

    if ! printf '%s\n' "$ed_script" | ed -s "$file_path"; then
        echo "✗ Edit command failed" >&2
        echo "  Restoring original file content." >&2
        if ! cp -- "$original_file" "$file_path"; then
            rm -f -- "$original_file"
            echo "✗ Failed to restore original file content." >&2
            exit 1
        fi
        rm -f -- "$original_file"
        exit 1
    fi

    # GNU ed can append a newline when writing a non-empty file that originally
    # had none. Treat that exact byte-only artifact as a no-op and restore the
    # original bytes before comparing or committing.
    if [ -s "$original_file" ] \
        && ! tail -c 1 "$original_file" | cmp -s - <(printf '\n') \
        && cmp -s <(cat "$original_file"; printf '\n') "$file_path"; then
        if ! cp -- "$original_file" "$file_path"; then
            rm -f -- "$original_file"
            echo "✗ Failed to restore original file content." >&2
            exit 1
        fi
        rm -f -- "$original_file"
        echo "No changes were made to the file content."
        exit 0
    fi

    # Check if any changes were made, preserving all trailing-newline bytes.
    if cmp -s "$original_file" "$file_path"; then
        rm -f -- "$original_file"
        echo "No changes were made to the file content."
        exit 0
    fi

    rm -f -- "$original_file"

    # Get relative path from repo root (cross-platform compatible)
    local relative_path
    relative_path=$(get_relative_path "$file_path" "$repo_root")

    # Always auto-commit with provided message or quick edit default
    if [ -z "$commit_message" ]; then
        local current_time
        current_time=$(date '+%H:%M:%S')
        commit_message="Quick edit on $relative_path at $current_time"
    fi

    git -C "$repo_root" add "$relative_path"

    # Check for other staged files (for transparency, not blocking)
    local other_staged_files
    other_staged_files=$(git -C "$repo_root" diff --cached --name-only | grep -v "^$relative_path$" || true)

    git -C "$repo_root" commit -m "eed-history: $commit_message" --no-verify

    echo "✅ Changes successfully committed. Details below:"
    echo
    show_compact_diff "$repo_root" HEAD

    # Transparency notice: inform about other files if present
    if [ -n "$other_staged_files" ]; then
        echo
        echo "💡 Note: This commit also included other staged files:"
        echo "$other_staged_files" | sed 's/^/   /'
        echo "   (This may indicate external tools modified the staging area)"
    fi
}
