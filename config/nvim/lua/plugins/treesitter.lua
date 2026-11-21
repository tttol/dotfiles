return {
    "nvim-treesitter/nvim-treesitter",
    branch = 'main',
    lazy = false,
    build = ":TSUpdate",
    config = function()
        vim.filetype.add({
            extension = {
                tf = "terraform",
                tfvars = "terraform-vars",
            },
        })
        vim.treesitter.language.register("hcl", { "terraform", "terraform-vars" })
        local parsers = {
            "markdown",
            "markdown_inline",
            "html",
            "html_tags",
            "superhtml",
            "vue",
            -- Shared queries provide JavaScript keywords and JSX highlighting in TSX.
            "ecma",
            "jsx",
            "typescript",
            "tsx",
            "javascript",
            "java",
            "css",
            "lua",
            "python",
            "go",
            "gotmpl",
            "helm",
            "yaml",
            "toml",
            "json",
            "rust",
            "hcl",
            "ruby",
        }
        local filetypes = {
            "markdown",
            "mdx",
            "html",
            "vue",
            "typescript",
            "typescriptreact",
            "javascript",
            "javascriptreact",
            "java",
            "css",
            "lua",
            "python",
            "go",
            "helm",
            "yaml",
            "toml",
            "json",
            "rust",
            "terraform",
            "terraform-vars",
            "hcl",
            "ruby",
        }
        -- nvim-treesitter manages parser and query installation.
        -- tree-sitter CLI builds parser binaries during installation.
        -- Neovim loads installed parsers and applies queries at runtime.
        vim.api.nvim_create_user_command("TSInstallConfigured", function()
            require("nvim-treesitter").install(parsers)
        end, {})
        vim.cmd.TSInstallConfigured()
        vim.api.nvim_create_autocmd("FileType", {
            pattern = filetypes,
            callback = function(args)
                -- Neovim itself runs highlighting and folding from installed parser/query files.
                -- Keep yaml available as the injected language for Helm templates.
                local language = vim.bo[args.buf].filetype == "yaml" and "helm" or nil
                pcall(vim.treesitter.start, args.buf, language)
                vim.wo.foldexpr = "v:lua.vim.treesitter.foldexpr()"
                vim.wo.foldmethod = "expr"
                vim.wo.foldlevel = 99
            end,
        })
    end,
}
