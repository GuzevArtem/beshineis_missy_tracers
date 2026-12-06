require("util") -- to initialize default libs properly
require("libs/caching_common")
local profile = require("libs/profile")
local commons = require("libs/commons")
local math2d = require("math2d")

--#region startup configs
---@type "unified"|"projectile_spawner"|"hidden_turret"
local mode_of_operation = tostring(settings.startup["beshineis_missy_tracers--mode_of_operation"].value) or "projectile_spawner"
if mode_of_operation ~= "projectile_spawner" then
	--early return, since no need for this logic
	return
end

local prediction_overshoot_ticks = tonumber(settings.startup["beshineis_missy_tracers--prediction_overshoot_ticks"].value) or 0
local directional_snapping_radius = tonumber(settings.startup["beshineis_missy_tracers--directional_snapping_radius"].value) or 0
--- @type "directional"|"entity_leading"|"entity"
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
local registered_tracers = (prototypes.mod_data["beshineis_missy_tracers--mod_data-tracers"] or { data = {}}).data
--#endregion

--#region debug helpers
---@param position ScriptRenderTarget
---@param color Color
---@param solid boolean|nil
---@param size double|nil in tiles
---@param thickness double|nil only if not solid, in pixels
local function debug_draw_circle_(reference_entity, position, color, solid, size, thickness)
	if position then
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
---@param reference_entity LuaEntity
---@param start ScriptRenderTarget
---@param finish ScriptRenderTarget
---@param color Color
---@param thickness double|nil only if not solid, in pixels
local function debug_draw_line_(reference_entity, start, finish, color, thickness)
	if start and finish then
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

local function noop(...) end

local DEBUG = (settings.global["beshineis_missy_tracers--debug"] or { value = false}).value
---@overload fun(reference_entity:LuaEntity, position:ScriptRenderTarget, color:Color, solid:boolean|nil, size:double|nil, thickness:double|nil)
local debug_draw_circle = debug_draw_circle_
---@overload fun(reference_entity:LuaEntity, start:ScriptRenderTarget, finish:ScriptRenderTarget, color:Color, thickness:double|nil)
local debug_draw_line = debug_draw_line_

local function on_runtime_mod_setting_changed(event)
	---@diagnostic disable-next-line: cast-local-type
	DEBUG = (settings.global["beshineis_missy_tracers--debug"] or { value = false}).value
	debug_draw_circle = (DEBUG and debug_draw_circle_) or noop
	debug_draw_line = (DEBUG and debug_draw_line_) or noop
end

on_runtime_mod_setting_changed(nil)

local old_handler = script.get_event_handler(defines.events.on_runtime_mod_setting_changed)
if old_handler then
	script.on_event(defines.events.on_runtime_mod_setting_changed, function(event)
		old_handler(event)
		on_runtime_mod_setting_changed(event)
	end)
else
	script.on_event(defines.events.on_runtime_mod_setting_changed, on_runtime_mod_setting_changed)
end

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
[DONE] research completed - to update bonus range/damage values
inventory_changed/on_player_dropped_item_into_entity/on_player_gun_inventory_changed - change projectile/ammo and all relevant things
entity_build/created/placed/on_trigger_created_entity/script_raised_built - to put into table
entity destroy/die/script_raised_destroy - to remove from table
on_player_ammo_inventory_changed - to detect player gun ammo swap


See: https://lua-api.factorio.com/stable/defines.html#defines.events
]]--


--#region actual logic
---@param start_pos MapPosition
---@param target_pos MapPosition
---@return MapPosition? --return nil if pos are the same
local function get_direction_to_target(start_pos, target_pos)
	if start_pos.x == target_pos.x and start_pos.y == target_pos.y then
		return nil
	end

	local dx = target_pos.x - start_pos.x -- horizontal offset to target
	local dy = target_pos.y - start_pos.y -- vertical offset to target
	local dist = math.sqrt(dx * dx + dy * dy)

	-- Normalized direction vector
	return { x = dx/dist, y = dy/dist}
end

