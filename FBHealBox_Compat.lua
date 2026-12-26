-- ==========================================================================
-- Forever (1.60, interface 16001) compatibility layer.
--
-- Heal Box was written for the 1.12 client. Each addon file starts with
-- setfenv(1, FBHealBoxEnv), so the old names below exist for Heal Box only.
-- Nothing here replaces a game global, which would taint Blizzard's UI.
-- ==========================================================================

local G = _G;
local hidden = { UnitXP = true };   -- Forever's UnitXP is experience points, not the 1.12 client mod
local env = {};
setmetatable(env, {
    __index = function(_, k) if (hidden[k]) then return nil; end return G[k]; end,
    __newindex = G,                 -- the addon's own globals stay global
});
G.FBHealBoxEnv = env;
setfenv(1, env);

local function def(name, value) rawset(env, name, value); end
local function secret(v) return G.issecretvalue and G.issecretvalue(v); end

def("FBIsForever", true);
def("BOOKTYPE_SPELL", "spell");

-- [ Lua 5.0 names ] --------------------------------------------------------
local function copy(t) local c = {}; for k, v in G.pairs(t) do c[k] = v; end return c; end
local m, s, tb = copy(G.math), copy(G.string), copy(G.table);
m.mod = G.math.fmod;
s.gfind = G.string.gmatch;
tb.getn = function(t) return #t; end
def("math", m); def("string", s); def("table", tb);
def("getglobal", function(n) return G[n]; end);
def("strupper", G.string.upper);

-- [ Events ] ---------------------------------------------------------------
-- old name -> Forever name ("" = gone, ignore)
local RENAME = {
    PARTY_MEMBERS_CHANGED = "GROUP_ROSTER_UPDATE",
    RAID_ROSTER_UPDATE    = "GROUP_ROSTER_UPDATE",
    UNIT_MANA             = "UNIT_POWER_FREQUENT",
    UNIT_RAGE             = "UNIT_POWER_FREQUENT",
    UNIT_ENERGY           = "UNIT_POWER_FREQUENT",
    UNIT_FOCUS            = "UNIT_POWER_FREQUENT",
    UNIT_MAXMANA          = "UNIT_MAXPOWER",
    UNIT_MAXRAGE          = "UNIT_MAXPOWER",
    UNIT_MAXENERGY        = "UNIT_MAXPOWER",
    UNIT_MAXFOCUS         = "UNIT_MAXPOWER",
    PLAYER_AURAS_CHANGED  = "",   -- UNIT_AURA covers it
    SPELLCAST_START       = "UNIT_SPELLCAST_START",
    SPELLCAST_STOP        = "UNIT_SPELLCAST_SUCCEEDED",
    SPELLCAST_FAILED      = "UNIT_SPELLCAST_FAILED",
    SPELLCAST_INTERRUPTED = "UNIT_SPELLCAST_INTERRUPTED",
    SPELLCAST_DELAYED     = "UNIT_SPELLCAST_DELAYED",
};

local castEnd = 0;
local function playerCastInfo()
    local name, _, _, startMS, endMS = G.UnitCastingInfo("player");
    return name, startMS, endMS;
end

-- Returns the old-style event name and arguments, or nil to drop the event.
local function translate(frame, event, a1, a2, a3, a4)
    local names = frame.fbEvents and frame.fbEvents[event];
    if (not names) then return event, a1, a2, a3, a4; end
    local old = names[1];
    for _, n in G.ipairs(names) do
        if (n == "UNIT_MANA" or n == "UNIT_MAXMANA") then old = n; end
    end
    if (G.string.sub(old, 1, 10) == "SPELLCAST_") then
        if (a1 ~= "player") then return nil; end
        if (old == "SPELLCAST_START") then
            local name, startMS, endMS = playerCastInfo();
            if (not name) or secret(name) or secret(endMS) then return nil; end
            castEnd = endMS;
            return old, name, endMS - startMS;
        end
        if (old == "SPELLCAST_DELAYED") then
            local _, _, endMS = playerCastInfo();
            if (not endMS) or secret(endMS) then return nil; end
            local delay = endMS - castEnd;
            castEnd = endMS;
            return old, delay;
        end
        return old;
    end
    -- both roster events share one name now; every handler treats them alike
    return old, a1, a2, a3, a4;
end

