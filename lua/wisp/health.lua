local M = {}

local function check_neovim()
    if vim.fn.has("nvim-0.10") == 1 then
        vim.health.ok("Neovim >= 0.10")
    else
        vim.health.error(
            "Neovim 0.10+ required (decoration provider with ephemeral extmarks and right_align virt_text)"
        )
    end
end

local function check_apis()
    if type(vim.api.nvim_set_decoration_provider) == "function" then
        vim.health.ok("vim.api.nvim_set_decoration_provider available")
    else
        vim.health.error("vim.api.nvim_set_decoration_provider missing")
    end
end

local function check_highlights()
    local cfg = require("wisp").get_config()
    for _, name in ipairs({ cfg.hl_active, cfg.hl_inactive }) do
        local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name })
        if ok and hl and (hl.fg or hl.bg or hl.link) then
            vim.health.ok("highlight `" .. name .. "` defined")
        else
            vim.health.warn("highlight `" .. name .. "` not defined; nothing will be rendered with that group")
        end
    end
end

local function check_config()
    local cfg = require("wisp").get_config()
    if cfg.enabled == false then
        vim.health.info("wisp is disabled (`enabled = false`)")
    else
        vim.health.ok("wisp is enabled")
    end
    if type(cfg.max_width) ~= "number" or cfg.max_width <= 0 then
        vim.health.warn("max_width should be a positive number; got " .. tostring(cfg.max_width))
    elseif cfg.max_width <= 1 then
        vim.health.ok(("max_width = %s (fraction of window width)"):format(cfg.max_width))
    else
        vim.health.ok(("max_width = %s (absolute columns)"):format(cfg.max_width))
    end
end

function M.check()
    vim.health.start("wisp.nvim")
    check_neovim()
    check_apis()
    check_highlights()
    check_config()
end

return M
