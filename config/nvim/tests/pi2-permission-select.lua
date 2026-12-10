-- Run from repo root: nvim --headless -u NONE -l config/nvim/tests/pi2-permission-select.lua
-- Override PI2_NVIM_DIR to test a different checkout of pi2.nvim.
local api = vim.api
vim.opt.runtimepath:prepend(vim.env.PI2_NVIM_DIR or vim.fn.stdpath("data") .. "/lazy/pi2.nvim")
vim.opt.runtimepath:prepend("config/nvim")

-- Use Pi2's real setup without accessing persisted sessions or Telescope.
require("pi.subsessions").rebuild_statuses = function() end
package.loaded["brglng"] = { hl = { transform_tbl = function() end } }
vim.ui.select = function() error("permission request reached the generic selector") end
local spec = require("brglng.plugins.ai.pi2")
spec.config(nil, vim.deepcopy(spec.opts))

local attention = require("pi.attention")
local choices = { "Allow", "Deny", "Allow in this session", "Deny with Reason" }
local message = 'Allow bash?\n\n{\n  "command": "echo  hi\\t' .. string.rep("x", 500) .. '"\n}'
local title = "pi2-permission: " .. (vim.json.encode(message):gsub(" ", "\\u0020"))
local origin = api.nvim_get_current_win()
local responses = {}
local menu
local reason_win
local last_menu
local function select_request(id)
    return { id = id, method = "select", title = title, options = choices }
end
local session
session = {
    chat = {
        has_prompt_focus = function() return api.nvim_get_current_win() == origin end,
        has_draft = function() return false end,
    },
    rpc = {
        is_running = function() return true end,
        send = function(_, response)
            assert(api.nvim_get_current_win() == origin)
            responses[#responses + 1] = response
            if response.id == "first" then
                assert(not api.nvim_win_is_valid(menu))
                assert(attention.present(session, { id = "reason", method = "input", title = "Reason for denying bash" }))
                reason_win = api.nvim_get_current_win()
                assert(reason_win ~= origin)
            elseif response.id == "reason" then
                assert(not api.nvim_win_is_valid(reason_win))
                assert(attention.present(session, select_request("last")))
                last_menu = api.nvim_get_current_win()
                assert(last_menu ~= origin)
            elseif response.id == "last" then
                assert(not api.nvim_win_is_valid(last_menu))
            end
        end,
    },
}

assert(attention.present(session, select_request("first")))
menu = api.nvim_get_current_win()
assert(menu ~= origin and #responses == 0)
local lines = api.nvim_buf_get_lines(0, 0, -1, false)
assert(table.concat(vim.list_slice(lines, 7), "\n") == message)
assert(lines[4] == "3. Allow in this session")
assert(vim.wo[menu].wrap and not vim.bo.modifiable)
local function press(key)
    api.nvim_feedkeys(api.nvim_replace_termcodes(key, true, false, true), "mx", false)
end
press("<CR>")
assert(api.nvim_get_current_win() == menu and #responses == 0)
press("4")
assert(vim.wait(500, function() return reason_win ~= nil end))
assert(responses[1].value == choices[4])
api.nvim_buf_set_lines(0, 0, -1, false, { "not now" })
vim.fn.maparg("<CR>", "n", false, true).callback()
assert(vim.wait(500, function() return last_menu ~= nil end))
assert(responses[2].value == "not now")
press("3")
assert(vim.wait(500, function() return #responses == 3 end))
assert(responses[3].value == "Allow in this session")

assert(attention.present(session, select_request("escape")))
local escaped = api.nvim_get_current_win()
press("<Esc>")
assert(vim.wait(500, function() return #responses == 4 end))
assert(not api.nvim_win_is_valid(escaped) and responses[4].cancelled)

-- Leaving the picker also cancels, without a second response or lost focus.
assert(attention.present(session, select_request("leave")))
local left = api.nvim_get_current_win()
api.nvim_set_current_win(origin)
assert(vim.wait(500, function() return #responses == 5 end))
assert(not api.nvim_win_is_valid(left) and responses[5].cancelled)

print("Pi2 permission picker lifecycle passed")
