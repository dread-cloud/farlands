--!strict
-- What the player's hands are doing, on any device, laid out like Minecraft Bedrock. Moving and looking
-- around stay Roblox's own: its touch stick, its camera, its sensitivity settings.
--   Keyboard: WASD, Space, Shift to sneak, Ctrl or double W to sprint, 1-9 or the wheel, Q to drop, F to swap hands, E for the bag,
--             T to say something, Tab for who's playing, L for what they've achieved, the wheel's button to take the same block. Space twice to fly, for those who may
--   Gamepad:  A jump, B or right stick click to sneak, left stick click to sprint, triggers to break and use,
--             bumpers for the hotbar, down on the D-pad to drop, up to say something,
--             left for who's playing, Y for the bag
--   Touch:    tap to use or place (or hit), hold to break, drag to look, buttons to jump, sneak and open the bag
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")
local Touch = require(ReplicatedStorage:WaitForChild("Shared").Touch)

export type Moves = { forward: number, left: number, jump: boolean, sneak: boolean, sprint: boolean, twice: boolean? } -- twice: jumped twice in a row
export type Does = {
	attack: (Vector2?) -> boolean, -- the button went down, or a finger tapped here. True if there was someone to hit
	use: (Vector2?) -> (), -- the same for using and placing
	released: () -> (), -- the use button came up
	slot: (number) -> (), turn: (number) -> (), drop: (boolean) -> (), swap: () -> (), bag: () -> (), talk: () -> (), people: (number, boolean) -> (), copy: () -> (),
}

local Controls = {}
Controls.__index = Controls
local player = Players.LocalPlayer :: Player
local PAD = Enum.UserInputType.Gamepad1

