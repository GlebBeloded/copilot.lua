local logger = require("copilot.logger")
local config = require("copilot.config")
local nes_api = require("copilot.nes.api")

local M = {
  group = {
    CopilotAnnotation = "CopilotAnnotation",
    CopilotSuggestion = "CopilotSuggestion",
  },
}

local links = {
  [M.group.CopilotAnnotation] = "Comment",
  [M.group.CopilotSuggestion] = "Comment",
}

-- Cache for dynamically created dimmed highlight groups
local dimmed_highlights_cache = {}

-- Dim ratio for blending with Comment (0.5 = 50% blend)
local DIM_RATIO = 0.5

--- Blend two colors together
---@param fg1 number|nil First foreground color (hex)
---@param fg2 number|nil Second foreground color (hex)
---@param ratio number Blend ratio (0-1, where 1 = all fg1)
---@return number|nil Blended color
local function blend_colors(fg1, fg2, ratio)
  if not fg1 and not fg2 then
    return nil
  end
  if not fg1 then
    return fg2
  end
  if not fg2 then
    return fg1
  end

  local r1 = bit.band(bit.rshift(fg1, 16), 0xFF)
  local g1 = bit.band(bit.rshift(fg1, 8), 0xFF)
  local b1 = bit.band(fg1, 0xFF)

  local r2 = bit.band(bit.rshift(fg2, 16), 0xFF)
  local g2 = bit.band(bit.rshift(fg2, 8), 0xFF)
  local b2 = bit.band(fg2, 0xFF)

  local r = math.floor(r1 * ratio + r2 * (1 - ratio))
  local g = math.floor(g1 * ratio + g2 * (1 - ratio))
  local b = math.floor(b1 * ratio + b2 * (1 - ratio))

  return bit.bor(bit.lshift(r, 16), bit.lshift(g, 8), b)
end

--- Get the treesitter highlight group for a capture name
---@param capture_name string The capture name (e.g., "keyword", "string")
---@return string|nil The highlight group name (e.g., "@keyword")
local function get_treesitter_hl_group(capture_name)
  -- Try @capture format first (newer treesitter)
  local ts_group = "@" .. capture_name
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = ts_group, link = false })
  if ok and not vim.tbl_isempty(hl) then
    return ts_group
  end

  -- Try without @ prefix (older treesitter or manual highlights)
  local ts_group_old = "TS" .. capture_name:gsub("^%l", string.upper)
  ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = ts_group_old, link = false })
  if ok and not vim.tbl_isempty(hl) then
    return ts_group_old
  end

  return nil
end

--- Create a dimmed highlight group by blending with Comment
---@param copilot_group string The Copilot highlight group name to create
---@param capture_name string The treesitter capture name to base it on
local function create_dimmed_highlight(copilot_group, capture_name)
  -- Get Comment highlight for blending
  local comment_hl = vim.api.nvim_get_hl(0, { name = "Comment", link = false })
  local comment_fg = comment_hl.fg

  -- Get the source highlight
  local source_group = get_treesitter_hl_group(capture_name)
  local source_fg = nil

  if source_group then
    local source_hl = vim.api.nvim_get_hl(0, { name = source_group, link = false })
    source_fg = source_hl.fg
  end

  -- If no source color, just link to CopilotSuggestion
  if not source_fg then
    vim.api.nvim_set_hl(0, copilot_group, { link = M.group.CopilotSuggestion })
    return
  end

  -- Blend the colors
  local blended_fg = blend_colors(source_fg, comment_fg, DIM_RATIO)

  -- Create the highlight group
  vim.api.nvim_set_hl(0, copilot_group, { fg = blended_fg })
end

--- Ensure a dimmed highlight group exists, creating it if necessary
---@param copilot_group string The Copilot highlight group name
---@param capture_name string The treesitter capture name
function M.ensure_dimmed_highlight(copilot_group, capture_name)
  if dimmed_highlights_cache[copilot_group] then
    return
  end

  create_dimmed_highlight(copilot_group, capture_name)
  dimmed_highlights_cache[copilot_group] = capture_name
end

--- Clear the dimmed highlights cache (called on ColorScheme change)
local function clear_dimmed_cache()
  dimmed_highlights_cache = {}
end

--- Regenerate all cached dimmed highlights (called on ColorScheme change)
local function regenerate_dimmed_highlights()
  local cache_copy = vim.tbl_extend("force", {}, dimmed_highlights_cache)
  clear_dimmed_cache()

  for copilot_group, capture_name in pairs(cache_copy) do
    M.ensure_dimmed_highlight(copilot_group, capture_name)
  end
end

function M.setup()
  -- Some environments will load themes after plugins (like ChadNv) so we do it as late as possible
  vim.schedule(function()
    for from_group, to_group in pairs(links) do
      local ok, existing = pcall(vim.api.nvim_get_hl, 0, { name = from_group })
      if not ok or vim.tbl_isempty(existing) then
        vim.api.nvim_set_hl(0, from_group, { link = to_group })
      end
    end

    if config.nes.enabled then
      local ok, err = pcall(function()
        nes_api.set_hl()
      end)

      if not ok then
        logger.error("Error setting copilot-lsp highlights: ", err)
      end
    end

    -- Set up autocmd to regenerate dimmed highlights on colorscheme change
    vim.api.nvim_create_autocmd("ColorScheme", {
      group = vim.api.nvim_create_augroup("copilot.highlight", { clear = true }),
      callback = function()
        -- Re-setup base highlights
        for from_group, to_group in pairs(links) do
          vim.api.nvim_set_hl(0, from_group, { link = to_group })
        end
        -- Regenerate dimmed syntax highlights
        regenerate_dimmed_highlights()
      end,
      desc = "[copilot] regenerate highlights on colorscheme change",
    })
  end)
end

return M
