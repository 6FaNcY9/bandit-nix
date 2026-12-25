-- Test of modules/user/desktop/hyprland/kacheln.lua with an invented Hyprland (hl). Run: lua kacheln.test.lua FILE
local rt = os.getenv("XDG_RUNTIME_DIR")
local log, fenster, vorn, flaeche = {}, {}, nil, { id = 1 }
local function merke(s) log[#log + 1] = s end
local function hat(s)
  for _, z in ipairs(log) do if z == s then return true end end
  return false
end
local function gruppe()
  local g = { mitglieder = {} }
  function g:add(f) f.group = g; g.mitglieder[#g.mitglieder + 1] = f end
  function g:remove(f) f.group = nil end
  return g
end
function flaeche:get_windows() return fenster end
local function dsp(name) return function(a) return { name = name, a = a } end end
hl = {
  layout = { register = function(name, p) merke("register " .. name); hl.raster = p.recalculate end },
  workspace_rule = function(r)
    merke("regel " .. r.workspace .. " " .. tostring(r.layout) .. " " .. (r.layout_opts and r.layout_opts.orientation or "-"))
    return { set_enabled = function(_, an) merke("regel an " .. tostring(an)) end }
  end,
  window_rule = function() return { set_enabled = function() end } end,
  config = function(c)
    if c.group then merke("gestapelt " .. tostring(c.group.groupbar.stacked)) end
    if c.general then merke("layout " .. c.general.layout) end
  end,
  get_active_workspace = function() return flaeche end,
  get_active_window = function() return vorn end,
  dsp = { focus = dsp("focus"), layout = dsp("layout"), group = { toggle = dsp("toggle") }, window = { move = dsp("move") } },
  dispatch = function(d)
    if d.name == "focus" then
      for _, f in ipairs(fenster) do if "address:" .. f.address == d.a.window then vorn = f end end
    elseif d.name == "toggle" then gruppe():add(vorn)
    else merke(d.name .. " " .. tostring(d.a)) end
  end,
}
local n = 0
local function pruefe(was, gut)
  n = n + 1
  if not gut then
    print("FEHLT " .. was .. "\n  " .. table.concat(log, "\n  "))
    os.exit(1)
  end
end
local function datei()
  local f = assert(io.open(rt .. "/kacheln.json"))
  local t = f:read("a")
  f:close()
  return t
end

for _, a in ipairs({ "a", "b", "c" }) do fenster[#fenster + 1] = { address = a, floating = false } end
fenster[4] = { address = "d", floating = true }
vorn = fenster[2]
dofile(arg[1])
kacheln.wieder()
pruefe("ohne Datei: Standard", datei() == '{"standard":"auto","flaechen":{},"davor":{}}\n')

kacheln.setze("mitte")
pruefe("mitte ist master in der Mitte", hat("regel 1 master center"))
pruefe("die Wahl steht in der Datei", datei() == '{"standard":"auto","flaechen":{"1":"mitte"},"davor":{}}\n')
kacheln.breiter(0.05)
pruefe("breiter bei master", hat("layout mfact +0.05"))

kacheln.setze("reiter")
local g = fenster[2].group
pruefe("Reiter: alle Kacheln in einer Gruppe", g and fenster[1].group == g and fenster[3].group == g)
pruefe("das schwebende Fenster nicht", fenster[4].group == nil)
pruefe("der Fokus bleibt", vorn == fenster[2])
kacheln.weiter(1)
pruefe("danach kommt der Stapel, gestapelt", kacheln.jetzt() == "stapel" and hat("gestapelt true") and fenster[1].group == g)
kacheln.weiter(1)
pruefe("im Kreis zu automatisch, die Gruppe ist weg", kacheln.jetzt() == "auto" and fenster[1].group == nil and fenster[2].group == nil)
kacheln.weiter(-1)
pruefe("zurück", kacheln.jetzt() == "stapel")

kacheln.setze("raster")
kacheln.nach_vorn()
pruefe("nach vorn ohne Hauptfenster: erst eins", kacheln.jetzt() == "haupt" and hat("layout swapwithmaster"))
pruefe("unbekannter Name ist ein Fehler", not pcall(kacheln.setze, "quatsch"))

kacheln.standard("oben")
pruefe("Standard gilt für andere Flächen", hat("layout master") and datei():find('"standard":"oben"', 1, true))
flaeche.id = 7
pruefe("Fläche 7 hat keine Wahl", kacheln.jetzt() == "oben")
flaeche.id = -98
kacheln.setze("raster")
pruefe("auf der Ablage tut es nichts", not datei():find("98", 1, true))
flaeche.id = 1

kacheln.allein(false)
pruefe("allein aus, ohne dass es an war: nichts", not hat("regel an false"))
kacheln.allein(true)
kacheln.allein(false)
pruefe("allein an und aus", hat("regel an true") and hat("regel an false"))

log = {}
kacheln.setze("mitte")
kacheln.cockpit("1", true)
kacheln.cockpit("1", true)
pruefe("Cockpit: Hauptfenster, auch in der Datei für die Leiste", kacheln.jetzt() == "haupt" and datei():find('"1":"haupt"', 1, true))
dofile(arg[1]) -- a config reload in between
kacheln.wieder()
kacheln.cockpit("1", false)
pruefe("Cockpit aus: die Anordnung von vorher", kacheln.jetzt() == "mitte" and log[#log] == "regel 1 master center")
kacheln.cockpit("1", false)
pruefe("noch einmal aus: die Wahl bleibt", kacheln.jetzt() == "mitte")
vorn, log = nil, {}
kacheln.setze("auto")
kacheln.nach_vorn()
kacheln.breiter(0.05)
kacheln.hauptzahl(1)
pruefe("ohne Fenster keine Befehle an die Anordnung", kacheln.jetzt() == "auto" and not table.concat(log, "\n"):find("layout ", 1, true))
vorn = fenster[2]

-- a config reload: everything is forgotten, the file is there; a hand-made name in it is left out
log = {}
local f = assert(io.open(rt .. "/kacheln.json", "w"))
f:write('{"standard":"auto","flaechen":{"1":"spalten","2":"quatsch"}}\n')
f:close()
dofile(arg[1])
kacheln.wieder()
pruefe("nach dem Neuladen wieder da", kacheln.jetzt() == "spalten" and hat("regel 1 scrolling -"))
pruefe("Unbekanntes aus der Datei bleibt weg", not datei():find("quatsch", 1, true))

-- the grid: every box inside, the last row fills the width
for anzahl = 1, 10 do
  local flaechen, targets = 0, {}
  for i = 1, anzahl do targets[i] = { place = function(_, b) flaechen = flaechen + b.w * b.h; targets[i].b = b end } end
  hl.raster({ area = { x = 0, y = 0, w = 1200, h = 600 }, targets = targets })
  pruefe("Raster mit " .. anzahl .. " füllt alles", math.abs(flaechen - 1200 * 600) < 1)
  pruefe("Raster mit " .. anzahl .. ": bis zum Rand", math.abs(targets[anzahl].b.x + targets[anzahl].b.w - 1200) < 1)
end
hl.raster({ area = { x = 0, y = 0, w = 1, h = 1 }, targets = {} })
print("kacheln: " .. n .. " ok")