-- Works good enough
local command_type_speed_modifier = {}
command_type_speed_modifier[defines.command.attack] = 1
command_type_speed_modifier[defines.command.go_to_location] = 1 -- potentially go to attack at full speed
command_type_speed_modifier[defines.command.compound] = 1 -- nested list of commands, don't bother to actually check
command_type_speed_modifier[defines.command.group] = 1 -- must pick from group, usually much slower
command_type_speed_modifier[defines.command.attack_area] = 1
command_type_speed_modifier[defines.command.wander] = 0.25
command_type_speed_modifier[defines.command.build_base] = 0.5
command_type_speed_modifier[defines.command.flee] = 1 -- running away, should be a full speed
command_type_speed_modifier[defines.command.stop] = 0

--[[
-- complex version, too minor benefits to bother
local command_type_speed_modifier = {}
command_type_speed_modifier[defines.command.attack] = 1			-- 1+
command_type_speed_modifier[defines.command.go_to_location] = 1 -- 2 potentially go to attack at full speed
command_type_speed_modifier[defines.command.compound] = 1 		-- 3 nested list of commands, don't bother to actually check
command_type_speed_modifier[defines.command.group] = 1 			-- 4 must pick from group
command_type_speed_modifier[defines.command.attack_area] = 1	-- 5+
command_type_speed_modifier[defines.command.wander] = 0.25		-- 6+
command_type_speed_modifier[defines.command.build_base] = 0.5	-- 7
command_type_speed_modifier[defines.command.flee] = 1 			-- 8 running away, should be a full speed
command_type_speed_modifier[defines.command.stop] = 0			-- 9
command_type_speed_modifier[10] = 1

local group_state_speed_modifier = {}
group_state_speed_modifier[defines.group_state.gathering] 				= 0.05 -- they still moving a little
group_state_speed_modifier[defines.group_state.moving] 					= 1
group_state_speed_modifier[defines.group_state.attacking_distraction] 	= 1
group_state_speed_modifier[defines.group_state.attacking_target] 		= 1
group_state_speed_modifier[defines.group_state.finished] 				= 0 -- should not be observed
group_state_speed_modifier[defines.group_state.pathfinding] 			= 0
group_state_speed_modifier[defines.group_state.wander_in_group] 		= 0.15 -- wandering within group radius


local moving_state_modifier = {}
moving_state_modifier[defines.moving_state.stale] = 0
moving_state_modifier[defines.moving_state.moving] = 1
moving_state_modifier[defines.moving_state.adaptive] = 0.5
moving_state_modifier[defines.moving_state.stuck] = 0

local command_type_speed_handler = {}
command_type_speed_handler[defines.command.attack] 			= function (commandable) return moving_state_modifier[commandable.moving_state] end
command_type_speed_handler[defines.command.go_to_location]	= function (commandable) return moving_state_modifier[commandable.moving_state] end
command_type_speed_handler[defines.command.compound]		= function (commandable) return moving_state_modifier[commandable.moving_state] * command_type_speed_modifier[commandable.command.commands[1].type] end
command_type_speed_handler[defines.command.group]	 		= function (commandable)
	local group = commandable.parent_group
	return (group and group.has_command and (moving_state_modifier[group.moving_state] * group_state_speed_modifier[group.state])) or moving_state_modifier[commandable.moving_state]
end
command_type_speed_handler[defines.command.attack_area]		= function (commandable) return moving_state_modifier[commandable.moving_state] end
command_type_speed_handler[defines.command.wander]			= function (commandable) return moving_state_modifier[commandable.moving_state] * 0.25 end -- not the best approximation
command_type_speed_handler[defines.command.build_base] 		= function (commandable) return moving_state_modifier[commandable.moving_state] * 0.5 end
command_type_speed_handler[defines.command.flee]			= function (commandable) return moving_state_modifier[commandable.moving_state] end
command_type_speed_handler[defines.command.stop]			= function (commandable) return 0 end
command_type_speed_handler[10] = function (commandable) return 1 end

local command_names = {}
command_names[defines.command.attack] = "attack"
command_names[defines.command.go_to_location] = "go_to_location"
command_names[defines.command.compound] = "compound"
command_names[defines.command.group] = "group"
command_names[defines.command.attack_area] = "attack_area"
command_names[defines.command.wander] = "wander"
command_names[defines.command.build_base] = "build_base"
command_names[defines.command.flee] = "flee"
command_names[defines.command.stop] = "stop"
command_names[10] = "MISSING"
]]--

