--!strict
---@author: netslash
---@date: 7/28/26
---@version 0.1.1
--[[
    HRG AI FRAMEWORK FEATURES

    This framework is a modular Nextbot AI system designed to be easy to expand
    and maintain. It uses a metatable-based class structure with strict Luau
    typing, allowing Nextbots to be created and managed in a clean and organized way.
    CollectionService is used for automatic registration, making it possible to
    support multiple Nextbots with different configurations.

    The AI system handles player detection, target selection, and navigation using
    PathfindingService. Movement is handled on the server with controlled network
    ownership to keep behavior consistent. Custom pathfinding settings allow each
    Nextbot to have better control over how it moves through the environment.

    The combat system includes proximity based detection and raycast based damage
    handling. It supports configurable damage values, player verification, and
    randomized attack voice lines to create a more immersive experience.

    Audio features include looping chase music, randomized voice lines, and a
    structured SFX setup that keeps sounds organized and easy to manage.

    The framework also improves NPC stability by applying custom physical properties
    and disabling unnecessary humanoid states. This reduces unwanted physics issues
    and provides smoother movement during gameplay.

    Performance and reliability are handled through Promise based asynchronous
    execution, protected path calculations, and proper error handling using pcall.
    Failed operations are safely caught and reported through logging instead of
    causing the entire AI system to break.

    Created by @netslashh
]]
const CollectionService = game:GetService("CollectionService");
const LogService = game:GetService("LogService");
const PathfindingService = game:GetService("PathfindingService");
const Players = game:GetService("Players");

type HRGImpl = {
    create: (rig: Model) -> HRGImpl,
    Start: (self: HRGImpl) -> (),
}

type HRGInstances = {
    rig: Model,
    humanoid: Humanoid,
    humanoidRootPart: BasePart,
    agentParams: {
        AgentRadius: number,
        AgentHeight: number,
        AgentCanJump: boolean,
        AgentCanClimb: boolean,
        WaypointSpacing: number,
        Costs: {},
    },
    _janitor: any,
    sfxs: Folder,
    voicelines: Folder,
    chaseMusic: Sound,
	Chase: (self: HRGInstances) -> any,
	Attack: (self: HRGInstances) -> any,
}

type MTImpl = {
    __index: MTImpl,
    rig: Model,
    vfxs: Folder,
    humanoid: Humanoid,
    humanoidRootPart: BasePart,
    agentParams: {string & number},
    Attack: (self: MTImpl) -> any,
    Chase: (self: MTImpl) -> any,
}

const HRG: HRGImpl = {} :: HRGImpl;
const MT: MTImpl = {} :: MTImpl;
MT.__index = MT;

const Janitor = require("@game/ReplicatedStorage/Packages/Janitor");
const Promise = require("@game/ReplicatedStorage/Packages/Promise");
const rng = Random.new();

const CUSTOM_PHYSICAL_PROPERTIES = PhysicalProperties.new(2, 2, 2, 2, 2);
const TAG = "HRG_Base";

const function setCustomPhysicalProperties(rig: Model, properties: PhysicalProperties)
    for _, basePart: BasePart in rig:GetChildren() do
        if basePart:IsA("BasePart") then
            basePart.CustomPhysicalProperties = properties;
        end
    end
end

const function getClosestPlayer(rigHumanoidRootPartPos: BasePart, radius: number): BasePart | nil
    local closestPlayer = nil;

    for _, player: Player in Players:GetPlayers() do
        const character = player.Character or player.CharacterAdded:Wait();
        const characterHumanoidRootPart = character:FindFirstChild("HumanoidRootPart") :: BasePart;

        local distance = (rigHumanoidRootPartPos.Position - characterHumanoidRootPart.Position).Magnitude;

        if distance <= radius then
            closestPlayer = characterHumanoidRootPart;
        end
    end

    return closestPlayer;
end

const function createRaycast(origin: Vector3, direction: Vector3, distance: number, params: RaycastParams, damageAmount: number)
    const raycast = workspace:Raycast(origin, direction * distance, params);

    if raycast then
        const hit = raycast.Instance.Parent;
        if not hit then
            return;
        end

        const humanoid = hit:FindFirstChild("Humanoid") :: Humanoid;

        if humanoid then
            humanoid:TakeDamage(damageAmount);
        end
    end
end

