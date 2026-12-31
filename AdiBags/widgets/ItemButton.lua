local addonName, addon = ...
if not addon.core then return end

--<GLOBALS
local _G = _G
local BankButtonIDToInvSlotID = _G.BankButtonIDToInvSlotID
local BANK_CONTAINER = _G.BANK_CONTAINER
local C_Item = _G.C_Item
local CreateFrame = _G.CreateFrame
local ContainerFrame_UpdateCooldown = _G.ContainerFrame_UpdateCooldown
local format = _G.format
local GetContainerItemGUID = _G.GetContainerItemGUID
local GetContainerItemID = _G.GetContainerItemID
local GetContainerItemInfo = _G.GetContainerItemInfo
local GetContainerItemLink = _G.GetContainerItemLink
local GetContainerItemQuestInfo = _G.GetContainerItemQuestInfo
local GetContainerNumFreeSlots = _G.GetContainerNumFreeSlots
local GetContainerNumSlots = _G.GetContainerNumSlots
local GetItemExpirationTimeLeft = _G.GetItemExpirationTimeLeft
local GetItemInfo = _G.GetItemInfo
local GetItemQualityColor = _G.GetItemQualityColor
local InboxFrame = _G.InboxFrame
local IsInventoryItemLocked = _G.IsInventoryItemLocked
local ITEM_QUALITY_POOR = _G.ITEM_QUALITY_POOR
local NumberFontNormalSmall = _G.NumberFontNormalSmall
local OpenMailFrame = _G.OpenMailFrame
local ITEM_QUALITY_UNCOMMON = _G.ITEM_QUALITY_UNCOMMON
local KEYRING_CONTAINER = _G.KEYRING_CONTAINER
local next = _G.next
local pairs = _G.pairs
local REAGENTBANK_CONTAINER = _G.REAGENTBANK_CONTAINER
local select = _G.select
local SetItemButtonDesaturated = _G.SetItemButtonDesaturated
local StackSplitFrame = _G.StackSplitFrame
local TEXTURE_ITEM_QUEST_BANG = _G.TEXTURE_ITEM_QUEST_BANG
local TEXTURE_ITEM_QUEST_BORDER = _G.TEXTURE_ITEM_QUEST_BORDER
local tostring = _G.tostring
local wipe = _G.wipe
--GLOBALS>

local GetSlotId = addon.GetSlotId
local GetBagSlotFromId = addon.GetBagSlotFromId

local BANK_BAG_IDS = addon.BAG_IDS.BANK
local REAGENTBANK_BAG_IDS = addon.BAG_IDS.REAGENTBANK

local ITEM_SIZE = addon.ITEM_SIZE

local Masque = LibStub("Masque", true)

local setBadgeData = {}
local badgeRetries = {}
local badgeAttempts = {}
local pendingSetItems = {}
local setBadgeTooltip
local badgeRetryScheduled

local bagFamilyCache = {}

local function GetBagFamily(bag)
	if bag == KEYRING_CONTAINER then
		return 256
	end
	if bag == REAGENTBANK_CONTAINER then
		return 0
	end
	local family = bagFamilyCache[bag]
	if family == nil then
		family = select(2, GetContainerNumFreeSlots(bag))
		bagFamilyCache[bag] = family
	end
	return family
end

local function RetrySetBadge(itemID)
	if badgeRetries[itemID] then
		return
	end

	local attempt = (badgeAttempts[itemID] or 0) + 1
	badgeAttempts[itemID] = attempt
	if attempt >= 3 then
		badgeAttempts[itemID] = nil
		setBadgeData[itemID] = false
		return
	end
	badgeRetries[itemID] = true
	if badgeRetryScheduled then
		return
	end

	badgeRetryScheduled = true
	addon.core:Timer("replacement", attempt == 1 and 0.5 or 2, function()
		badgeRetryScheduled = nil
		local needsUpdate
		for retryItemID in pairs(badgeRetries) do
			badgeRetries[retryItemID] = nil
			setBadgeData[retryItemID] = nil
			needsUpdate = true
		end
		if needsUpdate then
			addon:Emit("AdiBags_UpdateSetBadges")
		end
	end)
end

