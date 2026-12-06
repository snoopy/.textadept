-- ~/.textadept/lexers/tagit_diff.lua
-- Diff lexer with an optional leading commit-message preamble.
-- Before the first "diff --git" line, lines are plain text, so a commit
-- message line beginning with "-" is not treated as a deletion.
-- This lexer uses the original diff.lua so if that updates it needs to be synced manually

local lexer = lexer
local to_eol, starts_line = lexer.to_eol, lexer.starts_line
local P, S = lpeg.P, lpeg.S

local lex = lexer.new(..., { lex_by_line = true })

local IN_DIFF = 1

local function state_at(pos)
  return lexer.line_state[lexer.line_from_position(pos)]
end

local function when(state)
  return P(function(_, pos)
    return state_at(pos) == state
  end)
end

-- Call only after a whole-line pattern has matched, so LPeg backtracking
-- cannot record state for a line that did not match.
local function mark(state)
  return P(function(_, pos)
    local line = lexer.line_from_position(pos > 1 and pos - 1 or pos)
    lexer.line_state[line] = state
    return true
  end)
end

-- The trailing newline of every line goes through the whitespace rule.
-- Carry the state to the next line so blank lines do not reset it.
local function carry(input, pos)
  local last = input:sub(pos - 1, pos - 1)
  if last ~= '\n' and last ~= '\r' then return true end
  local line = lexer.line_from_position(pos - 1)
  lexer.line_state[line + 1] = lexer.line_state[line]
  return true
end
lex:modify_rule('whitespace', lex:tag('whitespace.' .. lex._name, lexer.space ^ 1) * P(carry))

-- First diff header switches to diff mode.
local diff_header = starts_line(P('diff ') * (P('--git ') + '--cc ' + '--combined '))
lex:add_rule('diff_start', lex:tag(lexer.DEFAULT, to_eol(diff_header)) * mark(IN_DIFF))

-- Optional: give commit metadata a style.
lex:add_rule(
  'commit_meta',
  when(0) * lex:tag(lexer.HEADING, to_eol(starts_line(P('commit: ') + 'a: ' + 'c: '))) * mark(0)
)
lex:add_rule('changed_files', when(0) * lex:tag(lexer.HEADING, to_eol(starts_line('Changed files:'))) * mark(0))

-- Everything else before the diff is plain text.
lex:add_rule('commit_text', when(0) * lex:tag(lexer.DEFAULT, to_eol()) * mark(0))

-- Diff rules: same tags as the built-in diff lexer, so themes keep working.
local function diff(tag, patt)
  return when(IN_DIFF) * lex:tag(tag, patt) * mark(IN_DIFF)
end

lex:add_rule('index', diff(lexer.COMMENT, to_eol(starts_line('Index: '))))
lex:add_rule('header', diff(lexer.HEADING, to_eol(starts_line(P('*** ') + '--- ' + '+++ '))))
lex:add_rule('separator', diff(lexer.COMMENT, to_eol(starts_line(P('---') + '****' + '='))))
lex:add_rule('location', diff(lexer.NUMBER, to_eol(starts_line('@@' + lexer.dec_num + '****'))))
lex:add_rule('addition', diff('addition', to_eol(starts_line(S('>+')))))
lex:add_rule('deletion', diff('deletion', to_eol(starts_line(S('<-')))))
lex:add_rule('change', diff('change', to_eol(starts_line('!'))))
lex:add_rule('any_line', diff(lexer.DEFAULT, to_eol()))

return lex
