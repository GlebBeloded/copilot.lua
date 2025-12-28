local eq = MiniTest.expect.equality
local child_helper = require("tests.child_helper")
local child = child_helper.new_child_neovim("test_suggestion_syntax")

local T = MiniTest.new_set({
  hooks = {
    pre_once = function() end,
    pre_case = function()
      child.run_pre_case(false)
    end,
    post_once = child.stop,
  },
})

T["syntax"] = MiniTest.new_set()

T["syntax"]["is_supported returns true for lua filetype"] = function()
  local result = child.lua([[
    local syntax = require("copilot.suggestion.syntax")
    return syntax.is_supported("lua")
  ]])
  eq(result, true)
end

T["syntax"]["is_supported returns false for unknown filetype"] = function()
  local result = child.lua([[
    local syntax = require("copilot.suggestion.syntax")
    return syntax.is_supported("unknown_filetype_xyz_123")
  ]])
  eq(result, false)
end

T["syntax"]["parse_line returns CopilotSuggestion for unsupported filetype"] = function()
  local result = child.lua([[
    local syntax = require("copilot.suggestion.syntax")
    local chunks = syntax.parse_line("some text", "unknown_filetype_xyz", "")
    return chunks
  ]])
  eq(result, { { "some text", "CopilotSuggestion" } })
end

T["syntax"]["parse_line returns empty chunk for empty string"] = function()
  local result = child.lua([[
    local syntax = require("copilot.suggestion.syntax")
    local chunks = syntax.parse_line("", "lua", "")
    return chunks
  ]])
  eq(result, { { "", "CopilotSuggestion" } })
end

T["syntax"]["parse_line parses lua code with multiple tokens"] = function()
  local result = child.lua([[
    local syntax = require("copilot.suggestion.syntax")
    local chunks = syntax.parse_line('local foo = "bar"', "lua", "")
    -- Should have multiple chunks for: local, foo, =, "bar"
    return #chunks > 1
  ]])
  eq(result, true)
end

T["syntax"]["parse_line handles context prefix for better parsing"] = function()
  -- When we have "local x = " as prefix and "42" as suggestion,
  -- the "42" should be recognized as a number
  local result = child.lua([[
    local syntax = require("copilot.suggestion.syntax")
    local chunks = syntax.parse_line("42", "lua", "local x = ")
    -- The chunk should contain a number highlight
    local has_number_hl = false
    for _, chunk in ipairs(chunks) do
      if chunk[2]:match("Number") then
        has_number_hl = true
        break
      end
    end
    return has_number_hl
  ]])
  eq(result, true)
end

T["syntax"]["parse_line preserves text content"] = function()
  local result = child.lua([[
    local syntax = require("copilot.suggestion.syntax")
    local chunks = syntax.parse_line('local foo = "bar"', "lua", "")
    local full_text = ""
    for _, chunk in ipairs(chunks) do
      full_text = full_text .. chunk[1]
    end
    return full_text
  ]])
  eq(result, 'local foo = "bar"')
end

T["syntax"]["parse_line uses CopilotSuggestion as fallback highlight"] = function()
  -- Test that all highlight groups are either CopilotSuggestion or Copilot* prefixed
  local result = child.lua([[
    local syntax = require("copilot.suggestion.syntax")
    local chunks = syntax.parse_line('local foo = "bar"', "lua", "")
    for _, chunk in ipairs(chunks) do
      local hl = chunk[2]
      if not (hl == "CopilotSuggestion" or hl:match("^Copilot")) then
        return false
      end
    end
    return true
  ]])
  eq(result, true)
end

return T
