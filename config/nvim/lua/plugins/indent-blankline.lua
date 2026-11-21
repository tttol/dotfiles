return {
    "lukas-reineke/indent-blankline.nvim",
    main = "ibl",
    ---@module "ibl"
    ---@type ibl.config
    opts = {
        -- Don't show a line in the code block on md files.
        exclude = { filetypes = { "markdown", "mdx" } },
        indent = {
            char = "▏",
        },
    },
}
