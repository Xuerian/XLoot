local addon, L = XLoot:NewModule("Group")
XLootGroup = addon
local opt, anchor, mouse_focus, Skinner
local rolls = {}
local auto_rolled = {}
local pending_rolls = {}
local closed_early = {}
local drop_to_roll = {}
local FakeHistory
local fake_seq = 0
local GetLootRollItemInfo, GetLootRollItemLink, GetLootRollTimeLeft, RollOnLoot, UnitGroupRolesAssigned, print, string_format
	= GetLootRollItemInfo, GetLootRollItemLink, GetLootRollTimeLeft, RollOnLoot, UnitGroupRolesAssigned, print, string.format
-- C_LootHistory is nil on some Classic builds, so indexing it at file load would crash the module.
local HistoryGetItem = C_LootHistory and C_LootHistory.GetItem
local HistoryGetPlayerInfo = C_LootHistory and C_LootHistory.GetPlayerInfo
local HistoryGetNumItems = C_LootHistory and C_LootHistory.GetNumItems
-- Retail only, added in 10.1.0. Nil on Classic.
local HistoryGetSortedInfoForDrop = C_LootHistory and C_LootHistory.GetSortedInfoForDrop
local HistoryGetAllEncounterInfos = C_LootHistory and C_LootHistory.GetAllEncounterInfos
local HistoryGetSortedDropsForEncounter = C_LootHistory and C_LootHistory.GetSortedDropsForEncounter
local HistoryGetTime = C_LootHistory and C_LootHistory.GetLootHistoryTime
local CanEquipItem, IsPawnUpgrade, FancyPlayerName, SafeSetFont = XLoot.CanEquipItem, XLoot.IsPawnUpgrade, XLoot.FancyPlayerName, XLoot.SafeSetFont
local IsIlvlUpgrade, IsNewAppearance, TimeFractionColor = XLoot.IsIlvlUpgrade, XLoot.IsNewAppearance, XLoot.TimeFractionColor
local Skin = XLoot.Skin
local RollFramePrototype, FitRoll
-- Defined in the retail roll-status block, used above it.
local HoldForResult, MatchOpenDrops
local AWAIT_TIMEOUT = 360 -- seconds, past the longest retail roll window
local BIND_GRACE = 10

local BUILD_NUMBER = select(4, GetBuildInfo())
local IS_RETAIL = XLoot.IS_RETAIL_ENGINE
local HAS_DROP_HISTORY = IS_RETAIL and HistoryGetSortedInfoForDrop and true or false
local BUILD_HAS_DISENCHANT = not IS_RETAIL and BUILD_NUMBER >= 30300
local HAS_TRANSMOG = IS_RETAIL
local GetAtlasInfo = C_Texture and C_Texture.GetAtlasInfo
local MODERN_ART = IS_RETAIL and GetAtlasInfo and GetAtlasInfo('lootroll-toast-icon-transmog-up') and true or false
local BUTTON_GAP = 2

local GetItemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
local GetDetailedItemLevelInfo = C_Item and C_Item.GetDetailedItemLevelInfo or GetDetailedItemLevelInfo
local GetItemInfoInstant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
local issecret = issecretvalue

local ENUM_LOOT_GROUP = Enum and Enum.LootMethod and Enum.LootMethod.Group
local ENUM_LOOT_NEEDBEFOREGREED = Enum and Enum.LootMethod and Enum.LootMethod.Needbeforegreed

-- The string GetLootMethod() global is gone on modern Classic/retail builds. Prefer the C_PartyInfo enum, fall back to the global.
local function RollBasedLootMethod()
	if ENUM_LOOT_GROUP and C_PartyInfo and C_PartyInfo.GetLootMethod then
		local method = C_PartyInfo.GetLootMethod()
		return method == ENUM_LOOT_GROUP or method == ENUM_LOOT_NEEDBEFOREGREED
	end
	if GetLootMethod then
		local method = GetLootMethod()
		return method == 'group' or method == 'needbeforegreed'
	end
	return false
end

local defaults = {
	profile = {
		role_icon = true,
		win_icon = false,
		show_undecided = false,
		show_time_remaining = false,
		text_ilvl = false,
		roll_urgency = false,

		roll_highlight = false,
		roll_highlight_upgrade = true,
		roll_highlight_newlook = true,

		auto_roll = false,
		auto_roll_need = false,
		auto_roll_rules = {},

		equip_prefix = true,
		prefix_equippable = "*",
		prefix_upgrade = "+",

		roll_button_size = 28,
		roll_width = 325,
		hide_transmog = false,
		roll_color_backdrop = { 0, 0, 0, .9 },

		font = STANDARD_TEXT_FONT,
		font_flag = "OUTLINE",

		roll_anchor = {
			direction = 'up',
			spacing = 2,
			offset = 0,
			visible = true,
			draggable = true,
			scale = 1.0,
			x = UIParent:GetWidth() * .75,
			y = UIParent:GetHeight() * .4
		},

		roll_status = true,
		track_all = false,
		track_player_roll = false,
		track_by_threshold = true,
		track_threshold = 3,

		expire_won = 20,
		expire_lost = 10
	}
}

opt = defaults.profile

local eframe = CreateFrame("Frame")
function addon:OnInitialize()
	self:InitializeModule(defaults, eframe)
	opt = self.db.profile
	XLootGroup.opt = opt
	XLoot:SetSlashCommand("xlg", self.SlashHandler)
end

-- GroupLootFrame1..N are UIParent frames merely anchored into GroupLootContainer, so hiding the container never suppressed them and only broke bonus rolls, which do anchor into that container. Hide the frames directly, and hook Show since a reload or zone-in rebuilds them outside START_LOOT_ROLL.
local function HideRollFrame(frame)
	frame:Hide()
	-- Route through RemoveFrame so the invisible layout container self-collapses, without ever hooking its Show.
	if GroupLootContainer and GroupLootContainer_RemoveFrame then
		GroupLootContainer_RemoveFrame(GroupLootContainer, frame)
	end
end

local roll_ui_hooked = false
local function SuppressDefaultRollUI()
	for i = 1, (NUM_GROUP_LOOT_FRAMES or 4) do
		local f = _G["GroupLootFrame"..i]
		if f then
			f:UnregisterAllEvents()
			HideRollFrame(f)
			if not roll_ui_hooked then
				hooksecurefunc(f, "Show", HideRollFrame)
			end
		end
	end
	-- Only mark hooked once the frames exist, or a call before Blizzard creates them would skip hooking for good.
	if _G["GroupLootFrame1"] then roll_ui_hooked = true end
end

function addon:OnEnable()
	eframe:RegisterEvent('START_LOOT_ROLL')
	eframe:RegisterEvent('MODIFIER_STATE_CHANGED')
	eframe:RegisterEvent('CONFIRM_LOOT_ROLL')

	if IS_RETAIL then
		eframe:RegisterEvent('CANCEL_LOOT_ROLL')
		eframe:RegisterEvent('CANCEL_ALL_LOOT_ROLLS')
		self:UpdateRetailStatusEvents()
	elseif C_LootHistory then
		eframe:RegisterEvent('LOOT_HISTORY_ROLL_CHANGED')
		eframe:RegisterEvent('LOOT_HISTORY_ROLL_COMPLETE')
		eframe:RegisterEvent('LOOT_ROLLS_COMPLETE')
	end

	UIParent:UnregisterEvent("START_LOOT_ROLL")
	UIParent:UnregisterEvent("CANCEL_LOOT_ROLL")
	SuppressDefaultRollUI()
	eframe:RegisterEvent('PLAYER_ENTERING_WORLD')

	Skinner = {}
	XLoot:MakeSkinner(Skinner, {
		anchor = { r = .4, g = .4, b = .4, a = .6, gradient = false },
		anchor_pretty = { r = .6, g = .6, b = .6, a = .8 },
		row = { gradient = false },
		item = { backdrop = false }
	}, 'row')

	anchor = XLoot.Stack:CreateStaticStack(function() return RollFramePrototype:New() end, L.anchor, opt.roll_anchor)
	anchor:SetFrameLevel(7)
	anchor:Scale(opt.roll_anchor.scale)
	addon.anchor = anchor

	Skinner:Skin(anchor, XLoot.opt.skin_anchors and 'anchor_pretty' or 'anchor')

	local fader = CreateFrame('Frame')
	local timer = 0
	fader:SetScript('OnUpdate', function(self, elapsed)
		if timer < 1 then
			timer = timer + elapsed
		else
			timer = 0
			local time = GetTime()
			if mouse_focus and mouse_focus.aexpire and (mouse_focus.aexpire - time) < 5 then
				mouse_focus.aexpire = time + 5
			end
			for i=#anchor.expiring,1,-1 do
				local frame = anchor.expiring[i]
				if frame.aexpire and time > frame.aexpire then
					anchor:Pop(frame)
					table.remove(anchor.expiring, i)
				end
			end
			if not next(anchor.expiring) then
				self:Hide()
			end
		end
	end)
	anchor.expiring = {}
	function anchor:Expire(frame, time)
		fader:Show()
		table.insert(self.expiring, frame)
		frame.aexpire = GetTime() + time
	end

	if IsInGroup() and (IS_RETAIL or RollBasedLootMethod()) then
		for i=1,300 do
			local time = GetLootRollTimeLeft(i)
			if time > 0 and time <  300000 then
				self:START_LOOT_ROLL(i, time, true)
			end
		end
	end
end

addon.bars = {}
local type_strings = {
	need = NEED,
	greed = GREED,
	disenchant = ROLL_DISENCHANT,
	pass = PASS
}
local rtypes = { [0] = 'pass', 'need', 'greed', 'disenchant' } -- Tekkub. Writing smaller addons than me since ever.

-- Roll-border highlight colors, matched to the (upgrade)/(new look) loot-row tags
local HIGHLIGHT_UPGRADE, HIGHLIGHT_NEWLOOK = { 30/255, 1, 0 }, { 102/255, 204/255, 1 }

