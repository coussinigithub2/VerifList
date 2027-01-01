-- ============================================================
-- VerifList.lua  (FlyWithLua NG / X-Plane 12)
-- Checklist dans une fenetre deplacable (ImGui), 6 lignes par page,
-- avec affichage discret des feux ToLiSS adapte au type d'avion
-- et memoire de page/section par liste.
-- il y a un lock pour éviter de faire des Home ou end.
--
-- Script  : G:\X-Plane 12\Resources\plugins\FlyWithLua\Scripts\VerifList.lua
-- Listes  : G:\X-Plane 12\Resources\plugins\FlyWithLua\Scripts\Listes\*.txt
-- Etat    : G:\X-Plane 12\Resources\plugins\FlyWithLua\Scripts\VerifList_State.txt
--
-- TOUCHES
--   Page Down / Page Up = page suivante / precedente
--   End  / Home         = liste suivante / precedente (si non verrouille)
--   Insert              = afficher / cacher la fenetre
-- La derniere liste (ou la premiere par defaut) s'affiche au demarrage.
-- ============================================================

VL = VL or {}

-- ---------------- CONFIGURATION ----------------------------
VL.LINES_PER_PAGE    = 6      -- nombre de lignes par page
VL.SKIP_REFERENCE    = false  -- true = ignorer les sections %% (entrees manuelles MCDU)
VL.WIN_W             = 560    -- largeur initiale de la fenetre
VL.WIN_H             = 195    -- hauteur initiale de la fenetre (ajustee pour la barre feux)
VL.CHAR_W            = 7.5    -- largeur approx. d'un caractere (colonne de droite)

-- true  = les touches ne reagissent que si la souris est sur la fenetre
VL.ONLY_WHEN_HOVERED = false

-- Touches (codes virtuels Windows)
VL.KEY_NEXT      = 34   -- Page Down : page suivante
VL.KEY_PREV      = 33   -- Page Up   : page precedente
VL.KEY_NEXT_LIST = 35   -- End       : liste suivante
VL.KEY_PREV_LIST = 36   -- Home      : liste precedente
VL.KEY_HIDE      = 45   -- Insert    : afficher / cacher
-- -----------------------------------------------------------

VL.LIST_DIR   = SCRIPT_DIRECTORY .. "Listes" .. DIRECTORY_SEPARATOR
VL.STATE_FILE = SCRIPT_DIRECTORY .. "VerifList_State.txt"
VL.visible    = true
VL.hovered    = false
VL.data       = nil
VL.cur        = 1      -- index de la liste affichee
VL.sec        = 1
VL.page       = 1
VL.files      = {}
VL.wnd        = nil
VL.memory     = {}     -- [filename] = { sec = n, page = n }
VL.lock_list  = false  -- true = ignore Home/End pour changer de liste

-- ---------------- DATAREFS FEUX TOLISS ---------------------
VL.has_toliss_lights = (XPLMFindDataRef("AirbusFBW/OHPLightSwitches") ~= nil)

-- Detecte si l'avion utilise un interrupteur LAND unique (On/Off, ex. A330-900 / A340-600)
-- plutot que deux leviers LandL / LandR (ex. A319 / A320 / A321).
local function detect_single_land_switch()
    local icao = tostring(PLANE_ICAO or ""):upper()
    local acf  = tostring(AIRCRAFT_FILENAME or ""):upper()
    if icao:find("A33") or icao:find("A34") or acf:find("A330") or acf:find("A340") then
        return true
    end
    return false
end

VL.single_land_switch = detect_single_land_switch()

if VL.has_toliss_lights then
    -- Indices (0-based) de AirbusFBW/OHPLightSwitches :
    --   3 : Nose light          (0 = Off, 1 = Taxi, 2 = T.O.)
    --   4 : Landing light gauche(ou interrupteur unique Land sur A330/A340)
    --   5 : Landing light droit (sur appareils avec LandL / LandR)
    --   7 : Strobe light        (0 = Off, 1 = Auto, 2 = On)
    dataref("VL_TLS_NOSE",   "AirbusFBW/OHPLightSwitches", "readonly", 3)
    dataref("VL_TLS_LAND_L", "AirbusFBW/OHPLightSwitches", "readonly", 4)
    dataref("VL_TLS_LAND_R", "AirbusFBW/OHPLightSwitches", "readonly", 5)
    dataref("VL_TLS_STROBE", "AirbusFBW/OHPLightSwitches", "readonly", 7)