local function ScanSetBadge(item, itemID)
	if not setBadgeTooltip then
		local name = addonName .. "ItemSetBadgeTooltip"
		setBadgeTooltip = CreateFrame("GameTooltip", name, _G.UIParent, "GameTooltipTemplate")
	end

	setBadgeTooltip:SetOwner(_G.UIParent, "ANCHOR_NONE")
	setBadgeTooltip:ClearLines()
	setBadgeTooltip:SetHyperlink(item)
	local numLines = setBadgeTooltip:NumLines() or 0
	if numLines == 0 then
		setBadgeTooltip:Hide()
		setBadgeTooltip:ClearLines()
		RetrySetBadge(itemID)
		return
	end

	local name = setBadgeTooltip:GetName()
	local replacementText, badge
	for index = 1, numLines do
		local line = _G[name .. "TextLeft" .. index]
		local text = line and line:GetText()
		if text then
			if text:find("%(%d+/%d+%)") then
				badge = text:match("Рейдовый комплект Тир%s*(%d+)")
				if not badge and (text:find("гладиатора", 1, true) or text:find("Гладиатор", 1, true)
					or text:find("Gladiator", 1, true)) then
					badge = true
				end
			elseif replacementText or text:find("Замена комплектного предмета", 1, true) then
				replacementText = replacementText and (replacementText .. " " .. text) or text
				badge = replacementText:match("тира%s*(%d+)%s+с%s+сетбонусами")
			end
			if badge then break end
		end
	end
	setBadgeTooltip:Hide()
	setBadgeTooltip:ClearLines()

	if not badge and replacementText then
		RetrySetBadge(itemID)
	else
		setBadgeData[itemID] = badge or false
		badgeRetries[itemID], badgeAttempts[itemID] = nil, nil
	end
	return badge
end

local QueueSetBadge, CancelSetBadges = addon:CreateWorkQueue(function(itemID, item)
	return ScanSetBadge(item, itemID)
end, function()
	addon:Emit("AdiBags_UpdateSetBadges")
end)

local function GetSetBadgeData(item, itemID)
	if type(item) == "string" and item:find("keystone:", 1, true) then return end
	local data = setBadgeData[itemID]
	if data == true then
		return "pvp"
	elseif data then
		return "tier", data
	elseif data == false or badgeRetries[itemID] or pendingSetItems[itemID] then
		return
	end

	local name, link = GetItemInfo(itemID)
	if name and link then
		QueueSetBadge(itemID, type(item) == "string" and item or link)
	else
		pendingSetItems[itemID] = true
		C_Item.GetItemInfo(itemID, true)
	end
end

local visibleButtons = {}
local PrepareButton, CancelPreparation
local function UpdateVisible(method)
	return function(event)
		for button in pairs(visibleButtons) do
			local update = button[method]
			if update then update(button, event) end
		end
	end
end

local blockInboxRightClick

local function UpdateInboxClickState()
	local block = not not (InboxFrame and InboxFrame:IsVisible()
		and (not OpenMailFrame or not OpenMailFrame:IsVisible()))
	if blockInboxRightClick ~= block then
		blockInboxRightClick = block
		addon:Emit("AdiBags_UpdateClickRegistration")
	end
end

local function ItemInfoReady(_, _, itemID, success)
	if pendingSetItems[itemID] then
		pendingSetItems[itemID] = nil
		setBadgeData[itemID] = nil
		badgeAttempts[itemID] = nil
		if success then
			addon:Emit("AdiBags_UpdateSetBadges")
		end
	end
end

local function ResetBagFamilies()
	wipe(bagFamilyCache)
end

function addon:BindItemButtons()
	local core = self.core
	ResetBagFamilies()
	if self.BindMasque then self:BindMasque() end
	core:OnFor(pendingSetItems, "GET_ITEM_INFO_RECEIVED", ItemInfoReady)
	core:On("BAG_UPDATE", ResetBagFamilies)
	core:On("PLAYERBANKBAGSLOTS_CHANGED", ResetBagFamilies)
	local updateBorder = UpdateVisible("UpdateBorder")
	core:On("QUEST_ACCEPTED", updateBorder)
	core:On("UNIT_QUEST_LOG_CHANGED", function(event, unit)
		if unit == "player" then updateBorder(event) end
	end)
	core:On("BAG_UPDATE_COOLDOWN", UpdateVisible("UpdateCooldown"))
	core:On("INVENTORY_SEARCH_UPDATE", UpdateVisible("UpdateSearch"))
	core:Listen("AdiBags_UpdateAllButtons", UpdateVisible("Update"))
	core:Listen("AdiBags_UpdateSetBadges", UpdateVisible("UpdateSetBadge"))
	core:Listen("AdiBags_GlobalLockChanged", UpdateVisible("UpdateLock"))
	core:Listen("AdiBags_UpdateClickRegistration", UpdateVisible("UpdateClickRegistration"))
	if InboxFrame then
		core:HookScript(InboxFrame, "OnShow", UpdateInboxClickState)
		core:HookScript(InboxFrame, "OnHide", UpdateInboxClickState)
	end
	if OpenMailFrame then
		core:HookScript(OpenMailFrame, "OnShow", UpdateInboxClickState)
		core:HookScript(OpenMailFrame, "OnHide", UpdateInboxClickState)
	end
	UpdateInboxClickState()
	core:OnRelease(function()
		blockInboxRightClick, badgeRetryScheduled = nil, nil
		wipe(visibleButtons)
		CancelSetBadges()
		CancelPreparation()
		wipe(badgeRetries)
		wipe(badgeAttempts)
		wipe(pendingSetItems)
	end)
	local slots = 0
	for bag in pairs(self.BAG_IDS.BAGS) do
		slots = slots + (GetContainerNumSlots(bag) or 0)
	end
	self:PrepareItemButtons(slots, 0)
