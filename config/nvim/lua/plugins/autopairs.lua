local function continue_ordered_list(newline)
    local filetype = vim.bo.filetype
    if filetype ~= 'markdown' and filetype ~= 'mdx' then
        return
    end

    local line = vim.api.nvim_get_current_line()
    local row, column = unpack(vim.api.nvim_win_get_cursor(0))
    if column ~= #line then
        return
    end

    local indent, number, delimiter, content = line:match('^([ \t]*)(%d+)([.)])%f[%s%z](.*)$')
    if not number then
        return
    end

    local parser = vim.treesitter.get_parser(0, 'markdown')
    if not parser then
        return
    end
    parser:parse({ row - 1, row })
    local marker = vim.treesitter.get_node({ lang = 'markdown', pos = { row - 1, #indent } })
    if not marker or (marker:type() ~= 'list_marker_dot' and marker:type() ~= 'list_marker_parenthesis') then
        return
    end

    if not content:find('%S') then
        return vim.keycode('<C-u>')
    end

    local next_number = tonumber(number) + 1
    if next_number <= 999999999 then
        return newline .. next_number .. delimiter .. ' '
    end
end

return {
    'windwp/nvim-autopairs',
    event = "InsertEnter",
    config = function()
        local npairs = require('nvim-autopairs')
        npairs.setup({
            check_ts = true,
            map_cr = false,
            ts_config = {
                lua = { 'string' },
                javascript = { 'string', 'template_string' },
            },
            disable_filetype = { "TelescopePrompt", "vim" },
            fast_wrap = {
                map = '<M-e>',
                chars = { '{', '[', '(', '"', "'" },
                pattern = [=[[%'%"%>%]%)%}%,]]=],
                end_key = '$',
                keys = 'qwertyuiopzxcvbnmasdfghjkl',
                check_comma = true,
                highlight = 'Search',
                highlight_grey = 'Comment'
            },
        })
        for _, start_pair in ipairs({ '```', '```.*$' }) do
            table.insert(npairs.get_rule(start_pair).filetypes, 'mdx')
        end
        npairs.force_attach()
        vim.keymap.set('i', '<CR>', function()
            if vim.fn.pumvisible() ~= 0 then
                return vim.keycode('<C-y>')
            end

            local newline = npairs.autopairs_cr()
            return continue_ordered_list(newline) or newline
        end, { expr = true, replace_keycodes = false })
    end
}