local function registerEvent(frame, event)
    local new = RENAME[event] or event;
    if (new == "") then return; end
    -- registering an unknown event is an error on this client
    if (not G.pcall(frame.fbRegister, frame, new)) then return; end
    if (new ~= event) then
        frame.fbEvents = frame.fbEvents or {};
        frame.fbEvents[new] = frame.fbEvents[new] or {};
        G.table.insert(frame.fbEvents[new], event);
    end
end

-- [ Script handlers ] ------------------------------------------------------
-- 1.12 passes this / event / arg1.. as globals instead of parameters.
local function run(frame, fn, event, a1, a2, a3, a4)
    local oThis, oEvent = G.rawget(env, "this"), G.rawget(env, "event");
    local o1, o2 = G.rawget(env, "arg1"), G.rawget(env, "arg2");
    local o3, o4 = G.rawget(env, "arg3"), G.rawget(env, "arg4");
    def("this", frame); def("event", event);
    def("arg1", a1); def("arg2", a2); def("arg3", a3); def("arg4", a4);
    local ok, err = G.pcall(fn);
    def("this", oThis); def("event", oEvent);
    def("arg1", o1); def("arg2", o2); def("arg3", o3); def("arg4", o4);
    if (not ok) then G.geterrorhandler()(err); end
end

local function wrap(scriptName, fn)
    if (not fn) then return nil; end
    if (scriptName == "OnEvent") then
        return function(frame, event, ...)
            local name, a1, a2, a3, a4 = translate(frame, event, ...);
            if (not name) then return; end
            if (name == "UI_ERROR_MESSAGE") then a1 = a2; end   -- (type, message)
            run(frame, fn, name, a1, a2, a3, a4);
        end
    end
    return function(frame, a1, a2) run(frame, fn, nil, a1, a2); end
end

-- [ Frames ] ---------------------------------------------------------------
local function fixTexture(t)
    local set = t.SetTexture;
    t.SetTexture = function(self, a, b, c, d)
        if (G.type(a) == "number" and b) then return self:SetColorTexture(a, b, c, d); end
        return set(self, a);
    end
    return t;
end

local function setSpell(tip, id) if (id) then tip:SetSpellBookItem(id, G.Enum.SpellBookSpellBank.Player); end end
def("FBTooltipSetSpell", setSpell);

local function adopt(f, frameType)
    local setScript = f.SetScript;
    f.SetScript = function(self, name, fn) return setScript(self, name, wrap(name, fn)); end
    if (f.RegisterEvent) then
        f.fbRegister = f.RegisterEvent;
        f.RegisterEvent = registerEvent;
        local unregister = f.UnregisterEvent;
        f.UnregisterEvent = function(self, event)
            local new = RENAME[event] or event;
            if (new ~= "") then G.pcall(unregister, self, new); end
            if (self.fbEvents) then self.fbEvents[new] = nil; end
        end
    end
    local createTexture = f.CreateTexture;
    if (createTexture) then
        f.CreateTexture = function(self, ...) return fixTexture(createTexture(self, ...)); end
    end
    if (frameType == "GameTooltip") then
        f.SetSpell = setSpell;
        f.SetPlayerBuff = function(self, index) self:SetUnitBuff("player", index + 1); end
    end
    return f;
end

def("CreateFrame", function(frameType, name, parent, template, id)
    if (template == "CooldownFrameTemplate") then
        frameType = "Cooldown";
    elseif (frameType == "Frame" or frameType == "Button") then
        template = template and (template..",BackdropTemplate") or "BackdropTemplate";
    end
    return adopt(G.CreateFrame(frameType, name, parent, template, id), frameType);
end);

-- called by FBHealBox.xml
def("FBHealBox_XMLLoad", function(frame)
    adopt(frame, "Frame");
    frame:SetScript("OnEvent", function() FBHealBox_OnEvent(event, arg1); end);
    run(frame, FBHealBox_OnLoad);
end);

-- [ Group ] ----------------------------------------------------------------
def("GetNumRaidMembers", function() return G.IsInRaid() and G.GetNumGroupMembers() or 0; end);
def("GetNumPartyMembers", function() return G.GetNumSubgroupMembers(); end);

-- [ Power ] ----------------------------------------------------------------
def("UnitMana", function(u) return G.UnitPower(u); end);
def("UnitManaMax", function(u) return G.UnitPowerMax(u); end);

-- [ Auras ] ----------------------------------------------------------------
-- A secret or locked aura reads as "no aura" instead of raising an error.
local function aura(getter, unit, index)
    local ok, a = G.pcall(getter, unit, index);
    if (not ok) or (not a) or secret(a) or secret(a.icon) then return nil; end
    return a;
