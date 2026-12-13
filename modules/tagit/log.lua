-- The tagit log buffer: a read-only Textredux buffer listing commits one per line, with each field
-- (hash, date, relative age, author, subject, refs) styled separately. Commits are shown one page at a time;
-- `n`/`p` move to older/newer pages so the whole history can be browsed with bounded work.
-- Selecting a commit opens its full diff.
--
-- The git format separates fields with a Unit Separator (0x1f) control byte rather than spaces, so fields containing spaces
-- (dates, names, subjects) split cleanly and multibyte author names cannot throw off column detection.

local reduxbuffer = require('textredux.core.buffer')
local reduxstyle = require('textredux.core.style')
local common = require('tagit.common')
local git = require('tagit.git')
local help = require('tagit.help')
local diff = require('tagit.diff')
local blame = require('tagit.blame')
local cherry = require('tagit.cherry_pick')
local revert = require('tagit.revert')
local transient = require('tagit.transient')

local M = {
  --- Number of commits to display per log page.
  max_commits = 200,
}

-- Effective page size, guarding against a non-positive configuration.
local function page_size()
  return math.max(1, M.max_commits or 200)
end

-- Per-field styles, derived from the theme's base styles.
-- Defined on the style module (not as locals) so Textredux (re)activates them whenever a buffer is created.
reduxstyle.tagit_log_sha = reduxstyle.class .. {}
reduxstyle.tagit_log_date = reduxstyle.nothing .. {}
reduxstyle.tagit_log_rel = reduxstyle.number .. {}
reduxstyle.tagit_log_author = reduxstyle['function'] .. {}
reduxstyle.tagit_log_refs = reduxstyle.type .. { bold = true }
reduxstyle.tagit_log_dim = reduxstyle.nothing .. {}
reduxstyle.tagit_log_error = reduxstyle.error .. {}

local buf = reduxbuffer.new('*tagit: log*')
buf.data = {}

local modes = require('tagit.modes')
-- Keys mode for diff buffers opened from the log. `q`/`esc` close the buffer.
local DIFF_MODE = 'tagit_log_diff'
keys[DIFF_MODE] = setmetatable({
  q = function()
    buffer:close(true)
  end,
  esc = function()
    buffer:close(true)
  end,
  o = function()
    diff.visit_file()
  end,
}, { __index = keys })
modes.register('_tagit_log_diff', DIFF_MODE)

-- Render one commit as a styled, clickable line.
local function commit_at_cursor()
  local line = buf:line_from_position(buf.current_pos)
  local hashes = buf.data.hashes
  return hashes and hashes[line]
end

local function open_commit_files()
  local hash = commit_at_cursor()
  if not hash then
    ui.statusbar_text = 'No commit at cursor'
    return
  end
  diff.visit_file(hash, buf.data.root)
end

local function add_commit_line(b, hash, date, rel, author, subject, refs)
  local start = b.current_pos
  b:add_text(hash:sub(1, 9) .. ' ', reduxstyle.tagit_log_sha)
  b:add_text(date .. '  ', reduxstyle.tagit_log_date)
  b:add_text(common.fit(rel, 13) .. ' ', reduxstyle.tagit_log_rel)
  b:add_text(common.fit(author, 16) .. ' ', reduxstyle.tagit_log_author)
  b:add_text(subject) -- default foreground
  if refs ~= '' then b:add_text(' ' .. refs, reduxstyle.tagit_log_refs) end
  b:add_text('\n')
  b:add_hotspot(start, b.current_pos, function()
    diff.show_commit(hash, b.data.root, 'log')
  end)
end

