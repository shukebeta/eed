# eed — AI-oriented `ed` wrapper

`eed` validates and runs `ed` scripts for programmatic editing. It chooses the
workflow from the location of the target file:

- In a Git repository, it edits the file directly and creates a commit.
- Before that edit, existing tracked changes are auto-saved in a separate
  `eed-history: WIP auto-save before new edit` commit. This uses `git add -u`,
  so untracked files are not included.
- Outside a Git repository, it writes `<file>.eed.preview`, displays the diff,
  and prints commands for applying or discarding the preview.

## Usage

```bash
eed [OPTIONS] <file> [ed_script | -]
```

For example, edit a file with a quoted heredoc:

```bash
eed file.txt - <<'EOF'
5d
w
q
EOF
```

Supported options:

- `-m, --message <msg>` — commit message used in a Git repository. Without it,
  `eed` generates a quick-edit message.
- `--debug` — show detailed debugging information.
- `--disable-auto-reorder` — disable automatic reordering of line operations.
- `--help, -h` — show command help.
- `-` — read the `ed` script from standard input.

## Safety and editing behavior

- Failed edits leave the original file unchanged.
- Scripts are validated before execution, including line ranges and command
  syntax.
- Line operations are reordered automatically unless
  `--disable-auto-reorder` is supplied.
- Preview mode keeps the generated `<file>.eed.preview` until it is applied or
  discarded.
- Preview diffs use `git diff --no-index` when Git is available and `diff -u`
  otherwise.

## Installation

Copy `eed` and `lib/` into a directory on your `PATH`, such as `~/bin`.

## Development

Run the test suite with:

```bash
bats tests/
```

On machines with multiple cores, Bats can run tests in parallel:

```bash
bats --jobs "$(nproc)" tests/
```
