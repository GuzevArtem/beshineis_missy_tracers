if beshineis_profile then
	return beshineis_profile
end
local beshineis_profile_obj = {}

local MOD_NAME_RAW
if helpers.stage == "runtime" then
	MOD_NAME_RAW = script.mod_name
else
	MOD_NAME_RAW = debug.getinfo(1, "S").source:match("^@__(.-)__/")
end
local MOD_NAME = { "mod-name." .. MOD_NAME_RAW }
local PROFILE_ENABLED_SETTING_NAME = MOD_NAME_RAW .. "--profile_enabled"
local PROFILE_STATISTICS_SETTING_NAME = MOD_NAME_RAW .. "--profile_stats"
local PROFILE_PRINT_TO_GAME_SETTING_NAME = MOD_NAME_RAW .. "--profile_print_chat"

local function noop0()
end

---@param string string|string[]
---@param string2 string?
local function noop(string, string2)
end

---@type table<string, LuaProfiler>
beshineis_profile_obj.profiles = {}

do
	---@class ProfileStatisticData
	---@field total LuaProfiler
	---@field intervals integer
	local profile_statistic_data = {}
end

---@type table<string, ProfileStatisticData>
beshineis_profile_obj.statistics = {}

---@param profile_name string
---@param profile LuaProfiler
local function noop_profile(profile_name, profile) end

---@param profile_name string
---@param profile LuaProfiler
local function statistics_on_prepare_(profile_name, profile)
	if not beshineis_profile_obj.statistics[profile_name] then
		beshineis_profile_obj.statistics[profile_name] = {
			total = profile,
			intervals = 0
		}
	end
end

---@param profile_name string
---@param profile LuaProfiler
local function statistics_on_stop_(profile_name, profile)
	if not beshineis_profile_obj.statistics[profile_name] then
		beshineis_profile_obj.statistics[profile_name] = {
			total = profile,
			intervals = 1
		}
	else
		local statistics = beshineis_profile_obj.statistics[profile_name]
		statistics.intervals = statistics.intervals + 1
		statistics.total.add(profile)
	end
end

---@overload fun(profile_name:string, profile:LuaProfiler)
local statistics_on_prepare = statistics_on_prepare_
---@overload fun(profile_name:string, profile:LuaProfiler)
local statistics_on_stop = statistics_on_stop_

---@type string?
local category = nil

---@param category_name string?
local function active_category_(category_name)
	category = category_name
end

---@param profile_name string|string[]
local function prepare_profile_(profile_name)
	local profile_names = (profile_name[1] and profile_name) or {profile_name}
	---@diagnostic disable-next-line: param-type-mismatch
	for _, name in ipairs(profile_names) do
		local full_profile_name = (category and (category .. name)) or name
		local profile = beshineis_profile_obj.profiles[full_profile_name] or helpers.create_profiler(true)
		beshineis_profile_obj.profiles[full_profile_name] = profile
		statistics_on_prepare(full_profile_name, profile)
	end
end

---@param profile_name string|string[]
local function start_profile_(profile_name)
	local profile_names = (profile_name[1] and profile_name) or {profile_name}
	---@diagnostic disable-next-line: param-type-mismatch
	for _, name in ipairs(profile_names) do
		local full_profile_name = (category and (category .. name)) or name
		local profile = beshineis_profile_obj.profiles[full_profile_name] or helpers.create_profiler(true)
		beshineis_profile_obj.profiles[full_profile_name] = profile
		profile.reset()
	end
end

---@param profile_name string|string[]
local function stop_profile_(profile_name)
	local profile_names = (profile_name[1] and profile_name) or {profile_name}
	---@diagnostic disable-next-line: param-type-mismatch
	for _, name in ipairs(profile_names) do
		local full_profile_name = (category and (category .. name)) or name
		local profile = beshineis_profile_obj.profiles[full_profile_name]
		if profile then
			beshineis_profile_obj.profiles[full_profile_name].stop()
			statistics_on_stop(full_profile_name, profile)
		end
	end
end

---@param profile_name string
---@param description string?
local function print_profile_(profile_name, description)
	local full_profile_name = (category and (category .. profile_name)) or profile_name
	local profile = beshineis_profile_obj.profiles[full_profile_name]
	if profile then
		if description then
			---@diagnostic disable-next-line: assign-type-mismatch
			log({"", "[", full_profile_name, "] ", description, " ", profile})
		else
			---@diagnostic disable-next-line: assign-type-mismatch
			log({"", "[", full_profile_name, "] ", profile})
		end
	end
end

