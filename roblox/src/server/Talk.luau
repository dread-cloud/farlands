--!strict
-- Text from players, on the Roblox server: commands typed in Roblox's chat, and names for items. Both leave Roblox,
-- so Roblox's filter sees them first, and what it would change isn't sent at all.
local Players = game:GetService("Players")
local TextChatService = game:GetService("TextChatService")
local TextService = game:GetService("TextService")

local Talk = {}
Talk.RENAME = 60 -- seconds between two names: Roblox's rule for texts other players get to see
Talk.MOST = 300 -- commands to offer
-- Roblox's own. Those of Minecraft with the same name are still there as /mc help and so on.
local THEIRS: { [string]: boolean } = {}
for _, name in { "help", "?", "whisper", "w", "mute", "m", "unmute", "um", "clear", "cls", "console", "version", "v", "emote", "e", "team", "t", "mc" } do THEIRS[name] = true end

-- The text, unless Roblox would change anything about it
function Talk.fine(player: Player, text: string): boolean
	if not string.find(text, "%a") then return true end
	local ok, clean = pcall(function()
		return TextService:FilterStringAsync(text, player.UserId, Enum.TextFilterContext.PublicChat):GetNonChatStringForBroadcastAsync()
	end)
	return ok and clean == text
end

-- `run` gets a command without its slash; `note` shows its player a line.
function Talk.new(run: (Player, string) -> (), note: (Player, string) -> ())
	local offered: { [string]: boolean } = {}
	local count = 0
	local last: { [Player]: number } = {}
	Players.PlayerRemoving:Connect(function(player) last[player] = nil end)

	local function typed(source: TextSource, text: string, whole: boolean)
		local player = Players:GetPlayerByUserId(source.UserId)
		if not player then return end
		local command = string.match(text, "^%s*/?(.-)%s*$") or ""
		if whole then command = string.match(command, "^%S+%s+(.*)$") or "" end -- /mc spawn
		command = string.gsub(command, "^/", "")
		if command == "" or #command > 256 or string.find(command, "%c") or string.find(command, "\u{A7}", 1, true) then return end
		local now = os.clock()
		if now - (last[player] or -1) < 1 then return end
		last[player] = now
		local rest = string.match(command, "^%S+%s+(.*)$")
		if rest and not Talk.fine(player, rest) then
			note(player, "Roblox doesn't allow that text.")
			return
		end
		run(player, command)
	end
	local function add(name: string, whole: boolean)
		local c = Instance.new("TextChatCommand")
		c.Name = "Minecraft_" .. name
		c.PrimaryAlias = "/" .. name
		c.AutocompleteVisible = true
		c.Triggered:Connect(function(source, text) typed(source, text, whole) end)
		c.Parent = TextChatService
	end
	add("mc", true)

	-- What the Minecraft server lets someone use. Whether they really may is up to it.
	return function(list: { string })
		for _, name in list do
			local low = string.lower(name)
			if offered[low] or THEIRS[low] or count >= Talk.MOST then continue end
			offered[low] = true
			count += 1
			add(name, false)
		end
	end
end

return Talk
