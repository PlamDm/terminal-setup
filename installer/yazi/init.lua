-- BEGIN terminal-setup managed git plugin
require("git"):setup {
  order = 1500,
}
-- END terminal-setup managed git plugin

-- BEGIN terminal-setup managed whatchanged plugin
require("whatchanged"):setup()
-- END terminal-setup managed whatchanged plugin
