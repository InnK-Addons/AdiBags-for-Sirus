local addonName, addon = ...
if not addon.core then return end
local L = addon.L

local _G = _G
local pairs = pairs
local ipairs = ipairs
local format = format
local select = select
local type = type
local tinsert = table.insert
local tsort = table.sort
local tconcat = table.concat
local wipe = wipe
local tonumber = tonumber
local strmatch = string.match
local strsub = string.sub
local time = time
local GetContainerNumSlots = _G.GetContainerNumSlots
local GetContainerNumFreeSlots = _G.GetContainerNumFreeSlots
local GetContainerItemInfo = _G.GetContainerItemInfo
local GetContainerItemLink = _G.GetContainerItemLink
local GetContainerItemID = _G.GetContainerItemID
local GetInventoryItemID = _G.GetInventoryItemID
local GetItemLinkData = _G.C_Item.GetItemLinkData
local GetInventoryItemCount = _G.GetInventoryItemCount
local GetMoney = _G.GetMoney
local GetRealmName = _G.GetRealmName
local UnitName = _G.UnitName
local UnitClass = _G.UnitClass
local GameTooltip = _G.GameTooltip
local NUM_BAG_SLOTS = _G.NUM_BAG_SLOTS
local NUM_BANKBAGSLOTS = _G.NUM_BANKBAGSLOTS or 7
local NUM_BANKGENERIC_SLOTS = _G.NUM_BANKGENERIC_SLOTS
local BANK_CONTAINER = _G.BANK_CONTAINER or -1
local KEYRING_CONTAINER = _G.KEYRING_CONTAINER or -2
local REAGENTBANK_CONTAINER = _G.REAGENTBANK_CONTAINER
local INVSLOT_FIRST_EQUIPPED = _G.INVSLOT_FIRST_EQUIPPED or 1
local INVSLOT_LAST_EQUIPPED = _G.INVSLOT_LAST_EQUIPPED or 19
local GetBackpackCurrencyInfo = _G.GetBackpackCurrencyInfo
local RAID_CLASS_COLORS = _G.RAID_CLASS_COLORS

local mod = addon:NewModule("CrossCharacter")
mod.uiName = L["Cross-character items"]
mod.uiDesc = L["Show item and currency counts from other characters in tooltips."]

local DB_VERSION = 3

function mod:OnInitialize()
	self.db = addon.db:RegisterNamespace(self.moduleName, {
		global = {
			realms = {},
		},
		profile = {
			showItems = true,
			showMoney = true,
			showCurrencies = true,
			showOtherRealms = false,
			saveLayout = true,
		},
	})
end

local currentPlayer, currentRealm, currentClass
local entriesDirty = true

local function MigrateDB()
	local db = mod.db.global
	local version = db.version or 1
	if version >= DB_VERSION then
		return
	end
	if version < 2 then
		for _, realm in pairs(db.realms) do
			for _, char in pairs(realm) do
				char.currencies = {}
			end
		end
	end
	if version < 3 then
		for _, realm in pairs(db.realms) do
			for _, char in pairs(realm) do
				if type(char.snapshot) ~= "table" then
					char.snapshot = { bags = {}, bank = {} }
				end
			end
		end
	end
	db.version = DB_VERSION
end

local function GetClassColor(class)
	local color = RAID_CLASS_COLORS[class]
	if color then
		return color.r, color.g, color.b
	end
	return 1, 1, 1
end

local SILVER = "|cffc7c7cf%s|r"
local TEAL = "|cff00ff9a%s|r"

local function EnsureCharDB()
	local realms = mod.db.global.realms
	local realmDB = realms[currentRealm]
	if not realmDB then
		realmDB = {}
		realms[currentRealm] = realmDB
		entriesDirty = true
	end
	local charDB = realmDB[currentPlayer]
	if not charDB then
		charDB = {
			class = currentClass,
			money = 0,
			items = {},
			currencies = {},
		}
		realmDB[currentPlayer] = charDB
		entriesDirty = true
	end
	if type(charDB.snapshot) ~= "table" then
		charDB.snapshot = { bags = {}, bank = {} }
	end
	charDB.class = currentClass
	return charDB
