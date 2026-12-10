local M = {}
local api = vim.api

local links = require('markdown_images.links')
local png = require('markdown_images.png')
local viewport = require('markdown_images.view')

--- Remove all terminal images owned by this preview session.
local function clear_placements(session)
    for key, placement in pairs(session.placements) do
        vim.ui.img.del(placement.id)
        session.placements[key] = nil
    end
end

--- Return the first terminal UI channel, or nil when there is no terminal UI.
local function terminal_channel()
    for _, ui in ipairs(api.nvim_list_uis()) do
        if ui.stdout_tty then
            return ui.chan
        end
    end
end

--- Ask the terminal about Kitty graphics without blocking startup.
local function probe_terminal(session, channel)
    local id = tostring(16777216 + vim.fn.getpid())
    local request = '\027_Gi=' .. id .. ',s=1,v=1,a=q,t=d,f=24;AAAA\027\\'
    vim.tty.request(request, { chan = channel }, function(response)
        -- Ignore replies to other requests. Only the current UI can enable previews.
        if response:sub(1, 3) ~= '\027_G' or response:match('[,G]i=(%d+)[,;]') ~= id then
            return
        end
        if session.terminal == channel and response:gsub('\027\\$', ''):match(';OK%s*$') then
            session.supported = true
            session.queue_refresh()
        end
        return true
    end)
end

--- Return the last known capability and start a new probe when the UI changes.
local function supports_images(session)
    local channel = terminal_channel()
    if channel == session.terminal then
        return session.supported
    end

    session.terminal, session.supported = channel, false
    if channel and vim.env.TERM_PROGRAM ~= 'Apple_Terminal' then
        probe_terminal(session, channel)
    end
    return session.supported
end

--- Refresh a buffer's image links asynchronously for the given edit revision.
local function parse(session, buf, state, tick)
    state.tick = tick
    local ok, parser = pcall(vim.treesitter.get_parser, buf, 'markdown')
    if not ok or not parser then
        return
    end
    if not session.definitions then
        session.definitions, session.images = links.setup_queries()
    end

    parser:parse(true, function(err)
        -- Drop results if a newer edit or a buffer change made them stale.
        if err or session.buffers[buf] ~= state or state.tick ~= tick
            or api.nvim_buf_get_changedtick(buf) ~= tick then
            return
        end
        local rows = links.collect(buf, parser, session.definitions, session.images)
        if not vim.deep_equal(state.rows, rows) then
            api.nvim_buf_clear_namespace(buf, session.namespace, 0, -1)
            state.rows, state.layouts = rows, {}
        end
        session.queue_refresh()
    end)
end

--- Return cached PNG data or queue a read when a slot is free.
local function request_png(session, path)
    local entry = session.cache[path]
    if entry then
        return entry.data
    end
    if session.loading >= 2 then
        return
    end

    entry = {}
    session.cache[path] = entry
    session.loading = session.loading + 1
    png.read(path, vim.schedule_wrap(function(data)
        -- Release the slot on the main loop, including after a failed read.
        session.loading = session.loading - 1
        entry.data = data
        session.queue_refresh()
    end))
end

--- Stack the row's ready images and reserve their combined height.
local function reserve_row(session, buf, state, view, row, needed)
    local images, height = {}, 0
    for _, path in ipairs(state.rows[row]) do
        needed[path] = true
        local data = request_png(session, path)
        if data then
            local width, rows = viewport.image_size(view, data)
            table.insert(images, { path = path, width = width, height = rows, offset = height })
            height = height + rows
        end
    end
    state.layouts[row] = viewport.reserve(buf, session.namespace, row, state.layouts[row], images, height)
end

--- Refresh links and layout for visible buffers, then discard unused PNG data.
local function prepare_buffers(session, visible)
    local needed = {}
    for buf, view in pairs(visible) do
        local state = session.buffers[buf] or { rows = {}, layouts = {} }
        session.buffers[buf] = state
        local tick = api.nvim_buf_get_changedtick(buf)
        if tick ~= state.tick then
            parse(session, buf, state, tick)
        end
        for _, row in ipairs(viewport.visible_image_rows(view, state.rows)) do
            reserve_row(session, buf, state, view, row, needed)
        end
    end
    for path in pairs(session.cache) do
        if not needed[path] then
            session.cache[path] = nil
        end
    end
