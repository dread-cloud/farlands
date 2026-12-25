--!strict
-- Colours and bold letters for text from Minecraft. The letters come through Roblox's filter by themselves; how each
-- stretch of them looks comes separately (`spans`: how many letters, colour or -1, 1 bold + 2 italic + 4 underlined
-- + 8 struck through, and so on). If the filter changed how many there are, it's shown plainly.
local Spans = {}

function Spans.escape(text: string): string
	return (string.gsub(string.gsub(string.gsub(text, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

local function wrap(text: string, colour: number, bits: number): string
	local s = Spans.escape(text)
	if colour >= 0 then s = string.format('<font color="#%06X">%s</font>', colour, s) end
	for i, tag in { "b", "i", "u", "s" } do
		if bit32.btest(bits, 2 ^ (i - 1)) then s = `<{tag}>{s}</{tag}>` end
	end
	return s
end

-- The text's lines, as Roblox's rich text
function Spans.lines(text: string, spans: { number }?): { string }
	local total = 0
	for i = 1, if spans then #spans else 0, 3 do total += (spans :: any)[i] end
	local out: { string } = {}
	if not spans or total ~= utf8.len(text) then
		for _, line in string.split(text, "\n") do table.insert(out, Spans.escape(line)) end
		return out
	end
	local from, line = 1, ""
	for i = 1, #spans, 3 do
		local to = utf8.offset(text, spans[i] + 1, from) or #text + 1
		for n, piece in string.split(string.sub(text, from, to - 1), "\n") do
			if n > 1 then
				table.insert(out, line)
				line = ""
			end
			if piece ~= "" then line ..= wrap(piece, spans[i + 1], spans[i + 2]) end
		end
		from = to
	end
	table.insert(out, line)
	return out
end

function Spans.rich(text: string, spans: { number }?): string
	return table.concat(Spans.lines(text, spans), "\n")
end

return Spans
