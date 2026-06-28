-------------------------------------------------------------------------------
-- wisp.nvim - Buffer name as ghost text in the top-right corner of a window.
--
-- Author: Andrey Ugolnik
-- License: MIT
-- GitHub: https://github.com/reybits/wisp.nvim
--
-- Renders the buffer name as right-aligned virtual text on the first visible
-- line of every window. The active window is rendered brighter, inactive
-- ones dimmer. Implemented with a single persistent buffer-scoped extmark
-- (id = 1) refreshed via autocommands, so terminal scroll regions move the
-- mark with the buffer line and the rendering survives across scrolls.
--
-- Known limitation: extmarks are buffer-scoped. If a buffer is shown in
-- several windows simultaneously, the active window's text and highlight
-- win (the apply for the active window runs last and overwrites the mark).
-------------------------------------------------------------------------------

local M = {}

local defaults = {
    enabled = true,
    --- Max body width. Value <= 1.0 is treated as a fraction of the window
    --- width; value > 1 is treated as an absolute column count.
    max_width = 0.5,
    prefix = " ",
    suffix = " ",
    hl_active = "WispActive",
    hl_inactive = "WispInactive",
    skip_filetypes = {
        NeogitLogView = true,
        NeogitStatus = true,
        TelescopePrompt = true,
        checkhealth = true,
        dashboard = true,
        help = true,
        lazy = true,
        lspinfo = true,
        mason = true,
        oil = true,
        qf = true,
        query = true,
        startuptime = true,
        trouble = true,
    },
    --- Optional predicate: `fun(buf: integer): boolean`. Return false to
    --- skip rendering for that buffer. Built-in checks (buftype, filetype,
    --- empty name, `vim.b.wisp_disable`) still apply.
    should_show = nil,
    --- Optional formatter: `fun(parts: string[], is_abs: boolean, limit: integer): string`.
    --- Receives path components (basename last), whether the path is absolute,
    --- and the max byte length. Return the body to render between prefix and
    --- suffix. When nil, the built-in truncation is used.
    format = nil,
}

local config = vim.deepcopy(defaults)

vim.api.nvim_set_hl(0, "WispActive", { link = "Comment", default = true })
vim.api.nvim_set_hl(0, "WispInactive", { link = "NonText", default = true })

local ns = vim.api.nvim_create_namespace("wisp")

local function should_show(buf)
    if vim.b[buf].wisp_disable then
        return false
    end
    if not vim.api.nvim_buf_is_valid(buf) then
        return false
    end
    if vim.bo[buf].buftype ~= "" then
        return false
    end
    if config.skip_filetypes[vim.bo[buf].filetype] then
        return false
    end
    if vim.api.nvim_buf_line_count(buf) == 0 then
        return false
    end
    if vim.api.nvim_buf_get_name(buf) == "" then
        return false
    end
    if config.should_show and config.should_show(buf) == false then
        return false
    end
    return true
end

