if beshineis_profile then
	return beshineis_profile
end
local beshineis_profile_obj = {}

local MOD_NAME_RAW = script.mod_name
local MOD_NAME = { "mod-name." .. MOD_NAME_RAW }
local PROFILE_ENABLED_SETTING_NAME = MOD_NAME_RAW .. "--profile_enabled"

---@param string string
---@param string2 string?
local function noop(string, string2)
end

---@type table<string, LuaProfiler>
beshineis_profile_obj.profiles = {}

---@param profile_name string
local function prepare_profile_(profile_name)
	beshineis_profile_obj.profiles[profile_name] = helpers.create_profiler(true)
end

---@param profile_name string
local function start_profile_(profile_name)
	beshineis_profile_obj.profiles[profile_name] = helpers.create_profiler()
end

---@param profile_name string
local function stop_profile_(profile_name)
	local profile = beshineis_profile_obj.profiles[profile_name]
	if profile then
		beshineis_profile_obj.profiles[profile_name].stop()
	end
end

---@param profile_name string
---@param description string?
local function print_profile_(profile_name, description)
	local profile = beshineis_profile_obj.profiles[profile_name]
	if profile then
		if description then
			---@diagnostic disable-next-line: assign-type-mismatch
			log({"", "[", MOD_NAME, "][", profile_name, "] ", description, " ", profile})
		else
			---@diagnostic disable-next-line: assign-type-mismatch
			log({"", "[", MOD_NAME, "][", profile_name, "] ", profile})
		end
	end
end

---@overload fun(profile_name:string)
beshineis_profile_obj.prepare_profile = noop
---@overload fun(profile_name:string)
beshineis_profile_obj.start_profile = noop
---@overload fun(profile_name:string)
beshineis_profile_obj.stop_profile = noop
---@overload fun(profile_name:string, description:string?)
beshineis_profile_obj.print_profile = noop

function beshineis_profile_obj.enable_profiles()
	beshineis_profile_obj.prepare_profile = prepare_profile_
	beshineis_profile_obj.start_profile = start_profile_
	beshineis_profile_obj.stop_profile = stop_profile_
	beshineis_profile_obj.print_profile = print_profile_
end

function beshineis_profile_obj.disable_profiles()
	beshineis_profile_obj.profiles = {}
	beshineis_profile_obj.prepare_profile = noop
	beshineis_profile_obj.start_profile = noop
	beshineis_profile_obj.stop_profile = noop
	beshineis_profile_obj.print_profile = noop

end

---@param event EventData.on_runtime_mod_setting_changed
function beshineis_profile_obj.on_runtime_mod_setting_changed(event)
	if not event.mod_name == MOD_NAME_RAW then
		return
	end
	if event.setting == PROFILE_ENABLED_SETTING_NAME then
		if settings.global[PROFILE_ENABLED_SETTING_NAME].value then
			beshineis_profile_obj.enable_profiles()
		else
			beshineis_profile_obj.disable_profiles()
		end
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
		}
	})
elseif helpers.stage == "runtime" then
	script.on_event(defines.events.on_runtime_mod_setting_changed, beshineis_profile_obj.on_runtime_mod_setting_changed)
end

beshineis_profile = beshineis_profile_obj
return beshineis_profile_obj