if beshineis_missy_tracers_utils then
	return beshineis_missy_tracers_utils
end
local beshineis_missy_tracers_utils_obj = {}


do
---Set of settings applied to any projectile created for ammo_prototype_name with name matching matching_strings
---@class ProjectileArchetype
---
---List of patterns to be found in ammo_prototype_name
---@field matching_strings table<string>
---
---Damage that will be set as base projectile damage, if ammo_prototype has none
---@field reference_damage double
---
---Piercing damage. If not provided it will be calculated as a scaled actual damage for ammo_prototype containing 'piercing' in its name
---@field piercing_damage double?
---
---Name of prototype that will be used as 'cosmetic' effect on hit.
---@field explosion_prototype_name string?
---
---Path to animation file. Some values are hardcoded for now:
---width = 16,
-- height = 496,
-- frame_count = 17,
-- shift - calculated from height
---
---@field animation_filename string
---
---Path to animation file (used for shotgun pellets). Some values are hardcoded for now:
---width = 16,
-- height = 496,
-- frame_count = 17,
-- shift - calculated from height
--
---@field tinted_animation_filename string?
---
---Projectile light settings
---
---@field light LightDefinition
---
local ProjectileArchetype={
}
end

beshineis_missy_tracers_utils_obj.using_quality = (helpers.stage == "runtime" and script.feature_flags["quality"]) or (helpers.stage ~= "runtime" and feature_flags["quality"]) or false
---@type QualityName
beshineis_missy_tracers_utils_obj.stub_quality = "quality_unknown"
-- empty if quality is absent
local deviation_scale_per_quality = {
	quality_unknown = 1, -- stub if quality not present
}

-- TODO: remove when naive is removed
---@param quality_name QualityName
function beshineis_missy_tracers_utils_obj.deviation_coef_for(quality_name)
	return deviation_scale_per_quality[quality_name] or 1
end

do -- prepare quality table
	local deviation_coef_reduction_per_quality_level = 0

	---@param quality_name string
	---@param quality QualityPrototype
	local function prepare_quality(quality_name, quality)
		deviation_scale_per_quality[quality_name] = 1 - math.max(0, math.min(1, quality.level * deviation_coef_reduction_per_quality_level))
	end

	if beshineis_missy_tracers_utils_obj.using_quality and helpers.stage ~= "settings" then
		deviation_coef_reduction_per_quality_level = tonumber(settings.startup["beshineis_missy_tracers--deviation_coef_reduction_per_quality_level"].value) or 0
		if deviation_coef_reduction_per_quality_level > 0 then
			if helpers.stage == "prototype" then
				for name, quality in pairs(data.raw["quality"]) do
					prepare_quality(name, quality)
				end
			elseif helpers.stage == "runtime" then
				for name, quality in pairs(prototypes.quality) do
					prepare_quality(name, quality)
				end
			end
		end
	end
end


---@param ammo_prototype_name string
---@param source_type AmmoSourceType
---@return string
function beshineis_missy_tracers_utils_obj.generate_tracer_name(ammo_prototype_name, source_type)
	return string.format("visual-tracer-projectile_%s_%s", ammo_prototype_name, source_type)
end

---@param tracers table<string, table<string, string>>
---@param ammo_prototype_name string? easier to filter here, than from the callsite
---@param source_type AmmoSourceType
---@return string
function beshineis_missy_tracers_utils_obj.match_best_tracer(tracers, ammo_prototype_name, source_type)
	local tracer_map = tracers and ammo_prototype_name and tracers[ammo_prototype_name]
	local tracer_name = tracer_map and (tracer_map[source_type] or tracer_map["default"])
	if not tracer_name then
		error(string.format("No tracer was defined for ammo=\"%s\" with source_type=\"%s\".", ammo_prototype_name, source_type))
	end
	return tracer_name
end

---@type table<CollisionLayerID, boolean>
beshineis_missy_tracers_utils_obj.projectile_collision_mask = {
	object = true,
	player = true,
	trigger_target = true,
	train = true
}

---@type table<CollisionLayerID, boolean>
beshineis_missy_tracers_utils_obj.projectile_collision_mask_inverted = {}

