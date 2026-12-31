--[=[ This addon provides options for all modules.
Options are preferrably defined as "BetterOptions" tables, which functionally resemble AceOptionsTables but are much more concise.

The point of this abstraction layer is that I (Xuerian) wanted to use AceDB/AceConfig to present a more standard configuration dialog to users. I am, however, not satisfied with the conventions and limitations of it, so this is a attempt to provide both a more concise format (BetterOptions), and a more featureful intermediate options format (Finalize(...)) to support it.

--Follow up to Xuerian's comment above:
--(wheelbarrel00, current maintainer) I kept all of this. Ace is still the de facto
--standard, so users get a config dialog they already know how to use, and the
--BetterOptions/Finalize layer hides almost all of AceConfig's boilerplate and quirks.
--It has also aged well: when 10.0 replaced the old interface panel with the Settings
--canvas, this abstraction absorbed most of the churn and the module option tables
--below never had to change.

Methods:
Finalize(module_data, option_table)
- Compiles a AceOptionTable with extra features to a validating AceOptionTable by migrating extra data/metadata into option_metadata[current_option_table] so AceConfig doesn't brit a shick.
> module_data expects a table where t.name == "ModuleName" and t.addon = AddonTable
> option_table expects a "BetterOptions" option table

BetterOptions.Compile(better_option_table)
- Compiles BetterOptions tables to intermediate option tables which must be provided
to either a supporting option system or Finalize() for use as a validating AceOptionsTable
> better_option_table expects a "BetterOptions" option table
Start by defining your module options here in addon:OnEnable below other module options with the call XLootOptions:RegisterOptions("ModuleName", table), inside a if XLoot:GetModule(ModuleName, true) block.

XLootOptions:RegisterOptions(module_data, better_option_table)
- Registers a BetterOptions table with XLootOptions
> module_data and better_option_table follow BetterOptions.Compile and Finalize()

XLootOptions:RegisterAceOptionTable("ModuleName", ace_option_table)
- Registers a "normal" ace option table with no additional steps.
- Must provide get and set methods at least in the root group(s), as default get and set rely on Finalize()


Features/Finalize:
- Fill missing localization from XLootOptions.L[module_data.name][key|key_desc]
- Generate .values from {{ "key", "value" }, ...} .item tables and set them appropriately
- Get/Set from db key/subkey instead of key via .subtable[, .subkey]
- Propagate .defaults to child nodes
- Default type "toggle"
- "alpha" and "scale" types with automatic localization
- .requires = key and .requires_inverse = key

Features/BetterOptions:
- Nested tables with implied ordering and table values:
-- Basic structure: { "key", "type"[, arg1[, ...]] [, key = value[, ...]] }
-- Examples:
--  { "key", "toggle" }
--  { "key", option = "blah" }  ->  { "key", "toggle", option = "blah" }
--  { "key", "group", inline }  ->  key = { type = "group", inline = true }
--  { "key", "execute", func }  ->  key = { type = "execute", func = func }
--  { "key", "select", items }
--  { "key", "color", hasAlpha (defaults to true) }
--  { "key", "range", min, max, step, softMin, softMax, bigStep }
-- Automatic types:
--  Entry is just a "key":  "toggle"
--   "key"
--  t[2] is unset:  "toggle"
--   { "key" }
--  t[2] is a table:  "select"
--   { "key", {k, v} }
Please note that inline and non-inline groups do not mix well for AceConfigDialog. -]=]

local addon, L = XLoot:NewModule("Options")
addon.modules = {}

_G.XLootOptions = addon

local print = print

local function trigger(target, method, ...)
	local func = target[method]
	if type(func) == 'function' then
		func(target, ...)
	end
end

local function sizeof(t)
	local i = 0
	for k,v in pairs(t) do
		i=i+1
	end
	return i
end

local update_throttle, elapsed = CreateFrame("Frame"), 0
update_throttle:Hide()
update_throttle:SetScript("OnUpdate", function(self, delta)
	if elapsed > .1 then
		XLoot:ApplyOptions(true)
		elapsed = 0
		self:Hide()
	else
		elapsed = elapsed + delta
	end
end)

