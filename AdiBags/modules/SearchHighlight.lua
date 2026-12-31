local addonName, addon = ...
if not addon.core then return end
local L = addon.L

--<GLOBALS
local _G = _G
local CreateFrame = _G.CreateFrame
local GetItemInfo = _G.GetItemInfo
local GetItemInfoInstant = _G.GetItemInfoInstant
local ipairs, pairs = _G.ipairs, _G.pairs
local tonumber, strtrim = _G.tonumber, _G.strtrim
--GLOBALS>

local mod = addon:NewModule("SearchHighlight")
mod.uiName = L["Item search"]
mod.uiDesc = L["Search bags by name, type, slot, quality, level or equipment set."]

local bags, preview = { widgets = {}, search = "" }, { widgets = {}, search = "" }
local overlays = {}
local scanner

local caseMap = { ["Ё"] = "е", ["ё"] = "е" }
if ("А"):lower() == "А" then
	local upper = "АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"
	local lower = "абвгдежзийклмнопрстуфхцчшщъыьэюя"
	for i = 1, #upper, 2 do
		caseMap[upper:sub(i, i + 1)] = lower:sub(i, i + 1)
	end
end

local function Lower(text)
	return text and text:lower():gsub("[\208\209][\128-\191]", caseMap) or ""
end

local tags = {
	n = "name", name = "name", ["имя"] = "name",
	t = "type", type = "type", slot = "type", ["тип"] = "type", ["слот"] = "type",
	l = "level", level = "level", lvl = "level", ilvl = "level", itemlevel = "level", ["илвл"] = "level", ["уровень"] = "level",
	r = "req", req = "req", rl = "req", reql = "req", reqlvl = "req",
	q = "quality", quality = "quality", ["качество"] = "quality",
	s = "set", set = "set", ["комплект"] = "set",
	tt = "tip", tip = "tip", tooltip = "tip", ["описание"] = "tip",
	id = "id",
}
local qualityNames = { [0] = "poor", "common", "uncommon", "rare", "epic", "legendary", "artifact", "heirloom" }
local qualities = {}
for i = 0, #qualityNames do
	qualities[i] = Lower(_G["ITEM_QUALITY" .. i .. "_DESC"])
end

local function QualityNumber(text)
	if text == "эпик" or text:find("^эпич") then
		return 4
	end
	for i = 0, #qualityNames do
		if qualityNames[i] == text or qualities[i] == text then
			return i
		end
	end
	for i = 0, #qualityNames do
		if qualities[i]:find(text, 1, true) or qualityNames[i]:find(text, 1, true) then
			return i
		end
	end
end

local material = { "cloth ткань", "leather кожа", "mail кольчуга", "plate латы" }
local bindings = {
	boe = _G.ITEM_BIND_ON_EQUIP, bop = _G.ITEM_BIND_ON_PICKUP, bou = _G.ITEM_BIND_ON_USE,
	boa = _G.ITEM_BIND_TO_ACCOUNT, bound = _G.ITEM_BIND_ON_PICKUP,
}

local allItems = Lower(_G.ITEMS)
local usableItems = Lower(_G.USABLE_ITEMS)
local unfit = _G.LibStub("Unfit-1.0", true)
local elvSearch = _G.LibStub("LibItemSearch-1.2-ElvUI", true)
if _G.QUESTS_LABEL then
	bindings[Lower(_G.QUESTS_LABEL)] = _G.ITEM_BIND_QUEST
end
if _G.ITEM_SOULBOUND then
	bindings[Lower(_G.ITEM_SOULBOUND)] = _G.ITEM_BIND_ON_PICKUP
end

local function ReadItem(button)
	local id, link = button.itemId, button.itemLink
	local name, _, quality, level, req, class, subclass, _, slot = GetItemInfo(link and not link:find("keystone:", 1, true) and link or id)
	if not name then
		return
	end
	local _, _, _, _, _, classID, subclassID = GetItemInfoInstant(id)
	local extra = ""
	if classID == 4 then
		extra = "armor броня доспехи " .. (material[subclassID] or "")
	elseif classID == 2 then
		extra = "weapon оружие"
	end
	return {
		id = id, link = link, name = Lower(name), quality = quality, level = level, req = req,
		subclass = subclass, slot = slot,
		type = Lower(class) .. " " .. Lower(subclass) .. " " .. Lower(_G[slot]) .. " " .. extra,
	}