const function playRandomVoicelines(voicelines: Folder)
    const sfx = voicelines:GetChildren();
    const index = sfx[rng:NextInteger(1, #sfx)] :: Sound;
    index:Play();
end

---@param rig Model.
---@param nextbotSpeed number.
---@brief Nextbot constructor.
function HRG.create(rig): HRGInstances
    assert(typeof(rig) ~= "Model", `{rig}, must be a Model type!`);
    const sfxs_ = rig:FindFirstChild("SFXS") :: Folder;
    const voicelines_ = sfxs_:FindFirstChild("Voicelines") :: Folder;
    const chaseMusic_ = sfxs_:FindFirstChild("ChaseMusic");

    const self: HRGInstances = setmetatable({
        rig = rig,
        humanoid = rig:FindFirstChild("Humanoid"),
        humanoidRootPart = rig:FindFirstChild("HumanoidRootPart"),
        agentParams = {
            AgentRadius = 2,
            AgentHeight = rig:GetBoundingBox().Y,
            AgentCanJump = false,
            AgentCanClimb = false,
            Costs = {},
        },
        _janitor = Janitor.new(),

        sfxs = sfxs_,
        voicelines = voicelines_,
        chaseMusic = chaseMusic_,
    }, MT) :: HRGInstances;

    self.humanoidRootPart:SetNetworkOwner(nil);

    self.humanoid.WalkSpeed = 20;
    self.humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing, false);
    self.humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false);
    self.humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false);

    setCustomPhysicalProperties(self.rig, CUSTOM_PHYSICAL_PROPERTIES);

    self.chaseMusic:Play();
    self.chaseMusic.Looped = true;

    self._janitor(self.rig.Destroying:Connect(function()
        self._janitor:Cleanup();
    end), "Disconnect");

    while true do
        task.wait(0.1);
        self._janitor(self:Chase()
        :andThen(function(message)
            LogService:Warn(message);
        end)
        :catch(function(rejectMessage) 
            LogService:Warn(rejectMessage);
        end), "cancel");

        self._janitor(self:Attack()
        :andThen(function(message)
            LogService:Warn(message);
        end)
        :catch(function(rejectMessage) 
            LogService:Warn(rejectMessage);
        end), "cancel");
    end

    return self;
end

---@brief Attack triggers when a player is close.
function MT:Attack()
    return Promise.new(function(resolve: (string) -> string, reject: (string) -> string)
        const closestPlayer = getClosestPlayer(self.humanoidRootPart, 5);
        if not closestPlayer then
            return;
        end

        const params = RaycastParams.new();
        params.FilterType = Enum.RaycastFilterType.Exclude;
        params.FilterDescendantsInstances = {self.rig};

        if closestPlayer then
            createRaycast(self.humanoidRootPart.Position, self.humanoidRootPart.CFrame.LookVector, 5, params, 400);
            playRandomVoicelines(self.vfxs);
            resolve("Attacked.");
        else
            reject("Cannot attack.");
        end
    end)
end

---@brief Chases player
function MT:Chase()
    return Promise.new(function(resolve: (string) -> string, reject: (string) -> string)
        const closestPlayer = getClosestPlayer(self.humanoidRootPart, math.huge);
        if not closestPlayer then
            return;
        end

        const path = PathfindingService:CreatePath(self.agentParams);

        const success, errorMessage = pcall(function()
            return path:ComputeAsync(self.humanoidRootPart.Position, closestPlayer.Position);
        end);

        if success and path.Status == Enum.PathStatus.Success then
            for i: number = 2, #path:GetWaypoints() do
                local waypoint = path:GetWaypoints()[i]

                self.humanoid:MoveTo(waypoint.Position)
                self.humanoid.MoveToFinished:Wait()
                resolve("Successful pathing.")
            end
        else
            reject(`Unsuccessfull pathing: {errorMessage}`);
        end
    end);
end

---@param nextbotSpeed number.
---@brief Grab's all tagged instances and set's Nextbot Class.
function HRG:Start()
    LogService:Warn(`> STARTING NEXTBOTS.`);
    for _, taggedInstance: Instance in CollectionService:GetTagged(TAG) do
        if taggedInstance:IsA("Model") then
            LogService:Warn(`> NEXTBOTS ACTIVATED! | nextbot_name: {taggedInstance.Name}`);
            task.spawn(function()
                HRG.create(taggedInstance);
            end);
        end
    end
end

return HRG;
