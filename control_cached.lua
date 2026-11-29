require("util") -- to initialize default libs properly
require("libs/caching_common")
local utils = require("libs/utils")
local math2d = require("math2d")

local MOD_NAME_RAW = script.mod_name
local MOD_NAME = { "mod-name." .. MOD_NAME_RAW }

--#region startup configs
---@type "unified"|"projectile_spawner"|"hidden_turret"
local mode_of_operation = tostring(settings.startup["beshineis_missy_tracers--mode_of_operation"].value) or "projectile_spawner"
if mode_of_operation ~= "projectile_spawner" then
	--early return, since no need for this logic
	return
end

--- @type "directional"|"entity_leading"|"entity"|"vanilla"
local player_targeting = tostring(settings.startup["beshineis_missy_tracers--player_targeting"].value) or "directional"
--[[ One day this setting will be runtime
local per_player_targeting_setting_map = {
}
script.on_player_removed(defines.events.on_player_removed, function (event)
	-- clear per player setting, since index can be reused
	if per_player_targeting_setting_map[event.player_index] then
		per_player_targeting_setting_map[event.player_index] = nil
	end
end)
]]
local prediction_overshoot_ticks = tonumber(settings.startup["beshineis_missy_tracers--prediction_overshoot_ticks"].value) or 0

local registered_tracers = (prototypes.mod_data["beshineis_missy_tracers--mod_data-tracers"] or { data = {}}).data

local directional_snapping_radius = tonumber(settings.startup["beshineis_missy_tracers--directional_snapping_radius"].value) or 0
--#endregion

--#region debug helpers
local DEBUG = false

---@param position ScriptRenderTarget
---@param color Color
---@param solid boolean|nil
---@param size double|nil in tiles
---@param thickness double|nil only if not solid, in pixels
local function debug_draw_circle(reference_entity, position, color, solid, size, thickness)
	if DEBUG and position then
		rendering.draw_circle{
			color = color, -- {r = 1, g = 0, b = 0, a = 0.8}
			radius = size or 1, -- tiles
			width = thickness or 2, -- pixels
			filled = solid or true,
			target = position,
			surface = reference_entity.surface or game.player.surface,
			time_to_live = 60,  -- in ticks
			forces = { reference_entity.force.index }
		}
	end
end
---@param start ScriptRenderTarget
---@param finish ScriptRenderTarget
---@param color Color
---@param thickness double|nil only if not solid, in pixels
local function debug_draw_line(reference_entity, start, finish, color, thickness)
	if DEBUG and start and finish then
		rendering.draw_line{
			color = color, -- {r = 1, g = 0, b = 0, a = 0.8}
			from = start,
			to = finish,
			width = thickness or 2, -- pixels
			surface = reference_entity.surface or game.player.surface,
			time_to_live = 60,  -- in ticks
			forces = { reference_entity.force.index },
			draw_on_ground = true
		}
	end
end
--#endregion

--#region lookups

local ammo_inventory_map = {
	["ammo-turret"] = defines.inventory.turret_ammo,
	["artillery-turret"] = defines.inventory.artillery_turret_ammo,
	["artillery-wagon"] = defines.inventory.artillery_wagon_ammo,
	["car"] = defines.inventory.car_ammo,
	["spider-vehicle"] = defines.inventory.spider_ammo,
	["character"] = defines.inventory.character_ammo
}
--#endregion


--[[
General idea:
Cache stable values per entity and update is once relevant event happens
Logic behind this:
Most calculations could be done once, and reused for a long time
Only calculations required on each event is deviation, target pick, prediction and actual projectile spawn

Per prototype turret/quality values could be populated during on_init/on_load. There is always will be a limited amount of turrets/guns so we can just store each locally
Projectile itself could be picked beforehand
Range&damage could be calculated beforehand
If entity shoots more than ones per tick - we could skip target_pick and prediction

Events that should be tracked:
research completed - to update bonus range/damage values
inventory_changed/on_player_dropped_item_into_entity/on_player_gun_inventory_changed - change projectile/ammo and all relevant things
entity_build/created/placed/on_trigger_created_entity/script_raised_built - to put into table
entity destroy/die/script_raised_destroy - to remove from table
on_player_ammo_inventory_changed - to detect player gun ammo swap


See: https://lua-api.factorio.com/stable/defines.html#defines.events

]]--





--#region game events handlers

-- separate generator to minimize effect on main random
script.on_init(function()
	storage.generator = game.create_random_generator()
	cache_prototypes(true)
end)

script.on_load(function()
	cache_prototypes(false)
end)

-- aka: do once
script.on_event(defines.events.on_tick, function (event)
	utils.print_accumulated_errors()
	-- DO NOT CACHE PROTOTYPES HERE. Turret/other player may fire at this exact moment, while state is not yet synchronized!!!
	script.on_event(defines.events.on_tick, nil) -- undefine itself
end)

script.on_event(defines.events.on_force_created, function (event)
	utils.on_force_created(event.force)
	cache_force(event.force.name, event.force)
end)