end

-- ---------------- LECTURE / PARSING ------------------------
local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function split_item(line)
    local l, r = line:match("^(.-)=(.*)$")
    if l then return trim(l), trim(r) end
    return trim(line), ""
end

function VL.parse(path)
    local f = io.open(path, "r")
    if not f then return nil end

    local data = { title = "", sections = {} }
    local cur, first = nil, true

    for raw in f:lines() do
        local line = trim(raw)
        if line ~= "" then
            if first then
                data.title = line
                first = false
            elseif line:sub(1, 2) == "--" or line:sub(1, 2) == "%%" then
                local isRef = (line:sub(1, 2) == "%%")
                if isRef and VL.SKIP_REFERENCE then
                    cur = nil
                else
                    cur = { name = trim(line:sub(3)), rows = {} }
                    table.insert(data.sections, cur)
                end
            elseif cur then
                local p = line:sub(1, 2)
                local row
                if p == "**" then
                    row = { kind = "note", left = "> " .. trim(line:sub(3)), right = "" }
                elseif p == "&&" then
                    row = { kind = "head", left = trim(line:sub(3)), right = "" }
                elseif p == "??" then
                    row = { kind = "head2", left = trim(line:sub(3)), right = "" }
                elseif p == "##" then
                    local l, r = split_item(line:sub(3))
                    row = { kind = "tab", left = "* " .. l, right = r }
                elseif p == "@@" then
                    local l, r = split_item(line:sub(3))
                    row = { kind = "light", left = l, right = r }
                elseif p == "$$" then
                    local l, r = split_item(line:sub(3))
                    row = { kind = "group", left = l, right = r }
                else
                    local l, r = split_item(line)
                    row = { kind = "item", left = l, right = r }
                end
                table.insert(cur.rows, row)
            end
        end
    end
    f:close()

    local clean = {}
    for _, s in ipairs(data.sections) do
        if #s.rows > 0 then table.insert(clean, s) end
    end
    data.sections = clean
    return data
end

-- ---------------- MEMOIRE / PERSISTANCE --------------------
function VL.save_state()
    if not VL.data or not VL.files[VL.cur] then return end
    local name = VL.files[VL.cur]
    VL.memory[name] = { sec = VL.sec, page = VL.page }

    local f = io.open(VL.STATE_FILE, "w")
    if not f then return end

    f:write("cur=" .. tostring(name) .. "\n")
    f:write("lock=" .. (VL.lock_list and "1" or "0") .. "\n")
    for k, pos in pairs(VL.memory) do
        f:write(string.format("entry=%s|%d|%d\n", k, pos.sec or 1, pos.page or 1))
    end
    f:close()
end

function VL.load_state()
    local f = io.open(VL.STATE_FILE, "r")
    if not f then return nil end

    local saved_cur = nil
    for line in f:lines() do
        local k, s, p = line:match("^entry=([^|]+)|(%d+)|(%d+)$")
        if k then
            VL.memory[k] = { sec = tonumber(s) or 1, page = tonumber(p) or 1 }
        else
            local lock_val = line:match("^lock=([01])$")
            if lock_val then
                VL.lock_list = (lock_val == "1")
            else
                local c = line:match("^cur=(.+)$")
                if c then saved_cur = trim(c) end
            end
        end
    end
    f:close()
    return saved_cur
end

