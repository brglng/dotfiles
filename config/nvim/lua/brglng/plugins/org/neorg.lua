-- Return the name of the deepest configured workspace containing `dir`, or nil.
local function match_workspace(dir)
    local dirman = require("neorg").modules.get_module("core.dirman")
    if not dirman or not dir then
        return nil
    end
    dir = vim.fs.normalize(vim.fs.abspath(dir))
    local best_name, best_len = nil, -1
    for name, path in pairs(dirman.get_workspaces()) do
        if name ~= "default" then
            local root = vim.fs.normalize(tostring(path))
            -- Match only at a path boundary, so ~/notes does not match ~/notes2
            if (dir == root or vim.startswith(dir, root .. "/")) and #root > best_len then
                best_name, best_len = name, #root
            end
        end
    end
    return best_name
end

return {
    "nvim-neorg/neorg",
    -- version = "*", -- Pin Neorg to the latest stable release
    dependencies = {
        "nvim-treesitter/nvim-treesitter",
        'nvim-neorg/tree-sitter-norg',
        'nvim-neorg/tree-sitter-norg-meta',
        { "3rd/image.nvim", cond = ((not vim.g.neovide) and vim.fn.has("win32") == 0) },
        -- { "folke/snacks.nvim" },
        { "jbyuki/nabla.nvim" },
        { "nvim-neorg/neorg-telescope" },
        {
            dir = vim.fs.normalize("~/github/brglng/neorg-indexer")
        },
        -- {
        --     "brglng/neorg-nabla",
        --     dir = vim.fs.normalize("~/github/brglng/neorg-nabla")
        -- },
        {
            -- "brglng/neorg-math-renderer",
            dir = vim.fs.normalize("~/github/brglng/neorg-math-renderer")
        },
        {
            -- "brglng/neorg-table-renderer",
            dir = vim.fs.normalize("~/github/brglng/neorg-table-renderer")
        },
        {
            -- "brglng/neorg-new",
            dir = vim.fs.normalize("~/github/brglng/neorg-new")
        },
    },
    ft = "norg",
    cmd = "Neorg",
    opts = {
        load = {
            ["core.concealer"] = {
                config = {
                    icon_preset = "diamond",
                    folds = true,
                    init_open_folds = "never",
                }
            },
            ["core.defaults"] = {
                config = {
                    disable = {
                        "core.latex.renderer"
                    }
                }
            },
            ["core.dirman"] = {
                config = {
                    workspaces = {
                        mynorg = "~/github/brglng/mynorg"
                    },
                    default_workspace = function()
                        if vim.fn.argc(-1) ~= 0 then
                            return nil
                        end
                        return match_workspace(vim.fn.getcwd())
                    end
                }
            },
            ["core.esupports.metagen"] = {
                config = {
                    author = "Zhaosheng Pan",
                    type = "auto"
                }
            },
            ["core.export"] = {},
            ["core.highlights"] = {},
            ["core.integrations.nvim-cmp"] = {},
            ["core.integrations.treesitter"] = {},
            ["core.integrations.telescope"] = {
                config = {
                    insert_file_link = {
                        -- Whether to show the title preview in telescope. Affects performance with a large
                        -- number of files.
                        show_title_preview = true,
                    },
                }
            },
            ["core.journal"] = {
                config = {}
            },
            ["core.keybinds"] = {
                config = {
                    default_keybinds = true,
                    -- neorg_leader = ","
                }
            },
            ["core.summary"] = {
                config = {
                    strategy = "default"
                }
            },
            ["external.indexer"] = {
                config = {
                    {
                        name = "index.norg",
                        index_on_launch = true,
                        index_on_change = true,
                    }
                }
            },
            -- ["external.nabla"] = {
            --     config = {
            --         render_on_enter = true,
            --         conceal_math_tags = true,
            --     }
            -- },
            ["external.new"] = {
                config = {
                    filename = function(_)
                        return os.date("notes/%Y%m%d%H%M%S")
                    end
                }
            },
            ["external.table-renderer"] = {
                config = {
                    render_on_enter = true,
                }
            },
        }
    },
    config = function(_, opts)
        if vim.g.neovide or vim.fn.has("win32") == 1 then
            table.insert(opts.load["core.defaults"].config.disable, "core.integrations.image")
        else
            opts.load["core.integrations.image"] = {}
            -- opts.load["core.latex.renderer"] = {
            --     config = {
            --         conceal = true,
            --         render_on_enter = true,
            --         min_length = 1,
            --     }
            -- }
            opts.load["external.math-renderer"] = {
                config = {
                    render_on_enter = true,
                    scale = 1.0,
                    conceal_math_tags = true,
                    -- preserve_inline_spacing = true
                }
            }
        end

        -- Switch to the workspace containing the cwd (if any). No-op when Neorg is not loaded yet.
        local function sync_workspace_with_cwd()
            if not package.loaded["neorg"] then
                return
            end
            local dirman = require("neorg").modules.get_module("core.dirman")
            if not dirman then
                return
            end
            local name = match_workspace(vim.fn.getcwd())
            if name and dirman.get_current_workspace()[1] ~= name then
                dirman.set_workspace(name)
            end
        end

        require("neorg").setup(opts)

        local group = vim.api.nvim_create_augroup("brglng_neorg_workspace", { clear = true })
        vim.api.nvim_create_autocmd("FileType", {
            pattern = "norg",
            group = group,
            callback = function()
                vim.opt_local.cursorline = false
                vim.opt_local.shiftwidth = 2
            end
        })
        vim.api.nvim_create_autocmd("SessionLoadPost", {
            group = group,
            callback = sync_workspace_with_cwd,
        })
        vim.api.nvim_create_autocmd("DirChanged", {
            group = group,
            pattern = { "global", "tabpage" },
            callback = sync_workspace_with_cwd,
        })
    end,
    keys = {
        {   '<Leader>fo',
            mode = 'n',
            function()
                require("neorg.core").modules.get_module("external.indexer").search()
            end,
            desc = 'Indexer Search'
        }
    }
}
