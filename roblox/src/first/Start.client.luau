--!strict
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local Loading = require(script.Parent:WaitForChild("Loading"))
Loading.show("Starting…")
ReplicatedFirst:RemoveDefaultLoadingScreen()