end

--- Drop buffer state and virtual lines for documents outside the current view.
local function clear_hidden_buffers(session, visible)
    for buf in pairs(session.buffers) do
        if not visible[buf] then
            if api.nvim_buf_is_valid(buf) then
                api.nvim_buf_clear_namespace(buf, session.namespace, 0, -1)
            end
            session.buffers[buf] = nil
        end
    end
end

--- Reposition an existing image or upload a new one. Return true after an upload.
local function place_image(session, key, target, uploaded)
    local current = session.placements[key]
    if current then
        if not vim.deep_equal(current.opts, target.opts) then
            vim.ui.img.set(current.id, target.opts)
            current.opts = target.opts
        end
        return false
    end
    if uploaded then
        session.queue_refresh()
        return false
    end
    local entry = session.cache[target.path]
    if not entry or not entry.data then
        return false
    end

    target.id = vim.ui.img.set(entry.data.bytes, target.opts)
    session.placements[key] = target
    return true
end

--- Reconcile the terminal's image placements with the current screen layout.
local function draw(session, wanted)
    for key, placement in pairs(session.placements) do
        if not wanted[key] or wanted[key].path ~= placement.path then
            vim.ui.img.del(placement.id)
            session.placements[key] = nil
        end
    end

    -- Reposition any existing images but upload at most one PNG per refresh.
    local uploaded = false
    for key, target in vim.spairs(wanted) do
        uploaded = place_image(session, key, target, uploaded) or uploaded
    end
end

--- Prepare visible previews and draw them once Neovim has laid out their rows.
local function refresh(session)
    local visible, covered = viewport.collect()
    if next(visible) == nil or not supports_images(session) then
        clear_hidden_buffers(session, {})
        clear_placements(session)
        session.cache = {}
        return
    end

    clear_hidden_buffers(session, visible)
    prepare_buffers(session, visible)
    if covered or session.command_line or vim.fn.pumvisible() == 1 then
        clear_placements(session)
        return
    end

    -- Recompute coordinates after Neovim lays out the new virtual lines.
    vim.cmd.redraw()
    local wanted = {}
    for buf, view in pairs(visible) do
        for key, target in pairs(viewport.placements(view, session.buffers[buf].layouts)) do
            wanted[key] = target
        end
    end
    draw(session, wanted)
end

--- Subscribe to editor events that can change links, layout, or visibility.
local function register_autocmds(group, session)
    api.nvim_create_autocmd({
        'BufWinEnter', 'BufWinLeave', 'FileType', 'TextChanged', 'TextChangedI', 'TextChangedP',
        'WinScrolled', 'WinNew', 'WinClosed', 'WinResized', 'VimResized', 'TabEnter',
        'UIEnter', 'UILeave', 'FocusGained', 'CompleteChanged', 'CompleteDone',
    }, { group = group, callback = session.queue_refresh })

    api.nvim_create_autocmd('BufFilePost', {
        group = group,
        callback = function(event)
            -- Resolve relative links again when the buffer's file name changes.
            local state = session.buffers[event.buf]
            if state then
                state.tick = nil
                session.queue_refresh()
            end
        end,
    })

    api.nvim_create_autocmd({ 'CmdlineEnter', 'CmdlineLeave' }, {
        group = group,
        callback = function(event)
            -- Clear images immediately so they cannot cover the command line.
            session.command_line = event.event == 'CmdlineEnter'
            if session.command_line then
                clear_placements(session)
            end
            session.queue_refresh()
        end,
    })
end

--- Register automatic Markdown and MDX previews when the image API is available.
function M.setup()
    if not vim.ui.img or not vim.tty or not vim.tty.request then
        return
    end

    local group = api.nvim_create_augroup('markdown_images', { clear = true })
    local session = {
        namespace = api.nvim_create_namespace('markdown_images'),
        buffers = {},
        placements = {},
        cache = {},
        loading = 0,
        queued = false,
        command_line = false,
    }
    --- Coalesce editor events into one refresh on the main loop.
    session.queue_refresh = function()
        if session.queued then
            return
        end
        session.queued = true
        vim.defer_fn(function()
            -- Let changes caused by this refresh schedule a later pass.
            session.queued = false
            refresh(session)
        end, 25)
    end
    register_autocmds(group, session)
end

return M
