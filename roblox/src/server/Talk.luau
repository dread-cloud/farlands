--!strict
-- Text from players, on the Roblox server: what they type in Roblox's chat, commands there, and names for items. All
-- of it leaves Roblox, so Roblox's filter sees it first. Commands and names it would change aren't sent at all.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")
local TextService = game:GetService("TextService")

local Talk = {}
Talk.RENAME = 60 -- seconds between two names: Roblox's rule for texts other players get to see
Talk.MOST = 300 -- commands to offer
-- Roblox's own. Those of Minecraft with the same name are still there as /mc help and so on.
local THEIRS: { [string]: boolean } = {}
for _, name in { "help", "?", "whisper", "w", "mute", "m", "unmute", "um", "clear", "cls", "console", "version", "v", "emote", "e", "team", "t", "mc" } do THEIRS[name] = true end

-- The text as Roblox lets everyone see it, or nil if it can't be checked now. Waits.
function Talk.filter(player: Player, text: string): string?
	local ok, clean = pcall(function()
		return TextService:FilterStringAsync(text, player.UserId, Enum.TextFilterContext.PublicChat):GetNonChatStringForBroadcastAsync()
	end)
	return if ok then clean else nil
end

-- Whether Roblox leaves it as it is
function Talk.fine(player: Player, text: string): boolean
	return Talk.filter(player, text) == text
end

-- Whether Roblox lets this player see and use chat: it depends on their age check, parents and country. Waits.
function Talk.may(player: Player): boolean
	local ok, may = pcall(function() return TextChatService:CanUserChatAsync(player.UserId) end)
	return if ok then may == true else RunService:IsStudio()
end

-- Calls `heard` with what someone types in Roblox's public chat, once Roblox takes it. Whispers and teams have
-- channels of their own, so those stay private.
function Talk.listen(heard: (Player, string) -> ())
	task.spawn(function()
		local channels = TextChatService:WaitForChild("TextChannels", 60)
		local general: any = channels and channels:WaitForChild("RBXGeneral", 60)
		if not general then
			warn("Farlands: Roblox's chat isn't there, so nothing typed in it reaches Minecraft.")
			return
		end
		local seen: { [string]: boolean } = {}
		general.ShouldDeliverCallback = function(message: any, _: any): boolean -- asked once for everyone who'd get it
			local source = message.TextSource
			local key = source and `{source.UserId} {message.MessageId} {message.Text}`
			if key and not seen[key] then
				seen[key] = true
				task.delay(5, function() seen[key] = nil end)
				local player = Players:GetPlayerByUserId(source.UserId)
				local text = Talk.plain(message.Text)
				if player and text ~= "" and string.sub(text, 1, 1) ~= "/" then task.spawn(heard, player, text) end
			end
			return true
		end
	end)
end

-- Without the codes Roblox's chat uses for < and &, line breaks, and Minecraft's colour codes
function Talk.plain(text: string): string
	for _, code in { { "&lt;", "<" }, { "&gt;", ">" }, { "&quot;", '"' }, { "&apos;", "'" }, { "&amp;", "&" } } do text = string.gsub(text, code[1], code[2]) end
	text = string.gsub(string.gsub(text, "%c+", " "), "\u{A7}", "")
	text = string.match(text, "^%s*(.-)%s*$") or ""
	if #text > 256 then text = string.sub(text, 1, (utf8.offset(text, 0, 257) or 257) - 1) end
	return text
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
		if rest and string.find(rest, "[^%d%s~^.-]") and not Talk.fine(player, rest) then -- places like 100 64 -20 are fine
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
