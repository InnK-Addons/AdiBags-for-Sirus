local addonName, addon = ...
if not addon.core then return end
local L = addon.L

--<GLOBALS
local _G = _G
local band = _G.bit.band
local floor = _G.floor
local GameTooltip = _G.GameTooltip
local GetContainerNumFreeSlots = _G.GetContainerNumFreeSlots
local geterrorhandler = _G.geterrorhandler
local GetItemFamily = _G.GetItemFamily
local GetItemInfo = _G.GetItemInfo
local GetItemInfoInstant = _G.GetItemInfoInstant
local ITEM_QUALITY_POOR = _G.ITEM_QUALITY_POOR
local ITEM_QUALITY_UNCOMMON = _G.ITEM_QUALITY_UNCOMMON
local pcall = _G.pcall
local select = _G.select
local setmetatable = _G.setmetatable
local strjoin = _G.strjoin
local strmatch = _G.strmatch
local tonumber = _G.tonumber
local tostring = _G.tostring
local type = _G.type
--GLOBALS>

do
	local GetAtlasInfo = (_G.C_Texture and _G.C_Texture.GetAtlasInfo) or _G.GetAtlasInfo
	local cache = {}

	function addon.HasAtlas(name)
		if not GetAtlasInfo or not name then
			return false
		end
		local known = cache[name]
		if known == nil then
			local ok, info = pcall(GetAtlasInfo, name)
			known = (ok and info) and true or false
			cache[name] = known
		end
		return known
	end
end

--------------------------------------------------------------------------------
-- (bag,slot) <=> slotId conversion
--------------------------------------------------------------------------------

function addon.GetSlotId(bag, slot)
	if bag and slot then
		return bag * 100 + slot
	end
end

function addon.GetBagSlotFromId(slotId)
	if slotId then
		return floor(slotId / 100), slotId % 100
	end
end

--------------------------------------------------------------------------------
-- Safe call
--------------------------------------------------------------------------------

local function safecall_return(success, ...)
	if success then
		return ...
	else
		geterrorhandler()((...))
	end
end

function addon.safecall(funcOrSelf, argOrMethod, ...)
	local func, arg
	if type(funcOrSelf) == "table" and type(argOrMethod) == "string" then
		func, arg = funcOrSelf[argOrMethod], funcOrSelf
	else
		func, arg = funcOrSelf, argOrMethod
	end
	if type(func) == "function" then
		return safecall_return(pcall(func, arg, ...))
	end
end

--------------------------------------------------------------------------------
-- Attaching tooltip to widgets
--------------------------------------------------------------------------------

local function WidgetTooltip_OnEnter(self)
	GameTooltip:SetOwner(self, self.tooltipAnchor, self.tootlipAnchorXOffset, self.tootlipAnchorYOffset)
	self:UpdateTooltip()
end

local function WidgetTooltip_OnLeave(self)
	if GameTooltip:GetOwner() == self then
		GameTooltip:Hide()
	end
end

local function WidgetTooltip_Update(self)
	GameTooltip:ClearLines()
	addon.safecall(self, "tooltipCallback", GameTooltip)
	GameTooltip:Show()
end

function addon.SetupTooltip(widget, content, anchor, xOffset, yOffset)
	if type(content) == "string" then
		widget.tooltipCallback = function(self, tooltip)
			tooltip:AddLine(content)
		end
	elseif type(content) == "table" then
		widget.tooltipCallback = function(self, tooltip)
			tooltip:AddLine(tostring(content[1]), 1, 1, 1)
			for i = 2, #content do
				tooltip:AddLine(tostring(content[i]))
			end
		end
	elseif type(content) == "function" then
		widget.tooltipCallback = content
	else
		return
	end
	widget.tooltipAnchor = anchor or "ANCHOR_TOPLEFT"
	widget.tootlipAnchorXOffset = xOffset or 0
	widget.tootlipAnchorYOffset = yOffset or 0
	widget.UpdateTooltip = WidgetTooltip_Update
	widget:HookScript("OnEnter", WidgetTooltip_OnEnter)
	widget:HookScript("OnLeave", WidgetTooltip_OnLeave)
end

--------------------------------------------------------------------------------
-- Item link checking
--------------------------------------------------------------------------------

function addon.GetItemIdFromLink(link)
	if type(link) == "string" then
		local id = strmatch(link, "item:(%d+)") or strmatch(link, "keystone:(%d+)")
		return tonumber(id)
	end
end

function addon.IsValidItemLink(link)
	local id = addon.GetItemIdFromLink(link)
	return id and id > 0
end

