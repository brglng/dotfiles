local plugin_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")

return {
  "zgs225/pi2.nvim",
  -- dir = "~/github/brglng/pi2.nvim",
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
    subagent = {
      enabled = true,
    },
    ask = {
      keys = {
        cancel = { "<C-c>", "ZQ" }
      }
    },
    attention = {
      auto_open_on_prompt_focus = true,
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
      "npm:@furbyhaxx/pi-session-naming",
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
          local line_count = vim.api.nvim_buf_line_count(ev.buf)
          local first_line = vim.api.nvim_buf_get_lines(ev.buf, 0, 1, false)[1] or ""
          if line_count <= 1 and first_line == "" then
            vim.schedule(function()
              if pi.is_visible() then
                pi.stop()
              end
            end)
            return ""
          end
          return "<Del>"
        end, { buffer = ev.buf, expr = true, desc = "Close Pi if prompt is empty, otherwise delete character" })
        vim.keymap.set("i", "<C-l>", "<Cmd>PiSelectModel<CR>", { buffer = ev.buf, desc = "Select Pi model" })
        vim.keymap.set("i", "<C-k>", "<Cmd>PiSelectThinking<CR>", { buffer = ev.buf, desc = "Select Pi thinking level" })
      end,
    })

    vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter", "WinEnter" }, {
      callback = function(ev)
        if vim.bo[ev.buf].filetype:match("^pi%-") then
          vim.schedule(function()
            if vim.api.nvim_buf_is_valid(ev.buf) then
              vim.wo.linebreak = false
            end
          end)
        end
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
  cmd = { "Pi", "PiResume", "PiNewTab" },
}