-- handle global tech reset
script.on_event(defines.events.on_force_reset, function (event)
	cached_force_technology[event.force.name] = nil
	cache_force(event.force.name, event.force)
end)

--handle technology bonuses reapply by some other script
script.on_event(defines.events.on_technology_effects_reset, function (event)
	cached_force_technology[event.force.name] = nil
	cache_force(event.force.name, event.force)
end)

-- handle force merge (or force remove disguised as merge)
script.on_event(defines.events.on_forces_merged, function (event)
	cached_force_technology[event.source_name] = nil
	cache_force(event.destination.name, event.destination)
end)

-- see https://lua-api.factorio.com/stable/concepts/TechnologyModifier.html
local research_effect_type_handlers = { }
research_effect_type_handlers["ammo-damage"] = function (effect, force)
	local ammo_category_name = effect.ammo_category
	if valid_ammo_category(ammo_category_name) then
		cached_force_technology[force.name].ammo_category_damage_multiplier[ammo_category_name] = 1.0 + force.get_ammo_damage_modifier(ammo_category_name)
	end
end
research_effect_type_handlers["turret-attack"] = function (effect, force)
	local turret_id = effect.turret_id

	local turret_prototype = supported_entity_prototypes[turret_id]

	if is_turret_supported(turret_id, turret_prototype) then
		cached_force_technology[force.name].turret_damage_multiplier[turret_id] = 1.0 + force.get_turret_attack_modifier(turret_id)
	end
end
research_effect_type_handlers["artillery-range"] = nil -- not supported, but left for the future

script.on_event(defines.events.on_research_finished, function (event)
	for _, effect in ipairs(event.research.prototype.effects) do
		local handler = research_effect_type_handlers[effect.type]
		if handler then
			handler(effect, event.research.force)
		end
	end
end)

script.on_event(defines.events.on_research_reversed, function (event)
	for _, effect in ipairs(event.research.prototype.effects) do
		local handler = research_effect_type_handlers[effect.type]
		if handler then
			handler(effect, event.research.force)
		end
	end
end)

--#endregion

--#region actual logic

--[[
general event processing:
- get entity that shoots (for vehicle - also entity that targets)
- use cached ammo to get ammo bonuses (also cached) <with quality>
- use cached entity params (+ammo from before) to caclulate range <with quality>
- get/pick target (expected to be slowest for player/vehicle)
- apply prediction
- apply deviation <with quality>
- create projectile (cache tracer if too costly)
]]--

---@param event EventData.on_script_trigger_effect
local function process_turret_event(event)
	local profiler = helpers.create_profiler()
	if not event.effect_id or event.effect_id ~= "beshineis_missy_tracers--spawn-bullet-projectile" then
		return
	end

	profiler.stop()
	---@diagnostic disable-next-line: assign-type-mismatch
	log({"", "[", MOD_NAME, "] event for entity \"", (event.source_entity and event.source_entity.name) or "...", "\"[turret] took: ", profiler})
end

---@param event EventData.on_script_trigger_effect
local function process_player_event(event)
	local profiler = helpers.create_profiler()
	if not event.effect_id or event.effect_id ~= "beshineis_missy_tracers--spawn-bullet-projectile" then
		return
	end

	profiler.stop()
	---@diagnostic disable-next-line: assign-type-mismatch
	log({"", "[", MOD_NAME, "] event for entity \"", (event.source_entity and event.source_entity.name) or "...", "\"[player] took: ", profiler})
end

---@param event EventData.on_script_trigger_effect
local function process_vehicle_event(event)
	local profiler = helpers.create_profiler()
	if not event.effect_id or event.effect_id ~= "beshineis_missy_tracers--spawn-bullet-projectile" then
		return
	end

	profiler.stop()
	---@diagnostic disable-next-line: assign-type-mismatch
	log({"", "[", MOD_NAME, "] event for entity \"", (event.source_entity and event.source_entity.name) or "...", "\"[vehicle] took: ", profiler})
end

script.on_event("beshineis_missy_tracers_spawn_bullet_projectile_event",
---@param event EventData.on_script_trigger_effect
function(event)
	if not event.effect_id or event.effect_id ~= "beshineis_missy_tracers--spawn-bullet-projectile" then
		return
	end

	local shooter = event.source_entity
	if not shooter or not shooter.valid then
		return
	end

	--do dispatch
	if ammo_source_type_map[shooter.type] == "turret" then
		process_turret_event(event)
	elseif ammo_source_type_map[shooter.type] == "vehicle" then
		process_vehicle_event(event)
	elseif ammo_source_type_map[shooter.type] == "player" then
		process_player_event(event)
	else
		error("Unexpected entity \"" .. shooter.type .. "\" can shoot bullets. Notify mod creator.")
	end
end)
script.on_event("beshineis_missy_tracers_spawn_bullet_projectile_event_turret", process_turret_event)
script.on_event("beshineis_missy_tracers_spawn_bullet_projectile_event_player", process_player_event)
script.on_event("beshineis_missy_tracers_spawn_bullet_projectile_event_vehicle", process_vehicle_event)

--#endregion
