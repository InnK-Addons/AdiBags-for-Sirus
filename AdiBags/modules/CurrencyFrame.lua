local addonName, addon = ...
if not addon.core then return end
local L = addon.L

--<GLOBALS
local _G = _G
local CreateFrame = _G.CreateFrame
local ExpandCurrencyList = _G.ExpandCurrencyList
local format = _G.format
local GetCurrencyListInfo = _G.GetCurrencyListInfo
local GetCurrencyListLink = _G.GetCurrencyListLink
local GetCurrencyListSize = _G.GetCurrencyListSize
local ipairs = _G.ipairs
local IsAddOnLoaded = _G.IsAddOnLoaded
local wipe = _G.wipe
local GameTooltip = _G.GameTooltip
--GLOBALS>

local mod = addon:NewModule("CurrencyFrame")
mod.uiName = L["Currency"]
mod.uiDesc = L["Display character currency at bottom left of the backpack."]

function mod:OnInitialize()
	self.db = addon.db:RegisterNamespace(self.moduleName, {
		profile = {
			shown = { ["*"] = false },
		},
	})
end

function mod:OnEnable()
	addon:HookBagFrameCreation(self, "OnBagFrameCreated")
	if self.widget then
		self.widget:Show()
	end
	self:On("KNOWN_CURRENCY_TYPES_UPDATE", "Update")
	self:On("CURRENCY_DISPLAY_UPDATE", "Update")
	self:On("CURRENCY_WEEK_LIMIT_UPDATE", "Update")
	self:On("HONOR_CURRENCY_UPDATE", "Update")
	if _G.TokenFrame_Update then
		self:Hook("TokenFrame_Update", "Update")
	elseif not IsAddOnLoaded("Blizzard_TokenUI") then
		self:On("ADDON_LOADED", "ADDON_LOADED")
	end
	self:Update()
end

function mod:ADDON_LOADED(_, name)
	if name ~= "Blizzard_TokenUI" then return end
	self:Off("ADDON_LOADED")
	if _G.TokenFrame_Update then
		self:Hook("TokenFrame_Update", "Update")
	end
	self:Update()
end

function mod:OnDisable()
	if self.widget then
		self.widget:Hide()
	end
end

local ICON_STRING = "%s\124T%s:0:0:0:0:64:64:5:59:5:59\124t"
local CURRENCY_STRING = "\124T%s:14:14:0:0:64:64:5:59:5:59\124t %s"

local currencyButtons = {}

local function CurrencyButton_OnEnter(self)
	if not self.currencyData then
		return
	end
	local data = self.currencyData
	GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
	GameTooltip:ClearLines()
	GameTooltip:AddDoubleLine(data.left, data.right, 1, 1, 1, 1, 1, 1)
	local crossChar = addon:GetModule("CrossCharacter", true)
	if crossChar and crossChar:IsEnabled() and data.currencyID then
		crossChar:AddCurrencyTooltip(GameTooltip, data.currencyID)
	end
	GameTooltip:Show()
end

local function CurrencyButton_OnLeave(self)
	GameTooltip:Hide()
end

local function GetOrCreateCurrencyButton(parent, index)
	if currencyButtons[index] then
		return currencyButtons[index]
	end
	local btn = CreateFrame("Frame", addonName .. "CurrencyBtn" .. index, parent)
	btn:EnableMouse(true)
	btn:SetHeight(13)
	btn.fs = btn:CreateFontString(nil, "OVERLAY", "NumberFontNormalLarge")
	btn.fs:SetPoint("LEFT", 0, 1)
	btn:SetScript("OnEnter", CurrencyButton_OnEnter)
	btn:SetScript("OnLeave", CurrencyButton_OnLeave)
	parent:GetParent():EnableBackgroundDrag(btn)
	currencyButtons[index] = btn
	return btn
end

