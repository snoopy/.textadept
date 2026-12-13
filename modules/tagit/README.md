# tagit

A [Magit](https://magit.vc/)-inspired git porcelain for Textadept.

## Installation

Requires https://github.com/snoopy/textredux

Copy to `~/.textadept/modules/tagit/` and add to `init.lua`:

```lua
local tagit = require('tagit')
```

To add keybindings, e.g.:

```lua
keys['ctrl+alt+g'] = tagit.status
keys['ctrl+alt+l'] = tagit.log
```

## Testing

Run all tagit tests from a terminal:

```sh
textadept -f -t "modules/tagit/diff,modules/tagit/git_parse,modules/tagit/common,modules/tagit/word_diff"
```

Or select a single suite:

```sh
textadept -f -t "modules/tagit/diff"
```

Tests live in `modules/tagit/*_test.lua` alongside the module they test. They use Textadept's built-in test framework (`test()` to register, `test.assert_equal`, `test.assert`, `test.mock`, etc.).

Each test file prepends the real `_USERHOME/modules/` path to `package.path` so `require('tagit.*')` resolves — the `-t` flag redirects `_USERHOME` to a temp directory, making the tagit module otherwise unreachable from within the test sandbox.

## Public API

| Function | Description |
|---|---|
| `tagit.status()` | Open the status buffer |
| `tagit.blame()` | Open a blame buffer for the current file |
| `tagit.log([ref])` | Open the log buffer (optionally for a branch/ref) |
| `tagit.log_by_author()` | Open the log filtered by author |
| `tagit.log_by_pickaxe()` | Open the log filtered by diff content (`-G`) |
| `tagit.log_by_grep()` | Open the log filtered by commit message |
| `tagit.log_by_file()` | Open the log filtered by file |
| `tagit.log_menu()` | Open the log filtering menu |
| `tagit.commit([amend])` | Start a commit (pass `true` to amend) |
| `tagit.stash_list()` | Open the stash list buffer |
| `tagit.branch_list([mode])` | Open the branch list buffer (`'local'` or `'remote'`) |
| `tagit.reload()` | Fetch + hard reset to `@{upstream}` (asks confirmation) |
| `tagit.rebase_interactive([base])` | Start an interactive rebase |
| `tagit.console()` | Open the git console (type commands, see output) |

### Advanced

| Property | Description |
|---|---|
| `tagit.git` | The full git module — access `git.run()`, `git.run_async()`, `git.quote()`, etc. |
| `tagit.git.commit_date` | Date string/function for commits (see Configuration below) |
| `tagit.git.editor` | Editor command for commands that open an editor (see Configuration below) |
| `tagit.git.sequence_editor` | Editor command for interactive rebase todo lists (see Configuration below) |
| `tagit.log_module.max_commits` | Commits shown per log page (default 200) |
| `tagit.status_module.refresh()` | Refresh the status buffer programmatically |

## Key Bindings

All tagit buffers show their complete keybindings in an on-screen help overlay by pressing `?`. This is the primary reference — the overlay is always up-to-date with the code.

- **Status buffer** (`tagit.status()`): staging, navigation, conflict resolution, command menus
- **Log buffer** (`tagit.log()`): cherry-pick, rebase interactive here, revert, page through history
- **Branch list** (`tagit.branch_list()`): switch, rename, set/unset upstream, delete, toggle remote view, show log
- **Stash list** (`tagit.stash_list()`): apply, pop, drop, show diff

The log buffer shows one page of `max_commits` commits at a time: `n` loads the next (older) page and `p` the previous (newer) one. This keeps rendering and memory bounded even for repositories with very large histories.

### Transient Menus

tagit uses transient menus for multi-step operations. Each menu shows available keys and their actions in the status bar. Press an unbound key to exit.

- **Commit**: create a commit (optionally amending), stage updated tracked files then commit, reword the last commit, squash, stage updated tracked files then squash
- **Push**: push, force push (with confirmation), initial push with upstream
- **Fetch/Pull**: fetch origin, fetch all with prune, fetch all tags, pull with fast-forward only
- **Branch**: switch, create and switch, orphan, previous, rename, delete (local or remote), set/unset upstream, list local or remote branches
- **Stash**: push (with variants for keep-index, include-untracked, all, or staged), pop, apply, list stashes, clear all
- **Reset/Clean**: reload (fetch + reset @{upstream}), hard reset, drop last commit, undo last commit, hard reset to any ref, clean untracked, purge untracked and ignored
- **Cherry-pick**: pick a commit (by ref or from a branch), continue/abort/skip when a cherry-pick is in progress
- **Merge/Rebase**: merge a branch, interactive rebase; continue/abort/skip when a merge or rebase is in progress (also handles in-progress cherry-pick)

## Configuration

### Custom commit date

`tagit.git.commit_date` accepts `nil` (git's default, author's local time), a date string, or a function returning one. When set, both `GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE` are passed to every git command that creates a commit.

Default (UTC):

```lua
require('tagit').git.commit_date = function()
  return os.date('!%Y-%m-%d %H:%M:%S +0000')
end
```

To use git's default (author's local time):

```lua
require('tagit').git.commit_date = nil
```

Example: local time with correct timezone offset:

```lua
require('tagit').git.commit_date = function()
  local now = os.time()
  local local_t = os.date('*t', now)
  local utc_t = os.date('!*t', now)
  local offset = os.difftime(os.time(local_t), os.time(utc_t))
  local sign = offset >= 0 and '+' or '-'
  local hours = math.floor(math.abs(offset) / 3600)
  local mins = math.floor((math.abs(offset) % 3600) / 60)
  return os.date('!%Y-%m-%d %H:%M:%S ', now) .. sign .. string.format('%02d%02d', hours, mins)
end
```

### Editors for git commands

Commands that normally open an editor (notably `rebase --interactive` and `rebase --continue`) run asynchronously without a controlling terminal, so a terminal editor such as `vim` would either fail or wait forever. Set an editor that blocks until editing is finished:

```lua
require('tagit').git.editor = 'gvim -f'
require('tagit').git.sequence_editor = 'gvim -f'
```

`sequence_editor` is used for interactive rebase todo lists and defaults to `editor` when unset. When neither is configured, tagit uses `GIT_EDITOR`/`GIT_SEQUENCE_EDITOR` from the environment if present, and otherwise a no-op so the command completes with the generated content unchanged.
