require("util") -- to initialize default libs properly
local utils = require("libs/utils")

local MOD_NAME_RAW = script.mod_name
local MOD_NAME = { "mod-name." .. MOD_NAME_RAW }

local archetypes_map = prototypes.mod_data["beshineis_missy_tracers--mod_data-ProjectileArchetypes_overrides"].data
local entity_configurations = (prototypes.mod_data["beshineis_missy_tracers--mod_data-entity_configuration_overrides"] or { data = {}}).data

local deviation_coef_reduction_per_quality_level = tonumber(settings.startup["beshineis_missy_tracers--deviation_coef_reduction_per_quality_level"].value) or 0
local minimal_bullet_range = tonumber(settings.startup["beshineis_missy_tracers--minimal_bullet_range"].value) or 15 -- pistol as default minimal_bullet_range

local ammo_source_types_array = { "default", "player", "turret", "vehicle" }

-- list of prototype types that could fire bullets
---@type table<string, boolean>
local supported_weapon_prototype_types = {
	["ammo-turret"] = true,
	["fluid-turret"] = true,
	["turret"] = true,
	["artillery-turret"] = true,
	["artillery-wagon"] = true,
	["locomotive"] = true,
	["cargo-wagon"] = true,
	["fluid-wagon"] = true,
	["car"] = true,
	["spider-vehicle"] = true,
	["gun"] = true
	-- TODO: combat robot??? never checked how it works :(
}

---@type table<string, ("default")|("turret")|("vehicle")|("player")>
ammo_source_type_map = {
	["ammo-turret"] = "turret",
	["fluid-turret"] = "turret",
	["turret"] = "turret",
	["artillery-turret"] = "turret",
	["artillery-wagon"] = "vehicle",
	["locomotive"] = "vehicle",
	["cargo-wagon"] = "vehicle",
	["fluid-wagon"] = "vehicle",
	["car"] = "vehicle",
	["spider-vehicle"] = "vehicle",
	["character"] = "player"
}

---@param ammo_prototype_name string
---@return ProjectileArchetype
local function match_archetype(ammo_prototype_name)
	for _, archetype in pairs(archetypes_map) do
		for _, str in ipairs(archetype.matching_strings) do
			if string.find(ammo_prototype_name, str, 1) then
				return archetype
			end
		end
	end
	return archetypes_map["unknown"]
end

---@param ammo_category AmmoCategoryID
function valid_ammo_category(ammo_category)
	return ammo_category and (((type(ammo_category) == "string" and ammo_category) or ammo_category.name) == "bullet")
end

--#region cache

---@type table<ItemName, LuaItemPrototype>
supported_item_prototypes = {}

---@type table<ItemName, LuaEntityPrototype>
supported_entity_prototypes = {}

do
	---@class QualityCacheElement
	---@field range_multiplier double
	---@field damage_multiplier double
	---@field deviation_coef double
	local quality_cache_element = {}
end

---@type table<QualityName, QualityCacheElement>
local cached_quality = {}
cached_quality[utils.stub_quality] = {
	range_multiplier = 1,
	damage_multiplier = 1,
	deviation_coef = 1,
}

do
	---@class ForceTechnologyCacheElement
	---@field ammo_category_damage_multiplier table<AmmoCategoryName, double>
	---@field turret_damage_multiplier table<TurretName, double>
	local force_technology_element = {}
end

---@type table<ForceID, ForceTechnologyCacheElement>
cached_force_technology = {}

do
	---@class AmmoTypeCacheElement
	---@field range_multiplier double
	-- ---@field base_damage double
	local ammo_type_cache_element = {}

	---@class AmmoCacheElement
	---@field archetype ProjectileArchetype
	---@field source_type table<("default")|("player")|("turret")|("vehicle"), AmmoTypeCacheElement>
	local ammo_cache_element = {}
end

---@type table<string, AmmoCacheElement>
local cached_ammo = {}
cached_ammo["unknown"] = {
	archetype = archetypes_map["unknown"],
	source_type = {
		default = {
			range_multiplier = 1,
			--base_damage = 0, -- useless for now
		}
	}
}

do
	---@class GunCacheElement
	---@field range double
	---@field entity_configuration table
	local gun_cache_element = {}
end

---@type table<string, GunCacheElement>
local cached_gun = {}

do
	---@class TurretCacheElement
	---@field range double
	---@field damage_multiplier double
	---@field rotation_speed double
	---@field entity_configuration table
	local turret_cache_element = {}
end

---@type table<string, TurretCacheElement>
local cached_turret = {}

do
	---@class VehicleCacheElement
	---@field indexed_guns (GunCacheElement|false)[]
	---@field entity_configuration table
	local vehicle_cache_element = {}
end

---@type table<string, VehicleCacheElement>
local cached_vehicle = {}

--#endregion


--#region supported entities checks

---@param ammo_name string
---@param ammo_prototype LuaItemPrototype
---@return boolean
function is_ammo_supported(ammo_name, ammo_prototype)
	return ammo_prototype and ammo_prototype.valid and valid_ammo_category(ammo_prototype.ammo_category)
end

---@param gun_name string
---@param gun_prototype LuaItemPrototype
---@return boolean
function is_gun_supported(gun_name, gun_prototype)
	if not gun_prototype or not gun_prototype.valid or not gun_prototype.attack_parameters then
		return false
	end

	for _, ammo_category_id in ipairs(gun_prototype.attack_parameters.ammo_categories) do
		if valid_ammo_category(ammo_category_id) then
			return true
		end
	end

	return valid_ammo_category(gun_prototype.attack_parameters.ammo_category)
end

---@param turret_name string
---@param turret_prototype LuaEntityPrototype
---@return boolean
function is_turret_supported(turret_name, turret_prototype)
	if not turret_prototype or not turret_prototype.valid or not turret_prototype.attack_parameters then
		return false
	end

	for _, ammo_category_id in ipairs(turret_prototype.attack_parameters.ammo_categories) do
		if valid_ammo_category(ammo_category_id) then
			return true
		end
	end

	return valid_ammo_category(turret_prototype.attack_parameters.ammo_category)
end

---@param vehicle_name string
---@param vehicle_prototype LuaEntityPrototype
---@return boolean
function is_vehicle_supported(vehicle_name, vehicle_prototype)
	if not vehicle_prototype or not vehicle_prototype.valid or not vehicle_prototype.guns then
		return false
	end

	for gun_name, gun_prototype in pairs(vehicle_prototype.guns) do
		if is_gun_supported(gun_name, gun_prototype) then
			return true
		end
	end
	return false
end

--#endregion

---@param quality_name QualityName
---@param quality_prototype LuaQualityPrototype
local function cache_quality(quality_name, quality_prototype)
	if not cached_quality[quality_name] then
		cached_quality[quality_name] = table.deepcopy(cached_quality[utils.stub_quality])
	end

	local quality_cached = cached_quality[quality_name]

	quality_cached.range_multiplier = quality_prototype.range_multiplier
	quality_cached.damage_multiplier = quality_prototype.default_multiplier

	-- modded
	quality_cached.deviation_coef = 1 - math.max(0, math.min(1, quality_prototype.level * deviation_coef_reduction_per_quality_level)) -- 1 for normal, 0.9 for uncommon ... etc
end

---@param force_name string
---@param force LuaForce
function cache_force(force_name, force)
	if not cached_force_technology[force_name] then
		cached_force_technology[force_name] = {
			ammo_category_damage_multiplier = {},
			turret_damage_multiplier = {}
			-- TODO: deviation reduction research?
		}
	end

	local force_technology = cached_force_technology[force_name]
	for ammo_category_name, ammo_category in pairs(prototypes.ammo_category) do
		if not valid_ammo_category(ammo_category) then
			force_technology.ammo_category_damage_multiplier[ammo_category_name] = nil -- remove category if it was supported before
			goto next_ammo_category
		end
		force_technology.ammo_category_damage_multiplier[ammo_category_name] = 1.0 + force.get_ammo_damage_modifier(ammo_category_name)
		::next_ammo_category::
	end

	for name, prototype in pairs(supported_entity_prototypes) do
		local prototype_type = prototype.type

		-- only turrets
		if ammo_source_type_map[prototype_type] == "turret" then
			if is_turret_supported(name, prototype) then
				force_technology.turret_damage_multiplier[name] = 1.0 + force.get_turret_attack_modifier(prototype)
			end
		end
	end

end

---@param ammo_name string
---@param ammo_prototype LuaItemPrototype
---@return integer how many prototypes were cached
local function cache_ammo(ammo_name, ammo_prototype)
	if not cached_ammo[ammo_name] then
		cached_ammo[ammo_name] = table.deepcopy(cached_ammo["unknown"])
	end
	local counter = 0

	local ammo_cached = cached_ammo[ammo_name]
	ammo_cached.archetype = match_archetype(ammo_name)
	for _, ammo_source_type_name in ipairs(ammo_source_types_array) do
		local ammo_type = ammo_prototype.get_ammo_type(ammo_source_type_name)
		if ammo_type then
			counter = counter + 1

			if not ammo_cached.source_type[ammo_source_type_name] then
				ammo_cached.source_type[ammo_source_type_name] = table.deepcopy(cached_ammo["unknown"].source_type["default"])
			end

			ammo_cached.source_type[ammo_source_type_name] = {
				range_multiplier = ammo_type.range_modifier,
				-- base_damage = ammo_cached.archetype.reference_damage -- TODO: for now values is deliberatly removed during projectile prototype creations
			}
		end
	end

	if counter == 0 then
		error(ammo_name .. " has 0 ammo types assosiated with it. Should never happen.")
	end

	return counter
end

---@param gun_name string
---@param gun_prototype LuaItemPrototype
---@return integer how many prototypes were cached
local function cache_gun(gun_name, gun_prototype)
	if not cached_gun[gun_name] then
		---@diagnostic disable-next-line: missing-fields
		cached_gun[gun_name] = {}
	end

	local gun_cache = cached_gun[gun_name]

	gun_cache.range = (gun_prototype.attack_parameters and gun_prototype.attack_parameters.range) or minimal_bullet_range
	gun_cache.range = math.max(gun_cache.range, minimal_bullet_range) -- should never be invoked, due to editing of prototypes on data stage, but let it be here

	gun_cache.entity_configuration = entity_configurations[gun_name] or entity_configurations["default"]
	return 1
end

---@param turret_name string
---@param turret_prototype LuaEntityPrototype
---@return integer how many prototypes were cached
local function cache_turret(turret_name, turret_prototype)
	if not cached_turret[turret_name] then
		---@diagnostic disable-next-line: missing-fields
		cached_turret[turret_name] = {}
	end

	local turret_cache = cached_turret[turret_name]

	turret_cache.range = (turret_prototype.attack_parameters and turret_prototype.attack_parameters.range) or minimal_bullet_range
	turret_cache.range = math.max(turret_cache.range, minimal_bullet_range) -- should never be invoked, due to editing of prototypes on data stage, but let it be here

	turret_cache.rotation_speed = turret_prototype.rotation_speed

	turret_cache.entity_configuration = entity_configurations[turret_name] or entity_configurations["default"]
	return 1
end

---@param vehicle_name string
---@param vehicle_prototype LuaEntityPrototype
---@return integer how many prototypes were cached
local function cache_vehicle(vehicle_name, vehicle_prototype)
	if not cached_vehicle[vehicle_name] then
		---@diagnostic disable-next-line: missing-fields
		cached_vehicle[vehicle_name] = {
			indexed_guns = {}
		}
	end

	local vehicle_cache = cached_vehicle[vehicle_name]

	-- map guns configurations
	for gun_index, gun_prototype in pairs(vehicle_prototype.indexed_guns) do
		local gun_cache = cached_gun[gun_prototype.name]
		if gun_cache then
			vehicle_cache.indexed_guns[gun_index] = gun_cache
		else
			vehicle_cache.indexed_guns[gun_index] = false -- non nil, so it will behave as array, but we can do `if indexed_gun then`
		end
	end
	return 1
end

--- caches (or updates) prototypes in storage
---@param on_init boolean
function cache_prototypes(on_init)
	do -- quality
		if utils.using_quality then
			for name, prototype in pairs(prototypes.quality) do
				---@cast prototype LuaQualityPrototype
				cache_quality(name, prototype)
			end
		end
	end

	do -- force (technologies)
		local profiler = helpers.create_profiler()
		local forces_count = 0
		if on_init then
			if not storage.cached_force_technology then
				storage.cached_force_technology = {}
			end
			for name, force in pairs(game.forces) do
				cache_force(name, force)
				forces_count = forces_count + 1
			end
		else
			cached_force_technology = storage.cached_force_technology
			forces_count = table_size(cached_force_technology)
		end

		profiler.stop()
		---@diagnostic disable-next-line: assign-type-mismatch
		log({"", "[", MOD_NAME, "] Cached ", tostring(forces_count), " forces types in: ", profiler})
	end

	do -- ammo and guns
		local cached_ammo_count = 0
		local cached_handheld_count = 0
		local profiler = helpers.create_profiler()
		for name, prototype in pairs(prototypes.item) do
			local prototype_type = prototype.type

			if prototype_type == "ammo" then
				if is_ammo_supported(name, prototype) then
					supported_item_prototypes[name] = prototype
					local cached_amount = cache_ammo(name, prototype)
					cached_ammo_count = cached_ammo_count + cached_amount
				end
			elseif prototype_type == "gun" then
				if is_gun_supported(name, prototype) then
					supported_item_prototypes[name] = prototype
					local cached_amount = cache_gun(name, prototype)
					cached_handheld_count = cached_handheld_count + cached_amount
				end
			end
		end

		profiler.stop()
		---@diagnostic disable-next-line: assign-type-mismatch
		log({"", "[", MOD_NAME, "] Cached ", tostring(cached_ammo_count), " ammo, ", tostring(cached_handheld_count), " handheld types in: ", profiler})
	end

	do -- turrets and vehicles
		local cached_turrets_count = 0
		local cached_vehicles_count = 0
		local profiler = helpers.create_profiler()
		for name, prototype in pairs(prototypes.entity) do
			local prototype_type = prototype.type
			if not supported_weapon_prototype_types[prototype_type] then
				goto next_prototype
			end

			-- do classification
			if ammo_source_type_map[prototype_type] == "turret" then
				if is_turret_supported(name, prototype) then
					supported_entity_prototypes[name] = prototype
					local cached_amount = cache_turret(name, prototype)
					cached_turrets_count = cached_turrets_count + cached_amount
				end
			elseif ammo_source_type_map[prototype_type] == "vehicle" then
				if is_vehicle_supported(name, prototype) then
					supported_entity_prototypes[name] = prototype
					local cached_amount = cache_vehicle(name, prototype)
					cached_vehicles_count = cached_vehicles_count + cached_amount
				end
			else
				error("Unknown entity prototype recieved:" .. name)
			end

			::next_prototype::
		end

		profiler.stop()
		---@diagnostic disable-next-line: assign-type-mismatch
		log({"", "[", MOD_NAME, "] Cached ", tostring(cached_turrets_count), " turret, ", tostring(cached_vehicles_count), " vehicle types in: ", profiler})
	end
end
--#endregion