function Controls.new(does: Does)
	local self = setmetatable({
		does = does, stick = (require :: any)(player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule")):GetControls(),
		touch = Touch.new(), breaking = false, using = false,
		point = nil :: Vector2?, -- where on the screen, when a finger is doing it; otherwise the crosshair
		sneaking = false, sprinting = false, -- switched on until switched off
		jumping = false, -- the button on the screen
		lastForward = 0, lastJump = 0, jumped = false,
		busy = false, -- something is open on the screen: the hands do nothing
	}, Controls)
	self:bind()
	return self
end
export type Controls = typeof(Controls.new(nil :: any))

function Controls.device(_: Controls?): string
	local input = UserInputService.PreferredInput
	return if input == Enum.PreferredInput.Touch then "touch" elseif input == Enum.PreferredInput.Gamepad then "gamepad" else "keyboard"
end

-- For the loading screen
function Controls.help(): string
	local device = Controls.device()
	if device == "touch" then return "Tap to place or use. Hold to break. Drag to look around." end
	if device == "gamepad" then return "RT breaks, LT places or uses. LB and RB change item. Y opens your bag. Click the left stick to sprint, B to sneak." end
	return "Left click breaks, right click places or uses. E opens your bag. Double-tap W to sprint, Shift to sneak, Q to drop."
end

function Controls.bind(self: Controls)
	local does = self.does
	local function hold(name: string, set: (boolean) -> (), ...: Enum.KeyCode | Enum.UserInputType)
		ContextActionService:BindAction(name, function(_: string, inputState: Enum.UserInputState, _: InputObject): Enum.ContextActionResult?
			if inputState == Enum.UserInputState.Begin then
				if not self.busy then set(true) end
			elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then set(false) end
			return Enum.ContextActionResult.Pass
		end, false, ...)
	end
	hold("FarlandsBreak", function(down)
		self.point = nil
		self.breaking = down and not does.attack(nil)
	end, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2)
	hold("FarlandsUse", function(down)
		self.point = nil
		self.using = down
		if down then does.use(nil) else does.released() end
	end, Enum.UserInputType.MouseButton2, Enum.KeyCode.ButtonL2)

	UserInputService.InputBegan:Connect(function(input, used)
		if used or self.busy then return end
		local key = input.KeyCode
		local number = key.Value - Enum.KeyCode.One.Value
		if number >= 0 and number <= 8 then does.slot(number)
		elseif key == Enum.KeyCode.W then
			local now = os.clock()
			if now - self.lastForward < 0.3 then self.sprinting = true end
			self.lastForward = now
		elseif key == Enum.KeyCode.Q then does.drop(UserInputService:IsKeyDown(Enum.KeyCode.LeftControl))
		elseif key == Enum.KeyCode.F then does.swap()
		elseif key == Enum.KeyCode.T or key == Enum.KeyCode.DPadUp then does.talk()
		elseif key == Enum.KeyCode.Tab or key == Enum.KeyCode.DPadLeft then does.people(1, true)
		elseif key == Enum.KeyCode.L then does.people(2, true)
		elseif input.UserInputType == Enum.UserInputType.MouseButton3 then does.copy()
		elseif key == Enum.KeyCode.ButtonY then does.bag()
		elseif key == Enum.KeyCode.DPadDown then does.drop(false)
		elseif key == Enum.KeyCode.ButtonR1 then does.turn(1)
		elseif key == Enum.KeyCode.ButtonL1 then does.turn(-1)
		elseif key == Enum.KeyCode.ButtonL3 then self.sprinting = true
		elseif key == Enum.KeyCode.ButtonR3 or key == Enum.KeyCode.ButtonB then self.sneaking = not self.sneaking end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.Tab then does.people(1, false) end
	end)
	UserInputService.InputChanged:Connect(function(input, used)
		if not used and not self.busy and input.UserInputType == Enum.UserInputType.MouseWheel then does.turn(-math.sign(input.Position.Z)) end
	end)

	UserInputService.TouchStarted:Connect(function(input, used)
		if not used and not self.busy and not self:onStick(input.Position) then self.touch:began(input, input.Position.X, input.Position.Y, os.clock()) end
	end)
	UserInputService.TouchMoved:Connect(function(input)
		self.touch:moved(input, input.Position.X, input.Position.Y)
	end)
	UserInputService.TouchEnded:Connect(function(input)
		local x, y = self.touch:ended(input, os.clock())
		if x and y then
			local point = Vector2.new(x, y)
			if not does.attack(point) then
				does.use(point)
				does.released()
			end
		end
	end)
end

-- Roblox's stick lets touches through to us, so check for it
function Controls.onStick(_: Controls, at: Vector3): boolean
	local touchGui = player:FindFirstChild("PlayerGui") and (player :: any).PlayerGui:FindFirstChild("TouchGui")
	local frame = touchGui and touchGui:FindFirstChild("ThumbstickFrame", true)
	if not frame or not frame.Visible then return false end
	local corner, size = frame.AbsolutePosition, frame.AbsoluteSize
	return at.X >= corner.X - 20 and at.X <= corner.X + size.X + 20 and at.Y >= corner.Y - 20 and at.Y <= corner.Y + size.Y + 20
end

-- Call every tick. `holdUses`: holding a finger down eats or draws the bow instead of breaking.
function Controls.moves(self: Controls, holdUses: boolean): Moves
	if self.busy then return { forward = 0, left = 0, jump = false, sneak = false, sprint = false } end
	if self:device() == "touch" then
		local x, y = self.touch:held(os.clock())
		if x and y then
			local starting = self.point == nil
			self.point = Vector2.new(x, y)
			if holdUses then
				if starting then self.does.use(self.point) end
				self.using = true
			else
				self.breaking = true
			end
		elseif self.point then
			self.point = nil
			self.breaking = false
			if self.using then
				self.using = false
				self.does.released()
			end
		end
	end
	local chat = TextChatService:FindFirstChildOfClass("ChatInputBarConfiguration")
	local typing = UserInputService:GetFocusedTextBox() ~= nil or (chat ~= nil and chat.IsFocused)
	local move: Vector3 = if typing then Vector3.zero else self.stick:GetMoveVector()
	local function key(code: Enum.KeyCode): boolean return not typing and UserInputService:IsKeyDown(code) end
	local forward = -move.Z
	if forward < 0.5 then self.sprinting = false end
	local sneak = self.sneaking or key(Enum.KeyCode.LeftShift)
	local jump = self.jumping or key(Enum.KeyCode.Space) or UserInputService:IsGamepadButtonDown(PAD, Enum.KeyCode.ButtonA)
	local twice = false
	if jump and not self.jumped then
		local now = os.clock()
		twice = now - self.lastJump < 0.35
		self.lastJump = if twice then 0 else now
	end
	self.jumped = jump
	return {
		forward = forward, left = -move.X, jump = jump, twice = twice,
		sneak = sneak,
		sprint = forward > 0 and (self.sprinting or key(Enum.KeyCode.LeftControl) or (self:device() == "touch" and forward > 0.9)),
	}
end

-- Let go of everything: the player died, or something covers the screen.
function Controls.drop(self: Controls)
	self.touch:clear()
	self.point = nil
	self.breaking, self.using, self.jumping, self.sprinting = false, false, false, false
end

return Controls