end

local function ReadTooltip(item)
	if item.tip or not item.link then
		return item.tip or ""
	end
	if not scanner then
		scanner = CreateFrame("GameTooltip", addonName .. "SearchTooltip", _G.UIParent, "GameTooltipTemplate")
	end
	scanner:SetOwner(_G.UIParent, "ANCHOR_NONE")
	scanner:ClearLines()
	scanner.keystoneLink = nil
	local lines = {}
	if pcall(scanner.SetHyperlink, scanner, item.link) then
		for i = 1, scanner:NumLines() do
			local left = _G[addonName .. "SearchTooltipTextLeft" .. i]
			local right = _G[addonName .. "SearchTooltipTextRight" .. i]
			lines[i] = Lower(left and left:GetText()) .. " " .. Lower(right and right:IsShown() and right:GetText())
		end
	end
	scanner:Hide()
	item.tip = table.concat(lines, "\n")
	return item.tip
end

local function TooltipText(item)
	if item.tip == nil and item.link then
		item.pending = true
	end
	return item.tip or ""
end

local function ScanTooltip(button, item)
	local state = button.preview and preview or bags
	if button:IsVisible() and button.itemLink == item.link and state.items and state.items[item.link] == item then
		ReadTooltip(item)
		item.pending = nil
		mod:UpdateButton(nil, button)
	end
end

bags.enqueue, bags.cancel = addon:CreateWorkQueue(ScanTooltip, nil, mod)
preview.enqueue, preview.cancel = addon:CreateWorkQueue(ScanTooltip, nil, mod)

local function EquipmentSets()
	local sets = {}
	for i = 1, _G.GetNumEquipmentSets() do
		local name = _G.GetEquipmentSetInfo(i)
		local ids = name and _G.GetEquipmentSetItemIDs(name)
		if ids then
			local label = Lower(name)
			for _, id in pairs(ids) do
				sets[id] = sets[id] and (sets[id] .. "\n" .. label) or label
			end
		end
	end
	return sets
end

local function Compare(value, term, quality)
	if not value then
		return false
	end
	local n, op = quality or term.number, term.op
	if term.high then
		return value >= n and value <= term.high
	elseif op == ">=" or op == "=>" then
		return value >= n
	elseif op == "<=" or op == "=<" then
		return value <= n
	elseif op == ">" then
		return value > n
	elseif op == "<" then
		return value < n
	end
	return value == n
end

local function MatchesTerm(item, term, state)
	local field, value = term.field, term.value
	if field == "tip" then
		return TooltipText(item):find(value, 1, true)
	elseif field == "level" or field == "req" or field == "quality" or field == "id" then
		return term.number and Compare(item[field], term)
	elseif term.number then
		return Compare(item.level, term) or Compare(item.req, term) or (term.op == "" and not term.high and item.id == term.number)
	end
	if not field then
		if value == allItems or value == "items" then
			return true
		elseif value == usableItems or value == "usable" then
			return item.req and item.req <= _G.UnitLevel("player")
				and not (unfit and unfit:IsClassUnusable(item.subclass, item.slot))
		elseif term.quality and Compare(item.quality, term, term.quality) then
			return true
		elseif term.binding then
			return TooltipText(item):find(term.binding, 1, true)
		end
	end
	if (not field or field == "name") and item.name:find(value, 1, true) then
		return true
	end
	if (not field or field == "type") and item.type:find(value, 1, true) then
		return true
	end
	if not field or field == "set" then
		state.sets = state.sets or EquipmentSets()
		local names = state.sets[item.id]
		if names and names:find(value, 1, true) then
			return true
		end
		if elvSearch and item.link and (_G.ItemRackUser or _G.Wardrobe) then
			local ok, found = pcall(elvSearch.InSet, elvSearch, item.link, value)
			return ok and found
		end
	end
end

