--!strict
-- Where the Minecraft server's Farlands plugin is. The secret itself never goes in the game's files:
-- it's a Roblox "secret" with the name below (see README.md).
return {
	url = "http://127.0.0.1:8790", -- a published game needs an https:// address
	secret = "FarlandsSecret",
	radius = 4, -- chunks around each player; no more than the plugin's view-distance
}
