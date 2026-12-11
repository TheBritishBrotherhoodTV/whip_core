-- ============================================
-- Prop finder: the props of given models near the player, and a prompt on each (client)
-- ============================================
-- Two things ask it for props:
--   * A prompt kind (PropFinder.define): a prompt on each prop of its models near the player, on foot. Cash machines
--     (client/atm.lua) and an action's at = { model } (client/actions.lua) are kinds. A prompt is registered as its
--     prop is found and taken down as the prop goes.
--   * A watch (PropFinder.watch): told once as each prop of its models comes within WATCH_RANGE and once as it goes,
--     seated or not. An action's onFound / onLost is a watch.
--
-- Finding. A model is asked for once a pass however many kinds and watches want it:
--   1. its nearest prop (GetClosestObjectOfType): finds a map prop wherever the game keeps it, and says whether any of
--      the model is near at all;
--   2. only while that nearest one is close enough to matter (within a kind's close range, or a watch's range), the
--      game's object list (GetGamePool), walked SLICE objects a frame, for every other prop of the models wanted. One
--      walk serves every kind and every watch.
-- Every prop of a kind within its close range gets its prompt, so a row of the same prop (ATMs side by side, a
-- station's pumps, a shop's dynos) shows each prompt as it comes into sight. A kind's close range is how far its
-- prompt is seen from the prop (seenFrom) plus STEP and a metre: a prop in sight now was within it at the last pass.
-- A near prop the object list does not hold (a map prop the game keeps elsewhere) cannot show its model's others
-- there: that model's nearest is asked for again every tick instead, so the one the player steps up to has its prompt
-- within a tick.
-- The nearest of each model within a kind's searchRange is given its prompt too, so a far one is ready before the
-- player gets there, and kept until searchRange + DROP_SLACK; one found only in the list goes at its close range +
-- DROP_SLACK.
-- A pass runs when the player has moved STEP metres, or every PROMPTS_MS (WATCH_MS for watches) standing, and on the
-- next tick when a kind or a watch is added. In a car, prompts are taken down and not looked for; watches go on.
--
-- A prop is known by where it stands (its id, to 10 cm), not by its handle. A prop deleted and made again where it
-- stood, or streamed out and back in, keeps its prompt: the prompt moves to the new handle. One gone and not back loses
-- its prompt.
--
-- A kind is declared once, at file scope:
--
--     PropFinder.define({
--         kind          = 'atm',              -- ids, the log tag, and the interaction group
--         faces         = 1,                  -- 1, or 2 for a prop used from both sides
--         modelsKey     = 'AtmProps',         -- Config[modelsKey] is the list of models (or `models` for a kind in code)
--         offsetKey     = 'AtmBadgeOffset',   -- Config[offsetKey] is where the badge sits (or `offsets`)
--         defaultOffset = { side = 0.0, out = 0.4, up = 0.3, yaw = 0.0 },
--         searchRange   = function() return Config.AtmSearchRange or 30.0 end,
--         visibleRange  = function() return Config.AtmVisibleRange or 3.0 end,
--         activeRange   = function() return Config.AtmActiveRange or 1.4 end,
--         seenFrom      = function() return 4.0 end,   -- optional: metres from the prop its badge is seen from
--         prompt        = function(rec) return { options = ..., onBlur = ... } end,
--         onRemove      = function(rec) end,               -- optional
--     })
--
-- A record (`rec`) is one prompt: one face of one prop:
--
--     { id, baseId, kind, face, prop, entity, model, rawX, rawY, rawZ, heading, x, y, z, badgeHeading }
--
--   id            the prompt id
--   baseId        the prop's id, the same for both faces of a two-sided prop
--   entity        the prop's handle now (read it when used: it moves to a new handle when the prop is made again)
--   raw*/heading  where the prop stands and which way it faces
--   x/y/z         where the badge is; badgeHeading which way it faces

PropFinder = {}

local STEP          = 4.0     -- metres moved before a pass
local PROMPTS_MS    = 5000    -- a pass for prompts this often standing still (props stream in around the player)
local WATCH_MS      = 3000    -- and for watches
local TICK_MS       = 500     -- the loop's beat: whether a pass is due, and what has gone
local SLICE         = 256     -- objects of the object list read a frame
local CLOSE_SLACK   = 1.0     -- metres past seenFrom + STEP a kind's close range reaches
local DROP_SLACK    = 10.0    -- metres past its range a tracked prop is kept, so one at the edge does not flicker
local OFFSET_ROOM   = 1.0     -- a kind with no seenFrom: its badge within this of the prop
local AGAIN_RADIUS  = 0.5     -- where a prop gone is looked for again
local WATCH_RANGE   = 50.0
local WATCH_DROP    = WATCH_RANGE + 10.0