local function RollBorderColor(link, r, g, b)
	if opt.roll_highlight and link and not (issecret and issecret(link)) then
		if opt.roll_highlight_upgrade and IsIlvlUpgrade(link) then
			return unpack(HIGHLIGHT_UPGRADE)
		elseif opt.roll_highlight_newlook and IsNewAppearance(link) then
			return unpack(HIGHLIGHT_NEWLOOK)
		end
	end
	return r, g, b
end

-- Transmog outranks Greed, so with Transmog hidden the Greed button rolls Transmog whenever the item offers it.
local function UpdateGreedAndTransmog(frame)
	local greed, transmog = frame.greed, frame.transmog
	local can_greed, can_transmog = frame.can_greed, frame.can_transmog
	local merged = transmog and opt.hide_transmog
	greed.roll_type = merged and can_transmog and 4 or nil
	greed.reason = not greed.roll_type and frame.reason_greed ~= 0 and frame.reason_greed or nil
	if merged then
		greed:Toggle(can_greed or can_transmog)
	else
		greed:Toggle(can_greed and not can_transmog)
	end
	if transmog then
		local pass = frame.pass
		local _, pass_to = pass:GetPoint(1)
		local _, transmog_to = transmog:GetPoint(1)
		-- Move Pass only within XLoot's own button chain, since a reskin can hang Greed or Transmog off Pass and the move would loop.
		if (pass_to == greed or pass_to == transmog) and transmog_to == greed then
			pass:ClearAllPoints()
			if frame.modern_buttons then
				pass:SetPoint('LEFT', merged and greed or transmog, 'RIGHT', BUTTON_GAP, 0)
			else
				pass:SetPoint('LEFT', merged and greed or transmog, 'RIGHT', 0, merged and 4 or 2)
			end
		end
		transmog:SetShown(not merged and pass:IsShown())
	end
end

-- Blizzard's bind confirm popup holds one roll, and a second one silently drops the first, which then times out as a pass (#101).
local confirm_order, confirm_type, confirm_at = {}, {}, {}
local confirm_shown, confirm_grace, confirm_blocked = nil, 0, false
local confirm_watch = CreateFrame('Frame')
confirm_watch:Hide()

local function ForgetConfirm(id)
	confirm_type[id] = nil
	confirm_at[id] = nil
	for i = #confirm_order, 1, -1 do
		if confirm_order[i] == id then table.remove(confirm_order, i) end
	end
	if confirm_shown == id then confirm_shown = nil end
end

local function OtherExclusivePopup(dialog)
	if dialog.exclusive and dialog.which ~= "CONFIRM_LOOT_ROLL" then confirm_blocked = true end
end

confirm_watch:SetScript('OnUpdate', function(self)
	local dialog = StaticPopup_FindVisible("CONFIRM_LOOT_ROLL")
	if dialog then
		-- Read the roll the popup really shows every frame, so a decline is pinned on the right roll.
		confirm_shown, confirm_grace = dialog.data, 0
		return
	end
	if GetTime() < confirm_grace then return end
	confirm_blocked = false
	StaticPopup_ForEachShownDialog(OtherExclusivePopup)
	-- Another exclusive popup closed ours, so that roll was replaced, not declined. Asking now would close that popup in turn.
	if confirm_blocked then
		confirm_shown = nil
		return
	end
	-- Closed without a confirm while showing this roll, so the player declined it. A replaced roll is no longer the one shown, so it stays queued.
	if confirm_shown then ForgetConfirm(confirm_shown) end
	while confirm_order[1] do
		local id = confirm_order[1]
		if GetLootRollTimeLeft(id) > 0 then
			confirm_shown = id
			confirm_grace = GetTime() + 1
			RollOnLoot(id, confirm_type[id])
			return
		end
		ForgetConfirm(id)
	end
	self:Hide()
end)

hooksecurefunc("ConfirmLootRoll", ForgetConfirm)

function addon:START_LOOT_ROLL(id, length, ongoing)
	-- Clear any stale marker so a recycled id can't auto-confirm a later manual roll.
	auto_rolled[id] = nil
	-- A recycled id's old bind popup would answer the new item, but one from this frame is another addon rolling this one.
	if ongoing ~= true and confirm_at[id] ~= GetTime() then
		ForgetConfirm(id)
		StaticPopup_Hide("CONFIRM_LOOT_ROLL", id)
	end
	local closed_at = closed_early[id]
	closed_early[id] = nil
	-- GetTime() holds still within a frame, so a cancel from earlier in this frame matches.
	if closed_at == GetTime() or GetLootRollTimeLeft(id) == 0 then return end

	local icon, name, count, quality, bop, need, greed, de, reason_need, reason_greed, reason_de, de_skill, can_transmog = GetLootRollItemInfo(id)
	-- Test with not, since == nil is a blocked operation on a secret name.
	if not name or (issecret and issecret(name)) then
		-- A secret name (tainted 12.0 roll) can never be built, but a nil one is only an uncached item, so retry once it loads.
		local link = GetLootRollItemLink(id)
		local itemid = link and not (issecret and issecret(link)) and GetItemInfoInstant(link)
		if itemid and pending_rolls[id] ~= itemid and Item then
			pending_rolls[id] = itemid
			Item:CreateFromItemID(itemid):ContinueOnItemLoad(function()
				-- A cancel or a newer roll on this id during the load makes this retry stale.
				if pending_rolls[id] ~= itemid then return end
				local remaining = GetLootRollTimeLeft(id)
				if remaining > 0 then addon:START_LOOT_ROLL(id, remaining, true) end
				pending_rolls[id] = nil
			end)
		end
		return
	end
	pending_rolls[id] = nil
	local link = GetLootRollItemLink(id)
	local r, g, b = C_Item.GetItemQualityColor(quality)

	if opt.auto_roll and link and not (issecret and issecret(link)) and not XLoot.GroupUsesMasterLoot() then
		local itemid = GetItemInfoInstant(link)
		local rule = itemid and opt.auto_roll_rules[itemid]
		if rule and (rule == 0
			or (rule == 2 and greed)
			or (rule == 1 and need and opt.auto_roll_need)
			or (rule == 3 and de)) then
			RollOnLoot(id, rule)
			auto_rolled[id] = true
			return
		end
	end

	local start = length
	-- The retail START_LOOT_ROLL event passes a lootHandle third, so only a literal true means ongoing.
	if ongoing == true then
		if not (issecret and issecret(quality)) and quality == 2 then
			length = 60000
		else
			length = 180000
		end
		-- Reload only knows remaining time, so the assumed total cannot be less than it
		if start > length then length = start end
	end
	length, start = length/1000, start/1000

	local frame = anchor:Push()
	rolls[id] = frame

	-- Push already showed the frame, so everything the bar's OnUpdate reads is set before any call that can throw.
	local bar = frame.bar
	bar.length = length
	bar.expires = GetTime() + start
	frame.link = link
	frame.rollid = id
	frame.rollended = nil
	frame.quality = quality
	frame.expires = bar.expires
	frame.over = nil
	frame.have_rolled = false
	frame.lead_type = 'pass'
	frame.drop_key = nil
	frame.roll_infos = nil
	frame.awaiting = nil
	frame.await_until = nil
	frame.bind_until = nil
	frame.redrawn = ongoing == true

	frame.need:Show()
	frame.greed:Show()
	if frame.disenchant then
		frame.disenchant:Show()
	end
	frame.pass:Show()
	frame.text_status:Hide()
	frame.text_status:SetText()
	frame.text_time:SetShown(opt.show_time_remaining)

	frame.need.texture_special:SetTexture()
	frame.greed.texture_special:SetTexture()

	if opt.equip_prefix then
		local canequip = CanEquipItem(link)
		local isupgrade = canequip and IsPawnUpgrade(link)
		if canequip or isupgrade then
			name = string_format("|cFF%s%s|r%s", isupgrade and "44FF22" or "BBBBBB", isupgrade and opt.prefix_upgrade or opt.prefix_equippable, name)
			if isupgrade then
				(need and frame.need or frame.greed).texture_special:SetTexture([[Interface\AddOns\Pawn\Textures\UpgradeArrow.tga]])
			end
		end
	end
	frame.need:Toggle(need)
	frame.can_greed, frame.can_transmog, frame.reason_greed = greed, can_transmog, reason_greed
	UpdateGreedAndTransmog(frame)
	if frame.disenchant then frame.disenchant:Toggle(de) end
	if frame.transmog then frame.transmog:Toggle(can_transmog) end

	frame.need:SetText()
	frame.greed:SetText()
	frame.pass:SetText()
	if frame.disenchant then frame.disenchant:SetText() end
	if frame.transmog then frame.transmog:SetText() end

	frame.need.reason = reason_need ~= 0 and reason_need or nil
	if frame.disenchant then
		frame.disenchant.reason = reason_de ~= 0 and reason_de or nil
		frame.disenchant.skill = de_skill ~= 0 and de_skill or nil
	end

	frame.text_bind:SetText(bop and '|cffff4422BoP' or '')
	frame.text_loot:SetText(name)
	local ilvl = not (issecret and issecret(link)) and GetDetailedItemLevelInfo(link)
	frame.text_ilvl:SetText(ilvl and ilvl > 1 and ilvl or nil)

	frame.text_loot:SetVertexColor(r, g, b)
	local br, bg, bb = RollBorderColor(link, r, g, b)
	frame.overlay:SetBorderColor(br, bg, bb)
	frame.icon_frame:SetBorderColor(br, bg, bb)
	bar:SetStatusBarColor(r, g, b, bar.fill_alpha)
	bar.base_r, bar.base_g, bar.base_b = r, g, b
	bar.base_br, bar.base_bg, bar.base_bb = br, bg, bb
	frame.icon:SetTexture(icon)

	bar:SetMinMaxValues(0, length)
	bar:SetValue(start)

	-- The history can list this drop before the roll starts, and no other roll may come in to trigger a drop update before this player's.
	if opt.roll_status and HAS_DROP_HISTORY then MatchOpenDrops() end

	return frame
end