end
local function buff(u, i) return aura(G.C_UnitAuras.GetBuffDataByIndex, u, i); end

def("UnitBuff", function(u, i) local a = buff(u, i); if (a) then return a.icon; end end);
def("UnitDebuff", function(u, i)
    local a = aura(G.C_UnitAuras.GetDebuffDataByIndex, u, i);
    if (not a) then return nil; end
    local kind = a.dispelName;
    if (secret(kind)) then kind = nil; end
    local count = a.applications;
    if (secret(count)) then count = 0; end
    return a.icon, count, kind;
end);
-- 1.12 player buff ids start at 0, -1 means none
def("GetPlayerBuff", function(i) if (buff("player", i + 1)) then return i; end return -1; end);
def("GetPlayerBuffTexture", function(id) local a = buff("player", id + 1); if (a) then return a.icon; end end);
def("GetPlayerBuffTimeLeft", function(id)
    local a = buff("player", id + 1);
    if (not a) or secret(a.expirationTime) or (a.expirationTime == 0) then return 0; end
    return a.expirationTime - G.GetTime();
end);

-- [ Spell book ] -----------------------------------------------------------
local function bank() return G.Enum.SpellBookSpellBank.Player; end
local function bookSize()
    local n = 0;
    for i = 1, G.C_SpellBook.GetNumSpellBookSkillLines() do
        local line = G.C_SpellBook.GetSpellBookSkillLineInfo(i);
        n = G.math.max(n, line.itemIndexOffset + line.numSpellBookItems);
    end
    return n;
end

def("GetSpellName", function(i)
    if (i > bookSize()) then return nil; end
    local info = G.C_SpellBook.GetSpellBookItemInfo(i, bank());
    -- not yet learned spells and flyouts keep their slot but have no name here
    if (not info) or (info.itemType ~= G.Enum.SpellBookItemType.Spell) then return "", ""; end
    local name, sub = G.C_SpellBook.GetSpellBookItemName(i, bank());
    return name, sub;
end);
def("GetSpellTexture", function(i) return (G.C_SpellBook.GetSpellBookItemTexture(i, bank())); end);
def("GetSpellCooldown", function(i)
    local c = G.C_SpellBook.GetSpellBookItemCooldown(i, bank());
    if (not c) or secret(c.startTime) or secret(c.duration) then return 0, 0, 1; end
    return c.startTime, c.duration, c.isEnabled and 1 or 0;
end);
def("IsSpellInRange", function(a, b, c)
    local r;
    if (G.type(a) == "number") then
        r = G.C_SpellBook.IsSpellBookItemInRange(a, bank(), c);
    else
        r = G.C_Spell.IsSpellInRange(a, b);
    end
    if (r == nil) or secret(r) then return nil; end
    return r and 1 or 0;
end);
def("CooldownFrame_SetTimer", function(frame, start, duration, enable)
    G.CooldownFrame_Set(frame, start, duration, enable);
end);

-- [ Casting ] --------------------------------------------------------------
-- 1.12: second argument 1 = cast on yourself. Forever takes a unit.
def("CastSpellByName", function(spell, target)
    if (target == 1) then target = "player"; end
    G.CastSpellByName(spell, target);
end);

-- [ Drag from the spell book ] --------------------------------------------
def("CursorHasSpell", function() return (G.GetCursorInfo()) == "spell"; end);
G.FBHealBox_PickupHooked = true;   -- the 1.12 global overrides must not run
G.hooksecurefunc(G.C_SpellBook, "PickupSpellBookItem", function(slot, spellBank)
    local book = BOOKTYPE_SPELL;
    if (spellBank ~= bank()) then book = "pet"; end
    G.FBDragSpell = { id = slot, book = book };
end);
G.hooksecurefunc("ClearCursor", function() G.FBDragSpell = nil; end);

-- [ Sound and addon messages ] ---------------------------------------------
def("PlaySound", function(name)
    local id = name;
    if (name == "igMainMenuOptionCheckBoxOn") then id = G.SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON; end
    if (G.type(id) == "number") then G.PlaySound(id); end
end);
G.C_ChatInfo.RegisterAddonMessagePrefix("HealComm");
def("SendAddonMessage", function(prefix, msg, channel)
    G.C_ChatInfo.SendAddonMessage(prefix, msg, channel);
end);