--- [kind] = the spec it was defined with, plus `hashes` ([model] = hash).
local kinds = {}

--- Kinds in definition order.
local kindOrder = {}

--- [kind] = { [baseId] = prop }, where prop = { baseId, kind, entity, model, hash, rawX, rawY, rawZ, heading,
--- faces = { rec, rec? }, wide }. `wide`: found as its model's nearest, so kept to searchRange + DROP_SLACK.
local props = {}

--- [promptId] = rec, across every kind. What PropFinder.get reads.
local byId = {}

--- [key] = { models = { [hash] = model name }, found = fn, lost = fn, seen = { [prop id] = p } }
local watches = {}

--- [hash] = { model, hash, kinds = { { spec, model } }, watches = { { key, w, model } } }: every model anything wants,
--- built again after a kind or watch changes.
local wanted = {}
local wantedStale = true

--- A pass due on the next tick: a kind or watch was added, or a kind's models changed.
local promptsNow, watchNow = false, false

--- [hash] = { want, reach, close } for a model whose nearest prop the object list does not hold (a map prop the game
--- keeps elsewhere), while that prop is within a kind's close range. The list cannot show its others, so its nearest
--- is asked for again every tick (nearestAgain) until the next pass. `reach`: the widest close range of its kinds;
--- `close`: [spec] = each one's, squared.
local outside = {}

-- Every call into a kind goes through here under pcall, so one kind's error is reported and does not stop the others.
---@return boolean ok
---@return any result
local function callKind(spec, field, ...)
    local fn = spec[field]
    if fn == nil then return true, nil end
    local ok, res = pcall(fn, ...)
    if not ok then
        print(('[whip_core:%s] %s threw: %s'):format(spec.kind, field, tostring(res)))
    end
    return ok, res
end

--- A model hash as one unsigned number (natives return either sign).
local function uhash(h) return (math.tointeger(h) or 0) & 0xFFFFFFFF end

-- ============================================
-- Identity and position
-- ============================================

--- A stable id for a prop, from where it is (handles change as objects stream). Rounded to 10 cm.
local function idFor(kind, x, y, z)
    return ('%s_%d_%d_%d'):format(kind,
        math.floor(x * 10 + 0.5), math.floor(y * 10 + 0.5), math.floor(z * 10 + 0.5))
end

--- The offset figures for a model, always a full table. Order: the model's own (Config[offsetKey], or `offsets` for a
--- kind made in code), then the kind's one `offset`, then the model default, then the kind's default.
---@return table { side, out, up, yaw? }
local function offsetFor(spec, model)
    local all = (spec.offsetKey and Config[spec.offsetKey]) or spec.offsets or {}
    local own = all[model] or spec.offset
    if own then return own end
    local default = PromptOffset.get(model)
    if default then return default.prop end
    return all.default or spec.defaultOffset or { side = 0.0, out = 0.4, up = 0.3 }
end

--- 1 for the first face, -1 for the second.
---
--- The second face is the first turned half a circle about the prop's upright axis: (x, y) lands at (-x, -y) and the
--- heading gains 180. This is a rotation, not the mirror client/doors.lua uses.
local function faceSign(face)
    return (face == 2) and -1.0 or 1.0
end

--- Where a face's badge belongs, from the current config figures. Uses the entity's local space, so `out` is away
--- from its face however the prop is turned. Falls back to the raw position if the entity has streamed out.
---@return number x, number y, number z
local function badgePosition(spec, rec)
    local entity = rec.entity
    if not entity or not DoesEntityExist(entity) then return rec.rawX, rec.rawY, rec.rawZ end
    local off = offsetFor(spec, rec.model)
    local s = faceSign(rec.face)
    local p = GetOffsetFromEntityInWorldCoords(entity,
        s * (off.side or 0.0), s * (off.out or 0.0), off.up or 0.0)
    return p.x, p.y, p.z
end