local function ParseTerm(word, field, negate)
	local prefix, body = word:match("^([!~]?)(.*)$")
	local tag, rest = body:match("^([^:<>!=]+):(.*)$")
	if not tag then
		tag, rest = body:match("^([^:<>!=]+)([<>=!].*)$")
	end
	local tagged = tag and tags[tag]
	if tagged then
		field, body = tagged, rest
	end
	local neg, op, value = body:match("^([!~]?)([<>=]*)(.*)$")
	if value == "" then
		return nil, field
	end
	local low, high = value:match("^(%d+)%-(%d+)$")
	local number = tonumber(low or value)
	if not tagged and not number and (field == "level" or field == "req" or field == "id") then
		field = nil
	end
	local quality = not number and ((not field and #value >= 3) or field == "quality") and QualityNumber(value)
	if not tagged and field == "quality" and not quality and (not number or number > #qualityNames) then
		field = nil
	end
	if field == "quality" then
		number = number or quality
	elseif field == "type" or field == "name" or field == "set" or field == "tip" then
		number = nil
	end
	return {
		field = field, value = value, op = op, number = number, high = tonumber(high),
		quality = quality, binding = bindings[value] and Lower(bindings[value]),
		negate = negate or prefix ~= "" or neg ~= "",
	}, field
end

local function Compile(text)
	local groups = {}
	text = text:gsub(":%s+", ":"):gsub("([!~<>=])%s+", "%1"):gsub("(%d)%s*%-%s*(%d)", "%1-%2")
	for group in text:gmatch("[^&]+") do
		local options = {}
		for phrase in group:gmatch("[^|]+") do
			local terms, field, negate = {}, nil, false
			for word in phrase:gmatch("%S+") do
				if word == "или" or word == "or" then
					if #terms > 0 then
						options[#options + 1] = terms
						terms = {}
					end
				elseif word == "нет" or word == "не" or word == "not" then
					negate = true
				else
					terms[#terms + 1], field = ParseTerm(word, field, negate)
					negate = false
				end
			end
			if #terms > 0 then
				options[#options + 1] = terms
			end
		end
		if #options > 0 then
			groups[#groups + 1] = options
		end
	end
	return groups
end

local function Matches(item, state)
	for _, options in ipairs(state.groups) do
		local matched
		for _, terms in ipairs(options) do
			matched = true
			for _, term in ipairs(terms) do
				if (not MatchesTerm(item, term, state)) ~= term.negate then
					matched = false
					break
				end
			end
			if matched then
				break
			end
		end
		if not matched then
			return false
		end
	end
	return true
end

local function IsMatch(button, state)
	local key = button.itemLink or button.itemId
	if not key or not button.itemId then
		return false
	end
	local match = state.results[key]
	if match == nil then
		local item = state.items[key] or ReadItem(button)
		if not item then
			return false
		end
		state.items[key] = item
		item.pending = nil
		match = Matches(item, state)
		if item.pending then
			state.enqueue(button, item)
			return false
		end
		state.results[key] = match
	end
	return match
end

function mod:UpdateButton(event, button)
	if button.container and button == button.container.ReagentSlot then
		return
	end
	local state = button.preview and preview or bags
	local overlay = overlays[button]
	if state.groups and not IsMatch(button, state) then
		if not overlay then
			overlay = button:CreateTexture(nil, "OVERLAY", nil, 7)
			overlay:SetAllPoints(button)
			overlay:SetTexture(0, 0, 0, 0.75)
			overlays[button] = overlay
		end
		overlay:Show()
	elseif overlay then
		overlay:Hide()
	end
end

local function Refresh(state)
	state.cancel()
	state.results = state.groups and {} or nil
	for _, widget in pairs(state.widgets) do
		local frame = widget:GetParent()
		if frame:IsVisible() then
			for id, button in pairs(frame.buttons) do
				if not button:IsStack() or button.slotId == id then
					local real = button:GetRealButton()
					if real and real:IsVisible() then
						mod:UpdateButton(nil, real)
					end
				end
			end
		end
	end
end

local function SearchEditBox_OnTextChanged(editBox)
	local state, text = editBox.searchState, editBox:GetText()
	local search = Lower(strtrim(text))
	if search == "" then
		editBox.clearButton:Hide()
	else
		editBox.clearButton:Show()
	end
	if search == state.search then
		return
	end
	state.search = search
	for _, widget in pairs(state.widgets) do
		if widget ~= editBox and widget:GetText() ~= text then
			widget:SetText(text)
		end
	end
	if search == "" then
		state.groups, state.items, state.sets = nil, nil, nil
	else
		state.groups = Compile(search)
		state.items = state.items or {}
	end
	Refresh(state)
end

local function SearchEditBox_OnEscapePressed(editBox)
	editBox:ClearFocus()
	editBox:SetText("")
	SearchEditBox_OnTextChanged(editBox)
end

local function CreateSearchBox(frame, name, state)
	local searchEditBox = CreateFrame("EditBox", name, frame, "InputBoxTemplate")
	searchEditBox.searchState = state
	searchEditBox:SetSize(120, 18)
	searchEditBox:SetAutoFocus(false)
	searchEditBox:SetPoint("TOPLEFT")
	searchEditBox:SetPoint("TOPRIGHT")
	searchEditBox:SetTextInsets(14, 20, 0, 0)
	searchEditBox:SetScript("OnEnterPressed", searchEditBox.ClearFocus)
	searchEditBox:SetScript("OnEscapePressed", SearchEditBox_OnEscapePressed)
	searchEditBox:SetScript("OnTextChanged", SearchEditBox_OnTextChanged)

	local searchIcon = searchEditBox:CreateTexture(nil, "OVERLAY")
	searchIcon:SetPoint("LEFT", 0, -2)
	searchIcon:SetSize(14, 14)
	searchIcon:SetTexture([[Interface\Common\UI-Searchbox-Icon]])
	searchIcon:SetVertexColor(0.6, 0.6, 0.6)

	local searchClearButton = CreateFrame("Button", nil, searchEditBox, "UIPanelButtonTemplate")
	searchClearButton:SetPoint("RIGHT")
	searchClearButton:SetSize(20, 20)
	searchClearButton:SetText("X")
	searchClearButton:Hide()
	searchClearButton:SetScript("OnClick", function()
		SearchEditBox_OnEscapePressed(searchEditBox)
	end)

	searchEditBox.clearButton = searchClearButton

	addon.SetupTooltip(searchEditBox, {
		L["Item search"],
		L["Search by name, type or slot."],
		L["Search by item or required level."],
		L["Search by quality, set, tooltip or ID."],
		L["Combine search terms."],
	}, "ANCHOR_TOPLEFT", 0, 8)

	frame:AddHeaderWidget(searchEditBox, -10, 120, -1)
	state.widgets[name] = searchEditBox
	if state.search ~= "" then
		searchEditBox:SetText(state.search)
	end
	return searchEditBox
end

function mod:OnBagFrameCreated(bag)
	if bag.bagName == "Backpack" and not self.widget then
		self.widget = CreateSearchBox(bag:GetFrame(), addonName .. "SearchFrame", bags)
	elseif bag.bagName == "Bank" and not self.bankWidget then
		self.bankWidget = CreateSearchBox(bag:GetFrame(), addonName .. "BankSearchFrame", bags)
	end
end

function mod:OnPreviewFrameCreated(event, frame)
	if not self.previewWidget then
		self.previewWidget = CreateSearchBox(frame, addonName .. "PreviewSearchFrame", preview)
	end
end

function mod:OnPreviewOpened()
	if self.previewWidget then
		SearchEditBox_OnEscapePressed(self.previewWidget)
	end
end

function mod:EQUIPMENT_SETS_CHANGED()
	for _, state in ipairs({ bags, preview }) do
		if state.sets then
			state.sets = nil
			Refresh(state)
		end
	end
end

function mod:OnEnable()
	addon:HookBagFrameCreation(self, "OnBagFrameCreated")
	self:Listen("AdiBags_PreviewFrameCreated", "OnPreviewFrameCreated")
	self:Listen("AdiBags_PreviewOpened", "OnPreviewOpened")
	self:Listen("AdiBags_UpdateButton", "UpdateButton")
	self:On("EQUIPMENT_SETS_CHANGED", "EQUIPMENT_SETS_CHANGED")
	local module = addon:GetModule("Preview", true)
	if module and module.frame then
		self:OnPreviewFrameCreated(nil, module.frame)
	end
	for _, state in ipairs({ bags, preview }) do
		for _, widget in pairs(state.widgets) do
			widget:Show()
		end
		if state.groups then
			Refresh(state)
		end
	end
end

function mod:OnDisable()
	for _, state in ipairs({ bags, preview }) do
		state.cancel()
		for _, widget in pairs(state.widgets) do
			widget:ClearFocus()
			widget:Hide()
		end
		state.sets = nil
	end
	for _, overlay in pairs(overlays) do
		overlay:Hide()
	end
end