--- Split a "/"-separated path into components (basename last).
--- @param path string
--- @return string[] parts Path components.
--- @return boolean is_abs Whether the path is absolute (starts with "/").
local function path_parts(path)
    local is_abs = path:sub(1, 1) == "/"
    local parts = {}
    for p in path:gmatch("[^/]+") do
        parts[#parts + 1] = p
    end
    return parts, is_abs
end

local ELLIPSIS = "…"

--- Render the path inside `limit` bytes.
--- Priority: filename, then the start of the path; the middle gets replaced
--- with "/…/" when needed to fit. Absolute paths keep the leading "/" in
--- every form (including the "/…/basename" fallback) so they stay distinct
--- from same-suffix relative paths.
--- @param parts string[]
--- @param is_abs boolean
--- @param limit integer
--- @return string
local function build_display(parts, is_abs, limit)
    local total = #parts
    local root = is_abs and "/" or ""
    if total == 0 then
        return root
    end
    local basename = parts[total]

    local full = root .. table.concat(parts, "/")
    if #full <= limit then
        return full
    end

    -- Keep as many leading components as possible plus the basename, hiding
    -- the middle with "/…/". Loop starts at total-2 because total-1 leading
    -- components would mean no middle to skip (that case is the full path,
    -- already handled above).
    for p = total - 2, 1, -1 do
        local leading = {}
        for i = 1, p do
            leading[#leading + 1] = parts[i]
        end
        local candidate = root .. table.concat(leading, "/") .. "/" .. ELLIPSIS .. "/" .. basename
        if #candidate <= limit then
            return candidate
        end
    end

    if total > 1 then
        local prefixed = root .. ELLIPSIS .. "/" .. basename
        if #prefixed <= limit then
            return prefixed
        end
    end

    if #basename <= limit then
        return basename
    end
    if limit < #ELLIPSIS then
        return ELLIPSIS
    end
    return ELLIPSIS .. basename:sub(-(limit - #ELLIPSIS))
end

local function build_text(buf, win)
    local rel = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":.")
    local parts, is_abs = path_parts(rel)
    local width = vim.api.nvim_win_get_width(win)
    local pad = #config.prefix + #config.suffix
    local raw
    if config.max_width <= 1 then
        raw = math.floor(width * config.max_width)
    else
        raw = math.floor(config.max_width)
    end
    local limit = math.max(1, raw - pad)
    local body
    if config.format then
        body = config.format(parts, is_abs, limit)
    else
        body = build_display(parts, is_abs, limit)
    end
    return config.prefix .. body .. config.suffix
end

--- Pick the buffer row to attach the extmark to. Normally the topmost visible
--- line. If the cursor sits on that line, shift one line down so the ghost
--- text does not overlap the line being edited.
local function compute_row(buf, win)
    local top = vim.api.nvim_win_call(win, function()
        return vim.fn.line("w0")
    end) - 1
    local cursor = vim.api.nvim_win_get_cursor(win)[1] - 1
    if cursor ~= top then
        return top
    end
    local bot = vim.api.nvim_win_call(win, function()
        return vim.fn.line("w$")
    end) - 1
    local last = vim.api.nvim_buf_line_count(buf) - 1
    if top + 1 <= bot and top + 1 <= last then
        return top + 1
    end
    return top
end

local function apply(win, active)
    if not vim.api.nvim_win_is_valid(win) then
        return
    end
    local buf = vim.api.nvim_win_get_buf(win)
    if not should_show(buf) then
        return
    end
    local hl = active and config.hl_active or config.hl_inactive
    -- Fixed id so a second apply for the same buffer (shared between windows)
    -- overwrites rather than stacks an extra right-aligned virt_text.
    vim.api.nvim_buf_set_extmark(buf, ns, compute_row(buf, win), 0, {
        id = 1,
        virt_text = { { build_text(buf, win), hl } },
        virt_text_pos = "right_align",
        hl_mode = "combine",
        priority = 100,
    })
end

local function clear_all()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buf) then
            vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
        end
    end
end

local function refresh()
    if config.enabled == false then
        return
    end
    clear_all()
    -- Apply inactive first so the active window wins on a shared buffer
    -- (extmark is buffer-scoped; last set wins).
    local cur = vim.api.nvim_get_current_win()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        if win ~= cur then
            apply(win, false)
        end
    end
    apply(cur, true)
end

-- Coalesce bursts of events (CursorMoved + WinScrolled + WinEnter often fire
-- in the same tick) into a single refresh.
local pending = false
local function schedule()
    if pending then
        return
    end
    pending = true
    vim.schedule(function()
        pending = false
        refresh()
    end)
end

vim.api.nvim_create_autocmd({
    "WinEnter",
    "WinLeave",
    "BufWinEnter",
    "WinScrolled",
    "WinResized",
    "VimResized",
    "DirChanged",
    "FileType",
    "CursorMoved",
}, {
    group = vim.api.nvim_create_augroup("wisp", { clear = true }),
    callback = schedule,
})

--- Merge `opts` on top of the current configuration. Safe to call multiple
--- times; later calls override earlier ones. Without `opts` the defaults
--- remain in effect.
--- @param opts? table
function M.setup(opts)
    if opts then
        config = vim.tbl_deep_extend("force", config, opts)
        schedule()
    end
end

--- Return the active configuration table. Used by the health check.
--- @return table
function M.get_config()
    return config
end

--- Toggle ghost text rendering at runtime.
--- @param state? boolean When omitted, flips the current value.
function M.toggle(state)
    if state == nil then
        config.enabled = config.enabled == false
    else
        config.enabled = state == true
    end
    if config.enabled then
        schedule()
    else
        clear_all()
    end
end

return M
