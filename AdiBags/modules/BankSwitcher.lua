local addonName, addon = ...
if not addon.core then return end
local L = addon.L

--<GLOBALS
local _G = _G
local GetContainerItemGUID = _G.GetContainerItemGUID
local GetContainerItemID = _G.GetContainerItemID
local GetContainerItemInfo = _G.GetContainerItemInfo
local GetContainerNumSlots = _G.GetContainerNumSlots
local GetCursorInfo = _G.GetCursorInfo
local GetTime = _G.GetTime
local IsInventoryItemLocked = _G.IsInventoryItemLocked
local IsItemLockedByGUID = _G.IsItemLockedByGUID
local REAGENTBANK_CONTAINER = _G.REAGENTBANK_CONTAINER
local ReagentBankButtonIDToInvSlotID = _G.ReagentBankButtonIDToInvSlotID
local select = _G.select
local tremove = _G.tremove
local UseContainerItem = _G.UseContainerItem
local wipe = _G.wipe
--GLOBALS>

local mod = addon:NewModule("BankSwitcher")
mod.uiName = L["Bank Switcher"]
mod.uiDesc = L["Move items from and to back by right-clicking on section headers."]

local PUMP_INTERVAL = 0.15
local MAX_ATTEMPTS = 3
local MAX_WAITS = 40

local queue = {}
local pumping

local function StopPump()
	mod:Cancel("pump")
	mod:Off("UI_ERROR_MESSAGE")
	pumping = nil
	wipe(queue)
end

local function IsPending(bag, slot)
	if select(3, GetContainerItemInfo(bag, slot)) then
		return true
	end
	local guid = GetContainerItemGUID and GetContainerItemGUID(bag, slot)
	return (guid and IsItemLockedByGUID and IsItemLockedByGUID(guid)) and true or false
end

local function OnWithdrawError(_, message)
	if message == _G.ERR_INV_FULL or message == _G.ERR_WRONG_BAG_TYPE then
		StopPump()
	end
end

local function PumpWithdrawal(entry)
	local now = GetTime()
	entry.deadline = entry.deadline or now + PUMP_INTERVAL * MAX_WAITS
	local bag, slot = entry.bag, entry.slot
	if now >= entry.deadline or addon.globalLock or GetCursorInfo() or slot > GetContainerNumSlots(bag) then
		return StopPump()
	end

	local id = GetContainerItemID(bag, slot)
	if entry.sent and not id then
		return true
	end
	if id ~= entry.id or (entry.guid and GetContainerItemGUID(bag, slot) ~= entry.guid) then
		return StopPump()
	end
	local _, count = GetContainerItemInfo(bag, slot)
	if not count or count > entry.count or (not entry.sent and count ~= entry.count) then
		return StopPump()
	end
	if entry.sent then
		entry.count = count
		return
	end

	local inventorySlot = ReagentBankButtonIDToInvSlotID(slot)
	if IsInventoryItemLocked(inventorySlot) then return end
	UseContainerItem(bag, slot)
	entry.sent = IsInventoryItemLocked(inventorySlot)
end

local function Pump()
	if addon:GetInteractingWindow() ~= "BANKFRAME" then
		return StopPump()
	end
	local entry = queue[1]
	while entry do
		if entry.bag == REAGENTBANK_CONTAINER then
			if not PumpWithdrawal(entry) then return end
		elseif GetContainerItemID(entry.bag, entry.slot) == entry.id
			and GetContainerItemGUID(entry.bag, entry.slot) == entry.guid then
			break
		end
		tremove(queue, 1)
		entry = queue[1]
	end
	if not entry then
		return StopPump()
	end
	if IsPending(entry.bag, entry.slot) then
		entry.waits = entry.waits + 1
		if entry.waits >= MAX_WAITS then
			tremove(queue, 1)
		end
		return
	end
	entry.waits = 0
	if entry.attempts < MAX_ATTEMPTS and addon.CanStoreInReagentBank(entry.bag, entry.slot) then
		entry.attempts = entry.attempts + 1
		UseContainerItem(entry.bag, entry.slot, nil, true)
	else
		tremove(queue, 1)
		UseContainerItem(entry.bag, entry.slot)
	end
end

function mod:OnEnable()
	self:Listen("AdiBags_InteractingWindowChanged", "AdiBags_InteractingWindowChanged")
	self:Listen("AdiBags_BagClosed", function(_, name)
		if name == "Bank" then StopPump() end
	end)
	self:AdiBags_InteractingWindowChanged("OnEnable", addon:GetInteractingWindow())
end

function mod:OnDisable()
	StopPump()
	addon.UnregisterAllSectionHeaderScripts(self)
end

function mod:OnEnterSectionHeader(_, header, cursor)
	if not cursor and not header.section.container.previewSlots then
		header.hint = L["Right-click to move these items."]
	end
end

function mod:OnClickSectionHeader(_, header, button, cursor)
	if cursor or addon.globalLock or button ~= "RightButton" or header.section.container.previewSlots then
		return
	end
	if addon:GetInteractingWindow() ~= "BANKFRAME" or (queue[1] and queue[1].bag == REAGENTBANK_CONTAINER) then
		return
	end
	if pumping then
		for _, bag in header.section:IterateContainerSlots() do
			if bag == REAGENTBANK_CONTAINER then return end
		end
	end
	for _, bag, slot, displayedID in header.section:IterateContainerSlots() do
		local id = GetContainerItemID(bag, slot)
		if id and id == displayedID then
			if bag == REAGENTBANK_CONTAINER then
				local _, count = GetContainerItemInfo(bag, slot)
				if count and count > 0 then
					local guid = GetContainerItemGUID and GetContainerItemGUID(bag, slot)
					queue[#queue + 1] = { bag = bag, slot = slot, id = id, count = count, guid = guid }
				end
			else
				local canStore, pending = addon.CanStoreInReagentBank(bag, slot)
				if canStore then
					local guid = GetContainerItemGUID(bag, slot)
					queue[#queue + 1] = { bag = bag, slot = slot, id = id, guid = guid, attempts = 0, waits = 0 }
				elseif not pending then
					UseContainerItem(bag, slot)
				end
			end
		end
	end
	if queue[1] and not pumping then
		pumping = true
		if queue[1].bag == REAGENTBANK_CONTAINER then
			self:On("UI_ERROR_MESSAGE", OnWithdrawError)
		end
		self:Ticker("pump", PUMP_INTERVAL, Pump)
		Pump()
	end
end

function mod:AdiBags_InteractingWindowChanged(_, new, old)
	if new == "BANKFRAME" then
		addon.RegisterSectionHeaderScript(self, "OnEnter", "OnEnterSectionHeader")
		addon.RegisterSectionHeaderScript(self, "OnClick", "OnClickSectionHeader")
	elseif old == "BANKFRAME" then
		StopPump()
		addon.UnregisterAllSectionHeaderScripts(self)
	end
end