do -- generate inverted projectile_collision_mask
	if helpers.stage == "prototype" then
		-- "flying" is non vanilla, so we need to be sure, before adding potentially non-existing layer
		if data.raw["collision-layer"] and data.raw["collision-layer"]["flying"] then
			beshineis_missy_tracers_utils_obj.projectile_collision_mask["flying"] = true
		end

		for name, _ in pairs(data.raw["collision-layer"]) do
			if not beshineis_missy_tracers_utils_obj.projectile_collision_mask[name] then
				beshineis_missy_tracers_utils_obj.projectile_collision_mask_inverted[name] = true
			end
		end
	elseif helpers.stage == "runtime" then
		-- "flying" is non vanilla, so we need to be sure, before adding potentially non-existing layer
		if prototypes.collision_layer and prototypes.collision_layer["flying"] then
			beshineis_missy_tracers_utils_obj.projectile_collision_mask["flying"] = true
		end

		for name, _ in pairs(prototypes.collision_layer) do
			if not beshineis_missy_tracers_utils_obj.projectile_collision_mask[name] then
				beshineis_missy_tracers_utils_obj.projectile_collision_mask_inverted[name] = true
			end
		end
	end
end


---@type table<ForceID>
beshineis_missy_tracers_utils_obj.targetable_forces = (helpers.stage == "runtime" and storage.targetable_forces) or {
	"enemy"
}

---@param force LuaForce
function beshineis_missy_tracers_utils_obj.on_force_created(force)
	beshineis_missy_tracers_utils_obj.targetable_forces[#beshineis_missy_tracers_utils_obj.targetable_forces + 1] = force.name
	if helpers.stage == "runtime" then
		storage.targetable_forces = beshineis_missy_tracers_utils_obj.targetable_forces
	end
end

-- only runtime knows all forces
if helpers.stage == "runtime" then
	script.on_event(defines.events.on_force_created, function(event)
		beshineis_missy_tracers_utils_obj.on_force_created(event.force)
	end)
end

---@param force ForceID
function beshineis_missy_tracers_utils_obj.get_targetable_forces_for(force)
	local result = { table.unpack(beshineis_missy_tracers_utils_obj.targetable_forces) }
	for index, name in ipairs(result) do
		if name == force then
			table.remove(result, index)
			break
		end
	end
	return result
end

do
	local tracer_length_scale = tonumber(settings.startup["beshineis_missy_tracers--tracer_length_scale"].value) or 0.5

	beshineis_missy_tracers_utils_obj.projectile_animation_height_px = tracer_length_scale * 496
	local projectile_animation_height_tiles = beshineis_missy_tracers_utils_obj.projectile_animation_height_px / 32 -- in tiles
	beshineis_missy_tracers_utils_obj.projectile_animation_shift_y = projectile_animation_height_tiles / 2 or 0
end

---@param string string
function beshineis_missy_tracers_utils_obj.record_error(string)
	---@diagnostic disable-next-line: missing-fields, assign-type-mismatch
	log({ "", {"mod-name." .. script.mod_name }, string})

	if helpers.stage == "runtime" then
		---@diagnostic disable-next-line: missing-fields, assign-type-mismatch
		game.print({ "", "[", {"mod-name." .. script.mod_name }, "] ", string})
	else
		local accumulated_errors = data.raw["mod-data"]["accumulated_errors"] or {}
		accumulated_errors[#accumulated_errors + 1] = string

		data:extend({
			{
				type = "mod-data",
				name = "beshineis_missy_tracers--accumulated_errors",
				data_type = "beshineis_missy_tracers.accumulated_errors",
				data = accumulated_errors,
				hidden = true,
				hidden_in_factoriopedia = true
			}
		})
	end
end

function beshineis_missy_tracers_utils_obj.print_accumulated_errors()
	local accumulated_errors = prototypes.mod_data["accumulated_errors"] or {}
	for index, error in ipairs(accumulated_errors) do
		-- play sound only for first error to draw attention
		---@diagnostic disable-next-line: missing-fields, assign-type-mismatch
		game.print({ "", "[", {"mod-name." .. script.mod_name }, "] ", error}, { sound = (index == 1 and defines.print_sound.always) or defines.print_sound.never })
	end
end

beshineis_missy_tracers_utils = beshineis_missy_tracers_utils_obj
return beshineis_missy_tracers_utils_obj