--- Which way a face's badge faces, as a world heading. A sign, not a billboard: stored as a yaw relative to the prop
--- (a prop's local +Y is its forward, which for an ATM often points into the wall).
--- A `billboard` kind has none for a model whose figures give no yaw: the badge turns to face the viewer.
---@return number|nil degrees
local function badgeHeading(spec, rec)
    local off = offsetFor(spec, rec.model)
    if off.yaw == false or (spec.billboard and off.yaw == nil) then return nil end
    local base = (rec.entity and DoesEntityExist(rec.entity)) and GetEntityHeading(rec.entity) or 0.0
    local turned = (rec.face == 2) and 180.0 or 0.0
    return (base + (off.yaw or 0.0) + turned) % 360.0
end

--- Every badge of a prop put where its figures say now. Uses updatePosition / updateHeading, not register again (which
--- resets a menu and cancels input).
local function placeBadges(spec, prop)
    for _, rec in ipairs(prop.faces) do
        rec.x, rec.y, rec.z = badgePosition(spec, rec)
        rec.badgeHeading = badgeHeading(spec, rec)
        Interactions.updatePosition(rec.id, rec.x, rec.y, rec.z)
        Interactions.updateHeading(rec.id, rec.badgeHeading)
    end
end

--- A kind's search range: its nearest prop of each model within this has its prompt.
local function rangeOf(spec)
    return spec.searchRange and spec.searchRange() or 30.0
end

--- A kind's close range: every prop of its models within this has its prompt. Never past its search range.
local function closeOf(spec)
    local seen = spec.seenFrom and spec.seenFrom()
        or ((spec.visibleRange and spec.visibleRange() or Config.InteractVisibleRange or 5.0) + OFFSET_ROOM)
    return math.min(rangeOf(spec), seen + STEP + CLOSE_SLACK)
end

-- ============================================
-- Prompts on props
-- ============================================

local function addProp(spec, entity, model, hash, pos, baseId, wide)
    local prop = {
        baseId = baseId, kind = spec.kind,
        entity = entity, model = model, hash = hash,
        -- Kept so the badge can be recomputed when the offset changes or the entity streams out.
        rawX = pos.x, rawY = pos.y, rawZ = pos.z,
        heading = GetEntityHeading(entity),
        faces = {},
        wide = wide,
    }
    props[spec.kind][baseId] = prop

    local faceCount = (spec.faces == 2) and 2 or 1
    for f = 1, faceCount do
        local id = baseId
        if faceCount == 2 then id = baseId .. ((f == 1) and '_a' or '_b') end

        local rec = {
            id = id, baseId = baseId, kind = spec.kind, face = f, prop = prop,
            entity = entity, model = model,
            rawX = pos.x, rawY = pos.y, rawZ = pos.z, heading = prop.heading,
        }
        rec.x, rec.y, rec.z = badgePosition(spec, rec)
        rec.badgeHeading = badgeHeading(spec, rec)

        prop.faces[f] = rec
        -- Tracked before the kind is asked, so PropFinder.get works inside its prompt().
        byId[id] = rec

        local ok, extra = callKind(spec, 'prompt', rec)

        -- A kind whose prompt() threw gets no circle; the prop stays tracked.
        if ok then
            local reg = {
                id    = id,
                x     = rec.x, y = rec.y, z = rec.z,
                -- The kind's own group, or the one it asks for.
                group = spec.group or spec.kind,

                -- A sign anchored to the world: not drawn from behind.
                heading = rec.badgeHeading,

                -- 'near' rather than the aim cone: you walk up to these.
                focusMode = 'near',

                visibleRange = spec.visibleRange and spec.visibleRange() or nil,
                activeRange  = spec.activeRange and spec.activeRange() or nil,
            }
            if type(extra) == 'table' then
                for k, v in pairs(extra) do reg[k] = v end
            end

            local off = offsetFor(spec, model)
            if off.visualOffset then
                local x, y, z = PromptOffset.xyz(off.visualOffset)
                local sign = faceSign(f)
                reg.visual = PromptOffset.visual(function() return rec.entity end, vector3(sign*x, sign*y, z))
            end
            if off.radius then
                reg.follow = function()
                    if not DoesEntityExist(rec.entity) then return nil end
                    rec.x, rec.y, rec.z = badgePosition(spec, rec)
                    rec.badgeHeading = badgeHeading(spec, rec)
                    return rec.x, rec.y, rec.z, rec.badgeHeading
                end
                reg.target = PromptOffset.target(function()
                    if not DoesEntityExist(rec.entity) then return nil end
                    rec.x, rec.y, rec.z = badgePosition(spec, rec)
                    return rec.x, rec.y, rec.z, off.radius
                end, reg.activeRange, reg.visibleRange)
            end

            Interactions.register(reg)
        end
    end
end

local function removeProp(kind, baseId)
    local mine = props[kind]
    local prop = mine and mine[baseId]
    if not prop then return end
    mine[baseId] = nil

    local spec = kinds[kind]
    for _, rec in ipairs(prop.faces) do
        -- Interactions.remove cancels live input, so a prop streaming away does not leave number keys captured.
        Interactions.remove(rec.id)
        byId[rec.id] = nil
        callKind(spec, 'onRemove', rec)
    end
end

--- The prop that stood here is now this handle: its prompts move to it, menus and all.
local function rebind(spec, prop, entity)
    prop.entity = entity
    prop.heading = GetEntityHeading(entity)
    for _, rec in ipairs(prop.faces) do rec.entity, rec.heading = entity, prop.heading end
    placeBadges(spec, prop)
end

--- A prop of a kind's model, found at `pos`: its prompt, if it has none. `wide`: found as its model's nearest.
local function track(spec, model, entity, hash, pos, wide)
    local mine = props[spec.kind]
    local baseId = idFor(spec.kind, pos.x, pos.y, pos.z)
    local prop = mine[baseId]
    if not prop then
        addProp(spec, entity, model, hash, pos, baseId, wide)
        return
    end
    if wide then prop.wide = true end
    -- made again where it stood: the prompt moves to the live one
    if prop.entity ~= entity and not DoesEntityExist(prop.entity) then rebind(spec, prop, entity) end
end

--- The kind's models, from its Config list (or its own `models`).
local function hashModels(spec)
    spec.hashes = {}
    for _, model in ipairs(spec.models or Config[spec.modelsKey] or {}) do
        spec.hashes[model] = GetHashKey(model)
    end
end

--- Each tracked prop of every kind: still within its range, and still there (or there again under a new handle).
local function keepPrompts(px, py, pz)
    for _, kind in ipairs(kindOrder) do
        local spec = kinds[kind]
        local far, near = rangeOf(spec) + DROP_SLACK, closeOf(spec) + DROP_SLACK
        for baseId, prop in pairs(props[kind]) do
            local keep = prop.wide and far or near
            local dx, dy, dz = prop.rawX - px, prop.rawY - py, prop.rawZ - pz
            if dx * dx + dy * dy + dz * dz > keep * keep then
                removeProp(kind, baseId)
            elseif not DoesEntityExist(prop.entity) or uhash(GetEntityModel(prop.entity)) ~= prop.hash then
                -- Gone, or its handle another thing's now: the prop where it stood, under its new handle, or no prompt.
                local again = GetClosestObjectOfType(prop.rawX, prop.rawY, prop.rawZ, AGAIN_RADIUS, prop.hash,
                    false, false, false)
                local at = again ~= 0 and DoesEntityExist(again) and GetEntityCoords(again) or nil
                if at and idFor(kind, at.x, at.y, at.z) == baseId then
                    rebind(spec, prop, again)
                else
                    removeProp(kind, baseId)
                end
            end
        end
    end
end

local function dropAllPrompts()
    for kind, mine in pairs(props) do
        for baseId in pairs(mine) do removeProp(kind, baseId) end
    end
end

-- ============================================
-- Watches
-- ============================================

local function tellWatch(w, field, p)
    local fn = w[field]
    if fn == nil then return end
    CreateThread(function()
        local ok, err = pcall(fn, p)
        if not ok then print(('[whip_core] a prop watch\'s %s failed: %s'):format(field, tostring(err))) end
    end)
end

local function watchAdd(key, w, entity, model, pos)
    local id = idFor(key, pos.x, pos.y, pos.z)
    local had = w.seen[id]
    if had then
        if had.entity == entity or DoesEntityExist(had.entity) then return end
        w.seen[id] = nil   -- same prop under a new handle: lost, then found again
        tellWatch(w, 'lost', had)
    end
    local p = { prop = id, entity = entity, model = model, coords = pos }
    w.seen[id] = p
    tellWatch(w, 'found', p)
end

--- Gone: out of range, or the entity is gone or replaced under its handle.
local function keepWatches(px, py, pz)
    local dropSq = WATCH_DROP * WATCH_DROP
    for _, w in pairs(watches) do
        for id, p in pairs(w.seen) do
            local e = p.entity
            local gone = not DoesEntityExist(e) or not w.models[uhash(GetEntityModel(e))]
            if not gone then
                local c = p.coords
                gone = (c.x - px) ^ 2 + (c.y - py) ^ 2 + (c.z - pz) ^ 2 > dropSq
            end
            if gone then
                w.seen[id] = nil
                tellWatch(w, 'lost', p)
            end
        end
    end
end

-- ============================================
-- Finding
-- ============================================

local function buildWanted()
    local out = {}
    local function entry(h, model, hash)
        local w = out[h]
        if not w then
            w = { model = model, hash = hash, kinds = {}, watches = {} }
            out[h] = w
        end
        return w
    end
    for _, kind in ipairs(kindOrder) do
        local spec = kinds[kind]
        for model, hash in pairs(spec.hashes) do
            local w = entry(uhash(hash), model, hash)
            w.kinds[#w.kinds + 1] = { spec = spec, model = model }
        end
    end
    for key, wt in pairs(watches) do
        for h, model in pairs(wt.models) do
            local w = entry(h, model, h)
            w.watches[#w.watches + 1] = { key = key, w = wt, model = model }
        end
    end
    wanted, wantedStale, outside = out, false, {}
end

--- Every other prop of the models wanted, from the game's object list, a slice a frame (waits). `close`: [spec] = its
--- close range squared, for the kinds to give prompts to; `watching`: whether watches are told; `nearOf`: [want] =
--- its nearest prop, to learn which of them the list holds.
---@async
---@return table|nil listed  [handle] = true for each of nearOf's props the list holds; nil when prompts were not given
local function walkObjects(px, py, pz, list, close, watching, nearOf)
    local cost = WhipCost.start()
    local pool = GetGamePool('CObject')
    local n = #pool
    local watchSq = WATCH_RANGE * WATCH_RANGE
    local looking, listed = {}, {}
    for _, obj in pairs(nearOf) do looking[obj] = true end
    local i = 1
    while i <= n do
        local last = math.min(n, i + SLICE - 1)
        for j = i, last do
            local obj = pool[j]
            local want = list[uhash(GetEntityModel(obj))]
            if want then
                if looking[obj] then listed[obj] = true end
                local c = GetEntityCoords(obj)
                local d2 = (c.x - px) ^ 2 + (c.y - py) ^ 2 + (c.z - pz) ^ 2
                if close then
                    for _, k in ipairs(want.kinds) do
                        local sq = close[k.spec]
                        -- (a kind taken away or defined again meanwhile is left alone)
                        if sq and d2 <= sq and kinds[k.spec.kind] == k.spec then
                            track(k.spec, k.model, obj, uhash(want.hash), c, false)
                        end
                    end
                end
                if watching and d2 <= watchSq then
                    for _, t in ipairs(want.watches) do
                        if watches[t.key] == t.w then watchAdd(t.key, t.w, obj, t.model, c) end
                    end
                end
            end
        end
        WhipCost.stop('props: the object list, a slice a frame (near a prop of a wanted model)', cost)
        i = last + 1
        if i <= n then
            Wait(0)
            cost = WhipCost.start()
            -- In a car meanwhile: no more prompts (the loop takes down the ones there are).
            if close and IsPedInAnyVehicle(PlayerPedId(), false) then close = nil end
        end
    end
    return close and listed or nil
end

--- The nearest prop of each model the object list lacks, asked for again (every tick until the next pass).
local function nearestAgain(px, py, pz)
    local cost = WhipCost.start()
    for h, o in pairs(outside) do
        local obj = GetClosestObjectOfType(px, py, pz, o.reach, o.want.hash, false, false, false)
        if obj and obj ~= 0 and DoesEntityExist(obj) then
            local c = GetEntityCoords(obj)
            local d2 = (c.x - px) ^ 2 + (c.y - py) ^ 2 + (c.z - pz) ^ 2
            for _, k in ipairs(o.want.kinds) do
                local sq = o.close[k.spec]
                if sq and d2 <= sq and kinds[k.spec.kind] == k.spec then track(k.spec, k.model, obj, h, c, false) end
            end
        end
    end
    WhipCost.stop('props: the nearest of a model the object list lacks (each beat, near one)', cost)
end

--- One pass: the nearest of each model wanted, then the object list if one is near enough to matter (waits).
---@async
local function find(px, py, pz, forPrompts, forWatches)
    if wantedStale then buildWanted() end
    local list = wanted
    local cost = WhipCost.start()
    -- [spec] = its search range, and its close range squared: read once a pass
    local range, close, walkForPrompts, walkForWatches = {}, {}, false, false
    local nearOf = {}   -- [want] = its nearest prop, while within a kind's close range
    local watchSq = WATCH_RANGE * WATCH_RANGE
    for _, want in pairs(list) do
        local reach = 0.0
        if forPrompts then
            for _, k in ipairs(want.kinds) do
                local spec = k.spec
                if not range[spec] then
                    local c = closeOf(spec)
                    range[spec], close[spec] = rangeOf(spec), c * c
                end
                reach = math.max(reach, range[spec])
            end
        end
        local watched = forWatches and #want.watches > 0
        if watched then reach = math.max(reach, WATCH_RANGE) end
        if reach > 0.0 then
            local obj = GetClosestObjectOfType(px, py, pz, reach, want.hash, false, false, false)
            if obj and obj ~= 0 and DoesEntityExist(obj) then
                local c = GetEntityCoords(obj)
                local d2 = (c.x - px) ^ 2 + (c.y - py) ^ 2 + (c.z - pz) ^ 2
                if forPrompts then
                    for _, k in ipairs(want.kinds) do
                        local r = range[k.spec]
                        if d2 <= r * r then
                            track(k.spec, k.model, obj, uhash(want.hash), c, true)
                            if d2 <= close[k.spec] then walkForPrompts, nearOf[want] = true, obj end
                        end
                    end
                end
                if watched and d2 <= watchSq then
                    walkForWatches = true
                    for _, t in ipairs(want.watches) do watchAdd(t.key, t.w, obj, t.model, c) end
                end
            end
        end
    end
    WhipCost.stop('props: the nearest of each model wanted (a pass)', cost)
    if forPrompts then outside = {} end
    if walkForPrompts or walkForWatches then
        local listed = walkObjects(px, py, pz, list, walkForPrompts and close or nil, walkForWatches, nearOf)
        -- A near prop the list does not hold: its model's others cannot be seen there, so its nearest is asked again.
        if listed then
            for want, obj in pairs(nearOf) do
                if not listed[obj] then
                    local reach, mine = 0.0, {}
                    for _, k in ipairs(want.kinds) do
                        local sq = close[k.spec]
                        mine[k.spec] = sq
                        reach = math.max(reach, math.sqrt(sq))
                    end
                    outside[uhash(want.hash)] = { want = want, reach = reach, close = mine }
                end
            end
        end
    end
end

CreateThread(function()
    -- Where and when each last ran; nil: due at once.
    local promptsX, promptsY, promptsZ, promptsAt = nil, nil, nil, 0
    local watchX, watchY, watchZ, watchAt = nil, nil, nil, 0
    local wasSeated = false
    local stepSq = STEP * STEP

    while true do
        local tick = GetGameTimer()
        local ped = PlayerPedId()
        local pos = GetEntityCoords(ped)
        local px, py, pz = pos.x, pos.y, pos.z

        -- In a car: the prompts go once on the way in, and are looked for again at once on the way out.
        local seated = IsPedInAnyVehicle(ped, false)
        if seated and not wasSeated then
            dropAllPrompts()
            promptsX, outside = nil, {}
        end
        wasSeated = seated

        local forPrompts = PlayerLoaded and not seated and next(kinds) ~= nil
            and (promptsNow or promptsX == nil or tick - promptsAt >= PROMPTS_MS
                or (px - promptsX) ^ 2 + (py - promptsY) ^ 2 + (pz - promptsZ) ^ 2 > stepSq)
        local forWatches = next(watches) ~= nil
            and (watchNow or watchX == nil or tick - watchAt >= WATCH_MS
                or (px - watchX) ^ 2 + (py - watchY) ^ 2 + (pz - watchZ) ^ 2 > stepSq)
        -- A pass due for one serves the other too, so the two never walk the object list on different beats.
        if forPrompts and next(watches) ~= nil then forWatches = true end
        if forWatches and not forPrompts and PlayerLoaded and not seated and next(kinds) ~= nil then forPrompts = true end
        if forPrompts then
            promptsNow, promptsX, promptsY, promptsZ, promptsAt = false, px, py, pz, tick
        end
        if forWatches then
            watchNow, watchX, watchY, watchZ, watchAt = false, px, py, pz, tick
        end
        if forPrompts or forWatches then find(px, py, pz, forPrompts, forWatches) end
        if not seated and not forPrompts and next(outside) ~= nil then nearestAgain(px, py, pz) end

        if not seated then keepPrompts(px, py, pz) end
        keepWatches(px, py, pz)

        -- On the beat, however long the object list took.
        Wait(math.max(0, tick + TICK_MS - GetGameTimer()))
    end
end)

-- ============================================
-- Public
-- ============================================

--- Declare a kind (shape at the top of this file). Call it at the bottom of the kind's file, below every local its
--- functions use (a local declared below its user compiles as a nil global).
---@param spec table
function PropFinder.define(spec)
    local kind = spec.kind
    if type(kind) ~= 'string' or kind == '' then
        print('[whip_core:props] PropFinder.define needs a `kind`')
        return
    end

    hashModels(spec)

    if not kinds[kind] then kindOrder[#kindOrder + 1] = kind end
    kinds[kind] = spec
    props[kind] = props[kind] or {}
    wantedStale, promptsNow = true, true
end

--- Take a kind away: its props and prompts are dropped and its models no longer looked for.
---@param kind string
function PropFinder.undefine(kind)
    if not kinds[kind] then return end
    for baseId in pairs(props[kind] or {}) do removeProp(kind, baseId) end
    kinds[kind] = nil
    props[kind] = nil
    for i = #kindOrder, 1, -1 do
        if kindOrder[i] == kind then table.remove(kindOrder, i) end
    end
    wantedStale = true
end

--- The record for a prompt id; nil when the prop was dropped (check after anything that yielded).
---@param promptId string
---@return table|nil
function PropFinder.get(promptId)
    return promptId and byId[promptId] or nil
end

--- Call fn(rec) for every tracked prompt of a kind, both faces. fn may change options but must not remove props.
---@param kind string
---@param fn fun(rec: table)
function PropFinder.each(kind, fn)
    for _, prop in pairs(props[kind] or {}) do
        for _, rec in ipairs(prop.faces) do fn(rec) end
    end
end

--- A kind's models or ranges changed: its props are dropped and found again on the next tick with the new figures.
---@param kind string
function PropFinder.refresh(kind)
    local spec = kinds[kind]
    if not spec then return end
    hashModels(spec)
    for baseId in pairs(props[kind] or {}) do removeProp(kind, baseId) end
    wantedStale, promptsNow = true, true
end

--- A kind's badge offsets changed: every tracked badge moves and turns to the new figures.
---@param kind string
function PropFinder.reposition(kind)
    local spec = kinds[kind]
    if not spec then return end
    for _, prop in pairs(props[kind] or {}) do placeBadges(spec, prop) end
end

--- Be told about every prop of `models` near the player: found(p) within WATCH_RANGE (50 m), lost(p) as it goes
--- (WATCH_DROP) or despawns. p = { prop (id), entity, model, coords }. Each call runs in its own thread. The same key
--- again replaces the watch (what it had seen is lost first).
---@param key string
---@param spec table  { models = { 'prop_name', ... }, found = fn(p), lost = fn(p) }
function PropFinder.watch(key, spec)
    PropFinder.unwatch(key)
    local models = {}
    for _, name in ipairs(type(spec.models) == 'table' and spec.models or {}) do models[uhash(GetHashKey(name))] = name end
    watches[key] = { models = models, found = spec.found, lost = spec.lost, seen = {} }
    wantedStale, watchNow = true, true
end

--- Stop a watch: lost told for every prop it had seen.
---@param key string
function PropFinder.unwatch(key)
    local w = watches[key]
    if not w then return end
    watches[key] = nil
    wantedStale = true
    for _, p in pairs(w.seen) do tellWatch(w, 'lost', p) end
end

-- ============================================
-- Cleanup
-- ============================================

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    -- removeProp tells each kind to forget its menus.
    dropAllPrompts()
end)