end

local linkFields = {}

local function EncodeSlot(itemId, link, count)
	local key = link and strmatch(link, "keystone:([%-:%d]+)")
	local body
	if key then
		body = "k" .. key
	elseif link and link:find("item:", 1, true) then
		local _, ench, g1, g2, g3, g4, suffix, unique, _, reforge, upgrade = GetItemLinkData(link)
		linkFields[1], linkFields[2], linkFields[3], linkFields[4] = itemId, ench, g1, g2
		linkFields[5], linkFields[6], linkFields[7], linkFields[8] = g3, g4, suffix, unique
		linkFields[9], linkFields[10], linkFields[11] = 0, reforge, upgrade
		local last = 11
		while last > 1 and linkFields[last] == 0 do
			last = last - 1
		end
		body = tconcat(linkFields, ":", 1, last)
	else
		body = tostring(itemId)
	end
	if count and count > 1 then
		body = body .. "x" .. count
	end
	return body
end

local function DecodeSlot(body)
	local count = 1
	local mult = strmatch(body, "x(%d+)$")
	if mult then
		count = tonumber(mult) or 1
		body = strsub(body, 1, -(#mult + 2))
	end

	local key = strmatch(body, "^k([%-:%d]+)$")
	if key then
		return tonumber(strmatch(key, "^(%d+)")), "keystone:" .. key, count
	end
	local num = 0
	for field in body:gmatch("[^:]+") do
		num = num + 1
		linkFields[num] = field
	end
	if num == 0 then
		return nil
	end
	local last = num > 9 and 11 or 9
	for i = num + 1, last do
		linkFields[i] = "0"
	end

	local id = tonumber(linkFields[1])
	if not id then
		return nil
	end
	return id, "item:" .. tconcat(linkFields, ":", 1, last), count
end

-- Возвращает { size = <всего слотов>, [слот] = { id, link, count } } либо nil
function mod:DecodeContainer(text)
	if type(text) ~= "string" then
		return nil
	end
	local content
	for chunk in text:gmatch("[^;]+") do
		if not content then
			content = { size = tonumber(chunk) or 0 }
		else
			local slot, body = strmatch(chunk, "^(%d+)=(.+)$")
			slot = tonumber(slot)
			if slot and body then
				local id, link, count = DecodeSlot(body)
				if id then
					content[slot] = { id = id, link = link, count = count }
				end
			end
		end
	end
	return content
end

local function IsReagentBankReadable()
	if not REAGENTBANK_CONTAINER then
		return false
	end
	return (GetContainerNumSlots(REAGENTBANK_CONTAINER) or 0) > 0
end

local function EnsureItem(items, id)
	local data = items[id]
	if not data then
		data = { bags = 0, bank = 0, equipped = 0 }
		items[id] = data
	end
	return data
end

local encodeBuffer = {}

local function SaveContainer(bag, field, items, store)
	local size = GetContainerNumSlots(bag) or 0
	local n = 1
	encodeBuffer[1] = size
	for slot = 1, size do
		local id = GetContainerItemID(bag, slot)
		if id then
			local _, count = GetContainerItemInfo(bag, slot)
			if items then
				local data = EnsureItem(items, id)
				data[field] = (data[field] or 0) + (count or 1)
			end
			if store then
				n = n + 1
				encodeBuffer[n] = slot .. "=" .. EncodeSlot(id, GetContainerItemLink(bag, slot), count)
			end
		end
	end
	if store then
		store[bag] = size > 0 and tconcat(encodeBuffer, ";", 1, n) or nil
	end
end

function mod:SaveBagLayout(items)
	local store = self.db.profile.saveLayout and EnsureCharDB().snapshot.bags
	if not store and not items then return end
	if store then wipe(store) end
	for bag = 0, NUM_BAG_SLOTS do
		SaveContainer(bag, "bags", items, store)
	end
	SaveContainer(KEYRING_CONTAINER, "bags", items, store)
end

function mod:SaveBankLayout(items)
	local charDB = EnsureCharDB()
	local store = self.db.profile.saveLayout and charDB.snapshot.bank
	if not store and not items then return end
	if store then
		local reagent = store[REAGENTBANK_CONTAINER]
		wipe(store)
		if reagent then store[REAGENTBANK_CONTAINER] = reagent end
		charDB.bankSeen = time()
	end
	SaveContainer(BANK_CONTAINER, "bank", items, store)
	for bag = NUM_BAG_SLOTS + 1, NUM_BAG_SLOTS + NUM_BANKBAGSLOTS do
		SaveContainer(bag, "bank", items, store)
	end
	if IsReagentBankReadable() then
		if items then
			for _, data in pairs(items) do data.reagentBank = 0 end
		end
		SaveContainer(REAGENTBANK_CONTAINER, "reagentBank", items, store)
	end
end

local function RemoveEmptyItems(items)
	for id, data in pairs(items) do
		if data.bags == 0 and data.bank == 0 and data.equipped == 0 and (data.reagentBank or 0) == 0 then
			items[id] = nil
		end
	end
end

function mod:SaveMoney()
	EnsureCharDB().money = GetMoney()
end

local function CountEquipped(items)
	for slot = INVSLOT_FIRST_EQUIPPED, INVSLOT_LAST_EQUIPPED do
		local id = GetInventoryItemID("player", slot)
		if id then
			local data = EnsureItem(items, id)
			data.equipped = data.equipped + (GetInventoryItemCount("player", slot) or 1)
		end
	end
end

function mod:SaveEquipped()
	local items = EnsureCharDB().items
	for _, data in pairs(items) do data.equipped = 0 end
	CountEquipped(items)
	RemoveEmptyItems(items)
end

function mod:SaveBagItems()
	local items = EnsureCharDB().items
	for _, data in pairs(items) do
		data.bags, data.equipped = 0, 0
	end
	self:SaveBagLayout(items)
	CountEquipped(items)
	RemoveEmptyItems(items)
end

local function IsBankReadable()
	local numSlots = GetContainerNumSlots(BANK_CONTAINER)
	if not numSlots or numSlots == 0 then
		return false
	end
	if (GetContainerNumFreeSlots(BANK_CONTAINER) or 0) > 0 then
		return true
	end
	for slot = 1, numSlots do
		if GetContainerItemID(BANK_CONTAINER, slot) then
			return true
		end
	end
	for bag = NUM_BAG_SLOTS + 1, NUM_BAG_SLOTS + NUM_BANKBAGSLOTS do
		if (GetContainerNumSlots(bag) or 0) > 0 then
			return true
		end
	end
	return false
end

function mod:SaveBankItems()
	if not IsBankReadable() then
		return
	end

	local items = EnsureCharDB().items

	for _, data in pairs(items) do
		data.bank = 0
	end

	self:SaveBankLayout(items)
	RemoveEmptyItems(items)
end

function mod:SaveCurrencies()
	local list = addon.GetCurrencies()
	if not list then return end
	local currencies = EnsureCharDB().currencies
	wipe(currencies)
	for _, data in ipairs(list) do
		if data.id and data.count > 0 then
			currencies[data.id] = { count = data.count, name = data.name }
		end
	end
end

local sortedEntries = {}

local function CompareEntries(a, b)
	local aIsCurrent = (a.name == currentPlayer and a.realm == currentRealm)
	local bIsCurrent = (b.name == currentPlayer and b.realm == currentRealm)
	if aIsCurrent ~= bIsCurrent then
		return aIsCurrent
	end
	if a.realm ~= b.realm then
		return a.realm < b.realm
	end
	return a.name < b.name
end

local function CollectEntries()
	if not entriesDirty then
		return sortedEntries
	end

	wipe(sortedEntries)
	local realms = mod.db.global.realms
	local showOtherRealms = mod.db.profile.showOtherRealms

	if showOtherRealms then
		for realm, chars in pairs(realms) do
			for name, data in pairs(chars) do
				tinsert(sortedEntries, { name = name, realm = realm, data = data })
			end
		end
	else
		local realmDB = realms[currentRealm]
		if realmDB then
			for name, data in pairs(realmDB) do
				tinsert(sortedEntries, { name = name, realm = currentRealm, data = data })
			end
		end
	end

	tsort(sortedEntries, CompareEntries)

	entriesDirty = false
	return sortedEntries
end

local allEntries = {}

function mod:GetAllEntries()
	wipe(allEntries)
	for realm, chars in pairs(self.db.global.realms) do
		for name, data in pairs(chars) do
			tinsert(allEntries, { name = name, realm = realm, data = data })
		end
	end
	tsort(allEntries, CompareEntries)
	return allEntries
end

function mod:GetIdentity()
	return currentPlayer, currentRealm
end

function mod:GetCharData(name, realm)
	local realmDB = self.db.global.realms[realm]
	return realmDB and realmDB[name]
end

mod.ClassColor = GetClassColor

local function GetDisplayName(entry)
	if mod.db.profile.showOtherRealms and entry.realm ~= currentRealm then
		return entry.name .. " - " .. entry.realm
	end
	return entry.name
end

local function FormatCount(bagCount, bankCount, equipCount)
	local parts = {}
	local total = bagCount + bankCount + equipCount

	if total == 0 then
		return nil
	end

	if bagCount > 0 then
		tinsert(parts, L["Bags"] .. ": " .. bagCount)
	end
	if bankCount > 0 then
		tinsert(parts, L["Bank"] .. ": " .. bankCount)
	end
	if equipCount > 0 then
		tinsert(parts, L["Equipped"])
	end

	local detail = table.concat(parts, ", ")

	if
		(bagCount > 0 and bankCount == 0 and equipCount == 0)
		or (bagCount == 0 and bankCount > 0 and equipCount == 0)
		or (bagCount == 0 and bankCount == 0 and equipCount > 0)
	then
		return format(TEAL, detail)
	end

	return format(TEAL, total) .. format(SILVER, format(" (%s)", detail))
end

function mod:AddItemOwners(tooltip, itemLink)
	if not self.db.profile.showItems then
		return
	end

	local itemId = addon.GetItemIdFromLink(itemLink)
	if not itemId then
		return
	end

	local found = false
	local entries = CollectEntries()

	for _, entry in ipairs(entries) do
		local charData = entry.data
		if charData and charData.items then
			local itemData = charData.items[itemId]
			if itemData then
				local bagCount = itemData.bags or 0
				local bankCount = (itemData.bank or 0) + (itemData.reagentBank or 0)
				local equipCount = itemData.equipped or 0
				local info = FormatCount(bagCount, bankCount, equipCount)
				if info then
					if not found then
						tooltip:AddLine(" ")
						tooltip:AddLine(L["Other characters"], 1, 0.82, 0)
						found = true
					end
					local r, g, b = GetClassColor(charData.class)
					tooltip:AddDoubleLine(GetDisplayName(entry), info, r, g, b)
				end
			end
		end
	end

	if found then
		tooltip:Show()
	end
end

local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

local function FormatMoney(copper)
	if not copper or copper == 0 then
		return nil
	end
	local gold = math.floor(copper / 10000)
	local silver = math.floor((copper % 10000) / 100)
	local cop = copper % 100
	local parts = {}
	if gold > 0 then
		tinsert(parts, format("|cffffffff%d|r%s", gold, GOLD_ICON))
	end
	if silver > 0 then
		tinsert(parts, format("|cffffffff%d|r%s", silver, SILVER_ICON))
	end
	if cop > 0 then
		tinsert(parts, format("|cffffffff%d|r%s", cop, COPPER_ICON))
	end
	return table.concat(parts, " ")
end

function mod:AddMoneyTooltip(tooltip)
	if not self.db.profile.showMoney then
		return
	end

	local entries = CollectEntries()
	local totalMoney = 0
	local found = false

	for _, entry in ipairs(entries) do
		local charData = entry.data
		if charData and charData.money and charData.money > 0 then
			if not found then
				tooltip:AddLine(" ")
				tooltip:AddLine(L["Other characters"], 1, 0.82, 0)
				found = true
			end
			local r, g, b = GetClassColor(charData.class)
			tooltip:AddDoubleLine(GetDisplayName(entry), FormatMoney(charData.money), r, g, b)
			totalMoney = totalMoney + charData.money
		end
	end

	if found and #entries > 1 then
		tooltip:AddLine(" ")
		tooltip:AddDoubleLine(L["Total"], FormatMoney(totalMoney), 1, 0.82, 0)
	end

	if found then
		tooltip:Show()
	end
end

function mod:AddCurrencyTooltip(tooltip, currencyId)
	if not self.db.profile.showCurrencies or not currencyId then
		return
	end

	local entries = CollectEntries()
	local found = false

	for _, entry in ipairs(entries) do
		local charData = entry.data
		if charData and charData.currencies then
			local currData = charData.currencies[currencyId]
			if currData and currData.count and currData.count > 0 then
				if not found then
					tooltip:AddLine(" ")
					tooltip:AddLine(L["Other characters"], 1, 0.82, 0)
					found = true
				end
				local r, g, b = GetClassColor(charData.class)
				tooltip:AddDoubleLine(GetDisplayName(entry), format(TEAL, currData.count), r, g, b)
			end
		end
	end

	if found then
		tooltip:Show()
	end
end

local bankOpen = false

local function PrepareBankButtons()
	if not mod:IsEnabled() or not mod.db.profile.saveLayout or not addon.db.profile.bags.Bank then
		return
	end
	local snapshot = EnsureCharDB().snapshot
	local regular, bank = 0, 0
	for _, store in ipairs({ snapshot.bags, snapshot.bank }) do
		for bag, text in pairs(store) do
			if type(text) == "string" and (addon.BAG_IDS.ALL[bag] or bag == REAGENTBANK_CONTAINER) then
				local _, count = text:gsub(";", "")
				if bag == BANK_CONTAINER then
					bank = math.min(count + 1, NUM_BANKGENERIC_SLOTS)
				else
					regular = regular + math.min(count, 98)
				end
			end
		end
	end
	addon:PrepareItemButtons(regular + 2, bank)
end

function mod:OnEnable()
	currentPlayer = UnitName("player")
	currentRealm = GetRealmName()
	currentClass = select(2, UnitClass("player"))

	entriesDirty = true
	MigrateDB()

	self:SaveMoney()
	self:SaveBagItems()
	self:SaveCurrencies()
	EnsureCharDB().lastSeen = time()
	self:After(0.5, PrepareBankButtons)

	self:Listen("AdiBags_BagsUpdated", "OnBagUpdate")
	self:On("PLAYER_MONEY", "OnMoneyUpdate")
	self:On("BANKFRAME_OPENED", "OnBankOpened")
	self:On("BANKFRAME_CLOSED", "OnBankClosed")
	self:On("PLAYERBANKSLOTS_CHANGED", "OnBankChanged")
	self:On("PLAYERBANKBAGSLOTS_CHANGED", "OnBankChanged")
	self:On("CURRENCY_DISPLAY_UPDATE", "OnCurrencyUpdate")
	self:On("KNOWN_CURRENCY_TYPES_UPDATE", "OnCurrencyUpdate")
	self:On("PLAYER_LOGOUT", "OnLogout")
	self:OnUnit("UNIT_INVENTORY_CHANGED", "player", nil, function()
		self:Timer("equipment", 0.2, "SaveEquipped")
	end)
	self:Listen("AdiBags_TooltipItem", function(_, tt, itemLink)
		self:AddItemOwners(tt, itemLink)
	end)
	if GameTooltip.SetCurrencyToken then
		self:Hook(GameTooltip, "SetCurrencyToken", function(tt, index)
			local currencyID = addon.GetCurrencyID(index)
			if currencyID then self:AddCurrencyTooltip(tt, currencyID) end
		end)
	end
	if GameTooltip.SetBackpackToken and GetBackpackCurrencyInfo then
		self:Hook(GameTooltip, "SetBackpackToken", function(tt, id)
			local currencyID = select(4, GetBackpackCurrencyInfo(id))
			if currencyID then self:AddCurrencyTooltip(tt, currencyID) end
		end)
	end
end

function mod:OnDisable()
	bankOpen = false
end

function mod:OnBagUpdate(_, bagIds)
	local bags, bank
	for bag in pairs(bagIds) do
		if addon.BAG_IDS.BANK_ALL[bag] then
			bank = true
		else
			bags = true
		end
	end
	if bags then
		self:SaveBagItems()
	end
	if bank then
		self:OnBankChanged()
	end
end

function mod:OnMoneyUpdate()
	self:SaveMoney()
end

function mod:OnBankOpened()
	bankOpen = true
	self:OnBankChanged()
end

function mod:OnBankClosed()
	self:Cancel("bank")
	if bankOpen then
		self:SaveBankItems()
		bankOpen = false
	end
end

function mod:OnBankChanged()
	if not bankOpen then
		return
	end
	self:Timer("bank", 0.3, "SaveBankItems")
end

function mod:OnCurrencyUpdate()
	self:Timer("currency", 1, "SaveCurrencies")
end

function mod:OnLogout()
	self:SaveMoney()
	self:SaveBagItems()
	if bankOpen then
		self:SaveBankItems()
	end
	self:SaveCurrencies()
	EnsureCharDB().lastSeen = time()
end

function mod:GetOptions()
	return {
		showItems = {
			name = L["Show items on other characters"],
			desc = L["Show item counts from other characters in item tooltips."],
			type = "toggle",
			order = 10,
			width = "double",
		},
		showMoney = {
			name = L["Show money on other characters"],
			desc = L["Show gold from other characters in the money tooltip."],
			type = "toggle",
			order = 20,
			width = "double",
		},
		showCurrencies = {
			name = L["Show currencies on other characters"],
			desc = L["Show currency counts from other characters in the currency tooltip."],
			type = "toggle",
			order = 30,
			width = "double",
		},
		showOtherRealms = {
			name = L["Show other realms"],
			desc = L["Show characters from other realms. When disabled, only characters from the current realm are shown."],
			type = "toggle",
			order = 35,
			width = "double",
			set = function(info, value)
				info.handler:Set(info, value)
				entriesDirty = true
			end,
		},
		saveLayout = {
			name = L["Save character bag layout"],
			desc = L["Store a per-slot snapshot of bags and bank so they can be previewed later."],
			type = "toggle",
			order = 37,
			width = "double",
		},
		deleteChar = {
			name = L["Delete character data"],
			type = "select",
			order = 40,
			width = "double",
			values = function()
				local vals = {}
				local realms = mod.db.global.realms
				for realm, chars in pairs(realms) do
					for name, _ in pairs(chars) do
						if not (name == currentPlayer and realm == currentRealm) then
							local key = name .. "\001" .. realm
							vals[key] = name .. " - " .. realm
						end
					end
				end
				return vals
			end,
			get = function()
				return nil
			end,
			set = function(_, key)
				local name, realm = key:match("^(.+)\001(.+)$")
				if name and realm and mod.db.global.realms[realm] then
					mod.db.global.realms[realm][name] = nil
					local hasChars = false
					for _ in pairs(mod.db.global.realms[realm]) do
						hasChars = true
						break
					end
					if not hasChars then
						mod.db.global.realms[realm] = nil
					end
					entriesDirty = true
					addon:Emit("AdiBags_CharacterDataDeleted", name, realm)
				end
			end,
			confirm = function(_, key)
				local name, realm = key:match("^(.+)\001(.+)$")
				local display = name and realm and (name .. " - " .. realm) or key
				return format(L["Are you sure you want to delete data for %s?"], display)
			end,
		},
	},
		addon:GetOptionHandler(self)
end