-- Render a page of parsed commits, recording the hash for each commit line.
local function render_rows(b, rows)
  b.data.hashes = {}
  for _, row in ipairs(rows) do
    b.data.hashes[#b.data.hashes + 1] = row.sha
    add_commit_line(b, row.sha, row.date, row.rel, row.author, row.subject, row.refs)
  end
end

-- Fetch the page starting at `offset`, returning a cacheable page table.
local function fetch_page(b, offset)
  local res, err = git.log_commits({
    root = b.data.root,
    limit = page_size(),
    offset = offset,
    ref = b.data.ref,
    extra_args = b.data.extra_args,
    file_path = b.data.file_path,
  })
  if not res then return nil, err end
  return { root = b.data.root, offset = offset, rows = res.rows, has_more = res.has_more }
end

-- Report a failed fetch, dropping any stale cached page.
local function log_error(b, err)
  local msg = common.trim(err or '')
  b.data.page = nil
  b:add_text('git log failed' .. (msg ~= '' and ': ' .. msg or '') .. '\n', reduxstyle.tagit_log_error)
end

buf.on_refresh = function(b)
  local prev_root = b.data.root
  b.data.root = common.root(b.origin_buffer)
  if not b.data.root then
    b:add_text('Not in a git repository.\n', reduxstyle.tagit_log_dim)
    return
  end
  -- A different repository invalidates the page offset as well as the cache.
  if prev_root ~= b.data.root then
    b.data.page_offset = 0
    b.data.page = nil
  end
  local ref = b.data.ref
  local file_path = b.data.file_path
  local title
  if ref then
    title = '*tagit: log (' .. ref .. ')*'
  else
    title = '*tagit: log*'
  end
  if file_path then
    local leaf = file_path:match('[^/\\]+$') or file_path
    title = '*tagit: log (' .. (ref and ref .. ', ' or '') .. leaf .. ')*'
  end
  b:set_title(title)

  local offset = b.data.page_offset or 0
  local page = b.data.page
  if not page or page.offset ~= offset or page.root ~= b.data.root then
    local err
    page, err = fetch_page(b, offset)
    if not page then
      log_error(b, err)
      return
    end
    -- The history may have shrunk (e.g. after a reset); fall back to the newest page.
    if #page.rows == 0 and offset > 0 then
      offset = 0
      page, err = fetch_page(b, 0)
      if not page then
        log_error(b, err)
        return
      end
    end
    b.data.page_offset = offset
    b.data.page = page
  end

  render_rows(b, page.rows)

  local first = page.offset + 1
  local last = page.offset + #page.rows
  local range
  if #page.rows == 0 then
    range = 'no commits'
  elseif page.has_more then
    range = string.format('commits %d-%d; n next, p prev', first, last)
  else
    range = string.format('commits %d-%d; end of history', first, last)
  end
  b:add_text('\n')
  b:add_text('-- ' .. range .. ' --\n', reduxstyle.tagit_log_dim)
  b:add_text('Press ? for keybindings\n', reduxstyle.tagit_log_dim)

  -- Restore the caret to the previously focused line, or the top on first open.
  local want = math.max(1, math.min(b.data.want_line or 1, b.line_count))
  b:goto_line(want)
  b:vc_home()
end

-- Refresh while preserving the focused line and page.
local function refresh()
  if not buf:is_attached() then return end
  buf.data.want_line = buf:line_from_position(buf.current_pos)
  buf.data.page = nil -- Refetch the current page.
  buf:refresh()
end

-- Show the page starting at `offset`, placing the caret at the top.
local function goto_page(offset)
  if not buf:is_attached() then return end
  offset = math.max(0, offset)
  if offset == (buf.data.page_offset or 0) then return end
  buf.data.page_offset = offset
  buf.data.page = nil
  buf.data.want_line = nil
  buf:refresh()
end

local function next_page()
  local page = buf.data.page
  if not page then return end
  if not page.has_more then
    ui.statusbar_text = 'End of history'
    return
  end
  goto_page(page.offset + page_size())
end

local function prev_page()
  local offset = buf.data.page_offset or 0
  if offset == 0 then
    ui.statusbar_text = 'At newest commits'
    return
  end
  goto_page(offset - page_size())
end

-- Remember the caret line whenever leaving the log buffer, so it is restored when returning (e.g. after opening a
-- commit's diff and switching back, which triggers a Textredux rebuild that would otherwise reset the caret).
events.connect(events.BUFFER_BEFORE_SWITCH, function()
  if buf:is_active() then buf.data.want_line = buf:line_from_position(buf.current_pos) end
end)

-- Key registry for the `?` help overlay.
local keymap = {}
local function bind(key, group, help_text, fn)
  if fn then buf.keys[key] = fn end
  keymap[#keymap + 1] = { key = key, group = group, help = help_text }
end

bind('\n', 'Navigate', 'show commit') -- RET: bound by Textredux
bind('g', 'Navigate', 'refresh', refresh)
bind('n', 'Navigate', 'next page', next_page)
bind('p', 'Navigate', 'previous page', prev_page)
bind('q', 'Navigate', 'quit', function()
  buf:close()
end)
bind('esc', 'Navigate', 'quit') -- bound by Textredux
bind('?', 'Help', 'help', function()
  help.show('tagit log', keymap)
end)
bind('A', 'Actions', 'cherry-pick', function()
  local hash = commit_at_cursor()
  if not hash then
    ui.statusbar_text = 'No commit at cursor'
    return
  end
  cherry.pick_from_log(hash)
  refresh()
end)
bind('R', 'Actions', 'rebase interactive here', function()
  local hash = commit_at_cursor()
  if not hash then
    ui.statusbar_text = 'No commit at cursor'
    return
  end
  local ok = xpcall(function()
    require('tagit').rebase_interactive(hash .. '~1', function()
      refresh()
    end)
  end, function(e)
    ui.statusbar_text = 'Rebase error: ' .. tostring(e)
  end)
end)
bind('B', 'Actions', 'blame file at revision', function()
  local hash = commit_at_cursor()
  if not hash then
    ui.statusbar_text = 'No commit at cursor'
    return
  end
  local root = buf.data.root
  if not root then return end
  local files = git.run('diff-tree --no-commit-id -c -r --name-only ' .. git.quote(hash), root)
  if not files or files == '' then
    ui.statusbar_text = 'No files in commit'
    return
  end
  local file_list = {}
  for f in (files .. '\n'):gmatch('(.-)\n') do
    if f ~= '' then file_list[#file_list + 1] = f end
  end
  if #file_list == 0 then
    ui.statusbar_text = 'No files in commit'
    return
  end
  common.pick('Blame file at ' .. hash:sub(1, 9), file_list, function(file)
    if file then blame.show(file, root, hash) end
  end)
end)

bind('V', 'Actions', 'revert commit', function()
  local hash = commit_at_cursor()
  if not hash then
    ui.statusbar_text = 'No commit at cursor'
    return
  end
  revert.revert_from_log(hash)
  refresh()
end)
bind('c', 'Actions', 'checkout commit', function()
  local hash = commit_at_cursor()
  if not hash then
    ui.statusbar_text = 'No commit at cursor'
    return
  end
  local root = buf.data.root
  if not root then return end
  ui.statusbar_text = 'Checking out ' .. hash:sub(1, 9) .. '...'
  local out, code = git.run('checkout ' .. git.quote(hash), root)
  if code == 0 then
    ui.statusbar_text = 'Checked out ' .. hash:sub(1, 9)
  else
    ui.statusbar_text = 'Checkout failed: ' .. common.trim(out)
  end
  common.refresh_status()
  refresh()
end)
bind('o', 'Actions', 'visit files', open_commit_files)

---
-- The log buffer instance.
M.buffer = buf

---
-- Shows the log buffer for the current project.
-- @param ref Optional branch or ref to show log for (default: HEAD).
-- @param extra_args Optional pre-quoted extra git log arguments (e.g. author, grep filters).
-- @param file_path Optional file path to show history for (uses --follow).
function M.show(ref, extra_args, file_path)
  if ref ~= buf.data.ref or extra_args ~= buf.data.extra_args or file_path ~= buf.data.file_path then
    buf.data.want_line = nil
    buf.data.page_offset = 0
    buf.data.page = nil
  end
  buf.data.ref = ref or nil
  buf.data.extra_args = extra_args or nil
  buf.data.file_path = file_path or nil
  buf:show()
end

-- Log filtering helpers used by the transient menu.

local function log_normal()
  local root = common.root(buffer)
  if not root then
    ui.statusbar_text = 'Not a git repository'
    return
  end
  M.show()
end

local function log_by_author()
  local root = common.root(buffer)
  if not root then
    ui.statusbar_text = 'Not a git repository'
    return
  end
  local input, button = ui.dialogs.input({
    title = 'Filter by author',
    button1 = 'OK',
    button2 = 'Cancel',
    return_button = true,
  })
  if button ~= 1 or not input or input == '' then return end
  M.show(nil, '--regexp-ignore-case --author=' .. git.quote(input))
end

local function log_by_pickaxe()
  local root = common.root(buffer)
  if not root then
    ui.statusbar_text = 'Not a git repository'
    return
  end
  local input, button = ui.dialogs.input({
    title = 'Pickaxe search (-G)',
    button1 = 'OK',
    button2 = 'Cancel',
    return_button = true,
  })
  if button ~= 1 or not input or input == '' then return end
  M.show(nil, '--regexp-ignore-case -G' .. git.quote(input))
end

local function log_by_grep()
  local root = common.root(buffer)
  if not root then
    ui.statusbar_text = 'Not a git repository'
    return
  end
  local input, button = ui.dialogs.input({
    title = 'Grep commit messages',
    button1 = 'OK',
    button2 = 'Cancel',
    return_button = true,
  })
  if button ~= 1 or not input or input == '' then return end
  M.show(nil, '--regexp-ignore-case --grep=' .. git.quote(input))
end

local function log_by_file()
  local root = common.root(buffer)
  if not root then
    ui.statusbar_text = 'Not a git repository'
    return
  end
  local out = git.run('ls-files', root)
  if not out then return end
  local files = {}
  for f in out:gmatch('[^\n]+') do
    if f ~= '' then files[#files + 1] = f end
  end
  common.pick('Tracked files', files, function(file)
    if file then M.show(nil, nil, file) end
  end)
end

--- Opens a transient log filtering menu.
function M.menu()
  transient.open('Log', {
    { key = 'l', help = 'log', action = log_normal },
    { key = 'a', help = 'filter log by author', action = log_by_author },
    { key = 'd', help = 'filter log by diff (-G)', action = log_by_pickaxe },
    { key = 'm', help = 'filter log by message', action = log_by_grep },
    { key = 'f', help = 'filter log by file', action = log_by_file },
  })
end

--- Shows the log buffer (unfiltered).
M.show_log = log_normal

--- Shows the log buffer filtered by author (prompts for input).
M.show_by_author = log_by_author

--- Shows the log buffer filtered by pickaxe --diff (-G, prompts for input).
M.show_by_pickaxe = log_by_pickaxe

--- Shows the log buffer filtered by commit message (prompts for input).
M.show_by_grep = log_by_grep

--- Shows the log buffer filtered by file (picks from tracked files).
M.show_by_file = log_by_file

return M
