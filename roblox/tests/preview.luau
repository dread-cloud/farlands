-- Turns the screens the pretend Roblox built (client.luau) into a web page, to see a change to
-- roblox/src/first/Theme.luau without opening Roblox. Close to the real thing, not the same.
local serde = require("@lune/serde")

local TABLE = table.create(256)
for i = 0, 255 do
	local c = i
	for _ = 1, 8 do c = if c % 2 == 1 then bit32.bxor(0xEDB88320, c // 2) else c // 2 end
	TABLE[i + 1] = c
end
local function part(kind: string, data: string): string
	local crc, body = 0xFFFFFFFF, kind .. data
	for i = 1, #body do crc = bit32.bxor(TABLE[bit32.band(bit32.bxor(crc, string.byte(body, i)), 255) + 1], crc // 256) end
	return string.pack(">I4", #data) .. body .. string.pack(">I4", bit32.bnot(crc))
end
local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(s: string): string
	local out = {}
	for i = 1, #s, 3 do
		local a, b, c = string.byte(s, i, i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		for k, shift in { 262144, 4096, 64, 1 } do
			local at = n // shift % 64 + 1
			table.insert(out, if k == 3 and not b or k == 4 and not c then "=" else string.sub(LETTERS, at, at))
		end
	end
	return table.concat(out)
end
local function png(data: buffer, size: number): string
	local rows = {}
	for y = 0, size - 1 do table.insert(rows, "\0" .. buffer.readstring(data, y * size * 4, size * 4)) end
	return "data:image/png;base64," .. base64("\137PNG\r\n\26\n" .. part("IHDR", string.pack(">I4I4", size, size) .. "\8\6\0\0\0")
		.. part("IDAT", serde.compress("zlib", table.concat(rows))) .. part("IEND", ""))
end

local function rgba(c: any, clear: number): string return `rgba({c.R * 255 // 1},{c.G * 255 // 1},{c.B * 255 // 1},{math.clamp(1 - clear, 0, 1)})` end
local function long(u: any): string return `calc({u.Scale * 100}% + {u.Offset}px)` end

-- `picture(icon)` gives the pixels (a square) an ImageLabel shows, or nil
return function(playerGui: any, wide: number, tall: number, top: number, behind: string, picture: (any) -> (buffer?, number)): string
	local made: { [buffer]: string } = {}
	local out = { `<!doctype html><meta charset=utf-8><style>*\{box-sizing:border-box;margin:0}body\{width:{wide}px;height:{tall}px;position:relative;overflow:hidden;{behind}}div\{position:absolute}</style>` }
	local function draw(g: any)
		if not g.Visible then return end
		local css = { `left:{long(g.Position.X)};top:{long(g.Position.Y)};width:{long(g.Size.X)};height:{long(g.Size.Y)};z-index:{g.ZIndex};transform:translate({-g.AnchorPoint.X * 100}%,{-g.AnchorPoint.Y * 100}%)` }
		if g.BackgroundTransparency < 1 then table.insert(css, `background:{rgba(g.BackgroundColor3, g.BackgroundTransparency)}`) end
		if g.ClipsDescendants then table.insert(css, "overflow:hidden") end
		for _, c in g:GetChildren() do
			if c:IsA("UICorner") then
				local r = c.CornerRadius
				table.insert(css, `border-radius:{if r.Scale > 0 then `calc(min(100cqw,100cqh)*0 + {r.Scale * math.min(if g.Size.X.Scale > 0 then 1e9 else g.Size.X.Offset, if g.Size.Y.Scale > 0 then 1e9 else g.Size.Y.Offset, 40)}px)` else `{r.Offset}px`}`)
			elseif c:IsA("UIStroke") and c.Enabled then
				table.insert(css, `box-shadow:0 0 0 {c.Thickness}px {rgba(c.Color, c.Transparency)}`)
			elseif c:IsA("UIGradient") then
				local k = c.Color.Keypoints
				table.insert(css, `background:linear-gradient({rgba(k[1].Value, 0)},{rgba(k[#k].Value, 0)})`)
			end
		end
		local inner = ""
		local shown = if not (g:IsA("TextLabel") or g:IsA("TextButton") or g:IsA("TextBox")) then "" elseif g:IsA("TextBox") and g.Text == "" then g.PlaceholderText else g.Text
		if shown ~= "" then
			local across = if g.TextXAlignment.Name == "Left" then "flex-start" elseif g.TextXAlignment.Name == "Right" then "flex-end" else "center"
			local down = if g.TextYAlignment.Name == "Top" then "flex-start" elseif g.TextYAlignment.Name == "Bottom" then "flex-end" else "center"
			local most = g:FindFirstChildOfClass("UITextSizeConstraint")
			table.insert(css, `display:flex;justify-content:{across};align-items:{down};font-family:"{g.Font.Name}",sans-serif;font-size:{if most then most.MaxTextSize else g.TextSize}px;line-height:1.15;color:{rgba(g.TextColor3, g.TextTransparency)}`)
			if not g.TextWrapped then table.insert(css, "white-space:nowrap") end
			if g.TextStrokeTransparency < 1 then table.insert(css, `text-shadow:0 0 2px rgba(0,0,0,{1 - g.TextStrokeTransparency}),0 0 2px rgba(0,0,0,{1 - g.TextStrokeTransparency})`) end
			inner = `<span style="white-space:{if g.TextWrapped then "pre-wrap" else "pre"}">{if not g:IsA("TextBox") and g.RichText then (string.gsub(shown, "<font color=\"(#%x+)\">", "<font color=%1>")) else (string.gsub(string.gsub(shown, "&", "&amp;"), "<", "&lt;"))}</span>`
		elseif g:IsA("ImageLabel") then
			local pixels, size = picture(g)
			if pixels then
				made[pixels] = made[pixels] or png(pixels, size)
				inner = `<img style="position:absolute;width:100%;height:100%;opacity:{1 - g.ImageTransparency}" src="{made[pixels]}">`
			end
		end
		table.insert(out, `<div style='{table.concat(css, ";")}'>{inner}`)
		for _, c in g:GetChildren() do
			if c:IsA("GuiObject") then draw(c) end
		end
		table.insert(out, "</div>")
	end
	local screens = {}
	for _, s in playerGui:GetChildren() do
		if s:IsA("ScreenGui") and s.Enabled then table.insert(screens, s) end
	end
	table.sort(screens, function(a, b) return a.DisplayOrder < b.DisplayOrder end)
	for _, s in screens do
		local from = if s.ScreenInsets.Name == "None" then 0 else top
		table.insert(out, `<div style="left:0;top:{from}px;width:{wide}px;height:{tall - from}px;z-index:{s.DisplayOrder}">`)
		for _, g in s:GetChildren() do
			if g:IsA("GuiObject") then draw(g) end
		end
		table.insert(out, "</div>")
	end
	return table.concat(out)
end