function mod:OnBagFrameCreated(bag)
	if bag.bagName ~= "Backpack" then
		return
	end
	local frame = bag:GetFrame()
	self.widget = CreateFrame("Frame", addonName .. "CurrencyFrame", frame)
	self.widget:EnableMouse(false)
	self.widget:SetHeight(13)
	--AddBottomWidget(widget, side, order, height, xOffset, yOffset)
	frame:AddBottomWidget(self.widget, "LEFT", 50, 13)

	self:Update()
end

function addon.GetCurrencyID(index)
	local link = GetCurrencyListLink(index)
	local id = link and link:match("currency:(%d+)")
	return tonumber(id)
end

local currencies, collapsed = {}, {}
local reading

local function ReadList(size)
	local index, n = 1, 0
	while index <= size do
		local name, header, expanded, _, _, count, icon = GetCurrencyListInfo(index)
		if header then
			if not expanded then
				collapsed[#collapsed + 1] = index
				ExpandCurrencyList(index, 1)
				size = GetCurrencyListSize()
			end
		elseif name then
			n = n + 1
			local data = currencies[n] or {}
			data.id, data.name, data.count, data.icon = addon.GetCurrencyID(index), name, count or 0, icon
			currencies[n] = data
		end
		index = index + 1
	end
	for i = n + 1, #currencies do currencies[i] = nil end
end

function addon.GetCurrencies()
	if reading then return end
	local size = GetCurrencyListSize()
	if not size or size == 0 then return end
	reading = true
	local ok, err = pcall(ReadList, size)
	for i = #collapsed, 1, -1 do
		local restored, restoreError = pcall(ExpandCurrencyList, collapsed[i], 0)
		collapsed[i] = nil
		if not restored then ok, err = false, restoreError end
	end
	reading = nil
	if not ok then error(err, 0) end
	return currencies
end

function mod:Update()
	if not self:IsEnabled() or not self.widget then return end
	local list = addon.GetCurrencies()
	if not list then return end
	local btnIndex = 0
	local totalWidth = 0

	for _, data in ipairs(list) do
		local name, count, icon, currencyID = data.name, data.count, data.icon, data.id
		if icon and self.db.profile.shown[name] then
			btnIndex = btnIndex + 1
			local btn = GetOrCreateCurrencyButton(self.widget, btnIndex)

			local text = format(ICON_STRING, count, icon)
			btn.fs:SetText(text)

			local strWidth = btn.fs:GetStringWidth()
			local btnWidth = math.max(strWidth, 10) + 8
			btn:SetWidth(btnWidth)
			btn:ClearAllPoints()
			btn:SetPoint("LEFT", self.widget, "LEFT", totalWidth, 0)
			btn:Show()

			local limitText = count
			if currencyID then
				local _, _, _, earnedThisWeek, weeklyMax, maxQuantity = _G.C_CurrencyInfo.GetCurrencyInfo(currencyID)
				if weeklyMax and weeklyMax > 0 then
					limitText = format(
						"%s / %s (Неделя: %s / %s)",
						count,
						maxQuantity > 0 and maxQuantity or "?",
						earnedThisWeek,
						weeklyMax
					)
				elseif maxQuantity and maxQuantity > 0 then
					limitText = format("%s / %s", count, maxQuantity)
				end
			end
			btn.currencyData = {
				left = format(CURRENCY_STRING, icon, name),
				right = limitText,
				name = name,
				currencyID = currencyID,
			}

			totalWidth = totalWidth + btnWidth
		end
	end

	for j = btnIndex + 1, #currencyButtons do
		currencyButtons[j]:Hide()
		currencyButtons[j].currencyData = nil
	end

	self.widget:SetWidth(math.max(totalWidth, 0.1))
	self.widget:Show()
end

function mod:GetOptions()
	local values = {}
	local function GetValueList()
		wipe(values)
		for _, data in ipairs(addon.GetCurrencies() or {}) do
			values[data.name] = data.name
		end
		return values
	end

	return {
		shown = {
			name = L["Currencies to show"],
			type = "multiselect",
			width = "full",
			order = 10,
			values = GetValueList,
			set = function(info, ...)
				info.handler:Set(info, ...)
				mod:Update()
			end,
		},
	},
		addon:GetOptionHandler(self)
end