--- calculates deviated shot_direction and range
---@param shot_direction MapPosition
---@param range double
---@param range_deviation double
---@param angle_devialtion double
---returns shoot direction, range and projectile speed
---@return MapPosition, double, double
local function apply_deviation(shot_direction, range, projectile_speed, range_deviation, angle_devialtion, speed_deviation)
	-- abusing short circuiting, to remove branching

	-- find random point inside unit circle, arbitrary picked axis controls range deviation percent, other - angle deviation percent
	local paired_random_values = ((range_deviation > 0 or angle_devialtion > 0) and
									math2d.position.rotate_vector({storage.generator() * 0.5, 0}, storage.generator() * 360))
									or { x = 0, y = 0}

	local range_deviation_coef = 1 + paired_random_values.x * range_deviation -- how much we over/under shoot target
	range = range * range_deviation_coef

	local angular_deviation_value = paired_random_values.y * angle_devialtion -- how much we miss target
	-- apply angular deviation conditionally
	shot_direction = (angle_devialtion > 0
						and math2d.position.rotate_vector(shot_direction, angular_deviation_value))
						or shot_direction

	projectile_speed = projectile_speed + ((speed_deviation > 0 and
											(2.0 * storage.generator() - 1.0) * speed_deviation)
											or 0)
	return shot_direction, range, projectile_speed
end

---@param target_entity LuaEntity
---@param start_pos MapPosition
---@param projectile_speed double?
---@return MapPosition
local function predict_target_position(target_entity, start_pos, projectile_speed)
	local target_pos = target_entity.position
	-- assuming that projectile doesn't inherit shooters speed
	if projectile_speed and projectile_speed > 0 then
		local commandable = target_entity.commandable
		-- apply prediction
		-- speed is a fake value, and API never exposes actual speed of the general unit, only maximum possible
		-- but for character, train, segmented unit we can read close enough exact value
		-- for general unit (aka biter) just do some guesing based on AI state
		local target_vel = (target_entity.type == "character" and ((target_entity.walking_state.walking and target_entity.character_running_speed) or 0)) -- 0 is true in Lua
							or (target_entity.train and (target_entity.train.speed or 0)) -- trains are special
							or ((target_entity.type == "segment" or target_entity.type == "segmented-unit") and ((target_entity.segmented_unit and target_entity.segmented_unit.target_speed) or 0))
							or (commandable and -- do we moving at all
								((commandable.moving_state ~= defines.moving_state.stuck and commandable.moving_state ~= defines.moving_state.stale and target_entity.effective_speed) or 0)
							)
							or target_entity.effective_speed or target_entity.speed or 0 -- order matters!
		-- CHEAT: guess slowdown modifier for commandable entities
		local commandable_multiplier = (commandable and commandable.command and commandable.command.type and command_type_speed_modifier[commandable.command.type]) or 1
		target_vel = target_vel * commandable_multiplier
		-- apply stickers
		target_vel = target_vel * ((target_entity.sticker_vehicle_modifiers and target_entity.sticker_vehicle_modifiers.speed_modifier) or 1)
		local target_dir = target_entity.orientation -- rotation value [0, 1), 0 - north, 0.25 - east, 0.5 - south, 0.75 - west

		-- Simple linear velocity vector approximation TODO: build lookup table? (actual orientation is limited anyway)
		local vx = math.sin(target_dir * 2 * math.pi) * target_vel
		local vy = -math.cos(target_dir * 2 * math.pi) * target_vel

		local dx = target_pos.x - start_pos.x -- horizontal offset to target
		local dy = target_pos.y - start_pos.y -- vertical offset to target
		local distance = math.sqrt(dx * dx + dy * dy)
		if distance > 0 then
			-- projectile_speed is in tiles per tick, 60 ticks per second
			local flight_time = distance / projectile_speed + prediction_overshoot_ticks -- deliberatly using average speed for prediction

			target_pos.x = target_pos.x + (vx * flight_time)
			target_pos.y = target_pos.y + (vy * flight_time)
		end
	end
	return target_pos
