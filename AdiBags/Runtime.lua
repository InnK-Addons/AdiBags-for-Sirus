local addonName, addon = ...
local FW = InnKFW
local registry = FW and FW.Modules

local function NeedFramework()
	print(GetLocale() == "ruRU"
		and "AdiBags: обновите !InnK-Libs, отключите отдельный InnK-FW и перезагрузите интерфейс."
		or "AdiBags: update !InnK-Libs, disable standalone InnK-FW and reload the UI.")
end

if not (registry and registry.HasMethod and registry.Restart and registry:HasMethod("ListenFor")
	and registry:HasMethod("OnFor") and registry:HasMethod("OffFor") and registry:HasMethod("UnlistenFor")) then
	NeedFramework()
	return
end

local descriptor = FW:Addon(addonName, {
	sv = addonName .. "DB",
	version = GetAddOnMetadata(addonName, "Version"),
	api = "0.1",
})
if not descriptor.GetDatabase then
	NeedFramework()
	return
end

local settings = FW:Module("AdiBags.Settings", { title = OPTIONS or addonName, namespace = false })
local setReady = FW:Condition("@AdiBags.Ready", addonName)
local core = FW:Module("AdiBags.Core", {
	title = addonName,
	namespace = false,
	secure = true,
	requires = { settings.id, "@AdiBags.Ready" },
})
addon.core, addon.settings = core, settings
addon.name = addonName
addon.Emit = FW.Bus.Emit
addon.SendMessage = addon.Emit

local modules, ordered, byID = {}, {}, {}
local function IsEnabled(self)
	return self.active
end

local function SetEnabled(self, on)
	return FW:SetWanted(self.id, on)
end

local function Enable(self)
	return SetEnabled(self, true)
end

local function Disable(self)
	return SetEnabled(self, false)
end

function addon:IsEnabled()
	return core.active
end

function addon:Enable()
	return Enable(core)
end

function addon:Disable()
	return Disable(core)
end

function addon:NewModule(name, prototype)
	assert(not modules[name], "AdiBags: duplicate module " .. name)
	local m = FW:Module(addonName .. "." .. name, {
		namespace = false,
		requires = { core.id },
		secure = prototype ~= nil and prototype == self.bagProto,
	})
	m.name = addonName .. "_" .. name
	m.moduleName = name
	m.IsEnabled, m.Enable, m.Disable, m.SetEnabledState = IsEnabled, Enable, Disable, SetEnabled
	m.Debug = self.Debug
	m.SendMessage = m.Emit
	if type(prototype) == "table" then
		for k, v in pairs(prototype) do
			m[k] = v
		end
	end
	modules[name], byID[m.id] = m, m
	ordered[#ordered + 1] = m
	return m
end

function addon:GetModule(name, silent)
	local m = modules[name]
	if not m and not silent then
		error("AdiBags: unknown module " .. tostring(name), 2)
	end
	return m
end

function addon:IterateModules()
	return pairs(modules)
end

local function preference(m)
	local profile = addon.db.profile
	if m.isFilter then
		return profile.filters, m.filterName
	elseif m.isBag then
		return profile.bags, m.bagName
	end
	return profile.modules, m.moduleName
end

local function SyncWanted(m, enabled)
	enabled = not not enabled
	if registry:Get(m.id).wanted ~= enabled then
		SetEnabled(m, enabled)
	end
end

local function SyncProfile()
	SyncWanted(core, addon.db.profile.enabled)
	for i = 1, #ordered do
		local m = ordered[i]
		if m.UpgradeProfile then m:UpgradeProfile() end
		local prefs, key = preference(m)
		SyncWanted(m, prefs[key])
	end
end

local function WantedChanged(_, id, enabled)
	if id == core.id then
		addon.db.profile.enabled = enabled
	elseif byID[id] then
		local prefs, key = preference(byID[id])
		prefs[key] = enabled
	else
		return
	end
	if LibStub("AceConfigDialog-3.0").OpenFrames[addonName] then
		LibStub("AceConfigRegistry-3.0"):NotifyChange(addonName)
	end
end

function addon:Reconfigure()
	SyncProfile()
	if core.active and self.db.profile.enabled then
		registry:Restart(core.id)
	end
end

function addon:Batch(owner, key, delay, callback)
	local changes = {}
	local function flush()
		local batch = changes
		changes = {}
		callback(batch)
	end
	return function(_, value)
		if value == nil then return end
		if not next(changes) then
			owner:Timer(key, delay, flush)
		end
		changes[value] = true
	end
end

local legacy = LibStub("AceAddon-3.0"):NewAddon(addonName)
legacy:SetEnabledState(false)
legacy.GetModule, legacy.IterateModules, legacy.IsEnabled = addon.GetModule, addon.IterateModules, addon.IsEnabled

function legacy:GetClass(name)
	return addon:GetClass(name)
end

function legacy:RegisterFilter(...)
	return addon:RegisterFilter(...)
end

function legacy:OpenOptions(...)
	return addon:OpenOptions(...)
end

function settings:OnEnable()
	if not addon.db then
		addon.db = descriptor:GetDatabase()
		legacy.db = addon.db
		addon:OnInitialize()
		for i = 1, #ordered do
			local m = ordered[i]
			m.title = m.uiName or addon.L[m.moduleName]
			if m.OnInitialize then
				m:OnInitialize()
			end
		end
	end
	SyncProfile()
	self:Listen("InnKFW.WantedChanged", WantedChanged)
	self:Listen("InnKFW.ProfileChanged", function(_, id)
		if id == addonName then
			addon:OnProfileChanged()
		end
	end)
	self:Listen("AdiBags_ConfigChanged", addon:Batch(self, "config", 0.2, function(changes)
		addon:ConfigChanged(changes)
	end))
	self:On("PLAYER_ENTERING_WORLD", function() setReady(true) end)
	self:On("PLAYER_LEAVING_WORLD", function() setReady(false) end)
	addon:BindOptions()
	setReady(true)
end

function settings:OnDisable()
	setReady(false)
	addon:CloseOptions()
end

local AceEvent = LibStub("AceEvent-3.0")

function core:OnEnable()
	AceEvent.RegisterMessage(legacy, "AdiBags_UpdateAllButtons", function(topic)
		self:Emit(topic)
	end)
	self:Listen("AdiBags_BagFrameCreated", function(topic, bag)
		AceEvent.SendMessage(legacy, topic, bag)
	end)
	self:OnRelease(function() AceEvent.UnregisterAllMessages(legacy) end)
	self:Listen("AdiBags_BagUpdated", addon:Batch(self, "bags", 0.2, function(bags)
		self:Emit("AdiBags_BagsUpdated", bags)
	end))
	addon:OnEnable()
end

function core:OnDisable()
	addon:OnDisable()
end
