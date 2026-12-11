-- A stand-in game for client/prop_finder.lua (plain Lua 5.4, no game): props, a player who walks a scripted path and
-- gets into and out of a car, frames 10 ms apart, threads and their waits, and the natives the finder calls. What the
-- finder does is written down as it happens (H.log), with each native counted (H.calls).

-- (the stand-in game is a set of globals, as the real one is: each is put on _G here)
---@diagnostic disable: inject-field

local H = {}

H.FRAME = 10              -- ms a frame lasts here
H.now = 0
H.log = {}                -- { t, what, ... } in the order things happened
H.calls = {}              -- [native name] = times called

local function count(name) H.calls[name] = (H.calls[name] or 0) + 1 end

-- ---- vectors ----

local vmeta = {}
vmeta.__index = vmeta
local function vec(x, y, z) return setmetatable({ x = x + 0.0, y = y + 0.0, z = z + 0.0 }, vmeta) end
vmeta.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
vmeta.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
vmeta.__mul = function(a, b)
    if type(a) == 'number' then return vec(a * b.x, a * b.y, a * b.z) end
    return vec(a.x * b, a.y * b, a.z * b)
end
H.vec = vec

-- ---- the world ----

--- [handle] = { model (name), hash, x, y, z, heading, alive, inPool }. Handles count up and are never used again.
H.entities = {}
local nextHandle = 1000

--- A model name's hash, as GetHashKey answers: a signed 32-bit number.
function H.hash(name)
    local h = 0
    for i = 1, #name do h = (h * 31 + name:byte(i)) & 0xFFFFFFFF end
    if h >= 0x80000000 then h = h - 0x100000000 end
    return h
end

--- A prop put in the world. `inPool = false`: one the object list does not hold (GetGamePool leaves it out).
function H.spawn(model, x, y, z, heading, inPool)
    nextHandle = nextHandle + 1
    H.entities[nextHandle] = {
        model = model, hash = H.hash(model), x = x + 0.0, y = y + 0.0, z = (z or 0.0) + 0.0,
        heading = (heading or 0.0) + 0.0, alive = true, inPool = inPool ~= false, born = H.now,
    }
    return nextHandle
end

function H.delete(handle)
    local e = H.entities[handle]
    if e and e.alive then e.alive, e.died = false, H.now end
end

function H.alive(handle)
    local e = H.entities[handle]
    return e ~= nil and e.alive
end

--- Was the prop there at `t` (ms)?
function H.aliveAt(handle, t)
    local e = H.entities[handle]
    return e ~= nil and e.born <= t and (e.died == nil or t < e.died)
end