---@param profile_name string
---@param description string?
local function print_profile_game_(profile_name, description)
	local full_profile_name = (category and (category .. profile_name)) or profile_name
	local profile = beshineis_profile_obj.profiles[full_profile_name]
	if profile then
		if description then
			---@diagnostic disable-next-line: assign-type-mismatch
			game.print({"", "[", MOD_NAME, "][", full_profile_name, "] ", description, " ", profile}, { sound = defines.print_sound.never })
			---@diagnostic disable-next-line: assign-type-mismatch
			log({"", "[", full_profile_name, "] ", description, " ", profile})
		else
			---@diagnostic disable-next-line: assign-type-mismatch
			game.print({"", "[", MOD_NAME, "][", full_profile_name, "] ", profile}, { sound = defines.print_sound.never })
			---@diagnostic disable-next-line: assign-type-mismatch
			log({"", "[", full_profile_name, "] ", profile})
		end
	end
end

---@param profile_name string
local function print_statistics_(profile_name)
	local full_profile_name = (category and (category .. profile_name)) or profile_name
	local stat = beshineis_profile_obj.statistics[full_profile_name]
	if stat and stat.intervals > 0 then
		local average_profiler = helpers.create_profiler(true)
		average_profiler.add(stat.total)
		average_profiler.divide(stat.intervals)
		---@diagnostic disable-next-line: assign-type-mismatch
		log({"", "[", full_profile_name, "] Average ", average_profiler," Invocations ", tostring(stat.intervals)," Total ", stat.total})
	end
end

---@param profile_name string
local function print_statistics_game_(profile_name)
	local full_profile_name = (category and (category .. profile_name)) or profile_name
	local stat = beshineis_profile_obj.statistics[full_profile_name]
	if stat and stat.intervals > 0 then
		local average_profiler = helpers.create_profiler(true)
		average_profiler.add(stat.total)
		average_profiler.divide(stat.intervals)
		---@diagnostic disable-next-line: assign-type-mismatch
		game.print({"", "[", MOD_NAME, "][", full_profile_name, "] Average ", average_profiler," Invocations ", tostring(stat.intervals)," Total ", stat.total}, { sound = defines.print_sound.never })
		---@diagnostic disable-next-line: assign-type-mismatch
		log({"", "[", full_profile_name, "] Average ", average_profiler," Invocations ", tostring(stat.intervals)," Total ", stat.total})
	end
end

local function print_all_statistics_()
	for profile_name, stat in pairs(beshineis_profile_obj.statistics) do
		if stat and stat.intervals > 0 then
			local average_profiler = helpers.create_profiler(true)
			average_profiler.add(stat.total)
			average_profiler.divide(stat.intervals)
			---@diagnostic disable-next-line: assign-type-mismatch
			log({"", "[", profile_name, "] Average ", average_profiler," Invocations ", tostring(stat.intervals)," Total ", stat.total})
		end
	end
end

local function print_all_statistics_game_()
	for profile_name, stat in pairs(beshineis_profile_obj.statistics) do
		local average_profiler = helpers.create_profiler(true)
		average_profiler.add(stat.total)
		average_profiler.divide(stat.intervals)
		---@diagnostic disable-next-line: assign-type-mismatch
		game.print({"", "[", MOD_NAME, "][", profile_name, "] Average ", average_profiler," Invocations ", tostring(stat.intervals)," Total ", stat.total}, { sound = defines.print_sound.never })
		---@diagnostic disable-next-line: assign-type-mismatch
		log({"", "[", profile_name, "] Average ", average_profiler," Invocations ", tostring(stat.intervals)," Total ", stat.total})
	end
end

local function apply_setting_enabled()
	if settings.global[PROFILE_ENABLED_SETTING_NAME].value then
		beshineis_profile_obj.enable_profiles()
	else
		beshineis_profile_obj.disable_profiles()
	end
end

local function apply_setting_stats()
	if settings.global[PROFILE_STATISTICS_SETTING_NAME].value then
		beshineis_profile_obj.enable_statistics()
	else
		beshineis_profile_obj.disable_statistics()
	end
end

local function apply_setting_print_to_chat()
	apply_setting_enabled()
	apply_setting_stats()
end

function beshineis_profile_obj.reset()
	beshineis_profile_obj.disable_profiles()
	apply_setting_enabled()
	apply_setting_stats()
end


---@overload fun(category_name:string?)
beshineis_profile_obj.active_category = noop
---@overload fun(profile_name:string|string[])
beshineis_profile_obj.prepare_profile = noop
---@overload fun(profile_name:string|string[])
beshineis_profile_obj.start_profile = noop
---@overload fun(profile_name:string|string[])
beshineis_profile_obj.stop_profile = noop
---@overload fun(profile_name:string, description:string?)
beshineis_profile_obj.print_profile = noop
---@overload fun(profile_name:string)
beshineis_profile_obj.print_statistics = noop
---@type function
beshineis_profile_obj.print_all_statistics = noop0

