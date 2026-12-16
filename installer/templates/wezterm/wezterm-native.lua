local wezterm = require 'wezterm'
local config_file = assert(wezterm.config_file, 'Load the folder config with --config-file')
local root = config_file:gsub('\\', '/'):match('^(.*)/config/wezterm/[^/]+$')
assert(root and root ~= '', 'WezTerm config must be inside the folder/config/wezterm directory')

local config = dofile(root .. '/config/wezterm/wezterm.lua')
local environment = config.set_environment_variables or {}
environment.MSYSTEM = nil
environment.CHERE_INVOKING = nil
environment.MSYS2_PATH_TYPE = nil
environment.PD_PLAYGROUND_MSYS2_ROOT = nil
environment.PD_MSYS2_READY = nil
environment.PD_MSYS2_PACKAGES_READY = nil
environment.PD_MSYS2_PRESERVE_INSTALLED = nil
environment.PD_MSYS2_READ_ONLY = nil
environment.PD_PROFILE = nil
environment.PD_YAZI_HELPERS = nil
environment.PD_RUSTIFIEDGIT_DEV = nil
environment.BASH_ENV = nil
environment.PD_PLAYGROUND_ROOT = root
environment.PATH = root .. '/bin;' .. (os.getenv('PATH') or '')

local external_bash = os.getenv('DEVTOOLS_BASH_EXE')
if external_bash and external_bash ~= '' then
  config.default_prog = { external_bash, '-i' }
  environment.DEVTOOLS_BASH_EXE = external_bash
else
  config.default_prog = { os.getenv('COMSPEC') or 'cmd.exe' }
  environment.DEVTOOLS_BASH_EXE = nil
end
config.set_environment_variables = environment
return config