-- ---------------- NAVIGATION -------------------------------
function VL.pages_in(sec)
    return math.max(1, math.ceil(#sec.rows / VL.LINES_PER_PAGE))
end

function VL.load(i)
    local name = VL.files[i]
    if not name then return end

    if VL.data and VL.files[VL.cur] then
        VL.memory[VL.files[VL.cur]] = { sec = VL.sec, page = VL.page }
    end

    local d = VL.parse(VL.LIST_DIR .. name)
    if not d or #d.sections == 0 then
        logMsg("VerifList: impossible de lire " .. name)
        return
    end

    local mem = VL.memory[name]
    local sec = (mem and mem.sec) or 1
    sec = math.max(1, math.min(sec, #d.sections))

    local max_p = VL.pages_in(d.sections[sec])
    local page = (mem and mem.page) or 1
    page = math.max(1, math.min(page, max_p))

    VL.data, VL.cur, VL.sec, VL.page = d, i, sec, page
    VL.save_state()
end

function VL.reset_current_list()
    if not VL.data or not VL.files[VL.cur] then return end
    VL.sec = 1
    VL.page = 1
    VL.memory[VL.files[VL.cur]] = { sec = 1, page = 1 }
    VL.save_state()
end

function VL.next_list()
    if #VL.files == 0 then return end
    VL.load(VL.cur % #VL.files + 1)
end

function VL.prev_list()
    if #VL.files == 0 then return end
    VL.load((VL.cur - 2) % #VL.files + 1)
end

function VL.next_page()
    if not VL.data then return end
    local sec = VL.data.sections[VL.sec]
    if VL.page < VL.pages_in(sec) then
        VL.page = VL.page + 1
        VL.save_state()
    elseif VL.sec < #VL.data.sections then
        VL.sec = VL.sec + 1
        VL.page = 1
        VL.save_state()
    end
end

function VL.prev_page()
    if not VL.data then return end
    if VL.page > 1 then
        VL.page = VL.page - 1
        VL.save_state()
    elseif VL.sec > 1 then
        VL.sec = VL.sec - 1
        VL.page = VL.pages_in(VL.data.sections[VL.sec])
        VL.save_state()
    end
end

-- ---------------- FENETRE ----------------------------------
function VL.show(state)
    VL.visible = state
    VL.hovered = false
    if VL.wnd then float_wnd_set_visible(VL.wnd, state and 1 or 0) end
end

function VL.toggle() VL.show(not VL.visible) end

function VL_on_close()
    VL.save_state()
    VL.visible = false
    VL.hovered = false
end

-- Couleurs ImGui au format ABGR
local COL = {
    item      = 0xFFFFFFFF,
    tab       = 0xFFFFFFFF,
    note      = 0xFFCCCCCC,
    head      = 0xFFE6E633,
    head2     = 0xFFFFFFFF,
    light     = 0xFF80E6FF,
    group     = 0xFF8080FF,
    title     = 0xFF66FF4D,
    info      = 0xFFAAAAAA,
    lt_dim    = 0xFF999999,
    lt_mid    = 0xFF80E6FF,
    lt_active = 0xFF66FF4D,
}

local function colored(color, text)
    imgui.PushStyleColor(imgui.constant.Col.Text, color)
    imgui.TextUnformatted(text)
    imgui.PopStyleColor()
end

local function light_color(val, active_val)
    if val == active_val then return COL.lt_active end
    if val == 0 then return COL.lt_dim end
    return COL.lt_mid
end

local function draw_light_item(label, color, is_first)
    if not is_first then
        imgui.SameLine(0, 6)
    end
    colored(COL.info, label .. ": ")
    imgui.SameLine(0, 0)
    colored(color, "@")
end

local function draw_toliss_lights_bar()
    if not VL.has_toliss_lights then return end

    local s = tonumber(VL_TLS_STROBE) or 0
    local l = tonumber(VL_TLS_LAND_L) or 0
    local r = tonumber(VL_TLS_LAND_R) or 0
    local n = tonumber(VL_TLS_NOSE)   or 0

    draw_light_item("Strobe", light_color(s, 2), true)

    if VL.single_land_switch then
        local l_col = (l > 0) and COL.lt_active or COL.lt_dim
        draw_light_item("Land", l_col, false)
    else
        draw_light_item("LandL", light_color(l, 2), false)
        draw_light_item("LandR", light_color(r, 2), false)
    end

    draw_light_item("Nose", light_color(n, 2), false)

    imgui.Separator()
end

function VL_build(wnd, x, y)
    if imgui.IsWindowHovered then
        VL.hovered = imgui.IsWindowHovered() and true or false
    end

    draw_toliss_lights_bar()

    if not VL.data then
        imgui.TextUnformatted("Aucune liste chargee. Dossier :")
        imgui.TextUnformatted(VL.LIST_DIR)
        return
    end

    local sec  = VL.data.sections[VL.sec]
    local from = (VL.page - 1) * VL.LINES_PER_PAGE + 1
    local to   = math.min(from + VL.LINES_PER_PAGE - 1, #sec.rows)

    colored(COL.title, sec.name)
    imgui.Separator()

    local maxLeft = 0
    for _, r in ipairs(sec.rows) do
        if r.right ~= "" and #r.left > maxLeft then maxLeft = #r.left end
    end
    local colX = maxLeft * VL.CHAR_W + 20

    for i = from, to do
        local r = sec.rows[i]
        local c = COL[r.kind] or COL.item
        colored(c, r.left)
        if r.right ~= "" then
            imgui.SameLine(colX)
            colored(c, "= " .. r.right)
        end
    end

    imgui.Separator()
    if imgui.Button("<   Page Up") then VL.prev_page() end
    imgui.SameLine()
    if imgui.Button("Page Down >") then VL.next_page() end
    imgui.SameLine()
    if imgui.Button(VL.lock_list and "Lock: ON" or "Lock: OFF") then
        VL.lock_list = not VL.lock_list
        VL.save_state()
    end
    imgui.SameLine()
    if imgui.Button("Reset") then VL.reset_current_list() end
    imgui.SameLine()
    colored(COL.info, string.format("  %s | liste %d/%d | section %d/%d | page %d/%d",
        VL.data.title, VL.cur, #VL.files, VL.sec, #VL.data.sections,
        VL.page, VL.pages_in(sec)))
end

function VL.create_window()
    VL.wnd = float_wnd_create(VL.WIN_W, VL.WIN_H, 1, true)
    float_wnd_set_title(VL.wnd, "Checklist")
    float_wnd_set_imgui_builder(VL.wnd, "VL_build")
    float_wnd_set_onclose(VL.wnd, "VL_on_close")
end

-- ---------------- CLAVIER / COMMANDES ----------------------
function VL.keys()
    if KEY_ACTION ~= "pressed" then return end

    if VKEY == VL.KEY_HIDE then
        VL.toggle(); RESUME_KEY = true
        return
    end

    if not VL.visible then return end
    if VL.ONLY_WHEN_HOVERED and not VL.hovered then return end

    if VKEY == VL.KEY_NEXT then
        VL.next_page(); RESUME_KEY = true
    elseif VKEY == VL.KEY_PREV then
        VL.prev_page(); RESUME_KEY = true
    elseif VKEY == VL.KEY_NEXT_LIST then
        if not VL.lock_list then VL.next_list() end
        RESUME_KEY = true
    elseif VKEY == VL.KEY_PREV_LIST then
        if not VL.lock_list then VL.prev_list() end
        RESUME_KEY = true
    end
end
do_on_keystroke("VL.keys()")

create_command("FlyWithLua/VerifList/next", "Checklist : page suivante",
    "VL.next_page()", "", "")
create_command("FlyWithLua/VerifList/prev", "Checklist : page precedente",
    "VL.prev_page()", "", "")
create_command("FlyWithLua/VerifList/next_list", "Checklist : liste suivante",
    "VL.next_list()", "", "")
create_command("FlyWithLua/VerifList/prev_list", "Checklist : liste precedente",
    "VL.prev_list()", "", "")
create_command("FlyWithLua/VerifList/toggle", "Checklist : afficher/cacher",
    "VL.toggle()", "", "")

do_on_exit("VL.save_state()")

-- ---------------- INITIALISATION ---------------------------
local function init()
    local list = directory_to_table(VL.LIST_DIR)
    VL.files = {}
    if list then
        for _, name in ipairs(list) do
            if name:lower():match("%.txt$") then table.insert(VL.files, name) end
        end
    end
    table.sort(VL.files)

    if #VL.files == 0 then
        logMsg("VerifList: aucun fichier .txt trouve dans " .. VL.LIST_DIR)
    else
        local saved_cur = VL.load_state()
        local start_idx = 1
        if saved_cur then
            for idx, name in ipairs(VL.files) do
                if name == saved_cur then
                    start_idx = idx
                    break
                end
            end
        end
        VL.load(start_idx)
    end

    if not VL.wnd then VL.create_window() end
end
init()
