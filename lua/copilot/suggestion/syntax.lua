local highlight = require("copilot.highlight")

local M = {}

-- Cache for parser availability check
local parser_available_cache = {}

-- Maximum line length to process (for performance)
local MAX_LINE_LENGTH = 1000

--- Check if treesitter parser is available for a filetype
---@param filetype string
---@return boolean
function M.is_supported(filetype)
  if filetype == "" or filetype == nil then
    return false
  end

  if parser_available_cache[filetype] ~= nil then
    return parser_available_cache[filetype]
  end

  local ok = pcall(vim.treesitter.language.inspect, filetype)
  parser_available_cache[filetype] = ok
  return ok
end

--- Get the highlight group name for a treesitter capture
---@param capture string The treesitter capture name (e.g., "@keyword", "keyword")
---@return string The Copilot highlight group name
local function get_highlight_for_capture(capture)
  -- Remove @ prefix if present
  local name = capture:gsub("^@", "")
  -- Remove any language suffix (e.g., "keyword.lua" -> "keyword")
  name = name:gsub("%..*$", "")

  -- Map common captures to Copilot highlight groups
  local capture_map = {
    keyword = "CopilotKeyword",
    ["keyword.function"] = "CopilotKeyword",
    ["keyword.return"] = "CopilotKeyword",
    ["keyword.conditional"] = "CopilotKeyword",
    ["keyword.repeat"] = "CopilotKeyword",
    ["keyword.operator"] = "CopilotOperator",
    string = "CopilotString",
    number = "CopilotNumber",
    float = "CopilotNumber",
    boolean = "CopilotBoolean",
    ["function"] = "CopilotFunction",
    ["function.call"] = "CopilotFunction",
    ["function.builtin"] = "CopilotFunction",
    method = "CopilotFunction",
    ["method.call"] = "CopilotFunction",
    variable = "CopilotVariable",
    ["variable.builtin"] = "CopilotVariable",
    parameter = "CopilotParameter",
    field = "CopilotField",
    property = "CopilotField",
    type = "CopilotType",
    ["type.builtin"] = "CopilotType",
    constructor = "CopilotConstructor",
    constant = "CopilotConstant",
    ["constant.builtin"] = "CopilotConstant",
    comment = "CopilotComment",
    operator = "CopilotOperator",
    punctuation = "CopilotPunctuation",
    ["punctuation.bracket"] = "CopilotPunctuation",
    ["punctuation.delimiter"] = "CopilotPunctuation",
    ["punctuation.special"] = "CopilotPunctuation",
    conditional = "CopilotKeyword",
    ["repeat"] = "CopilotKeyword",
    label = "CopilotLabel",
    include = "CopilotInclude",
    exception = "CopilotException",
    namespace = "CopilotNamespace",
    attribute = "CopilotAttribute",
    tag = "CopilotTag",
  }

  local mapped = capture_map[name]
  if mapped then
    highlight.ensure_dimmed_highlight(mapped, name)
    return mapped
  end

  -- For unmapped captures, create a generic Copilot* highlight
  local copilot_name = "Copilot" .. name:gsub("^%l", string.upper):gsub("[%.%-]", "")
  highlight.ensure_dimmed_highlight(copilot_name, name)
  return copilot_name
end

--- Parse text using treesitter and extract highlight ranges
---@param text string The text to parse
---@param filetype string The filetype for parser selection
---@param context_prefix string Text before the suggestion on the same line
---@return table[] Array of {start_col, end_col, highlight_group}
local function extract_highlight_ranges(text, filetype, context_prefix)
  local full_text = context_prefix .. text
  local prefix_len = #context_prefix

  local ok, parser = pcall(vim.treesitter.get_string_parser, full_text, filetype)
  if not ok or not parser then
    return {}
  end

  local ok2, tree = pcall(function()
    return parser:parse()[1]
  end)
  if not ok2 or not tree then
    return {}
  end

  local root = tree:root()
  local ranges = {}

  -- Get highlight query for this language
  local ok3, query = pcall(vim.treesitter.query.get, filetype, "highlights")
  if not ok3 or not query then
    return {}
  end

  -- Iterate through all captures
  for id, node in query:iter_captures(root, full_text, 0, 1) do
    local capture_name = query.captures[id]
    local start_row, start_col, end_row, end_col = node:range()

    -- Only process nodes on the first line (row 0)
    if start_row == 0 and end_row == 0 then
      -- Adjust for context prefix offset
      local adjusted_start = start_col - prefix_len
      local adjusted_end = end_col - prefix_len

      -- Only include ranges that fall within the suggestion text
      if adjusted_end > 0 and adjusted_start < #text then
        adjusted_start = math.max(0, adjusted_start)
        adjusted_end = math.min(#text, adjusted_end)

        if adjusted_start < adjusted_end then
          table.insert(ranges, {
            start_col = adjusted_start,
            end_col = adjusted_end,
            capture = capture_name,
          })
        end
      end
    end
  end

  -- Sort ranges by start position
  table.sort(ranges, function(a, b)
    return a.start_col < b.start_col
  end)

  return ranges
end

--- Build virt_text chunks from highlight ranges
---@param text string The suggestion text
---@param ranges table[] Array of {start_col, end_col, capture}
---@return table[] Array of {text, highlight_group} pairs
local function build_virt_text_chunks(text, ranges)
  if #ranges == 0 then
    return { { text, highlight.group.CopilotSuggestion } }
  end

  local chunks = {}
  local current_pos = 0

  for _, range in ipairs(ranges) do
    -- Add any gap before this range with fallback highlight
    if range.start_col > current_pos then
      local gap_text = text:sub(current_pos + 1, range.start_col)
      if #gap_text > 0 then
        table.insert(chunks, { gap_text, highlight.group.CopilotSuggestion })
      end
    end

    -- Skip if this range overlaps with previous (take first match)
    if range.start_col >= current_pos then
      local range_text = text:sub(range.start_col + 1, range.end_col)
      if #range_text > 0 then
        local hl_group = get_highlight_for_capture(range.capture)
        table.insert(chunks, { range_text, hl_group })
        current_pos = range.end_col
      end
    end
  end

  -- Add any remaining text after the last range
  if current_pos < #text then
    local remaining = text:sub(current_pos + 1)
    if #remaining > 0 then
      table.insert(chunks, { remaining, highlight.group.CopilotSuggestion })
    end
  end

  return chunks
end

--- Parse a line of suggestion text and return virt_text chunks with syntax highlighting
---@param text string The suggestion text to highlight
---@param filetype string The buffer filetype
---@param context_prefix string Text before the suggestion on the current line (for context)
---@return table[] Array of {text, highlight_group} pairs suitable for virt_text
function M.parse_line(text, filetype, context_prefix)
  -- Handle empty text
  if text == "" then
    return { { "", highlight.group.CopilotSuggestion } }
  end

  -- Fallback for unsupported filetypes
  if not M.is_supported(filetype) then
    return { { text, highlight.group.CopilotSuggestion } }
  end

  -- Fallback for very long lines (performance)
  if #text > MAX_LINE_LENGTH then
    return { { text, highlight.group.CopilotSuggestion } }
  end

  -- Extract highlight ranges using treesitter
  local ok, ranges = pcall(extract_highlight_ranges, text, filetype, context_prefix or "")
  if not ok or not ranges then
    return { { text, highlight.group.CopilotSuggestion } }
  end

  -- Build virt_text chunks
  local chunks = build_virt_text_chunks(text, ranges)

  -- Ensure we return at least one chunk
  if #chunks == 0 then
    return { { text, highlight.group.CopilotSuggestion } }
  end

  return chunks
end

return M