--- A path from legs: start = { x, y }, then { x, y, speed = m/s } to walk to, or { wait = ms } to stand.
function H.walk(start, legs)
    local p = { { t = 0, x = start[1] + 0.0, y = start[2] + 0.0, z = 0.0 } }
    for _, leg in ipairs(legs) do
        local last = p[#p]
        if leg.wait then
            p[#p + 1] = { t = last.t + leg.wait, x = last.x, y = last.y, z = 0.0 }
        else
            local d = math.sqrt((leg[1] - last.x) ^ 2 + (leg[2] - last.y) ^ 2)
            p[#p + 1] = { t = last.t + math.floor(d / (leg.speed or 1.4) * 1000), x = leg[1] + 0.0, y = leg[2] + 0.0, z = 0.0 }
        end
    end
    H.path = p
    return p[#p].t
end

-- ---- the player ----

--- The path: { { t = ms, x, y, z } ... }, walked in straight lines between the points, standing at the last.
H.path = { { t = 0, x = 0.0, y = 0.0, z = 0.0 } }
--- When the player sits in a car: { { from = ms, to = ms } ... }
H.seats = {}
local PED = 1

function H.playerPos()
    local p = H.path
    if H.now <= p[1].t then return vec(p[1].x, p[1].y, p[1].z or 0.0) end
    for i = 2, #p do
        if H.now <= p[i].t then
            local a, b = p[i - 1], p[i]
            local f = (H.now - a.t) / (b.t - a.t)
            return vec(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, (a.z or 0.0) + ((b.z or 0.0) - (a.z or 0.0)) * f)
        end
    end
    local l = p[#p]
    return vec(l.x, l.y, l.z or 0.0)
end

function H.seated()
    for _, s in ipairs(H.seats) do
        if H.now >= s.from and H.now < s.to then return true end
    end
    return false
end

-- ---- threads ----

local threads = {}   -- { co, wake }

local function spawnThread(fn)
    local co = coroutine.create(fn)
    threads[#threads + 1] = { co = co, wake = H.now }
end

--- One frame: every thread due runs until it waits (or ends), in the order they were made.
local function frame()
    local i = 1
    while i <= #threads do
        local th = threads[i]
        if th.wake <= H.now then
            local ok, ms = coroutine.resume(th.co)
            if not ok then error(debug.traceback(th.co, ms), 0) end
            if coroutine.status(th.co) == 'dead' then
                table.remove(threads, i)
            else
                -- Wait(0) is the next frame; anything else is that long from now, never less than a frame
                th.wake = H.now + math.max(H.FRAME, math.tointeger(ms) or math.floor(ms or 0))
                i = i + 1
            end
        else
            i = i + 1
        end
    end
end

--- Things that happen at a time: { t = ms, fn = function() ... end }, run before that frame's threads.
H.events = {}

--- Run until `untilMs`, calling sample(now) every `everyMs`.
function H.run(untilMs, everyMs, sample)
    local nextSample = 0
    table.sort(H.events, function(a, b) return a.t < b.t end)
    local ev = 1
    while H.now <= untilMs do
        while ev <= #H.events and H.events[ev].t <= H.now do
            H.events[ev].fn()
            ev = ev + 1
        end
        frame()
        if sample and H.now >= nextSample then
            sample(H.now)
            nextSample = nextSample + everyMs
        end
        H.now = H.now + H.FRAME
    end
end

-- ---- what the finder calls ----

local function dist2(e, x, y, z)
    return (e.x - x) ^ 2 + (e.y - y) ^ 2 + (e.z - z) ^ 2
end

local G = _G
G.vector3 = vec
G.CreateThread = spawnThread
G.Wait = function(ms) coroutine.yield(ms or 0) end
G.PlayerLoaded = true
G.GetCurrentResourceName = function() return 'whip_core' end
G.AddEventHandler = function() end
G.GetGameTimer = function() return H.now end
G.PlayerPedId = function() return PED end
G.IsPedInAnyVehicle = function() count('IsPedInAnyVehicle') return H.seated() end
G.GetHashKey = function(name) return H.hash(tostring(name)) end
G.DoesEntityExist = function(h) count('DoesEntityExist') return H.alive(h) end
G.GetEntityModel = function(h)
    count('GetEntityModel')
    local e = H.entities[h]
    return (e and e.alive) and e.hash or 0
end
G.GetEntityCoords = function(h)
    if h == PED then return H.playerPos() end
    count('GetEntityCoords')
    local e = H.entities[h]
    if not e or not e.alive then return vec(0, 0, 0) end
    return vec(e.x, e.y, e.z)
end
G.GetEntityHeading = function(h)
    local e = H.entities[h]
    return (e and e.alive) and e.heading or 0.0
end
G.GetOffsetFromEntityInWorldCoords = function(h, x, y, z)
    local e = H.entities[h]
    if not e or not e.alive then return vec(0, 0, 0) end
    local r = math.rad(e.heading)
    local c, s = math.cos(r), math.sin(r)
    return vec(e.x + x * c - y * s, e.y + x * s + y * c, e.z + z)
end
G.GetClosestObjectOfType = function(x, y, z, radius, hash)
    count('GetClosestObjectOfType')
    local want = (math.tointeger(hash) or 0) & 0xFFFFFFFF
    local handles = {}
    for h in pairs(H.entities) do handles[#handles + 1] = h end
    table.sort(handles)
    -- the nearest within the radius; of two as near, the older
    local best, bestD = 0, radius * radius
    for _, h in ipairs(handles) do
        local e = H.entities[h]
        if e.alive and (e.hash & 0xFFFFFFFF) == want then
            local d = dist2(e, x, y, z)
            if d < bestD or (best == 0 and d <= bestD) then best, bestD = h, d end
        end
    end
    return best
end
G.GetGamePool = function(name)
    count('GetGamePool')
    local out = {}
    if name ~= 'CObject' then return out end
    local handles = {}
    for h, e in pairs(H.entities) do
        if e.alive and e.inPool then handles[#handles + 1] = h end
    end
    table.sort(handles)
    for i, h in ipairs(handles) do out[i] = h end
    H.lastPoolSize = #out
    return out
end

-- ---- whip_core's own pieces the finder uses ----

G.Config = { AtmProps = {}, AtmBadgeOffset = {}, InteractVisibleRange = 5.0 }

G.WhipCost = { on = false, start = function() return nil end, stop = function() end }

--- No model has offset figures of its own here.
G.PromptOffset = {
    get = function() return nil end,
    xyz = function(v)
        if type(v) == 'table' and tonumber(v.x) then return v.x, v.y, v.z end
        return nil
    end,
    visual = function(entityOf, offset) return { entityOf = entityOf, offset = offset } end,
    target = function(where) return { where = where } end,
}

--- The prompt engine: what is registered now, and the log of each change.
H.registered = {}   -- [prompt id] = reg
G.Interactions = {
    register = function(reg)
        H.registered[reg.id] = reg
        H.log[#H.log + 1] = { t = H.now, what = 'register', id = reg.id }
    end,
    remove = function(id)
        if H.registered[id] then
            H.registered[id] = nil
            H.log[#H.log + 1] = { t = H.now, what = 'remove', id = id }
        end
    end,
    updatePosition = function(id, x, y, z)
        local r = H.registered[id]
        if r then r.x, r.y, r.z = x, y, z end
    end,
    updateHeading = function(id, h)
        local r = H.registered[id]
        if r then r.heading = h end
    end,
}

return H