end

--------------------------------------------------------------------------------
-- Button initialization
--------------------------------------------------------------------------------

local buttonClass, buttonProto = addon:NewClass("ItemButton", "Button", "ContainerFrameItemButtonTemplate")

local childrenNames = { "Cooldown", "IconTexture", "IconQuestTexture", "Count", "Stock", "NormalTexture" }

local function CanStoreInReagentBank(bag, slot)
	if not REAGENTBANK_BAG_IDS or REAGENTBANK_BAG_IDS[bag] or BANK_BAG_IDS[bag] then
		return false
	end
	if addon:GetInteractingWindow() ~= "BANKFRAME" then
		return false
	end
	local numSlots = GetContainerNumSlots(REAGENTBANK_CONTAINER) or 0
	if numSlots == 0 then
		return false
	end
	local itemId = GetContainerItemID(bag, slot)
	if not itemId or not (_G.IsReagentItem and _G.IsReagentItem(itemId)) then
		return false
	end
	local guid = GetContainerItemGUID and GetContainerItemGUID(bag, slot)
	if not guid or not _G.IsItemLockedByGUID then
		return false
	end
	local _, count, locked = GetContainerItemInfo(bag, slot)
	if locked or _G.IsItemLockedByGUID(guid) then
		return false, true
	end
	if (GetContainerNumFreeSlots(REAGENTBANK_CONTAINER) or 0) > 0 then
		return true
	end
	local maxStack = select(8, GetItemInfo(itemId))
	if maxStack and maxStack > 1 and count then
		for i = 1, numSlots do
			if GetContainerItemID(REAGENTBANK_CONTAINER, i) == itemId then
				local _, stored = GetContainerItemInfo(REAGENTBANK_CONTAINER, i)
				if stored then
					count = count - (maxStack - stored)
					if count <= 0 then
						return true
					end
				end
			end
		end
	end
	return false
end
addon.CanStoreInReagentBank = CanStoreInReagentBank

local function CanDepositOnClick(self)
	return addon.atBank and not blockInboxRightClick and self:IsEnabled()
		and not _G.IsModifiedClick() and not _G.CursorHasItem() and not _G.SpellIsTargeting()
end

local function ItemButton_OnMouseDown(self, button)
	if button ~= "RightButton" then return end
	local guid
	if CanDepositOnClick(self) then
		local canStore, pending = CanStoreInReagentBank(self.bag, self.slot)
		if canStore then
			guid = GetContainerItemGUID(self.bag, self.slot)
		elseif pending then
			guid = false
		end
	end
	if guid ~= self.depositGUID then
		self.depositGUID = guid
		self:UpdateClickRegistration()
	end
end

local function ItemButton_OnMouseUp(self, button)
	if button ~= "RightButton" or self.depositGUID == nil then return end
	local guid = self.depositGUID
	self.depositGUID = nil
	addon.core:NextFrame(self, function() self:UpdateClickRegistration() end)
	if guid and self:IsMouseOver() and CanDepositOnClick(self)
		and GetContainerItemGUID(self.bag, self.slot) == guid
		and CanStoreInReagentBank(self.bag, self.slot)
	then
		_G.UseContainerItem(self.bag, self.slot, nil, true)
	end
end

function buttonProto:OnCreate()
	local name = self:GetName()
	for i, childName in pairs(childrenNames) do
		self[childName] = _G[name .. childName] or self[childName]
	end
	self.GetItemLink = buttonProto.GetItemLink
	if self.BattlepayItemTexture then self.BattlepayItemTexture:Hide() end
	self:RegisterForDrag("LeftButton")
	self:UpdateClickRegistration()
	self:SetScript("OnShow", self.OnShow)
	self:SetScript("OnHide", self.OnHide)
	if self.class == buttonClass and not self.eventsHooked then
		self:HookScript("OnMouseDown", ItemButton_OnMouseDown)
		self:HookScript("OnMouseUp", ItemButton_OnMouseUp)
		self.eventsHooked = true
	end
	self:SetWidth(ITEM_SIZE)
	self:SetHeight(ITEM_SIZE)
	self:UpdateCountAppearance()
end

function buttonProto:UpdateCountAppearance()
	local text = self.Count
	if not text or not addon.db then
		return
	end
	local db = addon.db.profile
	text:SetFontObject(addon.countFont)
	text:ClearAllPoints()
	text:SetPoint(db.countAnchor, self, db.countOffsetX, db.countOffsetY)
end

