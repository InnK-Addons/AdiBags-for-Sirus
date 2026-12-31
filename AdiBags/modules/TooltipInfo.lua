local addonName, addon = ...
if not addon.core then return end
local L = addon.L

--<GLOBALS
local _G = _G
local C_EncounterJournal = _G.C_EncounterJournal
local format = _G.format
local GameTooltip = _G.GameTooltip
local IsAltKeyDown = _G.IsAltKeyDown
local IsControlKeyDown = _G.IsControlKeyDown
local IsModifierKeyDown = _G.IsModifierKeyDown
local IsShiftKeyDown = _G.IsShiftKeyDown
local pairs = _G.pairs
local setmetatable = _G.setmetatable
local strtrim = _G.strtrim
local tconcat = _G.table.concat
local tinsert = _G.tinsert
local tsort = _G.table.sort
local wipe = _G.wipe
--GLOBALS>

local mod = addon:NewModule("TooltipInfo")
mod.uiName = L["Tooltip information"]
mod.uiDesc = L["Show item sources in tooltips and additional details in bags."]

function mod:OnInitialize()
	local legacy = addonName .. "_" .. self.moduleName
	local namespaces = addon.db.sv.namespaces
	local old = namespaces and namespaces[legacy]
	if old then
		local current = namespaces[self.moduleName]
		if current then
			current.profiles = current.profiles or {}
			for name, profile in pairs(old.profiles or {}) do
				if current.profiles[name] == nil then current.profiles[name] = profile end
			end
		else
			namespaces[self.moduleName] = old
		end
		namespaces[legacy] = nil
	end

	self.db = addon.db:RegisterNamespace(
		self.moduleName,
		{ profile = {
			item = "ctrl",
			container = "ctrl",
			filter = "ctrl",
			source = "always",
			appearance = "always",
		} }
	)
end

function mod:GetOptions()
	local modMeta = {
		__index = {
			type = "select",
			width = "double",
			values = {
				never = L["Never"],
				shift = L["When shift is held down"],
				ctrl = L["When ctrl is held down"],
				alt = L["When alt is held down"],
				any = L["When any modifier key is held down"],
				always = L["Always"],
			},
		},
	}
	return {
		item = setmetatable({
			name = L["Show item information..."],
			order = 10,
		}, modMeta),
		container = setmetatable({
			name = L["Show container information..."],
			order = 20,
		}, modMeta),
		filter = setmetatable({
			name = L["Show filtering information..."],
			order = 30,
		}, modMeta),
		source = setmetatable({
			name = L["Show source information..."],
			order = 40,
		}, modMeta),
		appearance = setmetatable({
			name = L["Show appearance information..."],
			order = 50,
		}, modMeta),
	},
		addon:GetOptionHandler(self)
end

local modifierTests = {
	never = function() end,
	always = function()
		return true
	end,
	any = IsModifierKeyDown,
	shift = IsShiftKeyDown,
	ctrl = IsControlKeyDown,
	alt = IsAltKeyDown,
}

local function TestModifier(name)
	local test = modifierTests[mod.db.profile[name]]
	return test and test()
end

function addon.TestTooltipModifier(name)
	return mod:IsEnabled() and not not TestModifier(name)
end

local t = {}
local GetBagSlotFromId = addon.GetBagSlotFromId
local GetItemSourceDrops = C_EncounterJournal and C_EncounterJournal.GetItemSourceDrops

local BOSS_COLOR = "|cff00ff9a%s|r"

local DIFFICULTY_SHORT = {
	["10 игроков"] = "10",
	["25 игроков"] = "25",
	["10 игроков (героич.)"] = "10 ХМ",
	["25 игроков (героич.)"] = "25 ХМ",
	["Обычный"] = "об.",
	["Героический"] = "ХМ",
	["Эпохальный"] = "эп.",
}

local difficultyParts = {}

local function AddSource(tt, link)
	local itemId = addon.GetItemIdFromLink(link)
	if GetItemSourceDrops and itemId and TestModifier("source") then
		local instance, encounter, difficulties = GetItemSourceDrops(itemId)
		if instance and encounter then
			local line = format(BOSS_COLOR, strtrim(encounter)) .. " - " .. strtrim(instance)
			if difficulties and #difficulties > 0 then
				wipe(difficultyParts)
				for i = 1, #difficulties do
					local d = difficulties[i]
					difficultyParts[i] = DIFFICULTY_SHORT[d] or d
				end
				line = line .. " " .. tconcat(difficultyParts, ", ")
			end
			tt:AddLine(" ")
			tt:AddLine(L["Source:"], 1, 1, 1)
			tt:AddLine(line)
		end
	end
end

local function AddBagInfo(tt)
	local button = tt:GetOwner()
	if not (button and button.GetStack and button.container and button.container.content) then
		return
	end
	local bag, slot = button.bag, button.slot
	local bagContent = button.container.content[bag]
	local slotData = bagContent and bagContent[slot]
	if not slotData then
		return
	end

	local stack = button:GetStack()
	button = stack or button

	if slotData.link and TestModifier("item") then
		tt:AddLine(" ")
		tt:AddLine(L["Item information"], 1, 1, 1)
		tt:AddDoubleLine(L["Maximum stack size"], slotData.maxStack)
		tt:AddDoubleLine(L["AH category"], slotData.class)
		tt:AddDoubleLine(L["AH subcategory"], slotData.subclass)
	end

	if TestModifier("container") then
		tt:AddLine(" ")
		tt:AddLine(L["Container information"], 1, 1, 1)
		local vBag, vSlot = bag, slot
		if stack then
			wipe(t)
			for slotId in pairs(stack.slots) do
				tinsert(t, format("(%d,%d)", GetBagSlotFromId(slotId)))
			end
			if #t > 1 then
				tsort(t)
				tt:AddDoubleLine(L["Virtual stack slots"], tconcat(t, ", "))
				vBag, vSlot = nil, nil
			end
		end
		if vBag and vSlot then
			tt:AddDoubleLine(L["Bag number"], vBag)
			tt:AddDoubleLine(L["Slot number"], vSlot)
		end
	end

	if TestModifier("filter") then
		tt:AddLine(" ")
		tt:AddLine(L["Filtering information"], 1, 1, 1)
		tt:AddDoubleLine(L["Filter"], button.filterName or "-")
		local section = button:GetSection()
		tt:AddDoubleLine(L["Section"], section and section.name or "-")
		tt:AddDoubleLine(L["Category"], section and section.category or "-")
	end
end

local function OnItem(tt, link)
	if not mod:IsEnabled() then
		return
	end
	local lines = tt:NumLines()
	if tt == GameTooltip then
		AddBagInfo(tt)
	end
	AddSource(tt, link)
	if tt:NumLines() > lines then
		tt:Show()
	end
end

function mod:OnEnable()
	self:Listen("AdiBags_TooltipItem", function(_, tt, link) OnItem(tt, link) end)
	local shown = {}
	local function Clear(tt)
		shown[tt] = nil
	end
	local function OnSetItem(tt)
		local _, link = tt:GetItem()
		if link and shown[tt] ~= link then
			shown[tt] = link
			OnItem(tt, link)
		end
	end
	for _, name in ipairs({
		"ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "ShoppingTooltip3",
		"ItemRefShoppingTooltip1", "ItemRefShoppingTooltip2", "ItemRefShoppingTooltip3",
	}) do
		local tt = _G[name]
		if tt then
			self:HookScript(tt, "OnTooltipCleared", Clear)
			self:HookScript(tt, "OnTooltipSetItem", OnSetItem)
		end
	end
end