function addon.ReadItemInfo(slotData)
	local link, id = slotData.link, slotData.itemId
	local name, _, quality, level, req, class, subclass, maxStack, equipSlot, texture, price
	local classID, subclassID
	if link then
		name, _, quality, level, req, class, subclass, maxStack, equipSlot, texture, price =
			GetItemInfo(link:find("keystone:", 1, true) and id or link)
		local _, _, _, _, icon, itemClass, itemSubclass = GetItemInfoInstant(id or link)
		classID, subclassID = itemClass, itemSubclass
		texture = texture or icon or [[Interface\Icons\INV_Misc_QuestionMark]]
	end
	slotData.name, slotData.quality, slotData.iLevel, slotData.reqLevel = name, quality, level, req
	slotData.class, slotData.subclass, slotData.equipSlot = class, subclass, equipSlot
	slotData.texture, slotData.vendorPrice = texture, price
	slotData.classID, slotData.subclassID = classID, subclassID
	slotData.maxStack = maxStack or (link and 1 or 0)
	return name
end

--------------------------------------------------------------------------------
-- Get distinct item IDs from item links
--------------------------------------------------------------------------------

local function __GetDistinctItemID(link)
	if not link or not link:find("item:", 1, true) then
		return nil, true
	end
	local id, enchant, gem1, gem2, gem3, gem4, suffix, _, _, reforge, upgrade = C_Item.GetItemLinkData(link)
	if not id or id == 0 then return nil, true end
	local equipSlot = select(9, GetItemInfo(id))
	if equipSlot == nil then
		return id, false
	end
	if equipSlot ~= "" and equipSlot ~= "INVTYPE_BAG" then
		id = strjoin(":", "item", id, enchant, gem1, gem2, gem3, gem4, suffix, 0, 0, reforge, upgrade)
	end
	return id, true
end

local distinctIDs = setmetatable({}, {
	__index = function(t, link)
		local result, isFinal = __GetDistinctItemID(link)
		result = result or link
		if isFinal then
			t[link] = result
		end
		return result
	end,
})

function addon.GetDistinctItemID(link)
	return link and distinctIDs[link]
end

--------------------------------------------------------------------------------
-- Basic junk test
--------------------------------------------------------------------------------

local CLASS_MISCELLANEOUS, SUBCLASS_JUNK = 15, 0

function addon.IsJunkCategory(item)
	if not item then
		return false
	end
	local classID, subclassID = select(6, GetItemInfoInstant(item))
	return classID == CLASS_MISCELLANEOUS and subclassID == SUBCLASS_JUNK
end

function addon:IsJunk(itemId)
	local junk = self:GetModule("Junk", true)
	if junk and junk.active then return junk:IsJunk(self, itemId) end
	local quality = select(3, GetItemInfo(itemId))
	return quality == ITEM_QUALITY_POOR
		or (quality and quality < ITEM_QUALITY_UNCOMMON and addon.IsJunkCategory(itemId))
end

--------------------------------------------------------------------------------
-- Item and container family
--------------------------------------------------------------------------------

local GetItemFamily, GetItemInfo, GetContainerNumFreeSlots = GetItemFamily, GetItemInfo, GetContainerNumFreeSlots

function addon.GetItemFamily(item)
	return select(9, GetItemInfo(item)) == "INVTYPE_BAG" and 0 or GetItemFamily(item)
end

function addon.CanPutItemInContainer(item, container)
	local freeSlots, containerFamily = GetContainerNumFreeSlots(container)
	local itemFamily = addon.GetItemFamily(item)
	return freeSlots > 0 and (containerFamily == 0 or band(itemFamily, containerFamily) ~= 0),
		freeSlots,
		itemFamily,
		containerFamily
end

function addon:CreateWorkQueue(scan, done, owner)
	owner = owner or addon.core
	local pending = {}
	local function Process(job)
		local changed
		while true do
			local key, value = next(pending)
			if not key then return changed end
			pending[key] = nil
			changed = scan(key, value) or changed
			job:Step(64)
		end
	end
	local options = done and { done = function(changed) if changed then done() end end }
	local function Enqueue(key, value)
		if owner.active then
			pending[key] = value
			owner:Job(pending, Process, options)
		end
	end
	local function Cancel()
		owner:CancelJob(pending)
		wipe(pending)
	end
	return Enqueue, Cancel
end

function addon:BindTooltips()
	local shown
	self.core:HookScript(GameTooltip, "OnTooltipCleared", function() shown = nil end)
	self.core:HookScript(GameTooltip, "OnTooltipSetItem", function(tt)
		local _, link = tt:GetItem()
		if link and shown ~= link then
			shown = link
			self.core:Emit("AdiBags_TooltipItem", tt, link)
		end
	end)
end
