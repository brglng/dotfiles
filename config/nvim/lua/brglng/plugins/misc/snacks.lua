return {
    "folke/snacks.nvim",
    dependencies = {
        "echasnovski/mini.icons",
    },
    priority = 1000,
    lazy = false,
    -- @type snacks.Config
    opts = {
        bigfile = {
            enabled = true,
        },
        indent = {
            enabled = false,
            only_current = true,
            -- filter = function(buf)
            --     return vim.g.snacks_indent ~= false and vim.b[buf].snacks_indent ~= false and vim.bo[buf].buftype == "" and vim.bo[buf].filetype == "python"
            -- end,
        },
        image = {
            -- enabled = ((not vim.g.neovide) and vim.fn.has("win32") == 0),
            enabled = false,
            force = true,
            doc = {
                enabled = true,
                inline = false,
                float = true,
            },
        },
        input = {
            enabled = false,
        },
        statuscolumn = {
            enabled = false,
            left = {
                -- "mark",
                "sign",
                "git",
                "fold"
            },
            folds = {
                open = true,
                git_hl = false, -- use Git Signs hl for fold icons
            },
            git = {
                -- patterns to match Git signs
                patterns = { "GitSign", "MiniDiffSign" },
            },
        },
        styles = {
            input = {
                row = 0.5
            }
        }
    },
    config = function(_, opts)
        require("snacks").setup(opts)
        require("brglng.hl").transform_tbl {
            SnacksImageMath = { fg = "Normal.fg" },
        }
        local image_langs = Snacks.image.langs()
        image_langs = vim.tbl_filter(function(lang)
            return lang ~= "norg"
        end, image_langs)
        Snacks.image.langs = function()
            return image_langs
        end
    end,
    keys = {
        -- {
        --     "<leader>i",
        --     function()
        --         if Snacks.indent.enabled then
        --             Snacks.indent.disable()
        --         else
        --             Snacks.indent.enable()
        --         end
        --     end,
        --     mode = "n",
        --     desc = "Toggle Indent Guides"
        -- },
        -- {
        --     "<Leader>wn",
        --     function()
        --         Snacks.notifier.show_history()
        --     end,
        --     mode = "n",
        --     desc = "Show Notification History"
        -- }
    }
}
