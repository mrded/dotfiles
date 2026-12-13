-- Syntax highlighting
-- NOTE: tracks the `main` branch (full rewrite, requires tree-sitter-cli).
-- There is no `nvim-treesitter.configs` module anymore: parsers are installed via
-- `require('nvim-treesitter').install()` and highlighting is started by Neovim itself.
local parsers = {
  -- Part of the core functionality of Neovim.
  'c', 'lua', 'vim', 'vimdoc', 'query',

  'dockerfile',
  'regex',
  'graphql',
  'make',
  'bash',
  'cmake',

  'html',
  'css',
  'scss',

  'json',
  'json5',
  'yaml',
  'markdown',
  'markdown_inline',

  'javascript',
  'typescript',
  'tsx',
  'jsdoc',

  'hcl',
  'terraform',
}

local config = function()
  local ts = require('nvim-treesitter')

  -- No-op for parsers that are already installed (runs asynchronously)
  ts.install(parsers)

  -- use the markdown parser for mdx filetypes
  -- @see: https://phelipetls.github.io/posts/mdx-syntax-highlight-treesitter-nvim/
  vim.treesitter.language.register('markdown', 'mdx')

  -- Enable treesitter highlighting for any filetype that has a parser;
  -- install missing (but supported) parsers on demand, like the old `auto_install`.
  local available = {}
  for _, lang in ipairs(ts.get_available()) do available[lang] = true end

  vim.api.nvim_create_autocmd('FileType', {
    group = vim.api.nvim_create_augroup('dotfiles-treesitter', { clear = true }),
    callback = function(args)
      local lang = vim.treesitter.language.get_lang(args.match)
      if not lang then return end

      if pcall(vim.treesitter.start, args.buf, lang) then return end

      if available[lang] and not vim.tbl_contains(ts.get_installed(), lang) then
        ts.install({ lang }):await(function()
          if vim.api.nvim_buf_is_valid(args.buf) then
            pcall(vim.treesitter.start, args.buf, lang)
          end
        end)
      end
    end,
  })
end

return {
  src = 'nvim-treesitter/nvim-treesitter',
  install = function()
    vim.cmd.packadd('nvim-treesitter')
    require('nvim-treesitter').update():wait(300000)
  end,
  config = config
}
