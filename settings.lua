--localized description placeholders are a mess
---@diagnostic disable: assign-type-mismatch, missing-fields
require("libs/profile")

data:extend({
-- hidden settings first
	{
		hidden = true,
		type = "double-setting",
		name = "beshineis_missy_tracers--acceleration",
		setting_type = "startup",
		default_value = 0.0,
		minimum_value = -0.1,
		maximum_value = 0.1,
		order = "h1",
	},
	{
		hidden = true,
		forced_value = true,
		type = "double-setting",
		name = "beshineis_missy_tracers--speed",
		setting_type = "startup",
		default_value = 1.85,
		minimum_value = 0.5,
		maximum_value = 4.0,
		order = "h2",
	},
	{
		hidden = true,
		type = "double-setting",
		name = "beshineis_missy_tracers--speed_deviation",
		setting_type = "startup",
		default_value = 0.15,
		minimum_value = 0.0,
		maximum_value = 1.0,
		order = "h2",
	},
	{
		hidden = true,
		type = "int-setting",
		name = "beshineis_missy_tracers--brackets_count",
		setting_type = "startup",
		default_value = 10,
		minimum_value = 4,
		maximum_value = 16,
		order = "h4",
	},

-- startup
	{
		hidden = not feature_flags["quality"],
		type = "double-setting",
		name = "beshineis_missy_tracers--deviation_coef_reduction_per_quality_level",
		setting_type = "startup",
		default_value = 0.1,
		minimum_value = 0,
		maximum_value = 1,
		order = "s01",
		localised_description = {
			"mod-setting-description.beshineis_missy_tracers--deviation_coef_reduction_per_quality_level",
			{"mod-setting-name.beshineis_missy_tracers--angle_deviation"},
			{"mod-setting-name.beshineis_missy_tracers--range_deviation"},
			{"mod-setting-name.beshineis_missy_tracers--mode_of_operation"},
			{"string-mod-setting.beshineis_missy_tracers--mode_of_operation-unified"}
		}
	},
	{
		type = "string-setting",
		name = "beshineis_missy_tracers--special_entity_deviation_coef",
		setting_type = "startup",
		default_value = ".*sniper.*:0.1",
		allow_blank = true,
		order = "s02",
		localised_description = {
			"mod-setting-description.beshineis_missy_tracers--special_entity_deviation_coef",
			{"mod-setting-name.beshineis_missy_tracers--mode_of_operation"},
			{"string-mod-setting.beshineis_missy_tracers--mode_of_operation-unified"}
		}
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--angle_deviation",
		setting_type = "startup",
		default_value = 3.0,
		minimum_value = 0.0,
		maximum_value = 180.0,
		order = "s03",
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--range_deviation",
		setting_type = "startup",
		default_value = 0.15,
		minimum_value = 0.0,
		maximum_value = 1.0,
		order = "s04",
	},
	{
		type = "int-setting",
		name = "beshineis_missy_tracers--minimal_bullet_range",
		setting_type = "startup",
		default_value = 15,
		minimum_value = 1,
		maximum_value = 255,
		order = "s05",
		localised_description = {
			"mod-setting-description.beshineis_missy_tracers--minimal_bullet_range",
			{"mod-setting-name.beshineis_missy_tracers--mode_of_operation"},
			{"string-mod-setting.beshineis_missy_tracers--mode_of_operation-unified"},
			{"mod-setting-name.beshineis_missy_tracers--range_deviation"}
		}
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--collision_scale",
		setting_type = "startup",
		default_value = 1,
		minimum_value = 0.01,
		maximum_value = 30,
		order = "s06",
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--tracer_length_scale",
		setting_type = "startup",
		default_value = 0.5,
		minimum_value = 0.1,
		maximum_value = 1.0,
		order = "s07",
	},
	{
		type = "string-setting",
		name = "beshineis_missy_tracers--player_targeting",
		setting_type = "startup",
		default_value = "directional",
		allowed_values = {
			"directional",
			"entity_leading",
			"entity"
		},
		order = "s08",
		localised_description = {
			"mod-setting-description.beshineis_missy_tracers--player_targeting",
			{"mod-setting-name.beshineis_missy_tracers--mode_of_operation"},
			{"string-mod-setting.beshineis_missy_tracers--mode_of_operation-unified"}
		}
	},
	{
		type = "int-setting",
		name = "beshineis_missy_tracers--prediction_overshoot_ticks",
		setting_type = "startup",
		default_value = 0,
		minimum_value = -1000,
		maximum_value = 1000,
		order = "s09",
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--magazine_size_modifier",
		setting_type = "startup",
		default_value = 1.75,
		minimum_value = 0.0,
		maximum_value = 100,
		order = "s10",
	},
	{
		type = "string-setting",
		name = "beshineis_missy_tracers--mode_of_operation",
		setting_type = "startup",
		default_value = "projectile_spawner",
		allowed_values = {
			"unified",
			"projectile_spawner",
			-- "hidden_turret"
		},
		order = "s11",
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--directional_snapping_radius",
		setting_type = "startup",
		default_value = 5,
		minimum_value = 0,
		maximum_value = 100,
		order = "s12",
		localised_description = {
			"mod-setting-description.beshineis_missy_tracers--directional_snapping_radius",
			{"mod-setting-name.beshineis_missy_tracers--mode_of_operation"},
			{"string-mod-setting.beshineis_missy_tracers--mode_of_operation-unified"},
			{"mod-setting-name.beshineis_missy_tracers--player_targeting"},
			{"string-mod-setting.beshineis_missy_tracers--player_targeting-directional"}
		},
	},

-- resistances section
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--resistance_tree_flat",
		setting_type = "startup",
		default_value = 2,
		order = "r1f",
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--resistance_tree_percent",
		setting_type = "startup",
		default_value = 65,
		maximum_value = 100,
		order = "r1p",
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--resistance_rock_flat",
		setting_type = "startup",
		default_value = 4,
		order = "r2f",
	},
	{
		type = "double-setting",
		name = "beshineis_missy_tracers--resistance_rock_percent",
		setting_type = "startup",
		default_value = 75,
		maximum_value = 100,
		order = "r2p",
	},
	{
		hidden = not mods["space-age"],
		type = "double-setting",
		name = "beshineis_missy_tracers--resistance_stompershell_flat",
		setting_type = "startup",
		default_value = 4,
		order = "r3f",
	},
	{
		hidden = not mods["space-age"],
		type = "double-setting",
		name = "beshineis_missy_tracers--resistance_stompershell_percent",
		setting_type = "startup",
		default_value = 75,
		maximum_value = 100,
		order = "r3p",
	},


	{
		type = "bool-setting",
		name = "beshineis_missy_tracers--debug",
		localised_name = "Debug",
		setting_type = "runtime-global",
		default_value = false,
		order = "zzz-debug",
	},

})
