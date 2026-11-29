require("libs/caching_common")

storage.cached_force_technology = storage.cached_force_technology or {}
cached_force_technology = storage.cached_force_technology

for name, force in pairs(game.forces) do
	cache_force(name, force)
end