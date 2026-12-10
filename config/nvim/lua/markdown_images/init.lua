local M = {}
local api = vim.api

function M.setup()
    if not vim.ui.img or not vim.tty or not vim.tty.request then
        return
    end

    local links = require('markdown_images.links')
    local png = require('markdown_images.png')
    local namespace = api.nvim_create_namespace('markdown_images')
    local group = api.nvim_create_augroup('markdown_images', { clear = true })
    local buffers, placements, cache = {}, {}, {}
    local definitions, images
    local terminal, supported
    local queued, loading, command_line = false, 0, false
    local refresh

    local function queue_refresh()
        if not queued then
            queued = true
            vim.defer_fn(function()
                queued = false
                refresh()
            end, 25)
        end
    end

    local function clear_placements()
        for key, placement in pairs(placements) do
            vim.ui.img.del(placement.id)
            placements[key] = nil
        end
    end

    local function supports_images()
        local channel
        for _, ui in ipairs(api.nvim_list_uis()) do
            if ui.stdout_tty then
                channel = ui.chan
                break
            end
        end
        if channel ~= terminal then
            terminal, supported = channel, false
            if channel and vim.env.TERM_PROGRAM ~= 'Apple_Terminal' then
                -- Probe asynchronously so an unsupported terminal cannot delay startup.
                local id = tostring(16777216 + vim.fn.getpid())
                local request = '\027_Gi=' .. id .. ',s=1,v=1,a=q,t=d,f=24;AAAA\027\\'
                vim.tty.request(request, { chan = channel }, function(response)
                    if response:sub(1, 3) ~= '\027_G' then
                        return
                    end
                    if response:match('[,G]i=(%d+)[,;]') == id then
                        if terminal == channel and response:gsub('\027\\$', ''):match(';OK%s*$') then
                            supported = true
                            queue_refresh()
                        end
                        return true
                    end
                end)
            end
        end
        return supported
    end

    local function parse(buf, state, tick)
        state.tick = tick
        local ok, parser = pcall(vim.treesitter.get_parser, buf, 'markdown')
        if not ok or not parser then
            return
        end
        if not definitions then
            definitions, images = links.setup_queries()
        end
        parser:parse(true, function(err)
            if err or buffers[buf] ~= state or state.tick ~= tick
                or api.nvim_buf_get_changedtick(buf) ~= tick then
                return
            end
            local rows = links.collect(buf, parser, definitions, images)
            if not vim.deep_equal(state.rows, rows) then
                api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
                state.rows, state.layouts = rows, {}
            end
            queue_refresh()
        end)
    end

    local function request_png(path)
        if cache[path] == nil and loading < 2 then
            local entry = {}
            cache[path] = entry
            loading = loading + 1
            png.read(path, vim.schedule_wrap(function(data)
                loading = loading - 1
                entry.data = data
                queue_refresh()
            end))
        end
        return cache[path] and cache[path].data
    end

    local function collect_windows()
        local visible = {}
        local covered = false
        for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
            local config = api.nvim_win_get_config(win)
            covered = covered or (config.relative ~= '' and not config.hide)
            local buf = api.nvim_win_get_buf(win)
            local filetype = vim.bo[buf].filetype
            if config.relative == '' and (filetype == 'markdown' or filetype == 'mdx') then
                local info = vim.fn.getwininfo(win)[1]
                local width = info.width - info.textoff
                if width > 1 and info.height > 2 then
                    local view = visible[buf] or { wins = {}, width = 64, height = 18 }
                    visible[buf] = view
                    view.width = math.min(view.width, width)
                    view.height = math.min(view.height, info.height - 2)
                    table.insert(view.wins, info)
                end
            end
        end
        return visible, covered
    end

    local function row_layout(state, view, paths, needed)
        local layout, height = {}, 0
        for _, path in ipairs(paths) do
            needed[path] = true
            local data = request_png(path)
            if data then
                -- A typical terminal cell is about twice as tall as it is wide.
                local ratio = 2 * data.width / data.height
                local columns = math.max(1, math.floor(math.min(view.width, view.height * ratio)))
                local rows = math.max(1, math.floor(columns / ratio + 0.5))
                table.insert(layout, { path = path, width = columns, height = rows, offset = height })
                height = height + rows
            end
        end
        return layout, height
    end

    local function reserve(buf, row, state, layout, height)
        local before = state.layouts[row]
        if before and before.height == height then
            before.images = layout
            return
        end
        if height == 0 then
            if before then
                api.nvim_buf_del_extmark(buf, namespace, before.mark)
                state.layouts[row] = nil
            end
            return
        end
        local mark = api.nvim_buf_set_extmark(buf, namespace, row, 0, {
            id = before and before.mark,
            virt_lines = vim.fn['repeat']({ { { '' } } }, height),
            priority = 1000,
        })
        state.layouts[row] = { mark = mark, height = height, images = layout }
    end

    local function screen_layout(buf, view, state, wanted)
        for _, win in ipairs(view.wins) do
            local winid = win.winid
            local last = win.winrow + win.winbar + win.height - 1
            api.nvim_win_call(winid, function()
                for row = vim.fn.line('w0') - 1, vim.fn.line('w$') - 1 do
                    local layout = state.layouts[row]
                    if layout and vim.fn.foldclosed(row + 1) == -1 then
                        local pos = vim.fn.screenpos(winid, row + 1, 1)
                        local height = api.nvim_win_text_height(winid, {
                            start_row = row, end_row = row, start_vcol = 0,
                        }).all
                        if pos.row > 0 then
                            for index, image in ipairs(layout.images) do
                                local top = pos.row + height + image.offset
                                if top + image.height - 1 <= last then
                                    local key = table.concat({ winid, buf, row, index }, ':')
                                    wanted[key] = {
                                        path = image.path,
                                        opts = {
                                            row = top, col = win.wincol + win.textoff,
                                            width = image.width, height = image.height, zindex = -1,
                                        },
                                    }
                                end
                            end
                        end
                    end
                end
            end)
        end
    end

    local function draw(wanted)
        for key, placement in pairs(placements) do
            if not wanted[key] or wanted[key].path ~= placement.path then
                vim.ui.img.del(placement.id)
                placements[key] = nil
            end
        end

        local uploaded = false
        for key, target in vim.spairs(wanted) do
            local current = placements[key]
            if current then
                if not vim.deep_equal(current.opts, target.opts) then
                    vim.ui.img.set(current.id, target.opts)
                    current.opts = target.opts
                end
            elseif uploaded then
                queue_refresh()
            else
                local entry = cache[target.path]
                if entry and entry.data then
                    target.id = vim.ui.img.set(entry.data.bytes, target.opts)
                    placements[key] = target
                    uploaded = true
                end
            end
        end
    end

    refresh = function()
        local visible, covered = collect_windows()
        local enabled = next(visible) ~= nil and supports_images()
        for buf in pairs(buffers) do
            if not enabled or not visible[buf] then
                if api.nvim_buf_is_valid(buf) then
                    api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
                end
                buffers[buf] = nil
            end
        end
        if not enabled then
            clear_placements()
            cache = {}
            return
        end

        local needed, wanted = {}, {}
        for buf, view in pairs(visible) do
            local state = buffers[buf] or { rows = {}, layouts = {} }
            buffers[buf] = state
            local tick = api.nvim_buf_get_changedtick(buf)
            if tick ~= state.tick then
                parse(buf, state, tick)
            end

            local seen = {}
            for _, win in ipairs(view.wins) do
                for row = win.topline - 1, win.botline - 1 do
                    if state.rows[row] and not seen[row] then
                        seen[row] = true
                        local layout, height = row_layout(state, view, state.rows[row], needed)
                        reserve(buf, row, state, layout, height)
                    end
                end
            end
        end
        for path in pairs(cache) do
            if not needed[path] then
                cache[path] = nil
            end
        end
        if covered or command_line or vim.fn.pumvisible() == 1 then
            clear_placements()
            return
        end
        -- Recompute coordinates after Neovim lays out the new virtual lines.
        vim.cmd.redraw()
        for buf, view in pairs(visible) do
            screen_layout(buf, view, buffers[buf], wanted)
        end
        draw(wanted)
    end

    api.nvim_create_autocmd({
        'BufWinEnter', 'BufWinLeave', 'FileType', 'TextChanged', 'TextChangedI', 'TextChangedP',
        'WinScrolled', 'WinNew', 'WinClosed', 'WinResized', 'VimResized', 'TabEnter',
        'UIEnter', 'UILeave', 'FocusGained', 'CompleteChanged', 'CompleteDone',
    }, { group = group, callback = queue_refresh })

    api.nvim_create_autocmd('BufFilePost', {
        group = group,
        callback = function(event)
            if buffers[event.buf] then
                buffers[event.buf].tick = nil
                queue_refresh()
            end
        end,
    })

    api.nvim_create_autocmd({ 'CmdlineEnter', 'CmdlineLeave' }, {
        group = group,
        callback = function(event)
            command_line = event.event == 'CmdlineEnter'
            if command_line then
                clear_placements()
            end
            queue_refresh()
        end,
    })
end

return M
