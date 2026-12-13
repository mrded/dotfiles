local M         = {}

local pack_dir  = vim.fn.stdpath("data") .. "/site/pack/core/opt"
local pack_root = vim.fn.stdpath("data") .. "/site/pack/core"

-- Return a set of directory entry names, or {} if the path does not exist
local function dir_set(path)
  local names = {}
  if vim.fn.isdirectory(path) == 1 then
    for _, name in ipairs(vim.fn.readdir(path)) do
      names[name] = true
    end
  end
  return names
end

-- Build a vim.pack-compatible spec from a plugin spec { src, tag, ... }
local function to_vim_spec(spec)
  if not spec or not spec.src then return nil end

  local url  = spec.src:match("^https?://") and spec.src or "https://github.com/" .. spec.src
  local name = spec.name or url:match("([^/]+)$")

  return { src = url, name = name, version = spec.tag, data = {} }
end

-- Detect cycles in a dependency graph using DFS
-- Returns a cycle description string, or nil if none found
local function detect_cycle(graph)
  local WHITE, GRAY, BLACK = 0, 1, 2
  local colors = {}
  local path = {}

  for name in pairs(graph) do colors[name] = WHITE end

  local function dfs(name)
    colors[name] = GRAY
    table.insert(path, name)
    for _, dep in ipairs(graph[name] or {}) do
      if colors[dep] == nil then colors[dep] = WHITE end
      if colors[dep] == GRAY then
        local cycle = {}
        for i, n in ipairs(path) do
          if n == dep then
            for j = i, #path do table.insert(cycle, path[j]) end
            table.insert(cycle, dep)
            break
          end
        end
        return table.concat(cycle, " → ")
      elseif colors[dep] == WHITE then
        local result = dfs(dep)
        if result then return result end
      end
    end
    table.remove(path)
    colors[name] = BLACK
    return nil
  end

  for name in pairs(graph) do
    if colors[name] == WHITE then
      local result = dfs(name)
      if result then return result end
    end
  end
  return nil
end

