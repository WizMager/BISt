BIStAddon = BIStAddon or {}
local W = {}
BIStAddon.Widgets = W
local original = {
    window      = { 0.046, 0.095, 0.157, 1 },
    panelHover  = { 0.165, 0.325, 0.448, 1 },
    border      = { 0.49, 0.405, 0.277, 1 },
    rowAlt      = { 0.13, 0.24, 0.32, 0.47 },
    textPrimary = { 0.96, 0.93, 0.86 },
    textSecond  = { 0.76, 0.84, 0.90 },
    textMuted   = { 0.61, 0.73, 0.81 },
    accent      = { 1.00, 0.83, 0.52 },
    input       = { 0.03, 0.07, 0.12, 1 },
    activeText  = { 0.14, 0.11, 0.05, 1 },
}

function W.themeOptions()
    local L = BIStAddon.L
    return {
        {value="original", text=L.Default},
        {value="black", text=L.Black},
        {value="gray", text=L.Gray},
        {value="green", text=L.Green},
        {value="blue", text=L.Blue},
        {value="forever", text="WoW Forever"},
        {value="elvui", text="ElvUI"},
    }
end

local palettes = {
    black = {
        window="101012", header="19191c", control="28282b", panelHover="39393d",
        border="59595f", rowAlt="1b1b1e", input="09090a", accent="eeeeef",
        textPrimary="efeff0", textSecond="d2d2d4", textMuted="aeaeaf", activeText="151516",
    },
    gray = {
        window="363a40", header="41464d", control="50565e", panelHover="5f666e",
        border="838b94", rowAlt="3e434a", input="26292d", accent="dee7ef",
        textPrimary="f7f8fa", textSecond="e0e5e9", textMuted="c8cfd5", activeText="24282d",
    },
    green = {
        window="14251c", header="213c2c", control="2d4b37", panelHover="3a5c43",
        border="627957", rowAlt="1c3023", input="0f1b15", accent="c0dfa0",
        textPrimary="eef4e6", textSecond="cdddc6", textMuted="a5ba9d", activeText="172817",
    },
    blue = {
        window="102443", header="193965", control="204a79", panelHover="316699",
        border="577fa9", rowAlt="193155", input="0a1a33", accent="91d8ff",
        textPrimary="eef6ff", textSecond="d0e4fc", textMuted="a7c2df", activeText="11223b",
    },
    forever = {
        window="211b16", header="3b2b20", control="593529", panelHover="704633",
        border="bc9862", rowAlt="30271f", input="18130f", accent="ffd477",
        textPrimary="fff3d5", textSecond="e7d2ae", textMuted="c3ab8b", activeText="322116",
    },
    elvui = {
        window="1a1b1e", header="212327", control="2b2e33", panelHover="394147",
        border="090a0b", rowAlt="222428", input="141518", accent="72d3df",
        textPrimary="f3f4f4", textSecond="cdd1d6", textMuted="a9b0b8", activeText="17262b",
    },
}

local function rgb(hex)
    return {tonumber(hex:sub(1,2),16)/255, tonumber(hex:sub(3,4),16)/255, tonumber(hex:sub(5,6),16)/255, 1}
end
-- Keep the role tables stable for existing font strings, sliders and pooled rows.
local colors = {}
BIStAddon.Colors = colors
local bindings = {}
local function paint(region, binding)
    local c = binding.color
    region[binding.method](region, c[1], c[2], c[3], binding.alpha or c[4] or 1)
end

function W.color(region, method, color, alpha)
    local binding = bindings[region] or {}
    binding.method, binding.color, binding.alpha = method, color, alpha
    bindings[region] = binding
    paint(region, binding)
end

function W.releaseColor(region)
    bindings[region] = nil
end

function BIStAddon:setTheme(id)
    if not palettes[id] then id = "original" end
    if self.db then self.db.char.theme = id end
    if W.theme == id then return end
    W.theme = id
    local palette = palettes[id]
    for role, value in pairs(palette or original) do
        local c = palette and rgb(value) or value
        local target = colors[role] or {}
        target[1], target[2], target[3], target[4] = c[1], c[2], c[3], c[4]
        colors[role] = target
    end
    for region, binding in pairs(bindings) do paint(region, binding) end
    if W.refreshSurfaces then W.refreshSurfaces() end
end

BIStAddon:setTheme("original")
