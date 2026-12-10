local M = {}
local api = vim.api

--- Add a usable Markdown window and update the size shared by its buffer's splits.
local function add_window(visible, win)
    local buf = api.nvim_win_get_buf(win)
    local filetype = vim.bo[buf].filetype
    if filetype ~= 'markdown' and filetype ~= 'mdx' then
        return
    end

    local info = vim.fn.getwininfo(win)[1]
    local width = info.width - info.textoff
    if width <= 1 or info.height <= 2 then
        return
    end

    local view = visible[buf] or { wins = {}, width = 64, height = 18 }
    view.width = math.min(view.width, width)
    view.height = math.min(view.height, info.height - 2)
    table.insert(view.wins, info)
    visible[buf] = view
end

--- Return Markdown views by buffer, plus whether a float covers the tab.
function M.collect()
    local visible = {}
    local covered = false
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
        local config = api.nvim_win_get_config(win)
        if config.relative == '' then
            add_window(visible, win)
        elseif not config.hide then
            covered = true
        end
    end
    return visible, covered
end

--- List the visible image rows once, even when a buffer appears in two splits.
function M.visible_image_rows(view, rows)
    local visible, seen = {}, {}
    for _, win in ipairs(view.wins) do
        for row = win.topline - 1, win.botline - 1 do
            if rows[row] and not seen[row] then
                seen[row] = true
                table.insert(visible, row)
            end
        end
    end
    return visible
end

--- Size an image for the narrowest viewport showing its buffer.
function M.image_size(view, png)
    -- A typical terminal cell is about twice as tall as it is wide.
    local ratio = 2 * png.width / png.height
    local width = math.max(1, math.floor(math.min(view.width, view.height * ratio)))
    local height = math.max(1, math.floor(width / ratio + 0.5))
    return width, height
end

--- Reserve virtual lines below a link and return the layout for that row.
function M.reserve(buf, namespace, row, previous, images, height)
    if previous and previous.height == height then
        return { mark = previous.mark, height = height, images = images }
    end
    if height == 0 then
        if previous then
            api.nvim_buf_del_extmark(buf, namespace, previous.mark)
        end
        return
    end
    local mark = api.nvim_buf_set_extmark(buf, namespace, row, 0, {
        id = previous and previous.mark,
        virt_lines = vim.fn['repeat']({ { { '' } } }, height),
        priority = 1000,
    })
    return { mark = mark, height = height, images = images }
end

--- Return the first screen row below the link, including any wrapped text rows.
local function image_start_row(winid, row)
    if vim.fn.foldclosed(row + 1) ~= -1 then
        return
    end
    local pos = vim.fn.screenpos(winid, row + 1, 1)
    if pos.row == 0 then
        return
    end

    local text_height = api.nvim_win_text_height(winid, {
        start_row = row, end_row = row, start_vcol = 0,
    }).all
    return pos.row + text_height
end

--- Build placements for images that fit fully below the link in this window.
local function row_placements(win, row, layout)
    if not layout then
        return {}
    end
    local top = image_start_row(win.winid, row)
    if not top then
        return {}
    end

    local placements = {}
    local last = win.winrow + win.winbar + win.height - 1
    for index, image in ipairs(layout.images) do
        local start = top + image.offset
        if start + image.height - 1 <= last then
            local key = table.concat({ win.winid, win.bufnr, row, index }, ':')
            placements[key] = {
                path = image.path,
                opts = {
                    row = start, col = win.wincol + win.textoff,
                    width = image.width, height = image.height, zindex = -1,
                },
            }
        end
    end
    return placements
end

--- Calculate placements using this window's visible rows and fold state.
local function window_placements(win, layouts)
    return api.nvim_win_call(win.winid, function()
        -- The w0 and w$ marks depend on the current window.
        local placements = {}
        for row = vim.fn.line('w0') - 1, vim.fn.line('w$') - 1 do
            for key, target in pairs(row_placements(win, row, layouts[row])) do
                placements[key] = target
            end
        end
        return placements
    end)
end

--- Translate reserved rows into screen coordinates after Neovim draws them.
function M.placements(view, layouts)
    local placements = {}
    for _, win in ipairs(view.wins) do
        for key, target in pairs(window_placements(win, layouts)) do
            placements[key] = target
        end
    end
    return placements
end

return M
