local plugin_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")

-- Pi2's RPC mappers don't identify the source session. Report one pane-level
-- status, not independent states for concurrent Pi2 sessions.
local running, compacting, cancelled = false, false, false
local stop_reason
local requests = {}
local interactive = { select = true, confirm = true, input = true, editor = true }
local state, sent
local leaving = false

local function flush_status()
  -- nvim_ui_send was added in Neovim 0.12.
  if state == sent or not vim.api.nvim_ui_send then
    return
  end
  local kind = state == "blocked" and ":kind=question" or ""
  vim.api.nvim_ui_send("\027]7501;state=" .. state .. ":app=pi" .. kind .. "\027\\")
  sent = state
end

local function report_status(new_state)
  if leaving or not vim.api.nvim_ui_send then
    return
  end
  if next(requests) then
    new_state = "blocked"
  end
  if state ~= new_state then
    state = new_state
    vim.schedule(flush_status)
  end
end

local function resolve_request(id)
  if requests[id] then
    requests[id] = nil
    report_status((running or compacting) and "working" or "idle")
  end
end

local function clear_status()
  if state then
    state = "clear"
  end
end

local function map_event(msg)
  if leaving or not vim.api.nvim_ui_send then
    return msg
  end

  local t = msg.type
  if t == "response" and msg.command == "get_state" and msg.success == true and type(msg.data) == "table" then
    -- Pi2 requests its initial state once the RPC session starts. Later
    -- refreshes must not replace a live or completed status.
    if state == nil or state == "clear" then
      report_status((msg.data.isStreaming or msg.data.isCompacting) and "working" or "idle")
    end
  elseif t == "agent_start" then
    running, cancelled, stop_reason = true, false, nil
    report_status("working")
  elseif t == "message_end" and running and type(msg.message) == "table" and msg.message.role == "assistant" then
    stop_reason = msg.message.stopReason
  elseif t == "auto_retry_start" then
    running = true
    report_status("working")
  elseif t == "auto_retry_end" and msg.success == false and msg.finalError == "Retry cancelled" then
    -- abort_retry cancels the backoff without setting agent_settled.aborted.
    cancelled = true
  elseif t == "agent_settled" then
    -- agent_end can precede a retry, compaction, or continuation.
    requests = {}
    if msg.aborted == true or cancelled or stop_reason == "aborted" then
      report_status("idle")
    else
      report_status(stop_reason == "error" and "error" or "done")
    end
    running, cancelled, stop_reason = false, false, nil
  elseif t == "compaction_start" and msg.reason == "manual" then
    compacting = true
    report_status("working")
  elseif t == "compaction_end" or t == "auto_compaction_end" then
    -- Automatic compaction is part of a run (or its preflight), not a
    -- standalone completion. Manual compaction has its own terminal event.
    if msg.reason == "manual" and compacting then
      compacting = false
      requests = {}
      if msg.aborted == true then
        report_status("idle")
      elseif type(msg.errorMessage) == "string" and msg.errorMessage ~= "" then
        report_status("error")
      else
        report_status(type(msg.result) == "table" and "done" or "idle")
      end
    end
  elseif t == "extension_ui_request" and interactive[msg.method] and type(msg.id) == "string" and msg.id ~= "" then
    local id, request = msg.id, {}
    requests[id] = request
    report_status("blocked")
    if type(msg.timeout) == "number" and msg.timeout > 0 then
      -- Pi can expire a dialog without an outbound response.
      vim.defer_fn(function()
        if requests[id] == request then
          resolve_request(id)
        end
      end, math.ceil(msg.timeout))
    end
  elseif t == "_process_exit" then
    running, compacting, cancelled, stop_reason = false, false, false, nil
    requests = {}
    clear_status()
    vim.schedule(flush_status)
  end
  return msg
end

local function map_command(cmd)
  if cmd.type == "extension_ui_response" then
    resolve_request(cmd.id)
  end
  return cmd
end

