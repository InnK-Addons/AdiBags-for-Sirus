local addonName, addon = ...
if not addon.core then return end
local L = addon.L

--<GLOBALS
local _G = _G
local CreateFrame = _G.CreateFrame
local GameTooltip = _G.GameTooltip
--GLOBALS>

local mod = addon:NewModule("MoneyFrame")
mod.uiName = L["Money"]
mod.uiDesc = L["Display character money at bottom right of the backpack."]

function mod:OnInitialize()
	self.db = addon.db:RegisterNamespace(self.moduleName, { profile = { small = false } })
end

local function MoneyChanged(event)
	if mod.widget then _G.MoneyFrame_OnEvent(mod.widget, event) end
end

function mod:OnEnable()
	addon:HookBagFrameCreation(self, "OnBagFrameCreated")
	self:On("PLAYER_MONEY", MoneyChanged)
	self:On("PLAYER_TRADE_MONEY", MoneyChanged)
	self:On("SEND_MAIL_MONEY_CHANGED", MoneyChanged)
	self:On("SEND_MAIL_COD_CHANGED", MoneyChanged)
	self:Listen("AdiBags_ConfigChanged", function(_, key)
		if key == "small" then self:UpdateWidget() end
	end)
	self:UpdateWidget()
end

function mod:OnDisable()
	if self.widget then self.widget:Hide() end
end

function mod:OnBagFrameCreated(bag)
	if bag.bagName == "Backpack" then
		self.parent = bag:GetFrame()
		self:UpdateWidget()
	end
end

local function CreateWidget(frame, name, height)
	local widget = CreateFrame("Frame", addonName .. name, frame, name .. "Template")
	widget:UnregisterAllEvents()
	widget:SetHeight(height)
	widget:EnableMouse(true)
	frame:AddBottomWidget(widget, "RIGHT", 50, nil, 13, 0)
	local overlay = CreateFrame("Frame", nil, widget)
	overlay:SetAllPoints()
	overlay:SetFrameLevel(widget:GetFrameLevel() + 10)
	overlay:EnableMouse(true)
	overlay:SetScript("OnEnter", function(ov)
		local crossChar = addon:GetModule("CrossCharacter", true)
		if crossChar and crossChar:IsEnabled() then
			GameTooltip:SetOwner(ov, "ANCHOR_TOPLEFT")
			GameTooltip:ClearLines()
			GameTooltip:AddLine(L["Money"], 1, 1, 1)
			crossChar:AddMoneyTooltip(GameTooltip)
			GameTooltip:Show()
		end
	end)
	overlay:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	frame:EnableBackgroundDrag(overlay)
	return widget
end

function mod:UpdateWidget()
	if not self.parent then return end
	local small = self.db.profile.small
	local name = small and "SmallMoneyFrame" or "MoneyFrame"
	if not self[name] then
		self[name] = CreateWidget(self.parent, name, small and 13 or 19)
	end
	if self.widget and self.widget ~= self[name] then self.widget:Hide() end
	self.widget = self[name]
	self.widget:Show()
end

function mod:GetOptions()
	return {
		small = {
			name = L["Small money display"],
			desc = L["Use smaller coins and numbers in the backpack."],
			type = "toggle",
			order = 10,
		},
	}, addon:GetOptionHandler(self)
end
