-- kacheln: the arrangements of a workspace, as in dwm and i3. Loaded by hyprland.lua (scripts.nix) and by the desktop
-- probe; the keys (bindings.nix), the menu and the presets call the global `kacheln`, from outside with
-- `hyprctl eval 'kacheln.setze("haupt")'`.
-- The choice per workspace is kept in $XDG_RUNTIME_DIR/kacheln.json: a config reload drops the workspace rules and all
-- of this state, kacheln.wieder() brings it back; the bar reads the sign from the same file.
kacheln = {}

local rt = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
local datei = rt .. "/kacheln.json"

-- zeichen: what the bar shows, as in dwm. gruppe: all windows of the workspace in one group (i3 tabbed and stacking).
kacheln.liste = {
  { name = "auto", titel = "Automatisch", zeichen = "[\\]", layout = "dwindle" },
  { name = "haupt", titel = "Hauptfenster links", zeichen = "[]=", layout = "master", lage = "left" },
  { name = "mitte", titel = "Hauptfenster Mitte", zeichen = "|M|", layout = "master", lage = "center" },
  { name = "oben", titel = "Hauptfenster oben", zeichen = "TTT", layout = "master", lage = "top" },
  { name = "raster", titel = "Raster", zeichen = "###", layout = "lua:raster" },
  { name = "spalten", titel = "Spalten zum Schieben", zeichen = "|||", layout = "scrolling" },
  { name = "einzeln", titel = "Eins groß", zeichen = "[M]", layout = "monocle" },
  { name = "reiter", titel = "Reiter", zeichen = "[T]", layout = "dwindle", gruppe = true },
  { name = "stapel", titel = "Stapel", zeichen = "[S]", layout = "dwindle", gruppe = true, gestapelt = true },
}
local nach_name = {}
for i, o in ipairs(kacheln.liste) do
  o.nr = i
  nach_name[o.name] = o
end

local wahl = {} -- workspace id (string) -> name
local davor = {} -- workspace -> arrangement before the cockpit
local standard = "auto"

-- rows x columns for n windows: as square as possible, the last row fills the width
local function raster(ctx)
  local n = #ctx.targets
  if n == 0 then return end
  local spalten = math.ceil(math.sqrt(n))
  local zeilen = math.ceil(n / spalten)
  local a = ctx.area
  for i, t in ipairs(ctx.targets) do
    local z = (i - 1) // spalten
    local s = (i - 1) % spalten
    local hier = z == zeilen - 1 and n - z * spalten or spalten
    t:place({ x = a.x + a.w * s / hier, y = a.y + a.h * z / zeilen, w = a.w / hier, h = a.h / zeilen })
  end
end
hl.layout.register("raster", { recalculate = raster })

