local _, ns = ...

-- Tells Locale.lua where this addon keeps its texts and its language choice.
ns.LocaleHost = ns
ns.LocaleStore = {
  get = function() return ns.db and ns.db.language end,
  set = function(code) if ns.db then ns.db.language = code end end,
}