function addon:OnEnable()

	local option_metadata = {}
	addon.option_metadata = option_metadata

	local function path(info)
		local meta = option_metadata[info.option]
		local db = meta.module_data.addon.db.profile
		return meta.subtable and db[meta.subtable] or db, meta.subkey or info[#info], meta, db
	end

	local function get(info)
		local db, k, meta = path(info)
		if info.option.type == "color" then
			return unpack(db[k])
		elseif info.option.type == "select" and meta.items then
			for i,v in ipairs(meta.items) do
				if db[k] == v[1] then
					return i
				end
			end
		else
			return db[k]
		end
	end

	local function set(info, v, v2, v3, v4, ...)
		update_throttle:Show()
		local db, k, meta = path(info)
		if info.option.type == "color" then
			db[k][1] = v
			db[k][2] = v2
			db[k][3] = v3
			db[k][4] = v4
		elseif info.option.type == "select" and meta.items then
			db[k] = meta.items[v][1]
		else
			db[k] = v
		end
		if meta.module_data.OnChanged then
			meta.module_data.OnChanged(k, v, v2, v3, v4, ...)
		end
		if meta.must_reload_ui then
			print((L.message_reloadui_warning):format(meta.module_data.name, info.option.name))
		end
	end

	local function get_skin_color(info)
		local db, k, meta = path(info)
		return XLoot.Skin.Color(db, meta.module_data.addon.db.defaults.profile, XLoot.Skin.current, k)
	end

	local function near(x, y)
		return math.abs(x - y) < .005
	end

	local function skin_row_spacing()
		local frame = XLootFrame.skin and XLootFrame or XLootFakeFrame and XLootFakeFrame.skin and XLootFakeFrame
		return (frame and frame.skin or XLoot.Skin.current).row_spacing
	end

	-- The picker writes back an unchanged color, as on Cancel, and AceGUI's Classic picker returns alpha as 1 - (1 - a). So a near match of the shown color is ignored, and the skin's own color is stored as the default so it keeps following the skin.
	local function set_skin_color(info, r, g, b, a)
		local cr, cg, cb, ca = info.option.get(info)
		if near(r, cr) and near(g, cg) and near(b, cb) and near(a or 1, ca or 1) then
			return
		end
		local _, k, meta = path(info)
		local default = meta.module_data.addon.db.defaults.profile[k]
		local own = XLoot.Skin.current[k] or default
		if near(r, own[1]) and near(g, own[2]) and near(b, own[3]) and near(a or 1, own[4] or 1) then
			r, g, b, a = unpack(default)
		end
		set(info, r, g, b, a)
	end

	local function set_anchor(...)
		set(...)
		local db, k, meta = path(...)
		trigger(meta.module_data.addon, "UpdateAnchors")
	end

	local function values_from_items(info)
		local db, k, meta = path(info)
		local values = meta.values
		wipe(values)
		for i,v in ipairs(meta.items) do
			values[i] = v[2]
		end
		return values
	end

	local function requires(info)
		local db, k, meta, full_db = path(info)
		return ((meta.requires and (not full_db[meta.requires]) or false)
				or (meta.requires_inverse and full_db[meta.requires_inverse] or false))
	end

	local BetterOptions = {}
	local table_remove = table.remove

	function BetterOptions.Compile(set)
		for i,v in ipairs(set) do
			local t, key = BetterOptions.any_type(v)
			t.order = i
			set[key] = t
			set[i] = nil
		end
		return set
	end

	local BetterOptionsTypes = {}
	BetterOptions.types = BetterOptionsTypes
	function BetterOptions.any_type(t)
		if type(t) == 'string' then
			t = { t }
		end

		local key = table.remove(t, 1)
		t.type = table.remove(t, 1)
		if not t.type then
			t.type = "toggle"
		elseif type(t.type) == "table" then
			t.items, t.type = t.type, "select"
			-- Other positional arguments may be present
			table.insert(t, 1, "select")
		end

		if BetterOptionsTypes[t.type] then
			BetterOptionsTypes[t.type](t)
		end

		for i,v in ipairs(t) do
			t[i] = nil
		end

		return t, key
	end

	function BetterOptions.infer_db_path(t, offset)
		offset = offset or 0
		t.subtable = t.subtable or t[1+offset]
		t.subkey = t.subkey or t[2+offset]
	end


	function BetterOptionsTypes.group(t)
		t.args = t.args or t[1]
		if t.inline == nil then
			t.inline = (t[2] == nil and true or t[2])
		end

		if t.args then
			BetterOptions.Compile(t.args)
		end
	end

	function BetterOptionsTypes.toggle(t)
		BetterOptions.infer_db_path(t)
	end

	function BetterOptionsTypes.select(t)
		t.items = t.items or t[1]
		BetterOptions.infer_db_path(t, 1)
	end

	function BetterOptionsTypes.alpha(t)
		t.min = 0.0
		t.max = 1.0
		t.step = 0.1
		BetterOptions.infer_db_path(t)
	end

	function BetterOptionsTypes.scale(t)
		t.min = 0.1
		t.max = 2.0
		t.step = 0.1
		BetterOptions.infer_db_path(t)
	end

	function BetterOptionsTypes.color(t)
		if t.hasAlpha == nil and t[1] ~= nil then
			t.hasAlpha = t[1]
		else
			t.hasAlpha = true
		end
	end

	function BetterOptionsTypes.range(t)
		t.min = t.min or t[1]
		t.max = t.max or t[2]
		t.step = t.step or t[3]
		t.softMin = t.softMin or t[4]
		t.softMax = t.softMax or t[5]
		t.bigStep = t.bigStep or t[6]
	end

	function BetterOptionsTypes.execute(t)
		t.func = t.func or t[1]
	end

	function BetterOptionsTypes.description(t)
		t.width = t.width or "full"
		t.fontSize = t.fontSize or "medium"
	end

	addon.BetterOptions = BetterOptions
	addon.BetterOptionsTypes = BetterOptionsTypes

	local function Finalize(module_data, opts, key)
		local meta = option_metadata[opts]
		if not meta then
			meta = { module_data = module_data }
			option_metadata[opts] = meta
		end
		if not key then
			for k,v in pairs(opts) do
				Finalize(module_data, v, k)
			end
		else
			if opts.type == "alpha" or opts.type == "scale" then
				opts.name = opts.name or L[module_data.name][key] or L[key] or L[opts.type]
				opts.type = "range"
			end

			opts.name = opts.name or L[module_data.name][key] or L[key] or key
			opts.desc = opts.desc or L[module_data.name][key.."_desc"]

			if opts.type == "range" or opts.type == "input" then
				opts.desc = opts.desc and (opts.desc.."\n\n"..L.enter_to_save) or L.enter_to_save
			end

			meta.subtable, meta.subkey = opts.subtable, opts.subkey
			opts.subtable, opts.subkey = nil, nil

			if opts.requires or opts.requires_inverse then
				meta.requires, meta.requires_inverse = opts.requires, opts.requires_inverse
				opts.disabled = requires
				opts.requires, opts.requires_inverse = nil, nil
			end

			if opts.must_reload_ui then
				meta.must_reload_ui = true
				opts.must_reload_ui = nil
			end

			if opts.type == "select" and opts.items then
				opts.values = values_from_items
				meta.values = {}
				meta.items = opts.items
				opts.items = nil
			end

			if opts.args then
				if opts.defaults then
					for argk, argv in pairs(opts.args) do
						for defk, defv in pairs(opts.defaults) do
							if argv[defk] == nil then
								argv[defk] = defv
							end
						end
					end
					opts.defaults = nil
				end
				for k,v in pairs(opts.args) do
					Finalize(module_data, v, k)
				end

			elseif not opts.type then
				opts.type = "toggle"
			end
		end
		return opts
	end

	self.config = {
		type = "group",
		name = "XLoot",
		get = get,
		set = set,
		childGroups = "tab"
	}

	local function OnCoreChanged(k, v)
		if k == 'skin' then
			XLoot:ApplyOptions(true)
		elseif k == 'minimap_icon' then
			XLoot:UpdateMinimapIcon()
		end
	end

	local skins = {}
	local whatsnew_modes = {
		{ "popup", L.whatsnew_mode_popup },
		{ "chat", L.whatsnew_mode_chat },
		{ "none", L.whatsnew_mode_none },
	}
	local hover_outlines = {
		{ "quality", L.hover_outline_quality },
		{ "accent", L.hover_outline_accent },
		{ "none", L.hover_outline_none },
	}
	local options = Finalize({ name = "Core", addon =  XLoot, OnChanged = OnCoreChanged }, BetterOptions.Compile({
		{ "details", "description" },
		-- Narrowed so all four fit one row: AceConfigDialog frames are a fixed 170px each and the panel holds about 3.3 of them.
		{ "skin", "select", width = 0.9, values = function()
			wipe(skins)
			for k,v in pairs(XLoot.Skin.skins) do
				skins[k] = v.name
			end
			return skins
		end},
		{ "skin_anchors", "toggle", width = 0.75 },
		{ "tooltip_sell", "toggle", hidden = XLoot.IS_RETAIL_ENGINE },
		{ "value_coin_icons", "toggle", width = 0.75 },
		{ "minimap_icon", "toggle", width = 0.75 },
		{ "accent_color", "color", false, width = 0.9, requires_inverse = "accent_class", get = function() return XLoot:AccentColor() end, set = set_skin_color },
		{ "accent_class", "toggle", width = 0.9 },
		{ "hover_outline", hover_outlines, width = 0.9 },
		{ "whatsnew_mode", whatsnew_modes },
		{ "whatsnew_show", "execute", func = function() XLoot:ShowWhatsNew() end },
		{ "reset_defaults", "execute", confirm = true, func = function() addon:ResetProfile() end },
		{ "discord", "execute", func = function() XLoot:ShowDiscord() end },
	}))
	self.config.args = options

	function addon:RegisterAceOptionTable(module_name, option_table)
		options[module_name] = {
			type = "group",
			name = L[module_name].panel_title,
			desc = L[module_name].panel_desc,
			args = option_table,
			order = sizeof(options) + 1,
			inline = false
		}
	end

	function addon:RegisterOptions(module_data, option_table)
		-- Have to finalize here because Finalize needs to know what module we're in
		addon.modules[module_data.name] = module_data
		Finalize(module_data, BetterOptions.Compile(option_table))
		self:RegisterAceOptionTable(module_data.name, option_table)
	end

	local item_qualities = {}
	do
		for i=0, #ITEM_QUALITY_COLORS do
			local hex = select(4, C_Item.GetItemQualityColor(i))
			table.insert(item_qualities, { i, ("|c%s%s"):format(hex, _G["ITEM_QUALITY"..tostring(i).."_DESC"]) })
		end
	end

	local directions = {
		{ "up", L.up },
		{ "down", L.down }
	}

	local leftright = {
		{ "left", L.left },
		{ "right", L.right },
	}

	local LSM = LibStub and LibStub("LibSharedMedia-3.0", true)

	local fonts
	if LSM then
		fonts = {}
		for name, ttf in pairs(LSM:HashTable("font")) do
			table.insert(fonts, {ttf, name})
		end
	else
		fonts = {
			{ STANDARD_TEXT_FONT, "Friz Quadrata TT" },
			{ [[Fonts\MORPHEUS.ttf]], "Morpheus" },
			{ [[Fonts\ARIALN.ttf]], "Arial Narrow" },
			{ [[Fonts\SKURRI.ttf]], "Skurri" },
		}
	end

	local font_flag = {
		{ "", NONE },
		{ "OUTLINE", L.font_flag_outline },
		{ "THICKOUTLINE", L.font_flag_thickoutline },
		{ "MONOCHROME", L.font_flag_monochrome }
	}

	if XLoot:GetModule("Frame", true) then
		local when_group = {
			{ "never", L.when_never },
			{ "solo", L.when_solo },
			{ "always", L.when_always },
			{ "group", L.when_group },
			{ "party", L.when_party },
			{ "raid", L.when_raid }
		}
		local autoloot_remove_pick
		local function listed_pick()
			for _, name in ipairs(XLootFrame.GetAutolootList()) do
				if name == autoloot_remove_pick then
					return name
				end
			end
		end

 		addon:RegisterOptions({ name = "Frame", addon =  XLootFrame.addon }, {
			{ "frame_options", "group", {
				{ "frame_width_automatic", width = "double" },
				{ "old_close_button" },
				{ "frame_width", "range", 75, 300, 5, requires_inverse = "frame_width_automatic" },
				{ "frame_scale", "scale" },
				{ "frame_alpha", "alpha" },
				{ "frame_snap" },
				{ "frame_snap_offset_x", "range", -2000, 2000, 1, -250, 250, 10, requires = "frame_snap" },
				{ "frame_snap_offset_y", "range", -2000, 2000, 1, -250, 250, 10, requires = "frame_snap" },
				{ "frame_draggable" },
				{ "frame_grow_upwards" },
				{ "show_slot_errors" },
			}},
			{ "slot_options", "group", {
				{ "loot_texts_info", width = "double" },
				{ "loot_texts_bind" },
				{ "loot_highlight", width = "double", },
				{ "loot_collapse" },
				{ "loot_texts_lock", width = "double" },
				{ "loot_texts_sell" },
				{ "loot_texts_newlook" },
				{ "loot_texts_upgrade" },
				{ "loot_buttons_auto" },
				{ "loot_alpha", "alpha" },
				{ "loot_icon_size", "range", 16, 64, 1 },
				{ "loot_row_height", "range", 14, 64, 1 },
				{ "loot_row_spacing", "range", 0, 20, 1,
					get = function(info)
						local spacing = get(info)
						return spacing < 0 and skin_row_spacing() or spacing
					end,
					-- The slider writes its value back on any click, so an unchanged value is ignored and the skin's own spacing, rounded to the slider's step, is stored as following the skin.
					set = function(info, v)
						local skin, spacing = math.floor(skin_row_spacing() + .5), get(info)
						if v == (spacing < 0 and skin or spacing) then
							return
						end
						set(info, v == skin and -1 or v)
					end },
				{ "loot_padding", "header", name = L.padding },
				{ "loot_padding_top", "range", 0, 25, 1, name = L.top },
				{ "loot_padding_left", "range", 0, 25, 1, name = L.left  },
				{ "loot_padding_right", "range", 0, 25, 1, name = L.right },
				{ "loot_padding_bottom", "range", 0, 25, 1, name = L.bottom },
			}},
			{ "link_button", "group", {
				{ "linkall_show", when_group },
				{ "linkall_auto", when_group },
				{ "linkall_threshold", item_qualities, width = "double" },
				{ "linkall_channel", {
					{ "SAY", CHAT_MSG_SAY },
					{ "PARTY", CHAT_MSG_PARTY },
					{ "GUILD", CHAT_MSG_GUILD },
					{ "OFFICER", CHAT_MSG_OFFICER },
					{ "RAID", CHAT_MSG_RAID },
					{ "RAID_WARNING", RAID_WARNING },
					{ 'INSTANCE_CHAT', INSTANCE_CHAT},
				}, width = "double" },
				{ "linkall_channel_secondary", {
					{ "SAY", CHAT_MSG_SAY },
					{ "PARTY", CHAT_MSG_PARTY },
					{ "GUILD", CHAT_MSG_GUILD },
					{ "OFFICER", CHAT_MSG_OFFICER },
					{ "RAID", CHAT_MSG_RAID },
					{ "RAID_WARNING", RAID_WARNING },
					{ 'INSTANCE_CHAT', INSTANCE_CHAT},
					{ 'NONE', NONE },
				}, width = "double" },
				{ "linkall_first_only" }
			}},
			{ "autolooting", "group", {
				{ "autolooting_text", "description" },
				{ "speedy_autoloot", "toggle", width = "double" },
				{ "speedy_autoloot_respect_filters", "toggle", width = "double", requires = "speedy_autoloot" },
				{ "speedy_autoloot_skip_fishing", "toggle", width = "double", requires = "speedy_autoloot" },
				{ "autoloot_currency", when_group, "autoloots", "currency" },
				{ "autoloot_quest", when_group, "autoloots", "quest" },
				{ "autoloot_tradegoods", when_group, "autoloots", "tradegoods" },
				{ "autoloot_gear", when_group, "autoloots", "gear" },
				{ "autoloot_gear_quality", item_qualities },
				{ "autoloot_gear_minlevel", "range", 0, 1000, 5 },
				{ "autoloot_value", when_group, "autoloots", "value" },
				{ "autoloot_value_minprice", "input",
					get = function(info)
						local value = get(info)
						return value == nil and "" or tostring(value)
					end,
					set = function(info, v)
						set(info, type(v) == "string" and v:match("^%s*(.-)%s*$"):lower() or v)
					end,
					validate = function(_, v)
						local copper, err = XLootFrame.ParseAutolootPrice(v)
						if copper then
							return true
						end
						return err == "range" and L.Frame.autoloot_value_minprice_range_error or L.Frame.autoloot_value_minprice_error
					end },
				{ "autoloot_quality", when_group, "autoloots", "quality" },
				{ "autoloot_quality_min", item_qualities },
				{ "autoloot_all", when_group, "autoloots", "all" },
				{ "autolooting_list", "description" },
				{ "autoloot_list", when_group, "autoloots", "list" },
				{ "autoloot_item_add", "input", width = "double",
					get = function() return "" end,
					set = function(_, v)
						XLootFrame:AddToAutolootList(v)
						update_throttle:Show()
					end },
				{ "autoloot_item_list", "description", name = function()
					local names = XLootFrame.GetAutolootList()
					return ("|cffffd200%s:|r %s"):format(L.Frame.autoloot_item_list, #names > 0 and table.concat(names, ", ") or NONE)
				end },
				{ "autoloot_item_remove", "select",
					values = function()
						local values = {}
						for _, name in ipairs(XLootFrame.GetAutolootList()) do
							values[name] = name
						end
						return values
					end,
					sorting = function() return XLootFrame.GetAutolootList() end,
					get = listed_pick,
					set = function(_, v) autoloot_remove_pick = v end,
					disabled = function() return #XLootFrame.GetAutolootList() == 0 end },
				{ "autoloot_item_remove_button", "execute",
					func = function()
						local name = listed_pick()
						autoloot_remove_pick = nil
						if name then
							XLootFrame:RemoveFromAutolootList(name)
							update_throttle:Show()
						end
					end,
					disabled = function() return not listed_pick() end },
				{ "autolooting_details", "description" },
			}},
			{ "font", "group", {
				{ "font", fonts },
				{ "font_flag_loot", font_flag },
				{ "font_flag", font_flag },
				{ "font_sizes", "header" },
				{ "font_size_loot", "range", 4, 26, 1 },
				{ "font_size_info", "range", 4, 26, 1 },
				{ "font_size_quantity", "range", 4, 26, 1 },
				{ "font_size_bottombuttons", "range", 4, 26, 1 },
				{ "font_size_button_auto", "range", 4, 26, 1, requires = "loot_buttons_auto", name = L.Frame.loot_buttons_auto },
			}},
			{ "colors", "group", {
				{ "quality_color_frame", width = "full" },
				{ "quality_color_slot", width = "full" },
				{ "frame_color_border", "color", width = "double", requires_inverse = "quality_color_frame", get = get_skin_color, set = set_skin_color },
				{ "loot_color_border", "color", requires_inverse = "quality_color_slot" },
				{ "frame_color_backdrop", "color", width = "double", get = get_skin_color, set = set_skin_color },
				{ "loot_color_backdrop", "color", get = get_skin_color, set = set_skin_color },
				{ "frame_color_gradient", "color", width = "double" },
				{ "loot_color_gradient", "color" },
				{ "loot_color_info", "color", width = "double", requires = "loot_texts_info" },
				{ "loot_color_button_auto", "color", requires = "loot_buttons_auto", name = L.Frame.loot_buttons_auto},
				{ "quest_color_slot", width = "full" },
				{ "quest_color_class", width = "double", requires = "quest_color_slot" },
				{ "loot_color_quest", "color", false, requires = "quest_color_slot", requires_inverse = "quest_color_class" },
			}}
		})
	end

	if XLoot:GetModule("Group", true) then
		addon:RegisterOptions({ name = "Group", addon =  XLootGroup }, {
			{ "testing", "group", {
				{ "test_settings", "execute", func = XLootGroup.TestSettings }
			}},
			{ "anchors", "group", {
				{ "roll_anchor_visible", "toggle", "roll_anchor", "visible", set = set_anchor },
			}},
			{ "rolls", "group", {
				{ "roll_direction", directions, "roll_anchor", "direction" , name = L.growth_direction },
				{ "roll_scale", "scale", "roll_anchor", "scale" },
				{ "roll_width", "range", 150, 700, 1, 150, 400, 10, name = L.width },
				{ "roll_spacing", "range", -25, 25, 1, name = L.spacing, subtable = "roll_anchor", subkey = "spacing" },
				{ "roll_offset", "range", -25, 25, 1, name = L.offset, subtable = "roll_anchor", subkey = "offset" },
				{ "roll_button_size", "range", 16, 48, 1 },
				{ "roll_color_backdrop", "color", get = get_skin_color, set = set_skin_color },
				{ "hide_transmog", width = "double", hidden = not XLoot.IS_RETAIL_ENGINE },
			}},
			{ "extra_info", "group", {
				{ "equip_prefix" },
				{ "prefix_equippable", "input", requires = "equip_prefix" },
				{ "prefix_upgrade", "input" },
				{ "show_time_remaining", name = L.Group.text_time, desc = L.Group.text_time_desc },
				{ "show_undecided" },
				{ "role_icon" },
				{ "win_icon" },
				{ "text_ilvl" },
				{ "roll_highlight", width = "double" },
				{ "roll_highlight_upgrade", requires = "roll_highlight" },
				{ "roll_highlight_newlook", requires = "roll_highlight" },
				{ "roll_urgency" },
			}},
			{ "font", "group", {
				{ "font", fonts },
				{ "font_flag", font_flag },
			}},
			{ "roll_tracking", "group", {
				{ "roll_status", width = "double", hidden = not XLoot.IS_RETAIL_ENGINE },
				-- Retail never registers LOOT_HISTORY_ROLL_CHANGED, the only reader of these, so they are inert there.
				{ "track_all", hidden = XLoot.IS_RETAIL_ENGINE },
				{ "track_player_roll", requires_inverse = "track_all", hidden = XLoot.IS_RETAIL_ENGINE },
				{ "track_by_threshold", requires_inverse = "track_all", width = "double", hidden = XLoot.IS_RETAIL_ENGINE },
				{ "track_threshold", item_qualities, requires = "track_by_threshold", name = L.minimum_quality, hidden = XLoot.IS_RETAIL_ENGINE },
				{ "expiration", "header" },
				{ "expire_won", "range", 5, 30, 1 },
				{ "expire_lost", "range", 5, 30, 1 },
			}},
			{ "autoroll", "group", {
				{ "auto_roll", width = "double" },
				{ "auto_roll_need", requires = "auto_roll" },
				{ "auto_roll_rules_display", "description", name = function() return XLootGroup.AutoRollRulesText() end },
				{ "auto_roll_clear", "execute", requires = "auto_roll", confirm = true, func = function() XLootGroup.ClearAutoRollRules() end },
			}},
		})
	end

	if XLoot:GetModule("Monitor", true) then
		addon:RegisterOptions({ name = "Monitor", addon =  XLootMonitor.addon }, {
			{ "testing", "group", {
				{ "test_settings", "execute", func = XLootMonitor.TestSettings }
			}},
			{ "anchor", "group", {
				{ "visible", set = set_anchor, width = "double" },
				{ "scale", "scale" },
				{ "direction", directions, name = L.growth_direction },
				{ "alignment", leftright, name = L.alignment },
				{ "offsets", "header", name = '' },
				{ "spacing", "range", -25, 25, 1, name = L.spacing, subtable = "anchor" },
				{ "offset", "range", -25, 25, 1, name = L.offset, subtable = "anchor" },
			}, defaults = { subtable = "anchor" } },
			{ "thresholds", "group", {
				{ "threshold_own", item_qualities, name = L.items_own },
				{ "threshold_other", item_qualities, name = L.items_others },
			}},
			{ "filters", "group", {
				{ "show_coin", name = MONEY },
				{ "show_system_coin" },
				{ "show_currency", name = CURRENCY },
				{ "currency_cap", requires = "show_currency" },
				{ "show_crafted" },
				{ "show_reputation", name = REPUTATION },
				{ "show_reputation_loss", requires = "show_reputation" },
				{ "show_xp", name = COMBAT_XP_GAIN },
				{ "show_honor", name = HONOR },
				{ "show_skill" },
			}, name = FILTERS },
			{ "fading", "group", {
				{ "fade_own", "range", 1, 10800, 1, 1, 60, 1, name = L.items_own },
				{ "fade_other", "range", 1, 10800, 1, 1, 60, 1, name = L.items_others },
			}},
			{ "details", "group", {
				{ "rightclick_dismiss", width = "double" },
				{ "show_totals", width = "double" },
				{ "include_bank", requires = "show_totals" },
				{ "use_altoholic", requires = "show_totals" },
				{ "totals_delay", "range", 0.1, 1.0, 0.1 },
				{ "name_width", "range", 25, 200, 5 },
				{ "show_ilvl", name = L.Group.text_ilvl },
			}},
			{ "blizzard_alerts", "group", {
				{ "suppress_loot_toasts", width = "double" },
			}},
			{ "font", "group", {
				{ "font", fonts },
				{ "font_flag", font_flag },
				{ "font_sizes", "header" },
				{ "font_size_loot", "range", 4, 26, 1 },
				{ "font_size_quantity", "range", 4, 26, 1 },
				{ "font_size_ilvl", "range", 4, 26, 1 },
			}},
			{ "colors", "group", {
				{ "quality_color", width = "full" },
				{ "monitor_color_border", "color", requires_inverse = "quality_color" },
				{ "color_all_rows", requires_inverse = "quality_color" },
				{ "quest_color", width = "full" },
				{ "quest_color_class", width = "double", requires = "quest_color" },
				{ "monitor_color_quest", "color", false, requires = "quest_color", requires_inverse = "quest_color_class" },
				{ "gradients", must_reload_ui = true },
			}, name = L.Frame.colors },
		})
	end

	if XLoot:GetModule("Toast", true) then
		local click_modes = {
			{ "always", L.Toast.click_always },
			{ "modifier", L.Toast.click_modifier },
			{ "never", L.Toast.click_never },
		}
		addon:RegisterOptions({ name = "Toast", addon =  XLootToast.addon }, {
			{ "enabled", width = "double" },
			{ "testing", "group", {
				{ "test_settings", "execute", func = XLootToast.TestSettings }
			}},
			{ "anchor", "group", {
				{ "visible", set = set_anchor, width = "double" },
				{ "scale", "scale" },
				{ "direction", directions, name = L.growth_direction },
				{ "alignment", leftright, name = L.alignment },
				{ "offsets", "header", name = '' },
				{ "spacing", "range", -25, 25, 1, name = L.spacing, subtable = "anchor" },
				{ "offset", "range", -25, 25, 1, name = L.offset, subtable = "anchor" },
			}, defaults = { subtable = "anchor" } },
			{ "filtering", "group", {
				{ "threshold", item_qualities },
				{ "quest", width = "double" },
				{ "ilvl", width = "double" },
			}},
			{ "behavior", "group", {
				{ "max_active", "range", 1, 20, 1 },
				{ "fadeout_delay", "range", 1, 10, 0.5 },
				{ "vfx", width = "double" },
				{ "sfx", width = "double" },
			}},
			{ "blizzard", "group", {
				{ "hide_blizzard", width = "double" },
			}},
			{ "mouse", "group", {
				{ "mouse_hover", width = "double" },
				{ "mouse_click_mode", click_modes, width = "double" },
			}},
			{ "colors", "group", {
				{ "color_border", width = "double" },
				{ "color_icon_border", width = "double" },
				{ "color_name", width = "double" },
				{ "color_threshold", item_qualities },
			}, name = L.Frame.colors },
			{ "font", "group", {
				{ "font", fonts },
				{ "font_flag", font_flag },
				{ "font_size", "range", 6, 24, 1 },
			}},
		})
	end

	if XLoot:GetModule("Master", true) then
		local item_qualities = {}
		do
			for i, v in ipairs({ "ITEM_QUALITY2_DESC", "ITEM_QUALITY3_DESC", "ITEM_QUALITY4_DESC", "CANCEL" }) do -- we only care for the qualities available as ML filters
				local quality = tonumber(strmatch(v,"%d+"))
				if quality then
					local hex = select(4, C_Item.GetItemQualityColor(quality))
					item_qualities[i] = { quality, ('|c%s%s'):format(hex, _G[v]) }
				end
			end
		end
		table.insert(item_qualities, 1, { -1, ALWAYS })
		table.insert(item_qualities, { 10, NEVER })
		local channels = {
				{ 'AUTO', L.desc_channel_auto },
				{ 'SAY', CHAT_MSG_SAY },
				{ 'PARTY', CHAT_MSG_PARTY },
				{ 'RAID', CHAT_MSG_RAID },
				{ 'INSTANCE_CHAT', INSTANCE_CHAT},
				{ 'RAID_WARNING', RAID_WARNING },
				{ 'OFFICER', CHAT_MSG_OFFICER },
				{ 'NONE', NONE },
		}
		addon:RegisterOptions({ name = "Master", addon =  XLootMaster }, {
			{ "confirm_qualitythreshold", item_qualities },
			{ "specialrecipients", "group", {
				{ "menu_self" },
				{ "menu_disenchant" },
				{ "menu_disenchanters", "input", requires="menu_disenchant" },
				{ "menu_bank" },
				{ "menu_bankers", "input", requires="menu_bank" },
			}},
			{ "raidroll", "group", {
				{ "menu_roll" },
			}},
			{ "awardannounce", "group", {
				{ "award_qualitythreshold", item_qualities, width = "double" },
				{ "award_channel", channels, width = "double" },
				{ "award_channel_secondary", channels, width = "double" },
				{ "award_guildannounce", width = "double" },
				{ "award_special", width = "double" },
			}},
		})
	end

	if Settings then
		addon:Init()
	end
end

local function PanelDefault(self)
	addon:ResetProfile()
end

function addon:ResetProfile()
	XLoot.db:ResetProfile()
	LibStub("AceConfigRegistry-3.0"):NotifyChange("XLoot")
end

local init = false
local AceConfigDialog, AceConfigRegistry = LibStub("AceConfigDialog-3.0"), LibStub("AceConfigRegistry-3.0")

function addon:Init()
	if not init then
		init = true
		if not Settings then
			for i,frame in ipairs(INTERFACEOPTIONS_ADDONCATEGORIES) do
				if frame.name == "XLoot" then
					table.remove(INTERFACEOPTIONS_ADDONCATEGORIES, i)
				end
			end
		end
		AceConfigRegistry:RegisterOptionsTable("XLoot", self.config)
		local panel, category_id = AceConfigDialog:AddToBlizOptions("XLoot")
		XLoot.option_panel = panel
		-- On 12.0 Settings.OpenToCategory needs the numeric category ID, not the addon name
		XLoot.option_category_id = category_id
		panel.default = PanelDefault
		panel.OnDefault = PanelDefault -- 10.0+ Settings canvas calls OnDefault, not default

		local _OnShow = panel:GetScript("OnShow")
		local _OnHide = panel:GetScript("OnHide")
		-- Modules prepare before the panel fills, so the loot preview exists when the row spacing slider reads it.
		panel:SetScript("OnShow", function(...)
			for name, module_data in pairs(self.modules) do
				xpcall(trigger, geterrorhandler(), module_data.addon, "OnOptionsShow", panel)
			end
			_OnShow(...)
		end)
		panel:SetScript("OnHide", function(...)
			_OnHide(...)
			for name, module_data in pairs(self.modules) do
				trigger(module_data.addon, "OnOptionsHide", panel)
			end
		end)

		AceConfigRegistry:RegisterOptionsTable("XLootProfile", self.ProfileOptions())
		XLoot.profile_panel = AceConfigDialog:AddToBlizOptions("XLootProfile", L.profile, "XLoot")
		XLoot.profile_panel.default = PanelDefault
		XLoot.profile_panel.OnDefault = PanelDefault
		-- Force list to expand
		if not Settings then
			InterfaceAddOnsList_Update()
		end
	end
end

function addon:OpenPanel(module)
	addon:Init()
	if Settings then
		Settings.OpenToCategory(XLoot.option_category_id or "XLoot")
	else
		InterfaceOptionsFrame_OpenToCategory(XLoot.option_panel)
	end
end

--@do-not-package@
local AC = LibStub('AceConsole-2.0', true)

if AC then print = function(...) AC:PrintLiteral(...) end end
--@end-do-not-package@
