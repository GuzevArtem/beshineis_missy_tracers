require("control_cached")
--require("control_naive")

--[[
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

local units_prev_positions = {}

local chunk_radius = 2

script.on_event(defines.events.on_tick, function(event)
	local player = game.players[1]
	local surface = game.players[1].surface
	local units = surface.find_entities_filtered{type = "unit"}
		for _, unit in pairs(units) do
		if not unit.valid then
			goto next_unit
		end

		local unit_cx = math.floor(unit.position.x / 32)
		local unit_cy = math.floor(unit.position.y / 32)
		local player_cx = math.floor(player.position.x / 32)
		local player_cy = math.floor(player.position.y / 32)

		-- Check if within X chunks on both X and Y axes
		if math.abs(unit_cx - player_cx) > chunk_radius
			and math.abs(unit_cy - player_cy) > chunk_radius then
			goto next_unit
		end

		local old_position = units_prev_positions[unit.unit_number]
		if old_position then
			local current_position = unit.position
			local dx = current_position.x - old_position.x
			local dy = current_position.y - old_position.y

			local speed = math.sqrt(dx*dx + dy*dy) -- speed is dist per 1 tick, so it is the same

			local calculated_speed = unit.effective_speed
			local command = (unit.commandable.command and unit.commandable.command.type) or 10

			if command == defines.command.wander or command == defines.command.compound then
				goto next_unit
			end

			local command_name = command_names[command]
			local commandable_multiplier = (unit.commandable and command_type_speed_handler[command](unit.commandable) or 1)
			calculated_speed = calculated_speed * commandable_multiplier

			game.print(string.format(
				"[Tick %d] %s (ID %d): effective %.4f observed %.4f calculated %.4f (%s)",
				event.tick,
				unit.name,
				unit.unit_number,
				unit.effective_speed,
				speed,
				calculated_speed,
				command_name
				), { sound = defines.print_sound.never })
		end
		units_prev_positions[unit.unit_number] = unit.position

		::next_unit::
	end
end)
]]--