local function paare(t, vor)
  local teile = {}
  for id, name in pairs(t) do teile[#teile + 1] = string.format('"%s%s":"%s"', vor, id, name) end
  table.sort(teile)
  return table.concat(teile, ",")
end

local function speichern()
  local f = io.open(datei, "w")
  if not f then return end
  f:write('{"standard":"', standard, '","flaechen":{', paare(wahl, ""), '},"davor":{', paare(davor, "v"), "}}\n")
  f:close()
end

local function lesen()
  local f = io.open(datei)
  if not f then return end
  local text = f:read("a") or ""
  f:close()
  for id, name in text:gmatch('"(%d+)":"(%a+)"') do
    if nach_name[name] then wahl[id] = name end
  end
  for id, name in text:gmatch('"v(%d+)":"(%a+)"') do
    if nach_name[name] then davor[id] = name end
  end
end

local function regel(id, o)
  hl.workspace_rule({ workspace = id, layout = o.layout, layout_opts = o.lage and { orientation = o.lage } or nil })
end

-- the workspace on the screen in front; nil on the scratchpad or without a screen
local function flaeche()
  local w = hl.get_active_workspace()
  if w and w.id and w.id > 0 then return w end
end

local function gekachelt(w)
  local fenster = {}
  for _, f in ipairs(w:get_windows()) do
    if not f.floating then fenster[#fenster + 1] = f end
  end
  return fenster
end

local function hin(f) hl.dispatch(hl.dsp.focus({ window = "address:" .. f.address })) end

-- one group of all tiled windows; the window in front stays in front
local function sammeln(w)
  local vorn = hl.get_active_window()
  local fenster = gekachelt(w)
  if #fenster == 0 then return end
  local kern
  for _, f in ipairs(fenster) do
    if vorn and f.address == vorn.address then kern = f end
  end
  kern = kern or fenster[1]
  hin(kern)
  if not kern.group then hl.dispatch(hl.dsp.group.toggle()) end
  local gruppe = kern.group
  if not gruppe then return end
  for _, f in ipairs(fenster) do
    if f.address ~= kern.address and not (f.group and f.group == gruppe) then
      if f.group then f.group:remove(f) end
      gruppe:add(f)
    end
  end
  hin(kern)
end

-- the way back: every window of the groups on this workspace is a tile of its own again
local function trennen(w)
  local vorn = hl.get_active_window()
  for _, f in ipairs(gekachelt(w)) do
    if f.group then f.group:remove(f) end
  end
  if vorn then hin(vorn) end
end

function kacheln.jetzt()
  local w = flaeche()
  return w and (wahl[tostring(w.id)] or standard) or standard
end

function kacheln.setze(name)
  local o, w = nach_name[name], flaeche()
  if not o then error("kacheln: unbekannt: " .. tostring(name)) end
  if not w then return end
  local id = tostring(w.id)
  local war = nach_name[wahl[id] or standard]
  if war.gruppe and not o.gruppe then trennen(w) end
  regel(id, o)
  if o.gruppe then
    hl.config({ group = { groupbar = { stacked = o.gestapelt or false } } }) -- one setting for all groups
    sammeln(w)
  end
  wahl[id] = name
  davor[id] = nil
  os.remove(rt .. "/hypr-cockpit/" .. id) -- hypr-cockpit would bring its own layout back at the next reload
  speichern()
end

function kacheln.weiter(schritt)
  local n = #kacheln.liste
  kacheln.setze(kacheln.liste[(nach_name[kacheln.jetzt()].nr - 1 + schritt) % n + 1].name)
end

-- hypr-cockpit and hypr-pong: a main window for a while, then the arrangement from before
function kacheln.cockpit(id, an)
  if an then
    davor[id] = davor[id] or wahl[id] or standard
    wahl[id] = "haupt"
  elseif davor[id] then
    wahl[id], davor[id] = davor[id], nil
  end
  regel(id, nach_name[wahl[id] or standard])
  speichern()
end

-- what a workspace without a choice of its own starts with
function kacheln.standard(name)
  local o = nach_name[name]
  if not o or o.gruppe then return end
  standard = name
  hl.config({ general = { layout = o.layout } })
  if o.lage then hl.config({ master = { orientation = o.lage } }) end
  speichern()
end

-- dwm's zoom: the window in front becomes the main one; without a main window the arrangement gets one
function kacheln.nach_vorn()
  if not hl.get_active_window() then return end
  if not nach_name[kacheln.jetzt()].lage then kacheln.setze("haupt") end
  hl.dispatch(hl.dsp.layout("swapwithmaster"))
end

function kacheln.breiter(anteil)
  if not hl.get_active_window() then return end
  local befehl = ({ dwindle = "splitratio %+.2f", master = "mfact %+.2f", scrolling = "colresize %+.2f" })[nach_name[kacheln.jetzt()].layout]
  if befehl then hl.dispatch(hl.dsp.layout(string.format(befehl, anteil))) end
end

function kacheln.hauptzahl(schritt)
  if hl.get_active_window() and nach_name[kacheln.jetzt()].lage then hl.dispatch(hl.dsp.layout(schritt > 0 and "addmaster" or "removemaster")) end
end

-- the window in front of the scratchpad comes back to the workspace
function kacheln.aus_ablage()
  local w = flaeche()
  local ablage = hl.get_workspace("special:scratchpad")
  local f = ablage and ablage.last_window
  if w and f then hl.dispatch(hl.dsp.window.move({ workspace = tostring(w.id), window = "address:" .. f.address })) end
end

-- a window alone on its workspace: no gaps and no border (i3's smart gaps). The rules are kept for the way back.
local allein
function kacheln.allein(an)
  if not allein then
    if not an then return end
    allein = {}
    for _, sorte in ipairs({ "w[tv1]", "f[1]" }) do
      allein[#allein + 1] = hl.workspace_rule({ workspace = sorte, gaps_out = 0, gaps_in = 0 })
      allein[#allein + 1] = hl.window_rule({
        name = "allein-" .. #allein, match = { float = false, workspace = sorte }, border_size = 0, rounding = 0,
      })
    end
  end
  for _, r in ipairs(allein) do r:set_enabled(an) end
end

function kacheln.wieder()
  lesen()
  for id, name in pairs(wahl) do
    regel(id, nach_name[name])
    if nach_name[name].gestapelt then hl.config({ group = { groupbar = { stacked = true } } }) end
  end
  speichern()
end