function addon:CANCEL_LOOT_ROLL(id)
	auto_rolled[id] = nil
	pending_rolls[id] = nil
	ForgetConfirm(id)
	-- Blizzard's own roll frame closes the bind popup when its roll ends, and XLoot replaces that frame.
	StaticPopup_Hide("CONFIRM_LOOT_ROLL", id)
	local frame = rolls[id]
	local live = frame and not frame.over and not frame.awaiting and not frame.rollended
	-- Another addon can roll inside its own START_LOOT_ROLL handler, so this cancel can land before our bar exists.
	if not live and GetLootRollTimeLeft(id) > 0 then closed_early[id] = GetTime() end
	-- An over frame is owned by the fader, and popping it here would strand a stale expiry on the recycled frame.
	if frame and not frame.over then
		-- Retail cancels any roll but Need the moment you choose, and names the winner much later.
		if opt.roll_status and HAS_DROP_HISTORY then
			if not frame.awaiting then
				HoldForResult(frame)
				if not frame.drop_key then MatchOpenDrops(nil, frame) end
				-- A drop can outlast its encounter's window, so a bar that just rolled looks past it before giving up.
				if not frame.drop_key then MatchOpenDrops(nil, frame, true) end
			end
		else
			anchor:Pop(frame)
		end
	end
end

function addon:CANCEL_ALL_LOOT_ROLLS()
	wipe(auto_rolled)
	wipe(pending_rolls)
	wipe(confirm_order)
	wipe(confirm_type)
	wipe(confirm_at)
	confirm_shown = nil
	StaticPopup_Hide("CONFIRM_LOOT_ROLL")
	wipe(closed_early)
	wipe(drop_to_roll)
	for _, frame in pairs(rolls) do
		if not frame.over then
			anchor:Pop(frame)
		end
	end
end

function addon:PLAYER_ENTERING_WORLD()
	SuppressDefaultRollUI()
end

-- Rules change from shift-clicks outside the options dialog, so nudge AceConfig to redraw the live list.
local function NotifyOptions()
	local reg = LibStub("AceConfigRegistry-3.0", true)
	if reg then reg:NotifyChange("XLoot") end
end