end

---@param turret LuaEntity
---@param ammo_inventory_define defines.inventory
---@return LuaItemStack?
local function get_active_turret_ammo(turret, ammo_inventory_define)
	local ammo_inventory = turret.get_inventory(ammo_inventory_define) or {} -- TODO: cache reference on inventory?
	-- first non empty slot is used by default
	for i = 1, #ammo_inventory do
		if ammo_inventory[i].valid_for_read then
			return ammo_inventory[i]
		end
	end
	return nil
end
---@param vehicle LuaEntity
---@param ammo_inventory_define defines.inventory
---@return LuaItemStack?
local function get_active_vehicle_ammo(vehicle, ammo_inventory_define)
	local ammo_inventory = vehicle.get_inventory(ammo_inventory_define) or {} -- TODO: cache reference on inventory?
	return ammo_inventory[vehicle.selected_gun_index]
end


---@param player LuaEntity
---@return LuaItemStack?, LuaItemStack?
local function get_active_player_gun_and_ammo(player)
	local selected_gun_index = player.selected_gun_index
	local gun_inv = player.get_inventory(defines.inventory.character_guns) or {} -- TODO: cache reference on inventory?
	local ammo_inventory = player.get_inventory(defines.inventory.character_ammo) or {} -- TODO: cache reference on inventory?
	return gun_inv[selected_gun_index], ammo_inventory[selected_gun_index]
end

---@param player LuaEntity
---@param max_range double
---@param vehicle LuaEntity? -- will override position, so 'remote control' won't screw up targetting
---@return MapPosition, LuaEntity?
local function pick_nearest_target(player, max_range, vehicle)
	local shooting_state = player.shooting_state
	local target_entity = nil
	local target_pos = nil
	if shooting_state.state == defines.shooting.shooting_selected then
		target_entity = player.selected
	elseif shooting_state.state == defines.shooting.shooting_enemies then
		local found
		if player_targeting == "directional" then
			if directional_snapping_radius > 0 then
				found = (vehicle or player).surface.find_entities_filtered{
					position = shooting_state.position,
					radius = directional_snapping_radius,
					collision_mask = commons.projectile_collision_mask_inverted,
					force = commons.get_targetable_forces_for(player.force.name),
					limit = 1
				}
			end
		else
			found = (vehicle or player).surface.find_entities_filtered{
				position = (vehicle or player).position,
				radius = max_range,
				collision_mask = commons.projectile_collision_mask_inverted,
				force = commons.get_targetable_forces_for(player.force.name),
				limit = 1
			}
		end
		if found and #found > 0 then
			target_entity = found[1]
		end
	end

	target_pos = (target_entity and target_entity.position) or shooting_state.position
	return target_pos, target_entity
end

---@param player_or_vehicle LuaEntity player or vehicle
---@param start_pos MapPosition initial position from where projectile will be fired
---@param target_pos MapPosition initial position of target
---@return MapPosition - updated position of target
local function fix_pointing_too_close(player_or_vehicle, start_pos, target_pos)
	local position = player_or_vehicle.position
	local to_target_pos_x = target_pos.x - position.x
	local to_target_pos_y = target_pos.y - position.y
	local dist_to_target_pos = math.sqrt(to_target_pos_x * to_target_pos_x + to_target_pos_y * to_target_pos_y)

	local to_start_pos_x = start_pos.x - position.x
	local to_start_pos_y = start_pos.y - position.y
	local dist_to_start_pos = math.sqrt(to_start_pos_x * to_start_pos_x + to_start_pos_y * to_start_pos_y)

	if not (dist_to_target_pos >= dist_to_start_pos) then -- Nan protected
		target_pos.x = position.x + to_start_pos_x * 2
		target_pos.y = position.y + to_start_pos_y * 2
	end
	return target_pos
end

