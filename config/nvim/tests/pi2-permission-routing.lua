-- From repo root: nvim --headless -u NONE -i NONE -l config/nvim/tests/pi2-permission-routing.lua
-- PI2_NVIM_DIR optionally points to a different installed checkout.
---@diagnostic disable: undefined-global
local api = vim.api
vim.opt.runtimepath:prepend(vim.env.PI2_NVIM_DIR or vim.fn.stdpath("data") .. "/lazy/pi2.nvim")
vim.opt.runtimepath:prepend("config/nvim")

-- Use real Pi2 setup and attention handling without touching persisted sessions.
require("pi.subsessions").rebuild_statuses = function() end
---@type table?, table?
local native_opts, telescope_opts
local native_select = function(_, opts) native_opts = opts end
vim.ui.select = native_select
local spec = require("brglng.plugins.ai.pi2")
spec.config(nil, vim.deepcopy(spec.opts))
assert(vim.ui.select == native_select)

local origin = api.nvim_get_current_win()
local responses = {}
local session = {
    cwd = vim.fn.getcwd(),
    chat = {
        has_prompt_focus = function() return api.nvim_get_current_win() == origin end,
        has_draft = function() return false end,
    },
    rpc = {
        is_running = function() return true end,
        send = function(_, response) responses[#responses + 1] = response end,
    },
}
local attention = require("pi.attention")
local choices = { "Allow", "Deny", "Allow in this session", "Deny with Reason" }
local legacy = { "Allow", "Deny", "Always Allow", "Deny with Reason" }
local message = "Allow todo_write?\n\n  dummy  input"
local title = "pi2-permission: " .. vim.json.encode(message):gsub(" ", "\\u0020", 1)
local function present(id, request_title, options)
    assert(attention.present(session, { id = id, method = "select", title = request_title, options = options }))
end

local function reply(id)
    assert(vim.wait(500, function() return #responses > 0 end), "no response for " .. id)
    assert(#responses == 1 and responses[1].id == id)
    assert(api.nvim_get_current_win() == origin)
    return table.remove(responses, 1)
end

local function check_picker(id, options, expected)
    present(id, title, options)
    local picker = api.nvim_get_current_win()
    assert(picker ~= origin and #responses == 0)
    local lines = api.nvim_buf_get_lines(0, 0, -1, false)
    assert(lines[4] == "3. Allow in this session")
    assert(table.concat(vim.list_slice(lines, 7), "\n") == message)
    vim.fn.maparg("3", "n", false, true).callback()
    assert(reply(id).value == expected and not api.nvim_win_is_valid(picker))
end

-- Permission rendering does not need Telescope to have loaded.
check_picker("current", choices, choices[3])
check_picker("legacy", legacy, legacy[3])
assert(legacy[3] == "Always Allow")

for _, case in ipairs({
    { "unknown-options", title, { "Approve" } },
    { "mixed-options", title, { "Allow", "Approve", "Always Allow", "Deny with Reason" } },
    { "invalid-json", "pi2-permission: \"unterminated", choices },
    { "wrong-payload-type", "pi2-permission: []", choices },
    { "missing-space", "pi2-permission:" .. vim.json.encode(message), choices },
    { "missing-delimiter", "pi2-permission", choices },
}) do
    present(unpack(case))
    assert(reply(case[1]).cancelled)
end
assert(native_opts == nil)

-- Loading Telescope still routes ordinary Pi selects natively and generic selects to Telescope.
package.loaded["telescope.actions"] = {}
package.loaded["telescope.pickers.layout_strategies"] = {}
package.loaded["brglng"] = { hl = { transform_tbl = function() end } }
package.loaded["telescope"] = {
    setup = function() end,
    load_extension = function(ext)
        if ext == "ui-select" then
            ---@diagnostic disable-next-line: duplicate-set-field
            vim.ui.select = function(_, opts) telescope_opts = opts end
        end
    end,
}
require("brglng.plugins.ui.telescope").config()
check_picker("after-telescope", choices, choices[3])
assert(native_opts == nil and telescope_opts == nil)
present("untagged", "another extension", { "1. Item" })
assert(native_opts and native_opts.kind == "pi-extension-select" and native_opts.prompt == "Select: another extension")
assert(native_opts.format_item("1. Item") == "Item")
vim.ui.select(choices, { kind = "pi-extension-select", prompt = "Select: " .. title }, function() end)
assert(native_opts.prompt == "Select: " .. title and api.nvim_get_current_win() == origin)
require("pi.ui.dialog").confirm({ title = "Confirm" }, function() end)
assert(native_opts.kind == "pi-confirm")
vim.ui.select(choices, { kind = "other", prompt = "Select: " .. title }, function() end)
assert(telescope_opts and telescope_opts.kind == "other")

-- A diff request must still reach the separate diff path; stub only its renderer.
require("pi.ui.diff").open = function(payload, callback, opts)
    assert(payload.toolName == "write" and payload.path == "dummy.txt" and opts.cwd == session.cwd)
    callback("Deny")
end
present("diff", vim.json.encode({ toolName = "write", path = "dummy.txt" }), choices)
assert(reply("diff").value == "Deny")
assert(native_opts.kind == "pi-confirm" and telescope_opts.kind == "other")
print("Pi2 permission routing passed")
