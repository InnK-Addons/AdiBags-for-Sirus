local addonName, addon = ...
if not addon.core then return end
local L = addon.L

--<GLOBALS
local _G = _G
local CursorHasItem = _G.CursorHasItem
local DeleteCursorItem = _G.DeleteCursorItem
local format = _G.format
local GetContainerItemGUID = _G.GetContainerItemGUID
local GetContainerItemID = _G.GetContainerItemID
local GetContainerItemInfo = _G.GetContainerItemInfo
local GetContainerItemLink = _G.GetContainerItemLink
local GetContainerNumSlots = _G.GetContainerNumSlots
local GetCursorInfo = _G.GetCursorInfo
local GetItemInfo = _G.GetItemInfo
local IsItemLockedByGUID = _G.IsItemLockedByGUID
local ITEM_QUALITY_POOR = _G.ITEM_QUALITY_POOR
local ITEM_QUALITY_UNCOMMON = _G.ITEM_QUALITY_UNCOMMON
local ipairs = _G.ipairs
local NUM_BAG_SLOTS = _G.NUM_BAG_SLOTS
local PickupContainerItem = _G.PickupContainerItem
local print = _G.print
local UseContainerItem = _G.UseContainerItem
local select = _G.select
local setmetatable = _G.setmetatable
local tonumber = _G.tonumber
local type = _G.type
local wipe = _G.wipe
--GLOBALS>

local JUNK = addon.BI["Junk"]

local mod = addon:RegisterFilter("Junk", 85)
mod.uiName = JUNK
mod.uiDesc = L['Put items of poor quality or labeled as junk in the "Junk" section.']

local DEFAULTS = {
	profile = {
		sources = { ["*"] = true },
		shiftClick = false,
		include = {},
		exclude = {
			[6948] = true,
		},
	},
}

local prefs

local cache = setmetatable({}, {
	__index = function(t, itemId)
		local isJunk = mod:CheckItem(itemId)
		t[itemId] = isJunk
		return isJunk
	end,
})

function mod:OnInitialize()
	self.db = addon.db:RegisterNamespace(self.moduleName, DEFAULTS)
end

function mod:UpgradeProfile()
	prefs = self.db.profile
	wipe(cache)
end

function mod:OnEnable()
	self:UpgradeProfile()
	if self.BindScrap then self:BindScrap() end
	self:Listen("AdiBags_OverrideFilter", "AdiBags_OverrideFilter")

	addon.filterProto.OnEnable(self)
end

function mod:BaseCheckItem(itemId, force)
	local quality = select(3, GetItemInfo(itemId))
	if
		((force or prefs.sources.lowQuality) and quality == ITEM_QUALITY_POOR)
		or (
			(force or prefs.sources.junkCategory)
			and quality
			and quality < ITEM_QUALITY_UNCOMMON
			and addon.IsJunkCategory(itemId)
		)
	then
		return true
	end
	return false
end

function mod:ExtendedCheckItem(itemId, force)
	return false
end

function mod:CheckItem(itemId)
	if not itemId then
		return false
	elseif not GetItemInfo(itemId) then
		return nil -- Should cause to rescan later
	elseif prefs.exclude[itemId] then
		return false
	elseif prefs.include[itemId] then
		return true
	elseif self:BaseCheckItem(itemId) then
		return true
	elseif self:ExtendedCheckItem(itemId) then
		return true
	end
	return false
end

function mod:IsJunk(_, itemId)
	return tonumber(itemId) and cache[tonumber(itemId)] or false
end

function mod:Filter(slotData)
	return cache[slotData.itemId] and JUNK or nil
end

function mod:AdiBags_OverrideFilter(event, section, category, ...)
	local changed = false
	local include, exclude = prefs.include, prefs.exclude
	for i = 1, select("#", ...) do
		local id = select(i, ...)
		local incFlag, exclFlag
		if section == JUNK then
			incFlag = not self:BaseCheckItem(id, true) or nil
		else
			exclFlag = (self:BaseCheckItem(id, true) or self:ExtendedCheckItem(id, true)) and true or nil
		end
		if include[id] ~= incFlag or exclude[id] ~= exclFlag then
			include[id], exclude[id] = incFlag, exclFlag
			changed = true
		end
	end
	if changed then
		self:Update()
	end
end

function mod:Update()
	wipe(cache)
	self:Emit("AdiBags_FiltersChanged")
	local acr = LibStub("AceConfigRegistry-3.0", true)
	if acr then
		acr:NotifyChange(addonName)
	end
end

-- Shift+click on the "Vendor / Delete Grays" button of ElvUI_AddOnSkins

local function MerchantState()
	local frame = _G.MerchantFrame
	if not frame or not frame:IsShown() then return false end
	if frame.selectedTab == 1 then return _G.UnitGUID("npc") end
end