function addon:CONFIRM_LOOT_ROLL(rollid, rtypeid)
	if auto_rolled[rollid] then
		ConfirmLootRoll(rollid, rtypeid)
		StaticPopup_Hide("CONFIRM_LOOT_ROLL", rollid)
		auto_rolled[rollid] = nil
		-- This popup replaced the one on screen, so that roll still needs asking.
		confirm_shown = nil
		return
	end
	if not confirm_type[rollid] then
		confirm_order[#confirm_order + 1] = rollid
	end
	confirm_type[rollid] = rtypeid
	confirm_at[rollid] = GetTime()
	confirm_shown = rollid
	confirm_watch:Show()
end

function addon.ToggleAutoRollRule(link, rtypeid)
	if rtypes[rtypeid] == nil or (issecret and issecret(link)) then return end
	local itemid = GetItemInfoInstant(link)
	if not itemid then return end
	local name = GetItemInfo(itemid) or link
	if opt.auto_roll_rules[itemid] == rtypeid then
		opt.auto_roll_rules[itemid] = nil
		print(L.auto_roll_removed:format(name))
	else
		opt.auto_roll_rules[itemid] = rtypeid
		print(L.auto_roll_saved:format(L["roll_type_"..rtypes[rtypeid]] or rtypes[rtypeid], name))
	end
	NotifyOptions()
end

function addon.ClearAutoRollRules()
	wipe(opt.auto_roll_rules)
	NotifyOptions()
end

function addon.AutoRollRulesText()
	local lines = {}
	for itemid, rtypeid in pairs(opt.auto_roll_rules) do
		local rtype = rtypes[rtypeid]
		lines[#lines+1] = ("%s: %s"):format(GetItemInfo(itemid) or ('item:'..itemid), rtype and (L["roll_type_"..rtype] or rtype) or '?')
	end
	if #lines == 0 then
		return L.auto_roll_none
	end
	table.sort(lines)
	return table.concat(lines, "\n")
end

local tidx = { [0] = 1, [3] = 2, [2] = 2, [1] = 3 }
-- History lists newest first and keeps finished rolls whose id was since reused, so only the first entry per id is current.
local seen_ids = {}
function addon:LOOT_HISTORY_ROLL_COMPLETE()
	local hid, frame, rollid, players, done, _ = 1, nil, nil, nil, nil, nil
	wipe(seen_ids)
	while true do
		rollid, _, players, done = HistoryGetItem(hid)
		-- Walk past rolls already painted, or a second roll finishing while the first bar is up gets no winner.
		if not rollid then
			return
		elseif not seen_ids[rollid] then
			seen_ids[rollid] = true
			if done and rolls[rollid] and not rolls[rollid].over then
				frame = rolls[rollid]
				break
			end
		end
		hid = hid+1
	end

	frame.over = true
	local top_type, top_roll, top_pid, top_is_me = 0, 0, nil, nil
	for j=1, players do
		local name, class, rtype, roll, is_winner, is_me = HistoryGetPlayerInfo(hid, j)
		-- A player who never chose reports no rollType, and tidx[nil] cannot be compared.
		local priority = rtype and rtype ~= 0 and tidx[rtype]
		if is_winner then
			-- 0 maps to no icon: an unknown winning type must draw nothing, not the last player's.
			top_type = rtype or 0
			top_pid = j
			top_is_me = is_me
			break
		elseif priority and priority >= tidx[top_type] and (not roll or roll > top_roll) then
			top_type = rtype
			-- Chosen but not yet rolled: keep top_roll a number or the next comparison throws.
			top_roll = roll or 0
			top_pid = j
		end
	end

	if top_pid then
		local name, class = HistoryGetPlayerInfo(hid, top_pid)
		local player, r, g, b = FancyPlayerName(name, class, opt)
		if opt.win_icon then
			local won_with = rtypes[top_type]
			if won_with == 'need' then
				player = [[|TInterface\Buttons\UI-GroupLoot-Dice-Up:16:16:-1:-1|t]]..player
			elseif won_with == 'greed' then
				player = [[|TInterface\Buttons\UI-GroupLoot-Coin-Up:16:16:-1:-2|t]]..player
			elseif won_with == 'disenchant' then
				player = [[|TInterface\Buttons\UI-GroupLoot-DE-Up:16:16:-1:-1|t]]..player
			end
		end
		frame.text_status:SetText(player)
		frame.text_status:SetTextColor(r, g, b)
		frame.bar.expires = GetTime()
		anchor:Expire(frame, top_is_me and opt.expire_won or opt.expire_lost)
	else
		frame.text_status:SetText(string_format('%s: %s', PASS, ALL))
		frame.text_status:SetTextColor(.7, .7, .7)
		frame.bar.expires = GetTime()
		anchor:Expire(frame, opt.expire_lost)
	end
	if frame and mouse_focus == frame then
		frame:OnEnter()
	end
end
addon.LOOT_ROLLS_COMPLETE = addon.LOOT_HISTORY_ROLL_COMPLETE

local rweights = { need = 3, greed = 2, disenchant = 2, pass = 1 }
function addon:LOOT_HISTORY_ROLL_CHANGED(hid, pid)
	local rollid, link, players, done = HistoryGetItem(hid)
	local frame = rolls[rollid]
	if not frame or frame.rollid ~= rollid or not frame:IsShown() or frame.over then
		return nil
	end

	local name, class, rtypeid, roll, winner, is_me = HistoryGetPlayerInfo(hid, pid)
	local rtype = rtypes[rtypeid]

	if is_me then
		if 	opt.track_all
			or (opt.track_player_roll and rtype ~= 'pass')
			or (opt.track_by_threshold and frame.quality >= opt.track_threshold) then
			frame.need:Hide()
			frame.greed:Hide()
			if frame.disenchant then frame.disenchant:Hide() end
			frame.pass:Hide()
			frame.text_status:Show()
			frame.have_rolled = true
		else
			anchor:Pop(frame)
			return
		end
	end

	if frame.have_rolled then
		local rtype = rtype == 'disenchant' and 'greed' or rtype
		-- rtype is nil until that player picks
		if rtype and rweights[rtype] >= rweights[frame.lead_type] then
			frame.lead_type = rtype
			local bracket, mtype = 0, nil
			for i=1, players do
				local _, _, ptype, _, _, is_me = HistoryGetPlayerInfo(hid, i)
				local ptype = rtypes[ptype == 3 and 2 or ptype]
				if ptype == rtype then
					bracket = bracket + 1
				end
				if is_me then
					mtype = ptype
				end
			end

			local r, g, b = .7, .7, .7
			if mtype == rtype then
				r, g, b = .2, 1, .1
			elseif mtype and mtype ~= 0 then
				r, g, b = 1, .2, .1
			end
			frame.text_status:SetText(string_format('%s: %s', type_strings[rtype], bracket))
			frame.text_status:SetTextColor(r, g, b)
		end

	else
		local bracket = 0
		for i=1, players do
			local _, _, thistype = HistoryGetPlayerInfo(hid, i)
			if thistype == rtypeid then
				bracket = bracket + 1
			end
		end
		local btn = frame[rtype]
		if btn then btn:SetText(bracket) end
	end

	if frame and mouse_focus == frame then
		frame:OnEnter()
	end
end

local retail_state_type
do
	local S = Enum and Enum.EncounterLootDropRollState
	if S then
		retail_state_type = {
			[S.NeedMainSpec] = 'need',
			[S.NeedOffSpec] = 'need',
			[S.Transmog] = 'transmog',
			[S.Greed] = 'greed',
			[S.Pass] = 'pass'
		}
	end
end

local NO_ROLL = Enum and Enum.EncounterLootDropRollState and Enum.EncounterLootDropRollState.NoRoll

local function DropKey(encounterID, lootListID)
	return (encounterID or 0) * 100000 + (lootListID or 0)
end

local function DropItemID(link)
	if not link or (issecret and issecret(link)) then return nil end
	return GetItemInfoInstant(link)
end

-- rollID and lootListID are unrelated ID spaces with no bridge, so drops join by item link.
-- Without bind a completed drop is never bound fresh, so a late winner cannot attach to an unrelated new roll.
local function ResolveRetailFrame(encounterID, lootListID, link, bind, player_state, only)
	local key = DropKey(encounterID, lootListID)
	local cached = drop_to_roll[key]
	if cached and rolls[cached.rollid] == cached then
		return cached
	end
	if not bind then return nil end
	local want = DropItemID(link)
	if not want then return nil end
	-- Only a held bar or one drawn mid-roll (a reload redraws rolls already answered) can own a drop the player already rolled on.
	local rolled = NO_ROLL and player_state and not (issecret and issecret(player_state)) and player_state ~= NO_ROLL
	-- Oldest match first so duplicate identical drops bind FIFO, and never rebind a completed frame.
	local best
	for id, frame in pairs(rolls) do
		-- /xlgd bars show real items, so a real drop of the same item must never bind to one.
		if not frame.drop_key and not frame.over and not (FakeHistory and FakeHistory.rolls[id]) and (not only or frame == only)
			and (frame.awaiting or frame.redrawn or not rolled)
			and DropItemID(frame.link) == want and (not best or id < best.rollid) then
			best = frame
		end
	end
	if best then
		best.drop_key = key
		drop_to_roll[key] = best
	end
	return best
end

local win_icons = {
	need = [[|TInterface\Buttons\UI-GroupLoot-Dice-Up:16:16:-1:-1|t]],
	greed = [[|TInterface\Buttons\UI-GroupLoot-Coin-Up:16:16:-1:-2|t]],
	transmog = [[|TInterface\MINIMAP\TRACKING\Transmogrifier:16:16:-1:-1|t]]
}

local function HideRollButtons(frame)
	frame.need:Hide()
	frame.greed:Hide()
	if frame.disenchant then frame.disenchant:Hide() end
	if frame.transmog then frame.transmog:Hide() end
	frame.pass:Hide()
	frame.text_status:Show()
end

function HoldForResult(frame)
	frame.awaiting = true
	-- A roll is decided when its timer runs out at the latest, so the bar waits at most a minute past that for a result.
	frame.await_until = frame.expires and math.min(GetTime() + AWAIT_TIMEOUT, frame.expires + 60) or GetTime() + AWAIT_TIMEOUT
	-- A first roller's own history update can land after the roll closes, so an unmatched bar gets a short wait for it.
	frame.bind_until = GetTime() + BIND_GRACE
	HideRollButtons(frame)
	frame.text_status:SetText(L.awaiting)
	frame.text_status:SetTextColor(.7, .7, .7)
	frame.bar.spark:Hide()
	frame.bar:SetValue(0)
	frame.text_time:SetText()
end

local function CompleteRetailDrop(frame, drop)
	if frame.over then return end
	frame.over = true
	frame.awaiting = nil
	HideRollButtons(frame)
	frame.bar.expires = GetTime()

	local winner = drop.winner
	if not winner or drop.allPassed then
		frame.text_status:SetText(string_format('%s: %s', PASS, ALL))
		frame.text_status:SetTextColor(.7, .7, .7)
		anchor:Expire(frame, opt.expire_lost)
	elseif issecret and (issecret(winner.playerName) or issecret(winner.playerClass)) then
		frame.text_status:SetText(UNKNOWN or '?')
		frame.text_status:SetTextColor(.7, .7, .7)
		anchor:Expire(frame, opt.expire_lost)
	else
		local player, r, g, b = FancyPlayerName(winner.playerName, winner.playerClass, opt)
		if opt.win_icon then
			local icon = win_icons[retail_state_type and retail_state_type[winner.state]]
			if icon then player = icon..player end
		end
		frame.text_status:SetText(player)
		frame.text_status:SetTextColor(r, g, b)
		anchor:Expire(frame, winner.isSelf and opt.expire_won or opt.expire_lost)
	end
	if mouse_focus == frame then frame:OnEnter() end
end

local function ShowRollCounts(frame)
	local need, greed, transmog, pass = 0, 0, 0, 0
	local infos = frame.roll_infos
	if infos and retail_state_type then
		for i = 1, #infos do
			local t = retail_state_type[infos[i].state]
			if t == 'need' then need = need + 1
			elseif t == 'greed' then greed = greed + 1
			elseif t == 'transmog' then transmog = transmog + 1
			elseif t == 'pass' then pass = pass + 1 end
		end
	end
	frame.need:SetText(need)
	frame.greed:SetText(opt.hide_transmog and greed + transmog or greed)
	if frame.transmog then frame.transmog:SetText(transmog) end
	frame.pass:SetText(pass)
end

-- Split out so the /xlgd harness can drive a preview without toggling the option on.
local function ProcessRetailDrop(encounterID, lootListID, only)
	if not HistoryGetSortedInfoForDrop then return end
	local drop = HistoryGetSortedInfoForDrop(encounterID, lootListID)
	if not drop then return end
	local completed = drop.winner or drop.allPassed
	local frame = ResolveRetailFrame(encounterID, lootListID, drop.itemHyperlink, not completed, drop.playerRollState, only)
	if not frame or frame.over then return end
	frame.roll_infos = drop.rollInfos

	if completed then
		CompleteRetailDrop(frame, drop)
		return
	end

	-- Held bars have no buttons left to count on, so track the current leader instead.
	if frame.awaiting then
		local leader = drop.currentLeader
		if leader and not (issecret and (issecret(leader.playerName) or issecret(leader.playerClass))) then
			local player, r, g, b = FancyPlayerName(leader.playerName, leader.playerClass, opt)
			if opt.win_icon then
				local icon = win_icons[retail_state_type and retail_state_type[leader.state]]
				if icon then player = icon..player end
			end
			frame.text_status:SetText(player)
			frame.text_status:SetTextColor(r, g, b)
		end
		if mouse_focus == frame then frame:OnEnter() end
		return
	end

	ShowRollCounts(frame)
	if mouse_focus and (mouse_focus == frame or mouse_focus.parent == frame) then
		mouse_focus:OnEnter()
	end
end

-- Blizzard lists a new drop with an encounter update and sends drop updates only as rolls come in.
function MatchOpenDrops(encounterID, frame, any_window)
	local want = frame and DropItemID(frame.link)
	if frame and not want then return end
	local encounters = HistoryGetAllEncounterInfos and HistoryGetSortedDropsForEncounter and HistoryGetAllEncounterInfos()
	if not encounters then return end
	local now = HistoryGetTime and HistoryGetTime()
	for i = 1, #encounters do
		local info = encounters[i]
		local enc = info.encounterID
		-- An encounter past its roll window holds only leftover drops, which would tie a bar to another roll's result.
		local closed = not any_window and now and info.duration > 0 and now - info.startTime > info.duration + BIND_GRACE
		if enc and (not encounterID or enc == encounterID) and not closed then
			local drops = HistoryGetSortedDropsForEncounter(enc)
			for j = 1, drops and #drops or 0 do
				local drop = drops[j]
				local key = drop.lootListKey or drop.lootListID
				if key and not (drop.winner or drop.allPassed) and (not want or DropItemID(drop.itemHyperlink) == want) then
					ProcessRetailDrop(enc, key, any_window and frame or nil)
				end
			end
		end
	end
end

function addon:LOOT_HISTORY_UPDATE_DROP(encounterID, lootListID)
	if opt.roll_status then
		ProcessRetailDrop(encounterID, lootListID)
	end
end

function addon.LOOT_HISTORY_UPDATE_ENCOUNTER(_, encounterID)
	if opt.roll_status then
		MatchOpenDrops(encounterID)
	end
end

function addon:LOOT_HISTORY_CLEAR_HISTORY()
	wipe(drop_to_roll)
	for _, frame in pairs(rolls) do
		frame.drop_key = nil
		frame.roll_infos = nil
		if frame.awaiting then anchor:Pop(frame) end
	end
end

function addon:UpdateRetailStatusEvents()
	if not IS_RETAIL or not HistoryGetSortedInfoForDrop then return end
	if opt.roll_status then
		eframe:RegisterEvent('LOOT_HISTORY_UPDATE_DROP')
		eframe:RegisterEvent('LOOT_HISTORY_UPDATE_ENCOUNTER')
		eframe:RegisterEvent('LOOT_HISTORY_CLEAR_HISTORY')
	else
		eframe:UnregisterEvent('LOOT_HISTORY_UPDATE_DROP')
		eframe:UnregisterEvent('LOOT_HISTORY_UPDATE_ENCOUNTER')
		eframe:UnregisterEvent('LOOT_HISTORY_CLEAR_HISTORY')
		-- No result can arrive once the events are gone, so held bars would sit until they time out.
		for _, frame in pairs(rolls) do
			frame.roll_infos = nil
			if frame.awaiting then anchor:Pop(frame) end
		end
	end
end

function addon:MODIFIER_STATE_CHANGED()
	if mouse_focus and mouse_focus:IsMouseOver() and mouse_focus.OnEnter then
		mouse_focus:OnEnter()
	end
end

function addon.SlashHandler(msg)
	if msg == 'reset' then
		anchor:Position()
	elseif msg == 'opt' or msg == 'options' then
		addon.ShowOptions()
	else
		addon.ToggleAnchors()
	end
end

function addon:UpdateAnchors()
	anchor:SetShown(opt.roll_anchor.visible)
end

function addon.ToggleAnchors()
	anchor:SetShown(not anchor:IsShown())
end

do
	local sf = string.format
	local function RollLine(name, class, roll, is_winner, is_me)
		local text, r, g, b, color = FancyPlayerName(name, class, opt)
		if roll ~= nil then
			if is_winner then
				color = '44ff22'
			elseif is_me then
				color = 'ff2244'
			else
				color = 'CCCCCC'
			end
			GameTooltip:AddLine(sf('   |cff%s%s|r  %s', color, roll, text), r, g, b)
		else
			GameTooltip:AddLine('   '..text, r, g, b)
		end
	end

	local function RollLines(list, hid)
		for _,pid in pairs(list) do
			local name, class, _, roll, is_winner, is_me = HistoryGetPlayerInfo(hid, pid)
			if not name then return nil end
			RollLine(name, class, roll, is_winner, is_me)
		end
	end

	local tneed, tgreed, tpass, trolls, tnone, table_sort
		= {}, {}, {}, {}, {}, table.sort
	local function rsort(a, b)
		a, b = trolls[a] or 0, trolls[b] or 0
		return a > b and true or false
	end

	local function AddIneligibleReason(button, r, g, b)
		if button.reason and _G["LOOT_ROLL_INELIGIBLE_REASON"..button.reason] then
			GameTooltip:AddLine(string_format(_G["LOOT_ROLL_INELIGIBLE_REASON"..button.reason], button.skill), r or .6, g or .6, b or .6)
			GameTooltip:Show()
		end
	end

	local function AddTooltipLines(self, show_all, show)
		if not (HistoryGetItem and HistoryGetPlayerInfo) then return end

		local rollid, hid = self.rollid, 1
		local hrollid, link, players, done
		while true do
			hrollid, link, players, done = HistoryGetItem(hid)
			if not hrollid then
				return
			elseif hrollid == rollid then
				break
			end
			hid = hid+1
		end

		local tneed, tgreed, tpass, tnone, trolls
			= wipe(tneed), wipe(tgreed), wipe(tpass), wipe(tnone), wipe(trolls)
		for pid=1, players do
			local _, _, rtype, roll = HistoryGetPlayerInfo(hid, pid)
			local t
			if rtype then
				if rtype == 0 then
					t = tpass
				elseif rtype == 1 then
					t = tneed
				elseif rtype == 2 or rtype == 3 then
					t = tgreed
				end
				trolls[pid] = roll
			else
				t = tnone
			end
			if t then
				t[#t+1] = pid
			end
		end

		table_sort(tneed, rsort)
		table_sort(tgreed, rsort)
		table_sort(tpass, rsort)

		if show_all then
			GameTooltip:AddLine('.', 0, 0, 0)
		end
		if #tneed ~= 0 and (show_all or show == 1) then
			GameTooltip:AddLine(NEED, .2, 1, .1)
			RollLines(tneed, hid)
		end
		if #tgreed ~= 0 and (show_all or (show == 2 or show == 3)) then
			GameTooltip:AddLine(GREED, .1, .2, 1)
			RollLines(tgreed, hid)
		end
		if #tpass ~= 0 and (show_all or show == 0) then
			GameTooltip:AddLine(PASS, .7, .7, .7)
			RollLines(tpass, hid)
		end
		if show_all and opt.show_undecided then
			GameTooltip:AddLine(L.undecided, .7, .3, .2)
			RollLines(tnone, hid)
		end

		GameTooltip:Show()
		return true
	end

	-- A nil state_type lists the undecided, the one state retail_state_type leaves out.
	local function RetailRollLines(infos, state_type, label, r, g, b)
		local listed = false
		for _, info in ipairs(infos) do
			if retail_state_type[info.state] == state_type
				and not (issecret and (issecret(info.playerName) or issecret(info.playerClass) or (info.roll and issecret(info.roll)))) then
				if not listed then
					GameTooltip:AddLine(label, r, g, b)
					listed = true
				end
				RollLine(info.playerName, info.playerClass, info.roll, info.isWinner, info.isSelf)
			end
		end
	end

	local function AddRetailTooltipLines(self, show_all, show)
		local infos = self.roll_infos
		if not infos or #infos == 0 then return end

		if show_all then
			GameTooltip:AddLine('.', 0, 0, 0)
		end
		if show_all or show == 1 then
			RetailRollLines(infos, 'need', NEED, .2, 1, .1)
		end
		if show_all or show == 4 or (show == 2 and opt.hide_transmog) then
			RetailRollLines(infos, 'transmog', TRANSMOGRIFY or 'Transmog', .9, .5, .9)
		end
		if show_all or show == 2 then
			RetailRollLines(infos, 'greed', GREED, .1, .2, 1)
		end
		if show_all or show == 0 then
			RetailRollLines(infos, 'pass', PASS, .7, .7, .7)
		end
		if show_all and opt.show_undecided then
			RetailRollLines(infos, nil, L.undecided, .7, .3, .2)
		end

		GameTooltip:Show()
	end

	local AddRollLines = IS_RETAIL and AddRetailTooltipLines or AddTooltipLines

	local RollButtonPrototype = XLoot.NewPrototype()
	do
		function RollButtonPrototype:OnClick()
			local parent = self.parent
			if IsShiftKeyDown() then
				-- Transmog has no rule type, so neither its button nor a Greed button rolling it sets a rule.
				if parent.link and rtypes[self.roll_type or self.type] then
					addon.ToggleAutoRollRule(parent.link, self.type)
				end
				return
			end
			-- A fresh choice replaces a queued bind confirm, so a later Pass is never re-asked as the old Greed.
			ForgetConfirm(parent.rollid)
			RollOnLoot(parent.rollid, self.roll_type or self.type)
		end

		function RollButtonPrototype:Toggle(status)
			if status then
				self:Enable()
				self:SetAlpha(1)
			else
				self:Disable()
				self:SetAlpha(.6)
			end
			self:GetNormalTexture():SetDesaturated(not status)
		end

		function RollButtonPrototype:OnEnter()
			mouse_focus = self
			GameTooltip:SetOwner(self, 'ANCHOR_TOPLEFT')
			AddRollLines(self.parent, false, self.type)
			if GameTooltip:NumLines() == 0 then
				local named = self.roll_type == 4 and self.parent.transmog or self
				GameTooltip:SetText(named.label, unpack(named.label_colors))
				GameTooltip:Show()
			end
			if self.reason then
				AddIneligibleReason(self, 1, .2, 0)
			end
		end

		function RollButtonPrototype:OnLeave()
			mouse_focus = nil
			GameTooltip:Hide()
		end

		function RollButtonPrototype:SetText(text)
			if text and text > 0 then
				self.text:SetText(text)
			else
				self.text:SetText()
			end
		end

		local path = [[Interface\Buttons\UI-GroupLoot-%s-%s]]
		local transmog_texture = [[Interface\MINIMAP\TRACKING\Transmogrifier]]
		local atlas_names = { Dice = 'need', Coin = 'greed', Transmog = 'transmog', Pass = 'pass' }

		function RollButtonPrototype:SetArt(modern)
			local tex = self.tex
			if modern then
				local atlas = 'lootroll-toast-icon-'..atlas_names[tex]
				self:SetNormalAtlas(atlas..'-up')
				self:SetHighlightAtlas(atlas..'-highlight', 'ADD')
				self:SetPushedAtlas(atlas..'-down')
				self:GetNormalTexture():SetVertexColor(1, 1, 1)
				self:GetHighlightTexture():SetAlpha(1)
				self.text:SetPoint('CENTER', 0, 0)
			else
				if tex == 'Transmog' then
					self:SetNormalTexture(transmog_texture)
					self:SetHighlightTexture(transmog_texture)
					self:SetPushedTexture(transmog_texture)
					self:GetHighlightTexture():SetAlpha(0.5)
				else
					self:SetNormalTexture(path:format(tex, 'Up'))
					if tex ~= 'Pass' then
						self:SetHighlightTexture(path:format(tex, 'Highlight'))
						self:SetPushedTexture(path:format(tex, 'Down'))
					else
						self:SetHighlightTexture(path:format(tex, 'Up'))
						self:GetNormalTexture():SetVertexColor(0.8, 0.7, 0.7)
						self:GetHighlightTexture():SetAlpha(0.5)
					end
				end
				-- An atlas leaves its texture coordinates behind, and Pass never had a pushed texture.
				if self.modern_art then
					if tex == 'Pass' and self.ClearPushedTexture then
						self:ClearPushedTexture()
					end
					for _, t in ipairs({ self:GetNormalTexture(), self:GetHighlightTexture(), self:GetPushedTexture() }) do
						t:SetTexCoord(0, 1, 0, 1)
					end
				end
				self.text:SetPoint('CENTER', self.text_x, self.text_y)
			end
			self.modern_art = modern
		end

		function RollButtonPrototype:New(parent, roll, label, tex, anchor_to, x, y, label_colors)
			local b = self:_New(CreateFrame('Button', nil, parent))
			b:SetPoint('LEFT', anchor_to, 'RIGHT', x, y)
			b.parent = parent
			b.tex = tex

			local texture_special = b:CreateTexture(nil, 'OVERLAY')
			texture_special:SetAllPoints(b)
			texture_special:SetAlpha(0.5)
			b.texture_special = texture_special

			local text = b:CreateFontString(nil, 'OVERLAY')
			b.text = text
			b.text_x, b.text_y = -x + 1, (tex == 'DE' or tex == 'Transmog') and -y + 2 or -y
			b:SetArt(false)

			b:SetScript('OnEnter', self.OnEnter)
			b:SetScript('OnLeave', self.OnLeave)
			b:SetScript('OnClick', self.OnClick)
			b:SetMotionScriptsWhileDisabled(true)
			b:Enable()
			b.type = roll
			b.label = label
			b.label_colors = label_colors

			b:ApplyOptions()

			return b
		end

		function RollButtonPrototype:ApplyOptions()
			SafeSetFont(self.text, opt.font, 12, opt.font_flag)
			self:SetWidth(opt.roll_button_size)
			self:SetHeight(opt.roll_button_size)
		end
	end

	-- Buttons move into the Modern layout only from XLoot's own chain, so a reskin's layout is left alone. The classic offsets must match the ones the buttons are created with.
	local function LayoutRollButtons(frame, modern)
		if (frame.modern_buttons or false) == modern then
			return
		end
		local need, greed, pass = frame.need, frame.greed, frame.pass
		local _, need_to = need:GetPoint(1)
		local _, greed_to = greed:GetPoint(1)
		if modern and (need_to ~= frame.icon_frame or greed_to ~= need) then
			return
		end
		frame.modern_buttons = modern
		local third = frame.transmog or frame.disenchant
		local gap = modern and BUTTON_GAP or 0
		need:ClearAllPoints()
		need:SetPoint('LEFT', frame.icon_frame, 'RIGHT', modern and 4 or 3, modern and 0 or -1)
		greed:ClearAllPoints()
		greed:SetPoint('LEFT', need, 'RIGHT', gap, modern and 0 or -2)
		if third then
			third:ClearAllPoints()
			third:SetPoint('LEFT', greed, 'RIGHT', gap, modern and 0 or 2)
		end
		pass:ClearAllPoints()
		pass:SetPoint('LEFT', third or greed, 'RIGHT', gap, modern and 0 or 2)
		need:SetArt(modern)
		greed:SetArt(modern)
		if third then
			third:SetArt(modern)
		end
		pass:SetArt(modern)
	end

	local function RollColor()
		return Skin.Color(opt, defaults.profile, Skinner:CurrentSkin(), 'roll_color_backdrop')
	end

	function FitRoll(frame)
		local skin = Skinner:CurrentSkin()
		local modern = skin.modern and true or false
		local overlay, icon_frame, bar = frame.overlay, frame.icon_frame, frame.bar
		if modern then
			local height = math.max(24, opt.roll_button_size + 2)
			local m = Skin.Modern(overlay, frame)
			frame:SetHeight(height)
			Skin.ShowBox(overlay, false)
			Skin.ShowBox(icon_frame, false)
			m.panel:SetColorTexture(RollColor())
			m.panel:Show()
			Skin.PaintFade(m, false, unpack(skin.lift_color))
			Skin.PlaceEdge(m, false)
			Skin.PaintEdge(m)
			icon_frame:SetSize(height - 4, height - 4)
			icon_frame:SetPoint('LEFT', Skin.EDGE + 4, 0)
			bar:ClearAllPoints()
			bar:SetPoint('TOPRIGHT')
			bar:SetPoint('BOTTOMRIGHT')
			bar:SetPoint('LEFT', icon_frame, 'RIGHT', 3, 0)
		else
			if frame.modern_on then
				frame:SetHeight(24)
				Skin.ShowBox(overlay, true)
				Skin.ShowBox(icon_frame, true)
				Skin.HideModern(overlay._modern)
				icon_frame:SetSize(28, 28)
				icon_frame:SetPoint('LEFT', 0, 0)
			end
			-- Only a custom color is painted, plus once more to undo one, so a reskin's own backdrop is left alone as it was before this option existed.
			local r, g, b, a = RollColor()
			local d = defaults.profile.roll_color_backdrop
			local custom = r ~= d[1] or g ~= d[2] or b ~= d[3] or a ~= d[4]
			if custom or frame.roll_painted then
				overlay:SetBackdropColor(r, g, b, a)
				frame.roll_painted = custom
			end
		end
		bar.fill_alpha = modern and .45 or .7
		Skin.ModernIcon(icon_frame, frame.icon, modern)
		LayoutRollButtons(frame, modern and MODERN_ART)
		frame.modern_on = modern
	end

	RollFramePrototype = XLoot.NewPrototype()
	function RollFramePrototype:OnEnter()
		mouse_focus = self
		GameTooltip:SetOwner(self.icon_frame, 'ANCHOR_TOPLEFT', 28, 0)
		GameTooltip:SetHyperlink(self.link)
		AddRollLines(self, true)
		if self.need.reason then
			AddIneligibleReason(self.need, 1, .2, 0)
		end
		if self.greed.reason and self.greed.reason ~= self.need.reason then
			AddIneligibleReason(self.greed, .8, .1, 0)
		end
		if self.disenchant and self.disenchant.reason then
			AddIneligibleReason(self.disenchant, .6, .05, 0)
		end
		if IsShiftKeyDown() then
			GameTooltip_ShowCompareItem()
		end
		if IsModifiedClick('DRESSUP') then
			ShowInspectCursor()
		else
			ResetCursor()
		end
	end

	function RollFramePrototype:OnLeave()
		mouse_focus = nil
		GameTooltip:Hide()
	end

	function RollFramePrototype:OnClick(button)
		if IsControlKeyDown() then
			DressUpItemLink(self.link)
		elseif IsShiftKeyDown() then
			-- Looked up per click so hooks added to ChatFrameUtil.InsertLink after load still run.
			local InsertLink = ChatFrameUtil and ChatFrameUtil.InsertLink or ChatEdit_InsertLink
			InsertLink(self.link)
		end
	end

	local max, min = math.max, math.min
	function RollFramePrototype:OnBarUpdate()
		local parent = self.parent
		if parent.over then
			self.spark:Hide()
			self:SetValue(0)
			parent.text_time:SetText()
			return
		end
		local time = GetTime()
		-- These timeouts close a held bar whose result never lands.
		if parent.awaiting then
			self.spark:Hide()
			self:SetValue(0)
			parent.text_time:SetText()
			if time > (parent.await_until or 0) or (not parent.drop_key and time > (parent.bind_until or 0)) then
				anchor:Pop(parent)
			end
			return
		end
		local status, result = pcall(GetLootRollTimeLeft, parent.rollid)
		if not status or result == 0 then
			-- Rolling closes the local roll, so a Need with no cancel event lands here.
			if opt.roll_status and HAS_DROP_HISTORY then
				HoldForResult(parent)
				if not parent.drop_key then MatchOpenDrops(nil, parent) end
				if not parent.drop_key then MatchOpenDrops(nil, parent, true) end
				return
			end
			local ended = parent.rollended
			if ended then
				if time - ended > 10 then
					anchor:Pop(parent)
				end
			else
				parent.rollended = time
			end
		end
		local remaining = self.expires - time
		if remaining < -4 then
			anchor:Pop(parent)
		else
			local now, length = max(remaining, -1), self.length
			local fraction = max(0, min(now / length, 1))
			if opt.roll_urgency and self.base_r then
				local ur, ug, ub = TimeFractionColor(fraction, self.base_r, self.base_g, self.base_b)
				self:SetStatusBarColor(ur, ug, ub, self.fill_alpha)
				-- The fill shrinks as time runs out, so redden the always-full row border too, ramping from the highlight color it started at.
				local pr, pg, pb = TimeFractionColor(fraction, self.base_br, self.base_bg, self.base_bb)
				self.parent.overlay:SetBorderColor(pr, pg, pb)
				self.parent.icon_frame:SetBorderColor(pr, pg, pb)
			end
			self.spark:SetPoint('CENTER', self, 'LEFT', fraction * self:GetWidth(), 0)
			self:SetValue(now)
			self.spark:Show()
			if opt.show_time_remaining then
				if remaining >= 0 then
					parent.text_time:SetText(sf('%.0f', max(0, remaining)))
					parent.text_time:Show()
				else
					parent.text_time:Hide()
				end
			end
		end
	end

	function RollFramePrototype:Popped()
		-- A hidden frame may never fire OnLeave, and a stale focus would open a tooltip on the recycled bar.
		if mouse_focus and (mouse_focus == self or mouse_focus.parent == self) then
			mouse_focus = nil
		end
		-- Roll ids are recycled, so a newer live roll may already own this id.
		if rolls[self.rollid] == self then
			rolls[self.rollid] = nil
		end
		if FakeHistory then
			FakeHistory.rolls[self.rollid] = nil
			FakeHistory.links[self.rollid] = nil
			FakeHistory.closed[self.rollid] = nil
			FakeHistory.late[self.rollid] = nil
			-- Fake entries shadow real history by index, so once no fake roll is live they all have to go.
			if not next(FakeHistory.rolls) then
				wipe(FakeHistory.items)
			end
		end
		if self.drop_key then
			if drop_to_roll[self.drop_key] == self then
				drop_to_roll[self.drop_key] = nil
			end
			if FakeHistory then FakeHistory.drops[self.drop_key] = nil end
			self.drop_key = nil
		end
	end

	function RollFramePrototype:New()
		local frame = self:_New(CreateFrame('Button', nil, UIParent))
		frame:SetFrameLevel(anchor:GetFrameLevel())
		frame:SetHeight(24)
		frame:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
		frame:SetScript('OnEnter', self.OnEnter)
		frame:SetScript('OnLeave', self.OnLeave)
		frame:SetScript('OnClick', self.OnClick)

		local overlay = CreateFrame('frame', nil, frame, BackdropTemplateMixin and "BackdropTemplate")
		overlay:SetFrameLevel(frame:GetFrameLevel())
		overlay:SetAllPoints()
		frame.overlay = overlay
		local skin = Skinner:Skin(overlay, 'row')

		local icon_frame = CreateFrame('Frame', nil, frame)
		icon_frame:SetPoint('LEFT', 0, 0)
		icon_frame:SetWidth(28)
		icon_frame:SetHeight(28)
		frame.icon_frame = icon_frame
		Skinner:Skin(icon_frame, 'item')

		local icon = icon_frame:CreateTexture(nil, 'BACKGROUND')
		icon:SetPoint('TOPLEFT', 3, -3)
		icon:SetPoint('BOTTOMRIGHT', -3, 3)
		icon:SetTexCoord(.07,.93,.07,.93)
		frame.icon = icon

		local bar = CreateFrame('StatusBar', nil, frame)
		bar:SetFrameLevel(frame:GetFrameLevel())
		local pad = skin.padding or 2
		bar:SetPoint('TOPRIGHT', -pad - 3, -pad - 3)
		bar:SetPoint('BOTTOMRIGHT', -pad - 3, pad + 3)
		bar:SetPoint('LEFT', icon_frame, 'RIGHT', -pad, 0)
		bar:SetStatusBarTexture(skin.bar_texture)
		bar:SetScript('OnUpdate', self.OnBarUpdate)
		bar.parent = frame
		frame.bar = bar
		table.insert(addon.bars, bar)

		local spark = bar:CreateTexture(nil, 'OVERLAY')
		spark:SetWidth(14)
		spark:SetHeight(38)
		spark:SetTexture([[Interface\CastingBar\UI-CastingBar-Spark]])
		spark:SetBlendMode('ADD')
		bar.spark = spark

		local bind = icon_frame:CreateFontString(nil, 'OVERLAY')
		bind:SetPoint('BOTTOM', 0, 1)
		frame.text_bind = bind

		local time = icon_frame:CreateFontString(nil, 'OVERLAY')
		time:SetPoint('CENTER', 0, 2)
		frame.text_time = time

		local ilvl = icon_frame:CreateFontString(nil, 'OVERLAY')
		ilvl:SetPoint('TOPLEFT', 3, -3)
		frame.text_ilvl = ilvl

		local n = RollButtonPrototype:New(frame, 1, NEED, 'Dice', icon_frame, 3, -1, {.2, 1, .1})
		local g = RollButtonPrototype:New(frame, 2, GREED, 'Coin', n, 0, -2, {.1, .2, 1})
		local d, t, third
		if HAS_TRANSMOG then
			t = RollButtonPrototype:New(frame, 4, (TRANSMOGRIFY or 'Transmog'), 'Transmog', g, 0, 2, {.9, .5, .9})
			third = t
		elseif BUILD_HAS_DISENCHANT then
			d = RollButtonPrototype:New(frame, 3, ROLL_DISENCHANT, 'DE', g, 0, 2, {.1, .2, 1})
			third = d
		else
			third = g
		end
		local p = RollButtonPrototype:New(frame, 0, PASS, 'Pass', third, 0, 2, {.7, .7, .7})
		frame.need, frame.greed, frame.disenchant, frame.transmog, frame.pass = n, g, d, t, p

		local status = frame:CreateFontString(nil, 'OVERLAY')
		status:SetHeight(16)
		status:SetJustifyH('LEFT')
		status:SetPoint('LEFT', icon_frame, 'RIGHT', 1, 0)
		status:SetPoint('RIGHT', p, 'RIGHT', 2, 0)
		frame.text_status = status

		local loot = frame:CreateFontString(nil, 'OVERLAY')
		loot:SetHeight(16)
		loot:SetJustifyH('LEFT')
		loot:SetPoint('LEFT', p, 'RIGHT', 3, -1)
		loot:SetPoint('RIGHT', frame, 'RIGHT', -5, 0)
		frame.text_loot = loot

		frame:ApplyOptions()

		return frame
	end

	function RollFramePrototype:ApplyOptions()
		self:SetWidth(opt.roll_width)
		FitRoll(self)

		-- Drop any urgency tint so turning the option off mid-roll restores the quality fill and highlight border.
		if self.bar.base_r then
			self.bar:SetStatusBarColor(self.bar.base_r, self.bar.base_g, self.bar.base_b, self.bar.fill_alpha)
			self.overlay:SetBorderColor(self.bar.base_br, self.bar.base_bg, self.bar.base_bb)
			self.icon_frame:SetBorderColor(self.bar.base_br, self.bar.base_bg, self.bar.base_bb)
		end

		self.need:ApplyOptions()
		self.greed:ApplyOptions()
		if self.disenchant then self.disenchant:ApplyOptions() end
		if self.transmog then self.transmog:ApplyOptions() end
		self.pass:ApplyOptions()
		UpdateGreedAndTransmog(self)
		if self.roll_infos and not self.over and not self.awaiting then
			ShowRollCounts(self)
		end

		SafeSetFont(self.text_ilvl, opt.font, 8, 'OUTLINE')
		SafeSetFont(self.text_bind, opt.font, 8, 'THICKOUTLINE')
		SafeSetFont(self.text_time, opt.font, 12, 'OUTLINE')
		SafeSetFont(self.text_status, opt.font, 12, opt.font_flag)
		SafeSetFont(self.text_loot, opt.font, 12, opt.font_flag)

		self.text_time:SetShown(opt.show_time_remaining)
		self.text_ilvl:SetShown(opt.text_ilvl)
	end
end

function addon:SkinUpdate()
	local skin = Skinner:CurrentSkin()
	local padding = skin.padding or 2
	local p, n = padding + 3, -padding - 3
	for _,bar in pairs(addon.bars) do
		if not skin.modern then
			bar:ClearAllPoints()
			bar:SetPoint('TOPRIGHT', n, n)
			bar:SetPoint('BOTTOMRIGHT', n, p)
			bar:SetPoint('LEFT', bar.parent.icon_frame, 'RIGHT', -padding, 0)
		end
		bar:SetStatusBarTexture(skin.bar_texture)
		local link = bar.parent.link
		if link and not (issecret and issecret(link)) then
			local r, g, b = C_Item.GetItemQualityColor(select(3, GetItemInfo(link)))
			local br, bg, bb = RollBorderColor(link, r, g, b)
			bar.parent.overlay:SetBorderColor(br, bg, bb)
			bar.parent.icon_frame:SetBorderColor(br, bg, bb)
		end
	end

end

function addon:ApplyOptions()
	opt = self.opt

	if not anchor then return end

	self:UpdateRetailStatusEvents()

	anchor:UpdateSVData(opt.roll_anchor)

	-- Leaving Modern runs before SkinUpdate, so a reskin that hooks SkinUpdate builds on the classic layout instead of having its work undone.
	if not Skinner:CurrentSkin().modern then
		for _, frame in pairs(anchor.children) do
			if frame.modern_on then
				FitRoll(frame)
			end
		end
	end
	self:SkinUpdate()

	anchor:Restack()

	for _,frame in pairs(anchor.children) do
		if frame.ApplyOptions then
			frame:ApplyOptions()
		end
	end
end


local preview_retail = {
	{ 249288, true, true, true, true },
	{ 258412, true, true, true, true },
	{ 193701, false, true, true, true },
	{ 249805, true, true, true, true },
	{ 249339, true, false, true, true },
	{ 260188, true, true, true, true },
	{ 249659, true, true, true, false },
	{ 249626, false, true, true, true }
}
local preview_classic = {
	{ 17204, true, true, true, true },
	{ 2244, false, true, true, true },
	{ 69818, false, false, true, false },
	{ 18332, false, true, false, true },
	{ 14256, false, false, true, true }
}
-- Forever runs the retail engine, but its server never resolves the retail items.
local preview_sets = IS_RETAIL and { preview_retail, preview_classic } or { preview_classic }
-- Prime the item cache so the preview links resolve
for _, set in ipairs(preview_sets) do
	for _, t in ipairs(set) do
		GetItemInfo(t[1])
	end
end

local function PreviewLoot()
	for _, set in ipairs(preview_sets) do
		local ready = {}
		for _, t in ipairs(set) do
			if GetItemInfo(t[1]) then ready[#ready+1] = t end
		end
		if #ready > 0 then return ready end
	end
	return {}
end

local init, tests, links, StartFakeRoll = false, {}, {}, nil

local deframe = CreateFrame('Frame')

function XLootGroup.TestSettings(msg)
	-- "/xlgd late" holds back history until after the click, the way a first roller sees it.
	local late = IS_RETAIL and type(msg) == 'string' and msg:lower():match('^%s*late%s*$') ~= nil
	local schedule = {}
	local type_index = { 'need', 'greed', 'disenchant', [0] = 'pass' }
	if not init then
		init = true
		local tick = 0
		deframe:SetScript('OnUpdate', function(self, elapsed)
			tick = tick + elapsed
			if tick > 1 then
				tick = 0
				local time = GetTime()
				for k,v in pairs(schedule) do
					if v[1] < time then
						local e = v
						schedule[k] = nil
						e[2]()
						e[3](unpack(e[4]))
					end
				end
			end
		end)

		FakeHistory = {
			rolls = {},
			links = {},
			items = {},
			drops = {},
			closed = {},
			late = {}
		}

		local function after(seconds, func, target, ...)
			table.insert(schedule, { GetTime() + seconds, func, target, {...} } )
		end

		-- Once the fake entries are gone this index is real history.
		local function changed(hid, pid)
			if not FakeHistory.items[hid] then return end
			addon:LOOT_HISTORY_ROLL_CHANGED(hid, pid)
		end

		-- An orphaned fake drop must never join a real roll of the same item and fake a winner onto it.
		local function updated(enc, list)
			local frame = drop_to_roll[DropKey(enc, list)]
			if frame and rolls[frame.rollid] == frame then
				ProcessRetailDrop(enc, list)
			end
		end

		-- Test overrides fall through to the real API for non-fake IDs, so /xlgd can't break live rolls
		local _GetLootRollItemInfo, _GetLootRollItemLink, _GetLootRollTimeLeft, _RollOnLoot,
			_UnitGroupRolesAssigned, _HistoryGetItem, _HistoryGetPlayerInfo, _HistoryGetSortedInfoForDrop
			= GetLootRollItemInfo, GetLootRollItemLink, GetLootRollTimeLeft, RollOnLoot,
			UnitGroupRolesAssigned, HistoryGetItem, HistoryGetPlayerInfo, HistoryGetSortedInfoForDrop

		function GetLootRollItemInfo(id)
			if FakeHistory.rolls[id] then return unpack(FakeHistory.rolls[id]) end
			return _GetLootRollItemInfo(id)
		end

		function GetLootRollItemLink(id)
			if FakeHistory.links[id] then return FakeHistory.links[id] end
			return _GetLootRollItemLink(id)
		end

		function GetLootRollTimeLeft(id)
			if FakeHistory.rolls[id] then return FakeHistory.closed[id] and 0 or 1 end
			return _GetLootRollTimeLeft(id)
		end

		function RollOnLoot(rollid, rtypeid)
			if not FakeHistory.rolls[rollid] then
				return _RollOnLoot(rollid, rtypeid)
			end
			if IS_RETAIL then
				if FakeHistory.closed[rollid] then return end
				-- The game cancels every choice but Need, which only zeroes the time left.
				FakeHistory.closed[rollid] = true
				if rtypeid ~= 1 then addon:CANCEL_LOOT_ROLL(rollid) end
				local arrive = FakeHistory.late[rollid]
				FakeHistory.late[rollid] = nil
				if arrive then arrive(rtypeid) end
				return
			end
			FakeHistory.items[1].players[1][3] = rtypeid
			changed(1, 1)
		end

		function UnitGroupRolesAssigned(player)
			local real = _UnitGroupRolesAssigned(player)
			if real and real ~= 'NONE' then return real end
			local s = math.random(1, 3)
			return s == 1 and "HEALER" or s == 2 and "DAMAGER" or "TANK"
		end

		function HistoryGetItem(hid)
			if FakeHistory.items[hid] then return unpack(FakeHistory.items[hid].item) end
			return _HistoryGetItem and _HistoryGetItem(hid)
		end

		function HistoryGetPlayerInfo(hid, pid)
			if FakeHistory.items[hid] then return unpack(FakeHistory.items[hid].players[pid]) end
			return _HistoryGetPlayerInfo and _HistoryGetPlayerInfo(hid, pid)
		end

		function HistoryGetSortedInfoForDrop(encounterID, lootListID)
			local drop = FakeHistory.drops[DropKey(encounterID, lootListID)]
			if drop then return drop end
			return _HistoryGetSortedInfoForDrop and _HistoryGetSortedInfoForDrop(encounterID, lootListID)
		end

		function StartFakeRoll(item, variant, delayed)
			local fake = {}

			local iname, ilink, iquality, _, _, _, _, _, _, itex = GetItemInfo(item[1])

			-- count up from a high base so fake ids never collide with real loot-roll ids
			fake_seq = fake_seq + 1
			local rollid = 1000000 + fake_seq

			fake.item = { rollid, ilink, 5, false, nil, false }
			fake.players = {
				{ UnitName("player"), select(2, UnitClass('player')), nil, nil, false, true },
				{ 'Player1', 'MAGE', nil, nil, false, false },
				{ 'Player2', 'PRIEST', nil, nil, false, false },
				{ 'Player3', 'WARRIOR', nil, nil, false, false },
				{ 'Player4', 'SHAMAN', nil, nil, false, false }
			}
			FakeHistory.rolls[rollid] = { itex, iname, 1, iquality, item[2], item[3], item[4], item[5], 0, 0, 0, 0, IS_RETAIL and random(1, 2) == 2 or nil }
			FakeHistory.links[rollid] = ilink

			table.insert(FakeHistory.items, 1, fake)

			local fake_frame = addon:START_LOOT_ROLL(rollid, random(20000, 40000), true)
			-- No frame means Popped never runs for this id, stranding the entries that shadow real history.
			if not fake_frame then
				FakeHistory.rolls[rollid], FakeHistory.links[rollid] = nil, nil
				table.remove(FakeHistory.items, 1)
				return
			end
			if not IS_RETAIL then
				after(5, function() fake.players[2][3] = 0 end, changed, 1, 2)
				after(7, function() fake.players[3][3] = 2 end, changed, 1, 3)
				after(9, function() fake.players[4][3] = 3 end, changed, 1, 4)
				after(11, function() fake.players[5][3] = 1 end, changed, 1, 5)
			else
				local S = Enum and Enum.EncounterLootDropRollState
				if S and fake_frame then
					local enc, list = 88888, rollid
					local key = DropKey(enc, list)
					local drop = { lootListID = list, itemHyperlink = ilink, rollInfos = {}, allPassed = false }
					local infos = drop.rollInfos
					if delayed then
						-- Every third bar never gets an update, so it shows the unmatched bar closing after its short wait.
						FakeHistory.late[rollid] = variant % 3 ~= 0 and function(rtypeid)
							local mine = ({ [0] = S.Pass, [1] = S.NeedMainSpec, [2] = S.Greed, [4] = S.Transmog })[rtypeid] or S.Greed
							local me = { playerName = UnitName("player"), playerClass = select(2, UnitClass('player')), state = mine, roll = rtypeid ~= 0 and 71 or nil, isSelf = true }
							local rival = { playerName = 'Player2', playerClass = 'PRIEST', state = rtypeid == 0 and S.Greed or mine, roll = 88, isSelf = false }
							local winner = variant % 2 == 0 and rtypeid ~= 0 and me or rival
							after(2, function()
								-- Binds by hand rather than by link, so this fake drop can never reach a real bar.
								if rolls[rollid] ~= fake_frame or fake_frame.over then return end
								FakeHistory.drops[key] = drop
								fake_frame.drop_key = key
								drop_to_roll[key] = fake_frame
								infos[#infos+1] = me
							end, updated, enc, list)
							after(4, function() infos[#infos+1] = rival end, updated, enc, list)
							after(6, function()
								winner.isWinner = true
								drop.winner = winner
							end, updated, enc, list)
						end or nil
						return
					end
					FakeHistory.drops[key] = drop
					-- Bind up front so the fake drop resolves by cache and never scans real bars.
					fake_frame.drop_key = key
					drop_to_roll[key] = fake_frame
					if variant % 3 == 0 then
						after(3, function() infos[#infos+1] = { playerName = 'Player1', playerClass = 'MAGE', state = S.Pass } end, updated, enc, list)
						after(5, function() infos[#infos+1] = { playerName = 'Player2', playerClass = 'PRIEST', state = S.Pass } end, updated, enc, list)
						after(7, function() drop.allPassed = true end, updated, enc, list)
					else
						local me = { playerName = UnitName("player"), playerClass = select(2, UnitClass('player')), state = S.NeedMainSpec, roll = 71, isSelf = true }
						local rival = { playerName = 'Player2', playerClass = 'PRIEST', state = S.NeedMainSpec, roll = 88, isSelf = false }
						local winner = variant % 2 == 0 and me or rival
						after(3, function() infos[#infos+1] = { playerName = 'Player1', playerClass = 'MAGE', state = S.Greed, roll = 42 } end, updated, enc, list)
						after(5, function() infos[#infos+1] = rival end, updated, enc, list)
						after(7, function() infos[#infos+1] = me end, updated, enc, list)
						after(9, function()
							winner.isWinner = true
							drop.winner = winner
						end, updated, enc, list)
					end
				end
			end
		end

	end
	for i, item in ipairs(PreviewLoot()) do
		StartFakeRoll(item, i, late)
	end
end

XLoot:SetSlashCommand('xlgd', XLootGroup.TestSettings)


--@do-not-package@
-- /xlgbop puts two pretend BoP rolls on the roll bars, so the #101 confirm queue can be tested without a group.
do
	local bop_tests, test_seq = {}, 0
	local real_info, real_link, real_left, real_roll = GetLootRollItemInfo, GetLootRollItemLink, GetLootRollTimeLeft, RollOnLoot
	local type_names = { [0] = PASS, [1] = NEED, [2] = GREED, [3] = ROLL_DISENCHANT or 'Disenchant', [4] = TRANSMOGRIFY or 'Transmog' }

	local function finish(id, how)
		local t = bop_tests[id]
		if not t or t.done then return end
		t.done = how
		print(('XLoot /xlgbop: %s -> %s'):format(t.name, how))
		if IS_RETAIL then addon:CANCEL_LOOT_ROLL(id) end
	end

	GetLootRollItemInfo = function(id)
		local t = bop_tests[id]
		if t then return [[Interface\Icons\INV_Misc_QuestionMark]], t.name, 1, 3, true, true, true, false, 0, 0, 0, 0, false end
		return real_info(id)
	end

	GetLootRollItemLink = function(id)
		if bop_tests[id] then return 'item:6948' end
		return real_link(id)
	end

	GetLootRollTimeLeft = function(id)
		local t = bop_tests[id]
		if t then return t.done and 0 or math.max(0, (t.ends - GetTime()) * 1000) end
		return real_left(id)
	end

	RollOnLoot = function(id, rtype)
		local t = bop_tests[id]
		if not t then return real_roll(id, rtype) end
		if t.done then return end
		if rtype == 0 then return finish(id, PASS) end
		-- Stands in for the game: show the bind popup the way Blizzard's handler does, then run XLoot's handler.
		local dialog = StaticPopup_Show('CONFIRM_LOOT_ROLL', t.name)
		if dialog then dialog.data, dialog.data2 = id, rtype end
		addon:CONFIRM_LOOT_ROLL(id, rtype)
	end

	hooksecurefunc('ConfirmLootRoll', function(id, rtype)
		if bop_tests[id] then finish(id, (type_names[rtype] or tostring(rtype))..' (confirmed)') end
	end)

	XLoot:SetSlashCommand('xlgbop', function()
		for _, letter in ipairs({ 'A', 'B' }) do
			test_seq = test_seq + 1
			local id = 2000000 + test_seq
			bop_tests[id] = { name = 'Test BoP item '..letter..test_seq, ends = GetTime() + 60 }
			C_Timer.After(60, function() finish(id, 'timed out, which the game records as a Pass') end)
			addon:START_LOOT_ROLL(id, 60000)
		end
		print('XLoot /xlgbop: click Greed on both test bars quickly, then answer each popup that appears.')
	end)
end
--@end-do-not-package@

--@do-not-package@
-- The pre-Legion *_ShowAlert globals are gone, so drive the modern alert-system objects directly.
local function alert()
	local loot = PreviewLoot()
	local link = loot[1] and select(2, GetItemInfo(loot[random(1, #loot)][1]))
	local function try(name, ...)
		local sys = _G[name]
		if sys and sys.AddAlert then
			local ok, err = pcall(sys.AddAlert, sys, ...)
			if not ok then print('XLoot /xlga', name, err) end
		else
			print('XLoot /xlga: missing', name)
		end
	end
	try('LootAlertSystem', link, 1)
	try('LootUpgradeAlertSystem', link, 1, nil, 3, false, true)
	try('MoneyWonAlertSystem', random(1, 100000))
end

XLoot:SetSlashCommand('xlga', alert)

local AC = LibStub('AceConsole-2.0', true)
if AC then print = function(...) AC:PrintLiteral(...) end end
--@end-do-not-package@
