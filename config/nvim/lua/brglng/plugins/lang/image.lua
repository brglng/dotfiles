return {
    "3rd/image.nvim",
    enabled = true,
    cond = ((not vim.g.neovide) and vim.fn.has("win32") == 0),
    lazy = true,
    opts = {
        backend = "kitty", -- whatever backend you would like to use
        processor = "magick_rock",
        -- max_width = 100,
        -- max_height = 12,
        -- max_height_window_percentage = math.huge,
        -- max_width_window_percentage = math.huge,
        window_overlap_clear_enabled = true, -- toggles images when windows are overlapped
        window_overlap_clear_ft_ignore = {
            "cmp_menu", "cmp_docs", "", "snacks_notif", "scrollview", "scrollview_sign",
            "notify", "noice",
        },
    },
    config = function(_, opts)
        require("image").setup(opts)

        if not vim.env.HC_TERMINAL_ID then
            return
        end

        local cell_width, cell_height = 17, 37

        if cell_width and cell_width > 0 and cell_height and cell_height > 0 then
            local term = require("image/utils/term")
            local get_size = term.get_size

            term.get_size = function()
                local size = get_size()
                if not size then
                    return nil
                end

                return vim.tbl_extend("force", size, {
                    cell_width = cell_width,
                    cell_height = cell_height,
                    screen_x = size.screen_cols * cell_width,
                    screen_y = size.screen_rows * cell_height,
                })
            end
        end

        local kitty = require("image/backends/kitty/helpers")
        local write_graphics_at = kitty.write_graphics_at

        kitty.write_graphics_at = function(placement, ...)
            if placement.action == "p" and placement.display_zindex == -1 then
                placement = vim.tbl_extend("force", placement, { display_zindex = 0 })
            end
            return write_graphics_at(placement, ...)
        end
    end,
}