local function ReagentBankButton_OnEnter(self)
	local right = self:GetRight()
	_G.GameTooltip:SetOwner(self, right and right >= _G.GetScreenWidth() / 2 and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
	if _G.GameTooltip:SetInventoryItem("player", _G.ReagentBankButtonIDToInvSlotID(self.slot)) then
		_G.GameTooltip:Show()
	else
		_G.GameTooltip:Hide()
	end
	_G.ResetCursor()
end

function buttonProto:OnAcquire(container, bag, slot)
	self.container = container
	self.bag = bag
	self.slot = slot
	self.stack = nil
	if REAGENTBANK_BAG_IDS and REAGENTBANK_BAG_IDS[bag] then
		self:SetScript("OnEnter", ReagentBankButton_OnEnter)
		self.UpdateTooltip = ReagentBankButton_OnEnter
	elseif self:GetScript("OnEnter") == ReagentBankButton_OnEnter then
		self:SetScript("OnEnter", _G.ContainerFrameItemButton_OnEnter)
		self.UpdateTooltip = _G.ContainerFrameItemButton_OnEnter
	end
	self:SetParent(addon.itemParentFrames[bag])
	if self.SetBagID then
		self:SetBagID(bag)
	end
	self:SetID(slot)
	self:FullUpdate()
end

do
	local buttonProtoHook = addon:GetClass("ItemButton").prototype
	local orig_OnAcquire = buttonProtoHook.OnAcquire

	function buttonProtoHook:OnAcquire(container, bag, slot)
		-- 1) vanilla AdiBags acquire
		orig_OnAcquire(self, container, bag, slot)

		-- 2) only if AddOnSkins is present, retrigger OnCreate hooks
		if not self._elvSkinned and not self.isSkinnedByElvUI and IsAddOnLoaded("ElvUI") then
			-- safely unpack ElvUI (won't error if ElvUI is nil)
			local E, L, V, P, G = unpack(_G.ElvUI or {})
			local AS = E and E:GetModule("AddOnSkins", true)
			if AS then
				-- this will fire every hooksecurefunc(*, "OnCreate", …)
				self:OnCreate()
				self.isSkinnedByElvUI = true
			end
		end
	end
end

function buttonProto:OnRelease()
	self:SetSection(nil)
	self.container = nil
	self.itemId = nil
	self.itemLink = nil
	self.hasItem = nil
	self.texture = nil
	self.bagFamily = nil
	self.stack = nil
	self.itemQuality = nil
	self.isQuestItem = nil
	self.questId = nil
	self.slotCount = nil
	self.slotLocked = nil
end

function buttonProto:ToString()
	return format("Button-%s-%s", tostring(self.bag), tostring(self.slot))
end

function buttonProto:IsLocked()
	local locked = self.slotLocked
	if locked ~= nil then
		self.slotLocked = nil
		return locked
	end
	return select(3, GetContainerItemInfo(self.bag, self.slot))
end

--------------------------------------------------------------------------------
-- Generic bank button sub-type
--------------------------------------------------------------------------------

local bankButtonClass, bankButtonProto = addon:NewClass("BankItemButton", "ItemButton")
bankButtonClass.frameTemplate = "BankItemButtonGenericTemplate"

function bankButtonProto:IsLocked()
	return IsInventoryItemLocked(BankButtonIDToInvSlotID(self.slot))
end

--------------------------------------------------------------------------------
-- Pools and acquistion
--------------------------------------------------------------------------------

local containerButtonPool = addon:CreatePool(buttonClass)
local bankButtonPool = addon:CreatePool(bankButtonClass)

function addon:AcquireItemButton(container, bag, slot)
	if bag == BANK_CONTAINER then
		return bankButtonPool:Acquire(container, bag, slot)
	else
		return containerButtonPool:Acquire(container, bag, slot)
	end
end

local buttonPools = { "ItemButton", "BankItemButton", "PreviewItemButton" }

function addon:RefreshButtonModule(module)
	if not module:IsEnabled() then
		return
	end
	for _, name in ipairs(buttonPools) do
		for button in self:GetPool(name):IterateActiveObjects() do
			if button:IsVisible() then
				module:UpdateButton("AdiBags_UpdateButton", button)
			end
		end
	end
end

function addon:UpdateCountAppearance()
	for button in containerButtonPool:IterateActiveObjects() do
		button:UpdateCountAppearance()
	end
	for button in bankButtonPool:IterateActiveObjects() do
		button:UpdateCountAppearance()
	end
	if addon.UpdateReagentCountAppearance then addon:UpdateReagentCountAppearance() end
	if addon.UpdatePreviewCountAppearance then
		addon:UpdatePreviewCountAppearance()
	end
end

PrepareButton, CancelPreparation = addon:CreateWorkQueue(function(index, limit)
	if InCombatLockdown() or not addon:IsEnabled() then
		return
	end
	if type(index) == "table" then
		if not index.acquired and not index._elvSkinned and not index.isSkinnedByElvUI then
			index:OnCreate()
			index.isSkinnedByElvUI = true
		end
		return
	end
	local pool = index < 0 and bankButtonPool or containerButtonPool
	if pool.class.serial < limit then
		pool:PreSpawn(1)
	end
end)

function addon:PrepareItemButtons(regular, bank)
	local elv = _G.ElvUI and _G.ElvUI[1]
	if elv and elv.GetModule and elv:GetModule("AddOnSkins", true) then
		for button in containerButtonPool:IterateHeap() do
			if not button._elvSkinned and not button.isSkinnedByElvUI then
				PrepareButton(button, true)
			end
		end
	end
	for i = buttonClass.serial + 1, regular do
		PrepareButton(i, regular)
	end
	for i = bankButtonClass.serial + 1, bank do
		PrepareButton(-i, bank)
	end
end

--------------------------------------------------------------------------------
-- Model data
--------------------------------------------------------------------------------

function buttonProto:SetSection(section)
	local oldSection = self.section
	if oldSection ~= section then
		if oldSection then
			oldSection:RemoveItemButton(self)
		end
		self.section = section
		return true
	end
end

function buttonProto:GetSection()
	return self.section
end

function buttonProto:GetItemId()
	return self.itemId
end

function buttonProto:GetItemLink()
	return self.itemLink
end

function buttonProto:GetCount()
	local count = self.slotCount
	if count ~= nil then
		self.slotCount = nil
		return count
	end
	return select(2, GetContainerItemInfo(self.bag, self.slot)) or 0
end

function buttonProto:GetItemQuality()
	local quality = self.itemQuality
	if quality == nil and self.itemId then
		quality = select(3, GetItemInfo(self.itemId))
		self.itemQuality = quality
	end
	return quality
end

function buttonProto:GetBagFamily()
	return self.bagFamily
end

function buttonProto:IsBank()
	return not not (BANK_BAG_IDS[self.bag] or (REAGENTBANK_BAG_IDS and REAGENTBANK_BAG_IDS[self.bag]))
end

function buttonProto:IsReagentBank()
	return not not (REAGENTBANK_BAG_IDS and REAGENTBANK_BAG_IDS[self.bag])
end

function buttonProto:GetEmptySlotAtlas()
	local atlas = self:IsBank() and "bags-item-bankslot64" or self.emptyBackgroundAtlas
	if atlas and addon.HasAtlas(atlas) then
		return atlas
	end
end

function buttonProto:IsStack()
	return false
end

function buttonProto:GetRealButton()
	return self
end

function buttonProto:SetStack(stack)
	self.stack = stack
end

function buttonProto:GetStack()
	return self.stack
end

local function SimpleButtonSlotIterator(self, slotId)
	if not slotId and self.bag and self.slot then
		return GetSlotId(self.bag, self.slot), self.bag, self.slot, self.itemId, self.stack
	end
end

function buttonProto:IterateSlots()
	return SimpleButtonSlotIterator, self
end

--------------------------------------------------------------------------------
-- Scripts & event handlers
--------------------------------------------------------------------------------

function buttonProto:UpdateClickRegistration()
	if blockInboxRightClick or self.depositGUID ~= nil then
		self:RegisterForClicks("LeftButtonUp")
	else
		self:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	end
end

function buttonProto:OnShow()
	visibleButtons[self] = true
	self:UpdateClickRegistration()
	self:FullUpdate()
end

function buttonProto:OnHide()
	visibleButtons[self] = nil
	self.depositGUID = nil
	if self.hasStackSplit == 1 then
		StackSplitFrame:Hide()
	end
end

--------------------------------------------------------------------------------
-- Display updating
--------------------------------------------------------------------------------

function buttonProto:CanUpdate()
	if not self:IsVisible() or addon.holdYourBreath then
		return false
	end
	return true
end

function buttonProto:FullUpdate()
	local bag, slot = self.bag, self.slot
	self.itemId = GetContainerItemID(bag, slot)
	self.itemLink = GetContainerItemLink(bag, slot)
	self.hasItem = not not self.itemId
	local texture, count, locked = GetContainerItemInfo(bag, slot)
	self.texture = texture
	self.slotCount = count or 0
	self.slotLocked = locked or false
	self.itemQuality = nil
	self.bagFamily = GetBagFamily(bag)
	self:Update()
	self.slotCount, self.slotLocked = nil, nil
end

function buttonProto:Update()
	if not self:CanUpdate() then
		return
	end

	-- icon & empty-slot handling
	local icon = self.IconTexture
	icon:SetVertexColor(1, 1, 1)
	if self.texture then
		icon:SetTexture(self.texture)
		icon:SetTexCoord(0, 1, 0, 1)
	else
		local emptyAtlas = not Masque and self:GetEmptySlotAtlas()
		if Masque then
			icon:SetTexCoord(12 / 64, 51 / 64, 12 / 64, 51 / 64)
			icon:SetTexture(nil)
		elseif emptyAtlas then
			icon:SetTexCoord(0, 1, 0, 1)
			icon:SetAtlas(emptyAtlas)
		else
			icon:SetTexture([[Interface\BUTTONS\UI-EmptySlot]])
			icon:SetTexCoord(12 / 64, 51 / 64, 12 / 64, 51 / 64)
		end
	end

	-- bag-type tag
	local tag = (not self.itemId or addon.db.profile.showBagType) and addon:GetFamilyTag(self.bagFamily)
	if tag then
		self.Stock:SetText(tag)
		self.Stock:Show()
	else
		self.Stock:Hide()
	end

	self:UpdateSetBadge()
	self:UpdateCount()
	self:UpdateBorder()
	self:UpdateCooldown()
	self:UpdateLock()
	if self.UpdateSearch then
		self:UpdateSearch()
	end

	addon:Emit("AdiBags_UpdateButton", self)
end

function buttonProto:UpdateSetBadge()
	local setBadge = self.setBadgeText
	local settings = addon.db.profile.setBadges
	local badgeType, tier
	if settings and settings.enabled and self.itemId then
		badgeType, tier = GetSetBadgeData(self.itemLink or self.itemId, self.itemId)
	end
	local setLabel
	if badgeType == "tier" then
		setLabel = (settings.tierPrefix or "Т") .. tier
	elseif badgeType == "pvp" then
		setLabel = settings.pvpText or "ПвП"
	end
	if setLabel and setLabel ~= "" then
		if not setBadge then
			setBadge = self:CreateFontString(nil, "OVERLAY")
			setBadge:SetJustifyH("CENTER")
			setBadge:SetShadowColor(0, 0, 0, 1)
			setBadge:SetShadowOffset(1, -1)
			self.setBadgeText = setBadge
		end
		local anchor = settings.anchor or "TOP"
		setBadge:ClearAllPoints()
		setBadge:SetPoint(anchor, self, anchor, settings.offsetX or 0, settings.offsetY or -1)
		local fontName = NumberFontNormalSmall:GetFont()
		setBadge:SetFont(fontName, settings.fontSize or 10, "OUTLINE")
		setBadge:SetText(setLabel)
		if badgeType == "pvp" then
			local color = settings.pvpColor
			setBadge:SetTextColor(color[1], color[2], color[3])
		else
			local color = settings.tierColor
			setBadge:SetTextColor(color[1], color[2], color[3])
		end
		setBadge:Show()
	elseif setBadge then
		setBadge:Hide()
	end
end

function buttonProto:UpdateCount()
	local count = self:GetCount() or 0
	self.count = count
	if count > 1 then
		self.Count:SetText(count)
		self.Count:Show()
	else
		self.Count:Hide()
	end
end

function buttonProto:UpdateLock(isolatedEvent)
	if addon.globalLock then
		SetItemButtonDesaturated(self, true)
		self:Disable()
	else
		self:Enable()
		SetItemButtonDesaturated(self, self:IsLocked())
	end
	if isolatedEvent then
		addon:Emit("AdiBags_UpdateLock", self)
	end
end

function buttonProto:UpdateCooldown()
	if self:IsReagentBank() then
		return
	end
	return ContainerFrame_UpdateCooldown(self.bag, self, self.hasItem)
end

function buttonProto:UpdateBorder(isolatedEvent)
	if self.hasItem then
		local texture, r, g, b, a, x1, x2, y1, y2, blendMode = nil, 1, 1, 1, 1, 0, 1, 0, 1, "BLEND"
		local isQuestItem, questId, isActive
		if not self:IsReagentBank() then
			isQuestItem, questId, isActive = GetContainerItemQuestInfo(self.bag, self.slot)
		end
		self.isQuestItem, self.questId = isQuestItem, questId

		if addon.db.profile.questIndicator and (questId and not isActive) then
			texture = TEXTURE_ITEM_QUEST_BANG
		elseif addon.db.profile.questIndicator and (questId or isQuestItem) then
			texture = TEXTURE_ITEM_QUEST_BORDER
		elseif addon.db.profile.qualityHighlight then
			local quality = self:GetItemQuality()
			if quality and quality >= ITEM_QUALITY_UNCOMMON then
				r, g, b = GetItemQualityColor(quality)
				a = addon.db.profile.qualityOpacity
				texture, x1, x2, y1, y2 =
					[[Interface\Buttons\UI-ActionButton-Border]], 14 / 64, 49 / 64, 15 / 64, 50 / 64
				blendMode = "ADD"
			elseif quality == ITEM_QUALITY_POOR and addon.db.profile.dimJunk then
				local v = 1 - 0.5 * addon.db.profile.qualityOpacity
				texture, blendMode, r, g, b = true, "MOD", v, v, v
			end
		end
		if texture then
			local border = self.IconQuestTexture
			if texture == true then
				border:SetVertexColor(1, 1, 1, 1)
				border:SetTexture(r, g, b, a)
			else
				border:SetTexture(texture)
				border:SetVertexColor(r, g, b, a)
			end
			border:SetTexCoord(x1, x2, y1, y2)
			border:SetBlendMode(blendMode)
			border:Show()
			if isolatedEvent then
				addon:Emit("AdiBags_UpdateBorder", self)
			end
			return
		end
	end

	self.IconQuestTexture:Hide()
	if isolatedEvent then
		addon:Emit("AdiBags_UpdateBorder", self)
	end
end

--------------------------------------------------------------------------------
-- Masque Support
--------------------------------------------------------------------------------

if Masque then
	local function CreateMasqueData(self)
		self.masqueData = {
			FloatingBG = false,
			Icon = self.IconTexture,
			Cooldown = self.Cooldown,
			Flash = false,
			Pushed = false,
			Normal = self.NormalTexture,
			Disabled = false,
			Checked = false,
			Border = self.IconQuestTexture,
			AutoCastable = false,
			--Highlight = false,
			HotKey = self.Stock,
			Count = self.Count,
			Name = false,
			Duration = false,
			AutoCast = false,
		}
		-- Optimization flags
		self.masqueInitialized = false
	end

	local function UpdateMasque(self)
		if not (self.masqueGroup and self.masqueGroup.AddButton) then
			return
		end

		-- If the AdiBags group is disabled in Masque, don't run the hook
		if self.masqueGroup.db and self.masqueGroup.db.Disabled then
			return
		end

		-- Optimization: AddButton only once
		if not self.masqueInitialized then
			if self.masqueGroup.RemoveButton then
				self.masqueGroup:RemoveButton(self)
			end
			self.masqueGroup:AddButton(self, self.masqueData)
			self.masqueInitialized = true
		end

		local border = self.IconQuestTexture
		if border:IsShown() and border:GetTexture() ~= TEXTURE_ITEM_QUEST_BANG then
			border:Hide()
		end

		-- Recolor the Masque Normal-region via the public API Core.SetNormalColor
		-- This avoids manual region searching and works faster.
		if self.hasItem then
			local itemQuality = self:GetItemQuality()
			local isQuestItem, questId = self.isQuestItem, self.questId

			local r, g, b, a
			if isQuestItem or questId then
				-- Golden color for quest items
				r, g, b, a = 0.9, 0.7, 0.2, addon.db.profile.qualityOpacity or 0.8
			elseif itemQuality == ITEM_QUALITY_POOR and addon.db.profile.dimJunk then
				-- Gray color for junk
				r, g, b, a = 0.5, 0.5, 0.5, addon.db.profile.qualityOpacity or 0.7
			elseif itemQuality and itemQuality >= ITEM_QUALITY_UNCOMMON and addon.db.profile.qualityHighlight then
				-- Color by quality
				r, g, b = GetItemQualityColor(itemQuality)
				a = addon.db.profile.qualityOpacity or 1
			end

			if Masque and Masque.GetNormal then
				local normalRegion = Masque:GetNormal(self)
				if normalRegion then
					if r then
						normalRegion:SetVertexColor(r, g, b, a)
						normalRegion:SetBlendMode("BLEND")
						normalRegion:Show()
					else
						-- Reset color to the skin's default
						local defaultColor = (self.__MSQ_NormalSkin and self.__MSQ_NormalSkin.Color) or { 1, 1, 1, 1 }
						normalRegion:SetVertexColor(defaultColor[1], defaultColor[2], defaultColor[3], defaultColor[4])
					end
				end
			end
		end

		local dim = self.hasItem and addon.db.profile.dimJunk and self:GetItemQuality() == ITEM_QUALITY_POOR
		local value = dim and 1 - 0.5 * (addon.db.profile.qualityOpacity or 1) or 1
		self.IconTexture:SetVertexColor(value, value, value, 1)
		self.IconTexture:SetBlendMode(dim and "BLEND" or "DISABLE")
		self:SetAlpha(dim and 0.5 or 1)
	end

	local function RefreshMasque(group)
		if not group.Buttons then return end
		for button in pairs(group.Buttons) do
			if button.UpdateBorder then
				button.masqueInitialized = false
				if button:IsVisible() then button:UpdateBorder() end
			end
		end
	end

	local function BindGroup(proto, label)
		local group = Masque:Group(addonName, label)
		proto.masqueGroup = group
		if group and group.ReSkin then addon.core:Hook(group, "ReSkin", RefreshMasque) end
		if group and group.__Disable then addon.core:Hook(group, "__Disable", RefreshMasque) end
	end

	function addon:BindMasque()
		self.core:Hook(buttonProto, "OnCreate", CreateMasqueData)
		self.core:Hook(buttonProto, "UpdateBorder", UpdateMasque)
		BindGroup(buttonProto, self.L["Backpack button"])
		BindGroup(bankButtonProto, self.L["Bank button"])
	end
end

--------------------------------------------------------------------------------
-- Item stack button
--------------------------------------------------------------------------------

local stackClass, stackProto = addon:NewClass("StackButton", "Frame")
addon:CreatePool(stackClass, "AcquireStackButton")

function stackProto:OnCreate()
	self:SetWidth(ITEM_SIZE)
	self:SetHeight(ITEM_SIZE)
	self.slots = {}
	self:SetScript("OnShow", self.OnShow)
	self:SetScript("OnHide", self.OnHide)
	self.GetCountHook = function()
		return self.count
	end
end

function stackProto:OnAcquire(container, key)
	self.container = container
	self.key = key
	self.count = 0
	self.dirtyCount = true
	self:SetParent(container)
end

function stackProto:OnRelease()
	self:SetVisibleSlot(nil)
	self:SetSection(nil)
	self.key = nil
	self.container = nil
	wipe(self.slots)
end

function stackProto:GetCount()
	return self.count
end

function stackProto:IsStack()
	return true
end

function stackProto:GetRealButton()
	return self.button
end

function stackProto:GetKey()
	return self.key
end

local function GetSlotTimeLeft(bag, slot)
	if not (GetContainerItemGUID and GetItemExpirationTimeLeft) then
		return nil
	end
	local guid = GetContainerItemGUID(bag, slot)
	if not guid then
		return nil
	end
	local _, timeLeft = GetItemExpirationTimeLeft(guid)
	if timeLeft and timeLeft > 0 then
		return timeLeft
	end
end
addon.GetSlotTimeLeft = GetSlotTimeLeft

local function IsBetterSlot(newTime, newCount, oldTime, oldCount)
	if newTime and oldTime then
		return newTime < oldTime
	elseif newTime ~= oldTime then
		return newTime ~= nil
	else
		return newCount > oldCount
	end
end

function stackProto:UpdateVisibleSlot()
	local bestLockedId, bestLockedTime, bestLockedCount
	local bestUnlockedId, bestUnlockedTime, bestUnlockedCount
	if self.slotId and self.slots[self.slotId] then
		local bag, slot = GetBagSlotFromId(self.slotId)
		local _, count, locked = GetContainerItemInfo(bag, slot)
		count = count or 1
		local timeLeft = GetSlotTimeLeft(bag, slot)
		if locked then
			bestLockedId, bestLockedTime, bestLockedCount = self.slotId, timeLeft, count
		else
			bestUnlockedId, bestUnlockedTime, bestUnlockedCount = self.slotId, timeLeft, count
		end
	end
	for slotId in pairs(self.slots) do
		local bag, slot = GetBagSlotFromId(slotId)
		local _, count, locked = GetContainerItemInfo(bag, slot)
		count = count or 1
		local timeLeft = GetSlotTimeLeft(bag, slot)
		if locked then
			if not bestLockedId or IsBetterSlot(timeLeft, count, bestLockedTime, bestLockedCount) then
				bestLockedId, bestLockedTime, bestLockedCount = slotId, timeLeft, count
			end
		else
			if not bestUnlockedId or IsBetterSlot(timeLeft, count, bestUnlockedTime, bestUnlockedCount) then
				bestUnlockedId, bestUnlockedTime, bestUnlockedCount = slotId, timeLeft, count
			end
		end
	end
	return self:SetVisibleSlot(bestUnlockedId or bestLockedId)
end

function stackProto:AddSlot(slotId)
	local slots = self.slots
	if not slots[slotId] then
		slots[slotId] = true
		self.dirtyCount = true
	end
end

function stackProto:RemoveSlot(slotId)
	local slots = self.slots
	if slots[slotId] then
		slots[slotId] = nil
		self.dirtyCount = true
	end
end

function stackProto:IsEmpty()
	return not next(self.slots)
end

function stackProto:OnShow()
	if self.button then
		self.button:Show()
	end
	self:Update()
end

function stackProto:OnHide()
	if self.button then
		self.button:Hide()
	end
end

function stackProto:SetVisibleSlot(slotId)
	if slotId == self.slotId then
		return
	end
	self.slotId = slotId
	local button = self.button
	if button then
		button.GetCount = nil
		button:Release()
	end
	if slotId then
		button = addon:AcquireItemButton(self.container, GetBagSlotFromId(slotId))
		button.GetCount = self.GetCountHook
		button:SetAllPoints(self)
		button:SetStack(self)
		button:Show()
	else
		button = nil
	end
	self.button = button
	return true
end

function stackProto:Update()
	if not self:CanUpdate() then
		return
	end
	self:UpdateVisibleSlot()
	self:UpdateCount()
	if self.button then
		self.button:Update()
	end
end

stackProto.FullUpdate = stackProto.Update

function stackProto:UpdateCount()
	local count = 0
	for slotId in pairs(self.slots) do
		count = count + (select(2, GetContainerItemInfo(GetBagSlotFromId(slotId))) or 1)
	end
	self.count = count
	self.dirtyCount = nil
end

function stackProto:GetItemId()
	return self.button and self.button:GetItemId()
end

function stackProto:GetItemLink()
	return self.button and self.button:GetItemLink()
end

function stackProto:IsBank()
	return self.button and self.button:IsBank()
end

function stackProto:GetBagFamily()
	return self.button and self.button:GetBagFamily()
end

local function StackSlotIterator(self, previous)
	local slotId = next(self.slots, previous)
	if slotId then
		local bag, slot = GetBagSlotFromId(slotId)
		local _, count = GetContainerItemInfo(bag, slot)
		return slotId, bag, slot, self:GetItemId(), count
	end
end
function stackProto:IterateSlots()
	return StackSlotIterator, self
end

-- Reuse button methods
stackProto.CanUpdate = buttonProto.CanUpdate
stackProto.SetSection = buttonProto.SetSection
stackProto.GetSection = buttonProto.GetSection
