local M = {}

local function unescape(text)
    return (text:gsub('\\(%p)', '%1'))
end

local function local_png(destination, directory)
    destination = unescape(destination:gsub('^<(.*)>$', '%1'))
    if destination:match('^%a[%w+.-]*:') or destination:sub(1, 2) == '//' then
        return
    end
    destination = vim.uri_decode(destination)
    if not destination:lower():match('%.png$') or destination:find('%z') then
        return
    end
    if destination:sub(1, 1) ~= '/' then
        destination = vim.fs.joinpath(directory, destination)
    end
    return vim.fs.normalize(destination, { expand_env = false })
end

local function label_key(text)
    return vim.fn.tolower(vim.trim(unescape(text):gsub('%s+', ' ')))
end

function M.setup_queries()
    return vim.treesitter.query.parse('markdown', '(link_reference_definition (link_label) @label (link_destination) @path)'),
        vim.treesitter.query.parse('markdown_inline', '(image) @image')
end

function M.collect(buf, parser, definitions, images)
    local directory = vim.fs.dirname(vim.api.nvim_buf_get_name(buf))
    local inline = parser:children().markdown_inline
    local links = {}
    if not directory or not inline then
        return links
    end

    local references = {}
    for _, tree in ipairs(parser:trees()) do
        for _, match in definitions:iter_matches(tree:root(), buf) do
            local label = vim.treesitter.get_node_text(match[1][1], buf)
            local path = vim.treesitter.get_node_text(match[2][1], buf)
            local key = label_key(label:sub(2, -2))
            if references[key] == nil then
                references[key] = local_png(path, directory) or false
            end
        end
    end

    for _, tree in pairs(inline:trees()) do
        for _, node in images:iter_captures(tree:root(), buf) do
            local path, label, description, inline_destination
            for child in node:iter_children() do
                local kind = child:type()
                if kind == 'link_destination' then
                    path = local_png(vim.treesitter.get_node_text(child, buf), directory)
                elseif kind == 'link_label' then
                    label = vim.treesitter.get_node_text(child, buf):sub(2, -2)
                elseif kind == 'image_description' then
                    description = vim.treesitter.get_node_text(child, buf)
                elseif kind == '(' then
                    inline_destination = true
                end
            end
            if not inline_destination then
                path = references[label_key(label or description or '')]
            end
            if path then
                local _, _, row = node:range()
                links[row] = links[row] or {}
                table.insert(links[row], path)
            end
        end
    end
    return links
end

return M