return {
  "zgs225/pi2.nvim",
  dependencies = {
    "MeanderingProgrammer/render-markdown.nvim",
    "HakonHarnes/img-clip.nvim",
  },
  main = "pi",
  opts = {
    abort = { enabled = false },
    compaction = {
      extension = {
        enabled = false,
      }
    },
    layout = {
      default = "side",
      side = {
        position = "right",
        width = 0.45,
        full_tab = "auto",
        panels = {
          prompt = { winbar = false },
          attachments = { winbar = false },
        },
      }
    },
    sessions_list = {
      auto_open = false,
    },
    tasks_panel = {
      auto_open = false,
      open_with_chat = false,
    },
    todo = {
      enabled = true,
      panel = {
        auto_open = false,
        open_with_chat = false,
      },
    },
    rpc = {
      map_event = map_event,
      map_command = map_command,
    },
    subagent = {
      enabled = true,
    },
    ask = {
      keys = {
        cancel = { "<C-c>", "ZQ" }
      }
    },
    verbs = {
      use_defaults = false,
      pairs = {
        { "Working", "Finished" }
      },
    },
    background_tasks = {
      wake_on_completion = "always",
    },
    exclude_extensions = {
      "npm:pi-background-tasks",
      "npm:pi-subagents",
      "npm:pi-intercom",
      "npm:pi-interactive-shell",
      "npm:@juicesharp/rpiv-ask-user-question",
      "npm:@juicesharp/rpiv-todo",
      -- "npm:@furbyhaxx/pi-session-naming",
      "npm:@monotykamary/pi-math",
      "npm:@anishthite/pi-themes",
      "npm:pi-tidy",
      "npm:pi-starline",
    },
  },
  config = function(_, opts)
    local cli = opts.cli or {}

    local exclude = opts.exclude_extensions or {}
    if exclude and #exclude > 0 then
      local launch = "--pi2-launch=" .. vim.json.encode({ bin = cli.bin or "pi", exclude = exclude })
      cli.bin = plugin_dir .. "/pi2-launch.mjs"
      cli.args = vim.list_extend({ launch }, cli.args or {})
    end

    opts.cli = cli

    local pi = require("pi")
    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup("BrglngPiPromptKeys", { clear = true }),
      pattern = "pi-chat-prompt",
      callback = function(ev)
        vim.keymap.set("i", "<C-c>", function()
          local session = require("pi.sessions.manager").get()
          local chat = session and session.chat
          if not chat or chat:prompt_buf() ~= ev.buf then
            return
          end

          if chat:is_compacting() then
            pi.compact_abort()
          elseif chat:is_streaming() then
            pi.abort()
          elseif chat:is_retrying() then
            pi.abort_retry()
          elseif chat._bash_running then
            pi.abort_bash()
          else
            vim.api.nvim_buf_set_lines(ev.buf, 0, -1, false, { "" })
          end
        end, { buffer = ev.buf, desc = "Interrupt Pi or clear prompt" })
        vim.keymap.set("i", "<C-d>", function()
          if pi.is_visible() then
            pi.stop()
          end
        end, { buffer = ev.buf, desc = "Toggle Pi chat" })
        vim.keymap.set("i", "<C-l>", "<Cmd>PiSelectModel<CR>", { buffer = ev.buf, desc = "Select Pi model" })
      end,
    })

    pi.setup(opts)

    if vim.api.nvim_ui_send then
      vim.api.nvim_create_autocmd("VimLeavePre", {
        group = vim.api.nvim_create_augroup("BrglngPiProgramStatus", { clear = true }),
        callback = function()
          leaving = true
          clear_status()
          flush_status()
        end,
      })
    end

    vim.api.nvim_create_autocmd("User", {
      group = vim.api.nvim_create_augroup("PiAutoAttention", { clear = true }),
      pattern = "PiAttentionRequested",
      callback = function(event)
        local data = event.data or {}
        map_event({ type = "extension_ui_request", method = "attention", id = data.id, tab = data.tab })
        if data.tab == nil then
          vim.schedule(function()
            require("pi").attention()
          end)
        else
          local tab = vim.api.nvim_get_current_tabpage()
          vim.schedule(function()
            if vim.api.nvim_get_current_tabpage() == tab then
              require("pi.attention").open_next_for_tab(tab)
            end
          end)
        end
      end,
    })


    vim.api.nvim_create_autocmd({ "BufEnter", "InsertEnter" }, {
      callback = function(ev)
        local bo = vim.bo[ev.buf]
        if bo.filetype == "pi-chat-prompt" and bo.completefunc ~= "" then
          bo.omnifunc = bo.completefunc
        end
      end
    })
    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup("BrglngPiInputBorder", { clear = true }),
      pattern = "pi-dialog,pi-ask,pi-confirm",
      callback = function(ev)
        local buf = ev.buf
        vim.schedule(function()
          local brglng = require("brglng")
          if vim.g.neovide then
            brglng.hl.transform_tbl {
              BrglngPiInputBorder = { fg = "NormalFloat.bg", bg = "NormalFloat.bg" },
              BrglngPiInputTitle = { fg = "NormalFloat.bg", bg = "NormalFloat.fg" },
              BrglngPiInputNormal = { fg = "NormalFloat.fg", bg = "NormalFloat.bg" },
            }
          else
            brglng.hl.transform_tbl {
              BrglngPiInputBorder = { fg = "FloatBorder.fg", bg = "Normal.bg" },
              BrglngPiInputTitle = { fg = "Normal.bg", bg = "FloatBorder.fg" },
              BrglngPiInputNormal = { fg = "NormalFloat.fg", bg = "Normal.bg" },
            }
          end
          for _, win in ipairs(vim.fn.win_findbuf(buf)) do
            vim.wo[win].winhighlight = (vim.wo[win].winhighlight:gsub(
              "FloatBorder:PiFloatBorder",
              "FloatBorder:BrglngPiInputBorder"
            ):gsub(
              "NormalFloat:PiFloat",
              "NormalFloat:BrglngPiInputNormal"
            ):gsub(
              "FloatTitle:PiDialogTitle",
              "FloatTitle:BrglngPiInputTitle"
            ))
          end
        end)
      end,
    })
  end,
  keys = {
    { vim.fn.has("mac") == 1 and "<C-D-i>" or "<C-A-i>", function()
      if require("pi").is_visible() then
        require("pi").toggle_chat()
      else
        require("pi").show()
      end
    end, mode = { "n", "i" }, desc = "Toggle Pi chat" },
    { vim.fn.has("mac") == 1 and "<C-D-i>" or "<C-A-i>", function()
      local path = vim.api.nvim_buf_get_name(0)
      if path == "" then
        return
      end

      -- Read the live anchor and cursor in Visual or Select, not the last selection's marks.
      local anchor, cursor = vim.fn.line("v"), vim.fn.line(".")
      vim.cmd("normal! \27")
      require("pi").send_mention({
        path = path,
        start_line = math.min(anchor, cursor),
        end_line = math.max(anchor, cursor),
      })
    end, mode = { "x", "s" }, desc = "Mention selection in Pi chat" },
    { vim.fn.has("mac") == 1 and "<D-A-h>" or "<C-A-h>", "<Cmd>PiResume<CR>", mode = { "n", "i" }, desc = "Resume Pi session" },
  },
}
