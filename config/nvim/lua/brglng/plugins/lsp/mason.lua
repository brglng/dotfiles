return {
    {
        "williamboman/mason.nvim",
        event = "VeryLazy",
        opts = {
            ui = (function()
                if not vim.g.neovide then
                    return {
                        border = {
                            {"╭", "Normal"},
                            {"─", "Normal"},
                            {"╮", "Normal"},
                            {"│", "Normal"},
                            {"╯", "Normal"},
                            {"─", "Normal"},
                            {"╰", "Normal"},
                            {"│", "Normal"},
                        },
                        backdrop = 100
                    }
                end
            end)(),
        },
        config = function(_, opts)
            require("mason").setup(opts)
            if not vim.g.neovide then
                require("brglng.hl").transform_tbl {
                    MasonNormal = { link = "Normal" }
                }
            end
        end
    },
    {
        "WhoIsSethDaniel/mason-tool-installer.nvim",
        event = "VeryLazy",
        dependencies = {
            "williamboman/mason.nvim",
        },
        opts = {
            ensure_installed = {
                "codelldb",
                "cpptools",
                "css-lsp",
                "gh-actions-language-server",
                "html-lsp",
                "json-lsp",
                "lemminx",
                "mesonlsp",
                "powershell-editor-services",
                "vim-language-server",
            }
        }
    }
}