--- deviation, tracer, projectile creation
---@param entity LuaEntity
---@param start_pos MapPosition
---@param target_pos MapPosition
---@param range double
---@param base_damage_modifiers table
---@param entity_configuration any
---@param entity_quality_cache QualityCacheElement
---@param ammo_name string?
local function process_event_common(entity, start_pos, target_pos, range, base_damage_modifiers, entity_configuration, entity_quality_cache, ammo_name)
	profile.start_profile("deviation_profiler") -- <0.01ms - negligible
	local entity_position = entity.position
	--[[
		IMPORTANT: we are calculating as if bullets is fired for center of turret
		This way range will be applied properly, even for ridiculous barrel offsets
		Also that removes need for 'aimed too close' fix for player and vehicle
	]]--
	local shot_direction = get_direction_to_target(entity_position, target_pos)
		or { math.sin(entity.orientation * 2 * math.pi), -math.cos(entity.orientation * 2 * math.pi) } -- pick entity orientation in rare case positions match exactly
	local projectile_speed = entity_configuration.projectile_speed
	local max_range

	do -- actual deviation
		local range_deviation = entity_configuration.range_deviation * entity_quality_cache.deviation_coef
		local angle_devialtion = entity_configuration.angle_deviation * entity_quality_cache.deviation_coef
		local speed_deviation = entity_configuration.projectile_speed_deviaton
		shot_direction, range, projectile_speed = apply_deviation(shot_direction, range, projectile_speed, range_deviation, angle_devialtion, speed_deviation)
		max_range = range * (1 + range_deviation)
	end
	profile.stop_profile("deviation_profiler")

	profile.start_profile("tracer_lookup_profiler") -- ~0.002ms - negligible
	local tracer = entity_configuration.projectile_override.tracer_name or commons.match_best_tracer(registered_tracers, ammo_name, ammo_source_type_map[entity.type])
	profile.stop_profile("tracer_lookup_profiler")

	local end_pos = {
		x = entity_position.x + shot_direction.x * range,
		y = entity_position.y + shot_direction.y * range,
	}

	profile.start_profile("debug_draws")
	debug_draw_circle(entity, target_pos, { r = 0, g = 255, b = 0}, true, 0.15)
	debug_draw_circle(entity, entity.position, { r = 0, g = 0, b = 255}, true, 0.15)
	debug_draw_circle(entity, start_pos, { r = 255, g = 0, b = 255}, true, 0.15)
	debug_draw_circle(entity, end_pos, { r = 255, g = 0, b = 0}, true, 0.15)
	debug_draw_line(entity, start_pos, end_pos, { r = 255, g = 255, b = 0})
	profile.stop_profile("debug_draws")

	profile.start_profile("spawn_profiler") -- ~0.02ms - fixed costs
	entity.surface.create_entity{
			name = tracer,
			position = start_pos,
			force = entity.force,
			source = entity,
			cause = entity,
			target = end_pos, -- NOT ENTITY BY DESIGN
			speed = projectile_speed,
			max_range = max_range,
			base_damage_modifiers = base_damage_modifiers,
			-- May conflit with other mods :(
			bonus_damage_modifiers = {}
	}
	profile.stop_profile("spawn_profiler")
end

---@param event EventData.on_script_trigger_effect
local function process_turret_event(event)
	profile.active_category("turret-")
	profile.prepare_profile{"cache_access_profiler", "cache_access_ammo_profiler", "cache_access_turret_profiler",
							"cache_access_force_profiler", "prediction_profiler", "debug_draws",
							"deviation_profiler", "tracer_lookup_profiler", "spawn_profiler"}
	profile.start_profile("total_profiler")

	if not event.effect_id or event.effect_id ~= "beshineis_missy_tracers--spawn-bullet-projectile" then
		return
	end

	local turret = event.source_entity
	if not turret or not turret.valid then
		return
	end

	profile.start_profile("cache_access_profiler") -- ~0.03
	profile.start_profile("cache_access_turret_profiler") -- <0.005ms - negligible
	local turret_quality_cache = cached_quality[(commons.using_quality and turret.quality.name) or commons.stub_quality]
	local turret_range_multiplier = turret_quality_cache.range_multiplier
	local turret_prototype_cache = cached_turret[turret.name]
	local turret_configuration = turret_prototype_cache.entity_configuration
	profile.stop_profile("cache_access_turret_profiler")

	-- This function located here boosts cache_access_profiler by 30% (!!!)
	local ammo = get_active_turret_ammo(turret, turret_prototype_cache.ammo_inventory_define) -- TODO: we can cache it per entity ideally
	profile.start_profile("cache_access_ammo_profiler") -- ~0.015
	local ammo_name = (ammo and ammo.name) or nil
	local ammo_cache = cached_ammo[ammo_name or "unknown"]
	local ammo_range_multiplyer = ammo_cache.source_type_turret.range_multiplier
	local ammo_damage_multiplier = (ammo and commons.using_quality and cached_quality[ammo.quality.name].damage_multiplier ) or 1 -- cache exclusively to allow non vanilla damage multipliers
	profile.stop_profile("cache_access_ammo_profiler")


	profile.start_profile("cache_access_force_profiler") -- <0.004ms - negligible
	local force = turret.force
	local force_technology_cache = cached_force_safe(force)
	local base_damage_modifiers = {
		damage_modifier = turret_prototype_cache.damage_multiplier * turret_quality_cache.damage_multiplier * ammo_damage_multiplier
			* force_technology_cache.ammo_category_damage_multiplier[ammo_cache.category] -- TODO: remove lookup? Cache in turret entity?
			* force_technology_cache.turret_damage_multiplier[turret.name] -- TODO: cache per turret entity instead?
	}
	profile.stop_profile("cache_access_force_profiler")
	profile.stop_profile("cache_access_profiler")

	profile.start_profile("prediction_profiler") -- <0.007ms - negligible
	local target_pos = predict_target_position(turret.shooting_target, turret.position, turret_configuration.projectile_speed)
	profile.stop_profile("prediction_profiler")

	local start_pos = event.source_position or { x = 0, y = 0}
	local range = turret_prototype_cache.range * turret_range_multiplier * ammo_range_multiplyer
	process_event_common(turret, start_pos, target_pos, range, base_damage_modifiers, turret_configuration, turret_quality_cache, ammo_name)

	profile.stop_profile("total_profiler")
	profile.active_category(nil)
end

---@param event EventData.on_script_trigger_effect
local function process_player_event(event)
	profile.active_category("player-")
	profile.prepare_profile{"cache_access_profiler", "cache_access_ammo_profiler", "cache_access_player_profiler",
							"cache_access_force_profiler", "pick_target_profiler", "prediction_profiler", "debug_draws",
							"deviation_profiler", "tracer_lookup_profiler", "spawn_profiler"}
	profile.start_profile("total_profiler") -- ~0.11ms

	if not event.effect_id or event.effect_id ~= "beshineis_missy_tracers--spawn-bullet-projectile" then
		return
	end

	local player = event.source_entity
	if not player or not player.valid then
		return
	end

	profile.start_profile("cache_access_profiler") -- ~0.033ms
	local gun, ammo = get_active_player_gun_and_ammo(player) -- <0.015ms - too much, but there is limited number of players on the map, so can do

	profile.start_profile("cache_access_ammo_profiler") -- ~0.01ms
	local ammo_name = (ammo and ammo.name) or nil
	local ammo_cache = cached_ammo[ammo_name or "unknown"]
	local ammo_range_multiplyer = ammo_cache.source_type_turret.range_multiplier
	local ammo_damage_multiplier = (ammo and commons.using_quality and cached_quality[ammo.quality.name].damage_multiplier ) or 1 -- cache exclusively to allow non vanilla damage multipliers
	profile.stop_profile("cache_access_ammo_profiler")

	profile.start_profile("cache_access_player_profiler") -- ~0.003ms - negligible
	local gun_quality_cache = cached_quality[(commons.using_quality and gun and gun.quality.name) or commons.stub_quality]
	local gun_range_multiplier = gun_quality_cache.range_multiplier
	local gun_prototype_cache = cached_gun[(gun and gun.name) or "unknown"]
	local gun_configuration = gun_prototype_cache.entity_configuration
	profile.stop_profile("cache_access_player_profiler")

	profile.start_profile("cache_access_force_profiler") -- ~0.004ms - negligible
	local force = player.force
	local force_technology_cache = cached_force_safe(force)
	local base_damage_modifiers = {
		damage_modifier = gun_quality_cache.damage_multiplier * ammo_damage_multiplier
			* force_technology_cache.ammo_category_damage_multiplier[ammo_cache.category] -- TODO: remove lookup? Cache in turret entity?
	}
	profile.stop_profile("cache_access_force_profiler")
	profile.stop_profile("cache_access_profiler")

	local range = gun_prototype_cache.range * gun_range_multiplier * ammo_range_multiplyer

	profile.start_profile("pick_target_profiler") -- ~0.033 - bad, but expected
	local shooting_state = player.shooting_state
	if shooting_state.state == defines.shooting.not_shooting then
		error("Shooting event fired, but shooter isn't shooting.")
	end

	---@type LuaEntity?
	local target_entity = nil
	local target_pos = shooting_state.position
	if player_targeting ~= "entity" then
		target_pos, target_entity = pick_nearest_target(player, range)
	end
	profile.stop_profile("pick_target_profiler")

	profile.start_profile("prediction_profiler") -- ~0.001ms for "lua" + "direction"/"entity" targeting, ~0.007ms for others
	if target_entity and (player_targeting == "entity_leading" or mode_of_operation == "unified") then
		target_pos = predict_target_position(target_entity, player.position, gun_configuration.projectile_speed)
	end
	profile.stop_profile("prediction_profiler")

	local start_pos = event.source_position or { x = 0, y = 0}
	process_event_common(player, start_pos, target_pos, range, base_damage_modifiers, gun_configuration, gun_quality_cache, ammo_name)

	profile.stop_profile("total_profiler")
	profile.active_category(nil)
end

---@param event EventData.on_script_trigger_effect
local function process_vehicle_event(event)
	profile.active_category("vehicle-")
	profile.prepare_profile{"cache_access_profiler", "cache_access_ammo_profiler", "cache_access_gun_profiler",
							"cache_access_vehicle_profiler", "cache_access_force_profiler", "pick_target_profiler", "prediction_profiler", "debug_draws",
							"deviation_profiler", "tracer_lookup_profiler", "spawn_profiler"}
	profile.start_profile("total_profiler")

	if not event.effect_id or event.effect_id ~= "beshineis_missy_tracers--spawn-bullet-projectile" then
		return
	end

	local vehicle = event.source_entity
	if not vehicle or not vehicle.valid then
		return
	end

	local shooter = (vehicle.driver_is_gunner and vehicle.get_driver()) or (not vehicle.driver_is_gunner and (vehicle.get_passenger() or vehicle.get_driver()))
	if not shooter then
		error("Vehicle " .. vehicle.name .. " is shooting on its own. Has AI uprising begun? Notify mod author")
	end
	---@cast shooter LuaEntity

	profile.start_profile("cache_access_profiler")
	profile.start_profile("cache_access_vehicle_profiler") -- ~0.003ms - negligible
	local vehicle_quality_cache = cached_quality[(commons.using_quality and vehicle.quality.name) or commons.stub_quality]
	local vehicle_prototype_cache = cached_vehicle[vehicle.name]
	--local vehicle_configuration = vehicle_prototype_cache.entity_configuration
	profile.stop_profile("cache_access_vehicle_profiler")

	local ammo = get_active_vehicle_ammo(vehicle, vehicle_prototype_cache.ammo_inventory_define)

	profile.start_profile("cache_access_ammo_profiler")
	local ammo_name = (ammo and ammo.name) or nil
	local ammo_cache = cached_ammo[ammo_name or "unknown"]
	local ammo_range_multiplyer = ammo_cache.source_type_turret.range_multiplier
	local ammo_damage_multiplier = (ammo and commons.using_quality and cached_quality[ammo.quality.name].damage_multiplier ) or 1 -- cache exclusively to allow non vanilla damage multipliers
	profile.stop_profile("cache_access_ammo_profiler")

	profile.start_profile("cache_access_gun_profiler") -- ~0.003ms - negligible
	-- not a mistake! quality is stored on vehicle, but gun is the thing shooting
	local gun_range_multiplier = vehicle_quality_cache.range_multiplier
	local gun_prototype_cache = vehicle_prototype_cache.indexed_guns[vehicle.selected_gun_index] or cached_gun["unknown"] -- should always be present
	local gun_configuration = gun_prototype_cache.entity_configuration
	profile.stop_profile("cache_access_gun_profiler")

	profile.start_profile("cache_access_force_profiler") -- ~0.004ms - negligible
	local force = shooter.force
	local force_technology_cache = cached_force_safe(force)
	local base_damage_modifiers = {
		damage_modifier = vehicle_quality_cache.damage_multiplier * ammo_damage_multiplier
			* force_technology_cache.ammo_category_damage_multiplier[ammo_cache.category] -- TODO: remove lookup? Cache in turret entity?
	}
	profile.stop_profile("cache_access_force_profiler")
	profile.stop_profile("cache_access_profiler")

	local range = gun_prototype_cache.range * gun_range_multiplier * ammo_range_multiplyer

	profile.start_profile("pick_target_profiler") -- ~0.033 - bad, but expected
	local shooting_state = shooter.shooting_state
	--[[ -- for vehicle it is possible, when turret is not rotated towards target
	if shooting_state.state == defines.shooting.not_shooting then
		error("Shooting event fired, but shooter isn't shooting.")
		return
	end
	]]--

	---@type LuaEntity?
	local target_entity = nil
	local target_pos = shooting_state.position
	if player_targeting ~= "entity" then
		target_pos, target_entity = pick_nearest_target(shooter, range, vehicle)
	end

	profile.stop_profile("pick_target_profiler")

	profile.start_profile("prediction_profiler") -- ~0.001ms for "lua" + "direction"/"entity" targeting, ~0.007ms for others
	if target_entity and (player_targeting == "entity_leading" or mode_of_operation == "unified") then
		target_pos = predict_target_position(target_entity, vehicle.position, gun_configuration.projectile_speed)
	end
	profile.stop_profile("prediction_profiler")

	local start_pos = event.source_position or { x = 0, y = 0}
	process_event_common(vehicle, start_pos, target_pos, range, base_damage_modifiers, gun_configuration, vehicle_quality_cache, ammo_name)

	profile.stop_profile("total_profiler")
	profile.active_category(nil)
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
--[[
+ need events:
on_player_dropped_item_into_entity
on_player_gun_inventory_changed
on_player_ammo_inventory_changed
defines.events.on_player_fast_transferred (crtl click)
defines.events.on_player_cursor_stack_changed - if hovered over turret GUI and dropped from there
defines.events.on_gui_closed - related to one above


script.on_event(defines.events.on_built_entity, add_entity_to_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
script.on_event(defines.events.on_robot_built_entity, add_entity_to_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
script.on_event(defines.events.on_space_platform_built_entity, add_entity_to_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
script.on_event(defines.events.script_raised_built, add_entity_to_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
script.on_event(defines.events.script_raised_revive, add_entity_to_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})

script.on_event(defines.events.on_player_mined_entity, remove_entity_from_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
script.on_event(defines.events.on_robot_mined_entity, remove_entity_from_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
script.on_event(defines.events.on_space_platform_mined_entity, remove_entity_from_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
script.on_event(defines.events.on_entity_died, remove_entity_from_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
script.on_event(defines.events.script_raised_destroy, remove_entity_from_list, {{filter="type", type = "ammo-turret"},{filter="type", type = "car"},{filter="type", type = "spider-vehicle"},{filter="type", type = "artillery-turret"},{filter="type", type = "artillery-wagon"}})
]]--

--[[
script.on_event(defines.events.on_entity_damaged, function(event)
  local entity = event.entity
  local exact_damage = event.final_damage_amount
  local raw_damage = event.original_damage_amount

  game.print(entity.name .. " took " .. exact_damage .. " damage (raw: " .. raw_damage .. ") from (".. ((event.cause and event.cause.name) or "..." ) ..")", { sound = defines.print_sound.never })
end)
]]--