function beshineis_profile_obj.enable_profiles()
	beshineis_profile_obj.active_category = active_category_
	beshineis_profile_obj.prepare_profile = prepare_profile_
	beshineis_profile_obj.start_profile = start_profile_
	beshineis_profile_obj.stop_profile = stop_profile_
	if helpers.stage == "runtime" and settings.global[PROFILE_PRINT_TO_GAME_SETTING_NAME].value then
		beshineis_profile_obj.print_profile = print_profile_game_
	else
		beshineis_profile_obj.print_profile = print_profile_
	end
	apply_setting_stats()
end

function beshineis_profile_obj.enable_statistics()
	statistics_on_prepare = statistics_on_prepare_
	statistics_on_stop = statistics_on_stop_

	if helpers.stage == "runtime" then
		script.on_nth_tick(1000, function (p1)
			-- do not store too many data
			beshineis_profile_obj.reset()
		end)

		script.on_nth_tick(240, function (p1)
			beshineis_profile_obj.print_all_statistics()
		end)
	end

	if helpers.stage == "runtime" and settings.global[PROFILE_PRINT_TO_GAME_SETTING_NAME].value then
		beshineis_profile_obj.print_statistics = print_statistics_game_
		beshineis_profile_obj.print_all_statistics = print_all_statistics_game_
	else
		beshineis_profile_obj.print_statistics = print_statistics_
		beshineis_profile_obj.print_all_statistics = print_all_statistics_
	end
end

function beshineis_profile_obj.disable_statistics()
	statistics_on_prepare = noop_profile
	statistics_on_stop = noop_profile
	beshineis_profile_obj.print_statistics = noop
	beshineis_profile_obj.print_all_statistics = noop0

	beshineis_profile_obj.statistics = {}
	if helpers.stage == "runtime" then
		script.on_nth_tick(1000, nil)
		script.on_nth_tick(240, nil)
	end
end

function beshineis_profile_obj.disable_profiles()
	beshineis_profile_obj.active_category = noop
	beshineis_profile_obj.prepare_profile = noop
	beshineis_profile_obj.start_profile = noop
	beshineis_profile_obj.stop_profile = noop
	beshineis_profile_obj.print_profile = noop
	beshineis_profile_obj.disable_statistics()

	beshineis_profile_obj.profiles = {}
end

---@type table<string, function>
local setting_change_handlers = {}
setting_change_handlers[PROFILE_ENABLED_SETTING_NAME] = apply_setting_enabled
setting_change_handlers[PROFILE_STATISTICS_SETTING_NAME] = apply_setting_stats
setting_change_handlers[PROFILE_PRINT_TO_GAME_SETTING_NAME] = apply_setting_print_to_chat

---@param event EventData.on_runtime_mod_setting_changed
function beshineis_profile_obj.on_runtime_mod_setting_changed(event)
	if not event.mod_name == MOD_NAME_RAW then
		return
	end
	local handler = setting_change_handlers[event.setting]
	if handler then
		handler()
	end
end

if helpers.stage == "settings" then
	data:extend({
		{
			type = "bool-setting",
			name = PROFILE_ENABLED_SETTING_NAME,
			localised_name = "[img=utility/clock]Profiling",
			setting_type = "runtime-global",
			default_value = false,
			order = "profile",
		},
		{
			type = "bool-setting",
			name = PROFILE_STATISTICS_SETTING_NAME,
			localised_name = "[img=utility/side_menu_production_icon]Enable statistics",
			setting_type = "runtime-global",
			default_value = true,
			order = "profile",
		},
		{
			type = "bool-setting",
			name = PROFILE_PRINT_TO_GAME_SETTING_NAME,
			localised_name = "[img=virtual-signal/signal-ampersand]Print in chat",
			setting_type = "runtime-global",
			default_value = false,
			order = "profile",
		}
	})
elseif helpers.stage == "runtime" then
	local old_handler = script.get_event_handler(defines.events.on_runtime_mod_setting_changed)
	if old_handler then
		script.on_event(defines.events.on_runtime_mod_setting_changed, function(event)
			old_handler(event)
			beshineis_profile_obj.on_runtime_mod_setting_changed(event)
		end)
	else
		script.on_event(defines.events.on_runtime_mod_setting_changed, beshineis_profile_obj.on_runtime_mod_setting_changed)
	end
	apply_setting_enabled()
	apply_setting_stats()
end

beshineis_profile = beshineis_profile_obj
return beshineis_profile_obj