-- Collect all plugin specs from lua/plugins/*.lua
local function collect_specs()
  local plugin_files  = vim.fn.globpath(
    vim.fn.stdpath("config") .. "/lua/plugins",
    "*.lua",
    false,
    true
  )

  local specs_map     = {}
  local configs       = {}
  local install_hooks = {}
  local deps_graph    = {} -- name → [dep_names]

  local function add_spec(spec)
    local vim_spec = to_vim_spec(spec)
    if not vim_spec then return end

    local name = vim_spec.name

    -- Deduplicate: prefer pinned specs over unpinned
    local existing = specs_map[name]
    if not existing or (vim_spec.version and not existing.version) then
      specs_map[name] = vim_spec
    end

    if spec.config then configs[name] = spec.config end
    if spec.install then install_hooks[name] = spec.install end

    -- requires: array of { src, tag } — no nesting, no hooks
    if spec.requires then
      deps_graph[name] = deps_graph[name] or {}
      for _, dep in ipairs(spec.requires) do
        local dep_vim = to_vim_spec(dep)
        if dep_vim then
          table.insert(deps_graph[name], dep_vim.name)
        end
        add_spec(dep)
      end
    end
  end

  local failed = {}
  for _, file in ipairs(plugin_files) do
    local ok, spec = pcall(dofile, file)
    if ok then
      if spec then add_spec(spec) end
    else
      local filename = vim.fn.fnamemodify(file, ":t")
      table.insert(failed, filename)
      vim.notify("Error loading " .. filename .. ":\n" .. tostring(spec), vim.log.levels.ERROR)
    end
  end

  if #failed > 0 then
    return nil, nil, nil, failed
  end

  local cycle = detect_cycle(deps_graph)
  if cycle then
    vim.notify("Circular dependency detected: " .. cycle, vim.log.levels.ERROR)
    return nil, nil, nil, { "circular dependency: " .. cycle }
  end

  local specs = {}
  for _, vim_spec in pairs(specs_map) do
    table.insert(specs, vim_spec)
  end

  return specs, configs, install_hooks, nil
end

-- Install hooks run through vim.pack's PackChanged event: on first install and
-- after every update that changes the plugin's code (e.g. telescope-fzf-native
-- needs `make` after each source update).
--
-- A failed hook leaves the plugin on disk and reports how to retry, instead of
-- deleting it (deleting turned a failed rebuild into a missing plugin).
local function run_hook(name, hook, path)
  print("Running install hook for " .. name)

  local ok, err
  if type(hook) == "string" then
    local result = vim.system({ "sh", "-c", hook }, { cwd = path, text = true }):wait()
    ok, err = result.code == 0, vim.trim((result.stderr or "") .. (result.stdout or ""))
  elseif type(hook) == "function" then
    vim.cmd.packadd(name)
    ok, err = pcall(hook)
  else
    return
  end

  if not ok then
    vim.notify(
      "Install hook failed for " .. name .. ":\n" .. tostring(err) ..
      "\nFix the cause, then run `:packdel! " .. name .. "` and :PackSync to reinstall.",
      vim.log.levels.ERROR
    )
  end
end

local function register_hooks(install_hooks)
  vim.api.nvim_create_autocmd("PackChanged", {
    group = vim.api.nvim_create_augroup("dotfiles-pack-hooks", { clear = true }),
    callback = function(ev)
      local data = ev.data
      local hook = install_hooks[data.spec.name]
      if hook and (data.kind == "install" or data.kind == "update") then
        run_hook(data.spec.name, hook, data.path)
      end
    end,
  })
end

-- Load plugin configurations
function M.load_configs(configs, installed_names)
  installed_names = installed_names or dir_set(pack_dir)

  for name, config in pairs(configs) do
    if installed_names[name] and type(config) == "function" then
      local ok, err = pcall(config)
      if not ok then
        vim.notify("Error in " .. name .. " config: " .. err, vim.log.levels.ERROR)
      end
    end
  end
end

-- Sync all plugins: remove undeclared, install missing, update to declared versions
function M.sync()
  local specs, _, install_hooks, failed = collect_specs()

  if not specs then
    vim.notify(
      "Sync aborted: " .. #(failed or {}) .. " plugin spec(s) failed to load.\n" ..
      "Fix the errors and try again.",
      vim.log.levels.ERROR
    )
    return
  end

  register_hooks(install_hooks)

  -- Prune undeclared plugins (also drops their lockfile entries)
  local declared = {}
  for _, spec in ipairs(specs) do declared[spec.name] = true end

  local to_remove = {}
  for name in pairs(dir_set(pack_dir)) do
    if not declared[name] then table.insert(to_remove, name) end
  end

  if #to_remove > 0 then
    print("Removing " .. #to_remove .. " undeclared plugin(s)...")
    for _, name in ipairs(to_remove) do print("  - " .. name) end
    if not pcall(vim.pack.del, to_remove, { force = true }) then
      -- Not tracked by vim.pack (e.g. no lockfile entry): delete directly
      for _, name in ipairs(to_remove) do vim.fn.delete(pack_dir .. "/" .. name, "rf") end
    end
  end

  -- Install missing plugins and register every declared version with vim.pack
  vim.pack.add(specs, { load = false, confirm = false })

  -- Move every plugin to its declared version: newest commit for unpinned plugins,
  -- the given tag/branch/SHA for pinned ones (so changing `tag` needs no reinstall)
  local names = vim.tbl_map(function(s) return s.name end, specs)
  vim.pack.update(names, { force = true })

  print("\nSync complete! Restart NeoVim (:restart) to load changes.")
end

-- Remove all installed plugins (clean slate, no confirmation)
function M.nuke()
  print("Removing all plugins...")
  vim.fn.delete(pack_root, "rf")
  print("Done. Run :PackSync to reinstall.")
end

-- Create user commands
vim.api.nvim_create_user_command("PackSync", M.sync, {})
vim.api.nvim_create_user_command("PackNuke", M.nuke, {})

-- Skip plugin loading when invoked for a Pack command (nvim +PackSync, nvim +PackNuke, etc.)
-- so that pack commands run without plugin startup noise and errors.
for _, arg in ipairs(vim.v.argv) do
  if type(arg) == "string" and arg:match("^%+Pack") then
    return M
  end
end

-- Auto-load configs on startup (without installing missing plugins)
local specs, configs, install_hooks, failed = collect_specs()

if not specs then
  vim.notify(
    "Warning: " .. #(failed or {}) .. " plugin spec(s) failed to load.\n" ..
    "Plugin configs not loaded. Fix errors and restart.",
    vim.log.levels.WARN
  )
  return M
end

register_hooks(install_hooks)

local installed_names = dir_set(pack_dir)

-- Activate installed plugins through vim.pack so it tracks them (and their
-- declared versions) in the lockfile. Missing plugins are left to :PackSync.
local installed_specs = vim.tbl_filter(function(s) return installed_names[s.name] end, specs)
local ok, err = pcall(vim.pack.add, installed_specs, { load = true, confirm = false })
if not ok then
  vim.notify("vim.pack.add failed: " .. tostring(err), vim.log.levels.ERROR)
end

M.load_configs(configs, installed_names)

local missing = {}
for _, spec in ipairs(specs) do
  if not installed_names[spec.name] then table.insert(missing, spec.name) end
end
if #missing > 0 then
  vim.defer_fn(function()
    vim.notify("Missing " .. #missing .. " plugin(s). Run :PackSync to install", vim.log.levels.WARN)
  end, 100)
end

return M
