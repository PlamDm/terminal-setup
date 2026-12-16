local wezterm = require 'wezterm'
local config = {}
local config_file = assert(wezterm.config_file, 'Load the folder config with --config-file')
local root = config_file:gsub('\\', '/'):match('^(.*)/config/wezterm/[^/]+$')
assert(root and root ~= '', 'WezTerm config must be inside the folder/config/wezterm directory')
local msys2_root
local path_file = io.open(root .. '/config/path/msys2-root.txt', 'r')
if path_file then
  msys2_root = path_file:read('*a'):match('^%s*(.-)%s*$')
  path_file:close()
end
msys2_root = (msys2_root and msys2_root ~= '' and msys2_root or 'install/msys2'):gsub('\\', '/')
if not msys2_root:match('^/') and not msys2_root:match('^%a:/') then
  msys2_root = root .. '/' .. msys2_root
end
config.default_cwd = root
config.term = 'xterm-256color'
config.enable_kitty_graphics = false
config.font_dirs = { root .. '/install/fonts' }
config.font = wezterm.font('Lucida Console')
config.font_size = 10.0
config.keys = {
  {
    key = '+',
    mods = 'CTRL|ALT|SHIFT',
    action = wezterm.action.SpawnTab('CurrentPaneDomain'),
  },
  {
    key = 'LeftArrow',
    mods = 'CTRL|ALT',
    action = wezterm.action.ActivateTabRelative(-1),
  },
  {
    key = 'RightArrow',
    mods = 'CTRL|ALT',
    action = wezterm.action.ActivateTabRelative(1),
  },
}
if wezterm.target_triple:find('windows') then
  local no_private_msys2 = os.getenv('PD_NO_PRIVATE_MSYS2') == '1'
  local external_bash = os.getenv('DEVTOOLS_BASH_EXE')
  local bash
  if external_bash and external_bash ~= '' then
    bash = external_bash:gsub('\\', '/')
  elseif not no_private_msys2 then
    bash = (msys2_root .. '/usr/bin/bash.exe'):gsub('\\', '/')
  end
  local bash_file = bash and io.open(bash, 'rb')
  if bash_file then
    bash_file:close()
    if no_private_msys2 and external_bash and external_bash ~= '' then
      config.default_prog = { bash, '-i' }
    else
      config.default_prog = { bash, '--rcfile', root .. '/config/bash/bashrc', '-i' }
    end
    config.set_environment_variables = {
      PD_PLAYGROUND_ROOT = root,
      PATH = root .. '/bin;' .. (os.getenv('PATH') or ''),
    }
    if not no_private_msys2 then
      config.set_environment_variables.MSYSTEM = 'UCRT64'
      config.set_environment_variables.CHERE_INVOKING = '1'
      config.set_environment_variables.MSYS2_PATH_TYPE = 'inherit'
      config.set_environment_variables.PD_PLAYGROUND_MSYS2_ROOT = msys2_root
      config.set_environment_variables.DEVTOOLS_BASH_EXE = bash
      config.set_environment_variables.PATH = root .. '/bin;' .. msys2_root .. '/ucrt64/bin;' ..
        msys2_root .. '/usr/bin;' .. (os.getenv('PATH') or '')
    end
  else
    config.default_prog = { os.getenv('COMSPEC') or 'cmd.exe' }
    config.set_environment_variables = {
      PD_PLAYGROUND_ROOT = root,
      PATH = root .. '/bin;' .. (os.getenv('PATH') or ''),
    }
  end
else
  local bash = io.open(root .. '/bin/bash/bash', 'r')
  if bash then
    bash:close()
    config.default_prog = { root .. '/bin/bash/bash', '-i' }
  end
  config.set_environment_variables = {
    PD_PLAYGROUND_ROOT = root,
    PATH = root .. '/bin:' .. (os.getenv('PATH') or '/usr/bin:/bin'),
  }
end
return config
