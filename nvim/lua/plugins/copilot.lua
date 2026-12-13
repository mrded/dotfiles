-- you need to run ':Copilot setup' manually
return {
  src = 'github/copilot.vim',
  tag = 'v1.59.0',
  config = function()
    -- The Copilot language server needs Node.js >= 22. The default nvm Node may be
    -- older, so use the newest nvm-installed Node >= 22 when one exists.
    local root = vim.fs.normalize('~/.nvm/versions/node')
    local best, best_ver
    for name, type in vim.fs.dir(root) do
      local ver = type == 'directory' and vim.version.parse(name)
      if ver and ver.major >= 22 and (not best_ver or vim.version.gt(ver, best_ver)) then
        best, best_ver = root .. '/' .. name .. '/bin/node', ver
      end
    end
    if best then
      vim.g.copilot_node_command = best
      -- npx would run under the default (old) Node; use the bundled server instead
      vim.g.copilot_npx_command = ''
    end
  end,
}
