-- ============================================
-- A point placed in the world: PlacePoint
-- ============================================
--
-- A see-through ghost (a marker, a ped, or a prop with parts) where the camera looks, moved with the object viewer's
-- Move (tools/ov_move.lua). Place (A) takes it, Esc (B) leaves it; the ghost is this game's alone.
--
-- `fly`: a free camera (FreeCam) as noclip, the player left where they stood. Its keys are on the bar.
--
-- A part with `own` (a dyno's stand) is placed apart: it starts where it belongs on the ghost (or at `partsAt`) and
-- stays put when the ghost moves. Tab (Y) moves the markers to it. Answered in `parts`, by id.
--
-- The settings page offers it as Place (tools/place_point.lua). OvMove and FreeCam load after this file, so both are
-- asked only when a point is placed.

local GHOSTS = { 'prop_mp_placement_sm', 'prop_mp_cone_02', 'prop_roadcone02a' }   -- the first this game has
local REACH = 30.0
local FLY_REACH = 120.0    -- how far X looks for a surface from a flying camera
local LOAD_MS = 5000
local PAD_TURN = 90.0      -- degrees a second, D-pad left / right while flying
local PAD_LIFT = 1.0       -- metres a second, D-pad up / down while flying
local placing = false

--- Where the camera looks: the first surface within `reach`, else two metres in front of the player.
local function lookedAt(reach)
    local c, r = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
    local px, rz = math.rad(r.x), math.rad(r.z)
    local dx, dy, dz = -math.sin(rz) * math.cos(px), math.cos(rz) * math.cos(px), math.sin(px)
    local ray = StartShapeTestRay(c.x, c.y, c.z, c.x + dx * reach, c.y + dy * reach, c.z + dz * reach, 1 + 16, PlayerPedId(), 0)
    local _, hit, at = GetShapeTestResult(ray)
    if hit == 1 or hit == true then return at, true end
    return GetOffsetFromEntityInWorldCoords(PlayerPedId(), 0.0, 2.0, 0.0), false
end

--- A part placed apart, held still: at `at` ({ x, y, z, w }) when given, else where it belongs on the ghost.
local function standApart(part, ghost, at)
    local x, y, z, w
    if type(at) == 'table' then x, y, z, w = tonumber(at.x), tonumber(at.y), tonumber(at.z), tonumber(at.w) end
    if not (x and y and z) then
        local p = GetOffsetFromEntityInWorldCoords(ghost, part.x, part.y, part.z)
        x, y, z, w = p.x, p.y, p.z, (GetEntityHeading(ghost) + part.h) % 360.0
    end
    SetEntityCoordsNoOffset(part.ent, x, y, z, false, false, false)
    SetEntityHeading(part.ent, w or 0.0)
    FreezeEntityPosition(part.ent, true)
end

--- The ghost's parts (`parts`: { { model, x, y, z, h, id, own, label }, ... } in its own space), made see-through like
--- it. One is fixed to the ghost where it belongs; one with `own` (`id` names it in the answer) stands apart, at
--- `partsAt[id]` when that is given, else where it belongs. One that is not on this server is left out.
---@async
---@return table[] made  { ent, x, y, z, h, id, own, label }
local function attachParts(ghost, parts, partsAt)
    local made = {}
    for _, p in ipairs(type(parts) == 'table' and parts or {}) do
        local hash = type(p) == 'table' and type(p.model) == 'string' and LoadModel(p.model, LOAD_MS) or nil
        if hash then
            local o = CreateObjectNoOffset(hash, 0.0, 0.0, 0.0, false, false, false)
            SetModelAsNoLongerNeeded(hash)
            if o and o ~= 0 then
                SetEntityCollision(o, false, false)
                SetEntityAlpha(o, 170, false)
                local part = { ent = o, x = tonumber(p.x) or 0.0, y = tonumber(p.y) or 0.0, z = tonumber(p.z) or 0.0,
                               h = tonumber(p.h) or 0.0, own = p.own == true and type(p.id) == 'string',
                               id = p.id, label = type(p.label) == 'string' and p.label or 'Part' }
                if part.own then
                    standApart(part, ghost, type(partsAt) == 'table' and partsAt[part.id] or nil)
                else
                    AttachEntityToEntity(o, ghost, 0, part.x, part.y, part.z, 0.0, 0.0, part.h,
                        false, false, false, false, 2, true)
                end
                made[#made + 1] = part
            end
        end
    end
    return made
end

--- A flying camera's pad, each frame: X brings what is being placed to where the camera looks, the D-pad turns and
--- lifts it.
local function padFly(ghost)
    if WhipKeyPressed(nil, 203) then
        local p, onSurface = lookedAt(FLY_REACH)
        local mn = GetModelDimensions(GetEntityModel(ghost))
        if onSurface then SetEntityCoordsNoOffset(ghost, p.x, p.y, p.z - (mn and mn.z or 0.0), false, false, false) end
    end
    local dt = GetFrameTime()
    local turn = (WhipKeyHeld(nil, 190) and 1 or 0) - (WhipKeyHeld(nil, 189) and 1 or 0)
    local lift = (WhipKeyHeld(nil, 188) and 1 or 0) - (WhipKeyHeld(nil, 187) and 1 or 0)
    if turn ~= 0 then SetEntityHeading(ghost, (GetEntityHeading(ghost) - turn * PAD_TURN * dt) % 360.0) end
    if lift ~= 0 then
        local p = GetEntityCoords(ghost)
        SetEntityCoordsNoOffset(ghost, p.x, p.y, p.z + lift * PAD_LIFT * dt, false, false, false)
    end
end

--- Place a point in the world. Waits until Place or Esc.
---@param opts table|nil { at = { x, y, z, w? } (the point as it is: its heading is kept), model = a prop or ped name,
---                       ped = true (the model is a ped: it stands, and turns), parts = { { model, x, y, z, h, id, own,
---                       label } } (props with a prop ghost, in its space: fixed to it, or with `own` placed apart),
---                       partsAt = { [id] = { x, y, z, w } } (where a part placed apart stands now), fly = true (a free
---                       camera, as noclip), label = the bar's name }
---@return table|false point  { x, y, z, w, parts? = { [id] = { x, y, z, w } } } (w: its heading; parts: each part
---                           placed apart), or false
---@return string|nil why  'cancelled', 'busy', 'model'
function PlacePoint(opts)
    opts = type(opts) == 'table' and opts or {}
    if placing or OvMove.active() or (opts.fly == true and FreeCam.isActive()) then return false, 'busy' end
    placing = true
    local hash
    for _, name in ipairs(type(opts.model) == 'string' and { opts.model } or GHOSTS) do
        hash = LoadModel(name, LOAD_MS)
        if hash then break end
    end
    if not hash then placing = false return false, 'model' end
    local ped = opts.ped == true and IsModelAPed(hash)
    local fly = opts.fly == true and not ped

    -- Where it starts: always where the camera looks, standing on that surface (the point as it is may be across
    -- the map). Its heading is the point's, else facing the player, as one standing at a counter would.
    local p, onSurface = lookedAt(REACH)
    local mn = GetModelDimensions(hash)
    local x, y, z = p.x, p.y, p.z - (onSurface and mn and mn.z or 0.0)
    local at = opts.at
    local h = type(at) == 'table' and tonumber(at.w) or (GetEntityHeading(PlayerPedId()) + 180.0) % 360.0

    local ghost
    if ped then
        ghost = CreatePed(4, hash, x, y, z, h, false, false)
        SetBlockingOfNonTemporaryEvents(ghost, true)
        SetEntityInvincible(ghost, true)
    else
        ghost = CreateObjectNoOffset(hash, x, y, z, false, false, false)
        SetEntityHeading(ghost, h)
    end
    SetModelAsNoLongerNeeded(hash)
    SetEntityCollision(ghost, false, false)
    FreezeEntityPosition(ghost, true)
    SetEntityAlpha(ghost, 170, false)
    local parts = ped and {} or attachParts(ghost, opts.parts, opts.partsAt)
    local owns = {}   -- the parts placed apart
    for _, part in ipairs(parts) do
        if part.own then owns[#owns + 1] = part end
    end
    local function clear()
        for _, part in ipairs(parts) do
            if DoesEntityExist(part.ent) then DeleteEntity(part.ent) end
        end
        if DoesEntityExist(ghost) then DeleteEntity(ghost) end
    end

    -- The free camera starts where the player's was, looking the same way; it listens to the mouse only while the
    -- right button is down (Move's look, below), as the furnisher's does.
    local lookingMouse = false
    if fly then
        FreeCam.start({ pedFollows = false, pad = 'auto', coords = GetFinalRenderedCamCoord(), rot = GetFinalRenderedCamRot(2) })
        FreeCam.setInputEnabled(false)
    end

    local name = type(opts.label) == 'string' and opts.label or 'Point'
    local result, finished = nil, false
    -- Place: the bar's button, or A on a pad (Move reads only B there, which leaves it). Each part placed apart is
    -- answered where it stands (`parts`, by id).
    local function take()
        local q = GetEntityCoords(ghost)
        result = { x = q.x, y = q.y, z = q.z, w = GetEntityHeading(ghost) }
        for _, part in ipairs(owns) do
            local pp = GetEntityCoords(part.ent)
            result.parts = result.parts or {}
            result.parts[part.id] = { x = pp.x, y = pp.y, z = pp.z, w = GetEntityHeading(part.ent) }
        end
        OvMove.stop()
    end

    -- What the markers are on: the ghost, or one of the parts placed apart (Tab / Y goes along them).
    local on = nil
    local function nextPart()
        local i = 0
        for k, part in ipairs(owns) do
            if part == on then i = k end
        end
        on = owns[i + 1]   -- past the last, the ghost again
        OvMove.update({ entity = on and on.ent or ghost, name = on and (name .. ': ' .. on.label) or name })
    end

    -- The bar's keys: Move's own unless flying or with parts of its own, then these (the keyboard's, pad = false;
    -- the pad has its own, padKeys).
    local keys, padKeys
    if fly or #owns > 0 then
        keys = fly and { { key = 'Right mouse', text = 'fly (WASD) and look', pad = false } }
            or { { key = 'Mouse', text = 'drag the arrows or the dot', pad = false },
                 { key = 'Right mouse', text = 'look', pad = false } }
        padKeys = fly and { { pads = { 'ls', 'rs' }, text = 'fly' }, { pad = 'x', text = 'bring it here' },
                            { pad = 'dpad', text = 'turn, raise, lower' } }
            or { { pad = 'ls', text = 'move' }, { pads = { 'lt', 'rt' }, text = 'down / up' }, { pad = 'dpad', text = 'turn' },
                 { pad = 'rs', text = 'look' } }
        if #owns > 0 then
            local what = #owns == 1 and (name:lower() .. ' / ' .. owns[1].label:lower()) or 'the next part'
            keys[#keys + 1] = { key = 'Tab', text = what, pad = false }
            padKeys[#padKeys + 1] = { pad = 'y', text = what }
        end
        keys[#keys + 1] = { key = 'R', text = 'rotate', pad = false }
        keys[#keys + 1] = { key = 'Shift', text = 'snap', pad = false }
        keys[#keys + 1] = { key = 'Esc', text = 'cancel', pad = false }
        padKeys[#padKeys + 1] = { pad = 'a', text = 'place' }
        padKeys[#padKeys + 1] = { pad = 'b', text = 'cancel' }
    end

    local ok, why = OvMove.start({
        entity = ghost, kind = ped and 'npc' or 'object', tilt = false,
        name = name, caption = 'Placing', doneText = 'Place', onDone = take,
        -- Flying: the right button flies this camera, and the pad is this file's (padFly).
        onLook = fly and function(look) lookingMouse = look end or nil,
        padMove = not fly,
        keys = keys, padKeys = padKeys,
    }, function() finished = true end)
    if not ok then
        clear()
        if fly then FreeCam.stop({ movePed = false }) end
        placing = false
        return false, why
    end
    while not finished do
        if WhipKeyPressed(nil, 201) then take() end
        if #owns > 0 and not finished and WhipKeyPressed(37, 204) then nextPart() end   -- Tab / Y
        if fly and not finished then
            local pad = WhipLastInputIsPad()
            FreeCam.setInputEnabled(pad or lookingMouse)
            if pad then padFly(on and on.ent or ghost) end
        end
        Wait(0)
    end
    clear()
    if fly then FreeCam.stop({ movePed = false }) end
    placing = false
    if not result then return false, 'cancelled' end
    return result
end

exports('PlacePoint', PlacePoint)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then placing = false end
end)