local function ReadIncluded(bag, slot, merchant)
	local id = GetContainerItemID(bag, slot)
	if not id or not prefs.include[id] or prefs.exclude[id] then return end
	local _, count, locked = GetContainerItemInfo(bag, slot)
	if locked or not count or count < 1 then return end
	local guid, link = GetContainerItemGUID(bag, slot), GetContainerItemLink(bag, slot)
	if not link or not guid or guid == "" or guid == 0 or IsItemLockedByGUID(guid) then return end
	local _, _, quality, _, _, _, _, _, _, _, price = GetItemInfo(link)
	if not quality or quality <= ITEM_QUALITY_POOR or merchant and (not price or price < 0) then return end
	return guid, id, link, count, price
end

function mod:GetIncludedSlots()
	local slots, merchant = {}, MerchantState()
	if merchant == nil then return slots end
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, GetContainerNumSlots(bag) do
			local guid, id, link, count, price = ReadIncluded(bag, slot, merchant)
			if guid then
				slots[#slots + 1] = {
					bag = bag, slot = slot, guid = guid, itemId = id, link = link, count = count, price = price
				}
			end
		end
	end
	return slots, merchant
end

function mod:GetShiftClickHint()
	if self:IsEnabled() and prefs.shiftClick then
		return L["Shift+click"], format(L["Vendor / delete junk from the include list (%d)"], #self:GetIncludedSlots())
	end
end

function mod:HandleShiftClick()
	if not (self:IsEnabled() and prefs.shiftClick) or GetCursorInfo() or CursorHasItem() then return false end
	local slots, merchant = self:GetIncludedSlots()
	for _, s in ipairs(slots) do
		if GetCursorInfo() or CursorHasItem() or MerchantState() ~= merchant then break end
		local guid, id, link, count, price = ReadIncluded(s.bag, s.slot, merchant)
		if guid ~= s.guid or id ~= s.itemId or link ~= s.link or count ~= s.count or price ~= s.price then break end
		if merchant and price > 0 then
			UseContainerItem(s.bag, s.slot)
			print(format("|cffa335eeAdiBags|r: " .. L["sold %s x%d"], link, count))
		else
			PickupContainerItem(s.bag, s.slot)
			local kind, cursorId, cursorLink = GetCursorInfo()
			if kind ~= "item" or cursorId ~= id or cursorLink ~= link or GetContainerItemGUID(s.bag, s.slot) ~= guid then break end
			if MerchantState() ~= merchant or select(2, GetContainerItemInfo(s.bag, s.slot)) ~= count then
				_G.ClearCursor()
				break
			end
			DeleteCursorItem()
			if GetCursorInfo() or CursorHasItem() then break end
			print(format("|cffa335eeAdiBags|r: " .. L["deleted %s x%d"], link, count))
		end
	end
	return true
end

-- Options

local sourceList = {
	lowQuality = L["Low quality items"],
	junkCategory = L["Junk category"],
}
function mod:GetOptions()
	local handler = addon:GetOptionHandler(self)

	local Set = handler.Set
	function handler.Set(...)
		Set(...)
		return mod:Update()
	end

	function handler:ListItems(info)
		return prefs[info[#info]]
	end

	function handler:SetItem(info, key, value)
		return self:Set(info, key, value and true or nil)
	end

	local function True()
		return true
	end

	return {
		sources = {
			type = "multiselect",
			name = L["Included categories"],
			values = sourceList,
			order = 10,
		},
		shiftClick = {
			type = "toggle",
			name = L["Shift+click: vendor / delete items from the include list"],
			desc = L["Items from the include list are vendored / deleted automatically."],
			width = "full",
			order = 15,
		},
		include = {
			type = "multiselect",
			dialogControl = "ItemList",
			name = L["Include list"],
			desc = L["Items in this list are always considered as junk. Click an item to remove it from the list."],
			order = 20,
			values = "ListItems",
			get = True,
			set = "SetItem",
		},
		exclude = {
			type = "multiselect",
			dialogControl = "ItemList",
			name = L["Exclude list"],
			desc = L["Items in this list are never considered as junk. Click an item to remove it from the list."],
			order = 30,
			values = "ListItems",
			get = True,
			set = "SetItem",
		},
	},
		handler
end

-- Third-party addon support

local Scrap = _G.Scrap
local BrainDead = LibStub("AceAddon-3.0"):GetAddon("BrainDead", true)

if Scrap and type(Scrap.IsJunk) == "function" then
	-- Scrap support

	function mod:ExtendedCheckItem(itemId, force)
		return (force or prefs.sources.Scrap) and Scrap:IsJunk(itemId)
	end

	function mod:BindScrap()
		if not (Scrap.HasScript and Scrap:HasScript("OnReceiveDrag")) then return end
		self:HookScript(Scrap, "OnReceiveDrag", function()
			if prefs.sources.Scrap then
				wipe(cache)
				self:Emit("AdiBags_FiltersChanged")
			end
		end)
	end

	sourceList.Scrap = "Scrap"
elseif BrainDead then
	-- BrainDead support

	local SellJunk = BrainDead:GetModule("SellJunk", true)
	if not SellJunk then return end

	function mod:ExtendedCheckItem(itemId, force)
		return (force or prefs.sources.BrainDead) and SellJunk.db.profile.items[itemId]
	end

	sourceList.BrainDead = "BrainDead"
end
