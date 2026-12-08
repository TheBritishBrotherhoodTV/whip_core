-- ============================================
-- STALKER — an NPC who follows this game's player without being seen
-- ============================================
--
-- He cheats: he always knows where the player is and where their camera looks. He follows the player's own trail
-- (client/stalk_trail.lua) at a distance, in his car or on foot as the player goes, and behaves for the camera:
--
--   TAIL       keeps a gap along the trail (`gap` in a car, `footGap` on foot), closer when the player is slow in
--              traffic. When the player stops he stops short; on foot he looks busy (a phone, a cigarette).
--   PEEK       some corners the player went round, he stops short of, edges out, looks, and goes on.
--   SPOTTED    looked at long enough (the camera on him, nothing between), he backs out of sight or acts innocent,
--              and keeps further back for a while. Each time counts (opts.onSpotted).
--   SLIP-UPS   every so often, only when the player could see it: he overshoots a corner and backs up, creeps up
--              and brakes hard, or stares a moment too long (opts.onSlip).
--   CATCH-UP   when the player can't see him and he is too far behind, stuck, or on the wrong part of the trail
--              (the player got out, drove off, teleported), he is moved to a spot behind them out of their sight.
--              Getting out of his car, and back in when it is near, he does for real.
--
-- In a car GTA's driving AI is not used: his car goes along the trail the way a recorded drive plays
-- (client/actors.lua). Its speed and its turning are set each frame, steering for a point a little way along the
-- trail, and GTA's physics carries it, so it rides the road and can be bumped. It slows for bends, for what is in
-- front of it, and to stop where it means to. On foot GTA walks him, to points along the trail.
--
-- Runs on the game of the player he follows (their camera is the one that matters), on a ped and a car this game
-- controls. One thread while he follows: every frame in his car, else 20 times a second; he thinks 10 times a
-- second and checks the player's sight line 8 times a second (one async probe).

Stalker = {}

local T = StalkTrail
local CAR, FOOT, OTHER = T.CAR, T.FOOT, T.OTHER
local sqrt, abs, atan, sin, cos, min, max = math.sqrt, math.abs, math.atan, math.sin, math.cos, math.min, math.max

local THINK_MS = 100
local SIGHT_MS = 120
local PLACE_EVERY_MS = 500     -- how often a move out of sight is tried while one is due
local TRAIL_BEHIND_M = 400.0   -- trail kept behind him

-- In his car
local ACCEL, DECEL, DECEL_HARD = 3.5, 6.0, 9.0   -- m/s/s
local A_SIDE = 5.5             -- the most a bend may ask sideways (m/s/s)
local V_MAX = 42.0
local REVERSE_V = 3.0
local LOOK_MIN, LOOK_MAX = 4.0, 14.0   -- how far along the trail he steers for (m)
local R_MIN = 5.0              -- his tightest turn (m)
local WHEELBASE = 2.7
local CAR_STOP_SHORT = 18.0    -- stops this far before where the player got out of their car
local BRIDGE_M = 10.0          -- the player got out and back in: their car moved less than this, he drives on
local OB_MS = 100              -- what is in front of him, looked for this often
local OB_FLAGS = 2 | 4 | 8     -- cars and people
local STEER_SIGN = 1.0         -- GTA's steering angle: positive turns the wheels left

-- On foot
local WALK, BRISK, RUN, SPRINT = 1.0, 1.35, 2.0, 3.0
local LEAD_M = 3.5             -- how far along the trail he walks for
local IDLES = { 'WORLD_HUMAN_STAND_MOBILE', 'WORLD_HUMAN_SMOKING', 'WORLD_HUMAN_STAND_IMPATIENT' }

-- Seen
local SIGHT_FLAGS = 1 | 2 | 16 | 256   -- the map, cars, objects and plants stop a look
local SIGHT_OPTIONS = 7                -- glass, see-through and no-collision things don't
local SEE_FAR = { car = 170.0, foot = 110.0 }
local WATCH_FAR = { car = 100.0, foot = 60.0 }
local SPOT_AT = { car = 2.2, foot = 1.6 }   -- seconds of being looked at (fewer close up) before he notices
local UNSEEN_MS = 2500                    -- not seen for this long: he may be moved

local DEFAULTS = { gap = 70.0, gapMin = 30.0, footGap = 28.0, peekChance = 0.45, slipEvery = 75.0,
                   slipsSeenOnly = true, slips = true }

local function clamp(v, a, b) if v < a then return a elseif v > b then return b end return v end

local function note(h, text)
    h.note, h.noteAt = text, GetGameTimer()
end

local function setState(h, state, plan)
    h.state, h.plan, h.stateAt = state, plan or {}, GetGameTimer()
end

local function randf(a, b) return a + (b - a) * math.random() end

--- Where he is along the player's trail (on an overshoot's own path: the corner it left the trail at).
local function trailS(h) return h.path == h.trail and h.s or (h.plan.entry or h.s) end

--- The next slip-up is due from now on.
local function slipLater(h, now)
    local e = h.opts.slipEvery * 1000
    h.nextSlipAt = now + math.floor(e * randf(0.6, 1.4))
end

local function slipDue(h, now) return h.opts.slips ~= false and now >= h.nextSlipAt end

local function slipped(h, now, kind)
    h.slips = h.slips + 1
    slipLater(h, now)
    note(h, 'Slip-up: ' .. kind)
    if h.opts.onSlip then pcall(h.opts.onSlip, kind) end
end

-- ---- the player ----

local function readTarget(h)
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    local how, ent = FOOT, ped
    if veh ~= 0 then
        ent = veh
        if veh ~= h.tVehOf then
            local m = GetEntityModel(veh)
            h.tVehOf = veh
            h.tVehHow = (IsThisModelACar(m) or IsThisModelABike(m) or IsThisModelAQuadbike(m)) and CAR or OTHER
        end
        how = h.tVehHow
    elseif IsPedSwimming(ped) then
        how = OTHER
    end
    local c = GetEntityCoords(ent)
    local spd = GetEntitySpeed(ent)
    T.add(h.trail, c.x, c.y, c.z, how, spd)
    h.tPed, h.tVeh, h.tSpeed, h.tHow = ped, veh, spd, how
end

-- ---- what the player sees ----

local function kindOf(h) return h.mode == CAR and 'car' or 'foot' end

--- Is the camera on him: in view, near enough, nothing between (an async probe, read the next time). Keeps h.seen,
--- h.seenAt, h.watched (in the middle of the screen, near) and h.meter (seconds of being watched, wearing off).
local function sight(h, now, dt)
    local ent = h.mode == CAR and h.veh or h.ped
    if h.hidden or not ent or not DoesEntityExist(ent) then h.seen, h.watched = false, false return end
    WorldView.frame()
    local p = GetEntityCoords(ent)
    local px, py, pz = p.x, p.y, p.z + 0.5
    local cam = GetFinalRenderedCamCoord()
    local dx, dy, dz = px - cam.x, py - cam.y, pz - cam.z
    local dist = sqrt(dx * dx + dy * dy + dz * dz)
    local k = kindOf(h)
    if h.ray then
        local status, hit, _, _, hitEnt = GetShapeTestResult(h.ray)
        if status ~= 1 then
            h.ray = nil
            h.clear = status ~= 2 or not (hit == 1 or hit == true) or hitEnt == h.veh or hitEnt == h.ped
        end
    end
    local inView = dist <= SEE_FAR[k] and WorldView.sees(px, py, pz, 2.5)
    if inView then
        if not h.ray then
            local ignore = (h.tVeh and h.tVeh ~= 0) and h.tVeh or PlayerPedId()
            h.ray = StartShapeTestLosProbe(cam.x, cam.y, cam.z, px, py, pz, SIGHT_FLAGS, ignore, SIGHT_OPTIONS)
        end
    else
        h.clear = false
    end
    local seen = inView and h.clear == true
    local watched = false
    if seen and dist <= WATCH_FAR[k] then
        local on, sx, sy = GetScreenCoordFromWorldCoord(px, py, pz)
        watched = on and abs(sx - 0.5) < 0.17 and abs(sy - 0.5) < 0.22
    end
    h.seen, h.watched, h.dist = seen, watched == true, dist
    if seen then h.seenAt = now end
    if h.watched then
        h.meter = h.meter + dt * (1.0 + (1.0 - dist / WATCH_FAR[k]))
    elseif seen then
        h.meter = h.meter + dt * 0.15
    else
        h.meter = max(0.0, h.meter - dt * 0.6)
    end
    h.meter = min(h.meter, SPOT_AT[k] + 0.5)
end

--- Could the player see this point now? (A one-off question: one probe, at once.)
local function inSight(x, y, z, r)
    WorldView.frame()
    local cam = GetFinalRenderedCamCoord()
    local dx, dy, dz = x - cam.x, y - cam.y, z - cam.z
    if dx * dx + dy * dy + dz * dz > 300.0 * 300.0 then return false end
    if not WorldView.sees(x, y, z, r or 3.0) then return false end
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    local ray = StartExpensiveSynchronousShapeTestLosProbe(cam.x, cam.y, cam.z, x, y, z + 1.0, 1 | 16 | 256,
        veh ~= 0 and veh or ped, SIGHT_OPTIONS)
    local _, hit = GetShapeTestResult(ray)
    return not (hit == 1 or hit == true)
end

-- ---- moved out of sight ----

--- Put him on the trail at `s` (the player's stretch), in his car or on foot as `how` says. Shown if he was hidden.
local function moveTo(h, how, s, p)
    local tr = h.trail
    local dx, dy, a, ok = T.dir(tr, s, 2.0)
    if not ok then dx, dy, a = 0.0, 1.0, math.pi / 2 end
    local heading = (math.deg(a) - 90.0) % 360.0
    local ped, veh = h.ped, h.veh
    local function show(e)
        SetEntityVisible(e, true, false)
        SetEntityCollision(e, true, true)
        FreezeEntityPosition(e, false)
    end
    if h.hidden then
        show(ped)
        h.hidden = false
    end
    if how == CAR and h.carHidden then
        show(veh)
        h.carHidden = false
    end
    if how == CAR then
        if GetVehiclePedIsIn(ped, false) ~= veh then SetPedIntoVehicle(ped, veh, -1) end
        SetEntityCoordsNoOffset(veh, p.x, p.y, p.z + 0.5, false, false, false)
        SetEntityHeading(veh, heading)
        SetVehicleOnGroundProperly(veh)
        SetVehicleEngineOn(veh, true, true, false)
        SetVehicleHandbrake(veh, false)
        local v = clamp(min(h.tSpeed or 0.0, T.speedCap(tr, s, 1, 30.0, DECEL, A_SIDE)), 0.0, V_MAX)
        SetEntityVelocity(veh, dx * v, dy * v, 0.0)
        h.mode, h.path, h.s, h.vc, h.gear, h.parked = CAR, tr, s, v, 1, false
        setState(h, 'tail')
    else
        if GetVehiclePedIsIn(ped, false) ~= 0 then ClearPedTasksImmediately(ped) end
        SetEntityCoordsNoOffset(ped, p.x, p.y, p.z, false, false, false)
        SetEntityHeading(ped, heading)
        h.mode, h.s, h.go, h.idle = FOOT, s, nil, nil
        setState(h, 'tail')
    end
    h.stuckSince, h.lostSince, h.meter, h.ray, h.clear = nil, nil, 0.0, nil, false
    h.cornerAt = s
    h.places = h.places + 1
    note(h, 'Moved out of sight')
end

--- Move him behind the player, out of their sight, on the stretch they are on now. Answers whether he was moved.
local function place(h, now)
    if now - (h.placeTriedAt or 0) < PLACE_EVERY_MS then return false end
    h.placeTriedAt = now
    local tr = h.trail
    local how = tr.headHow
    if how ~= CAR and how ~= FOOT then return false end
    if how == CAR then
        if not (h.veh and DoesEntityExist(h.veh)) then return false end
        -- His car parked where the player can see it can't vanish from there either.
        if not h.carHidden and h.mode ~= CAR then
            local c = GetEntityCoords(h.veh)
            if inSight(c.x, c.y, c.z, 3.0) then return false end
        end
    end
    local head = tr.headS
    local first = T.stretchEnd(tr, head, -1)
    local want = how == CAR and h.opts.gap or h.opts.footGap
    if head - first < want then return false end   -- (the player has not gone far enough that way yet)
    local p = {}
    for k = 0, 10 do
        local s = head - want - k * (how == CAR and 10.0 or 4.0)
        if s < first + 1.0 then s = first + 1.0 end
        T.at(tr, s, p)
        if not inSight(p.x, p.y, p.z, how == CAR and 4.0 or 2.0)
            and (how ~= CAR or not IsAnyVehicleNearPoint(p.x, p.y, p.z, 5.0)) then
            moveTo(h, how, s, p)
            return true
        end
        if s <= first + 1.0 then break end
    end
    return false
end

local function unseenFor(h, now) return now - (h.seenAt or 0) end

-- ---- in his car ----

local function carOf(h)
    local veh = h.veh
    if h.carOf ~= veh then
        h.carOf = veh
        local mn, mx = GetModelDimensions(GetEntityModel(veh))
        h.front, h.back = mx.y, mn.y
        h.wheels = GetVehicleNumberOfWheels(veh) or 4
        local ok, r = pcall(GetVehicleWheelTireColliderSize, veh, 0)
        h.wheelR = (ok and type(r) == 'number' and r > 0.1) and r or 0.33
        h.wheelAng = {}
    end
end

--- What is in front of him (behind, backing up): a capsule along his way, read the next time. h.obDist, or nil.
local function probeAhead(h, now)
    if h.obRay then
        local status, hit, at = GetShapeTestResult(h.obRay)
        if status == 1 then
            if now - h.obAt > 1000 then h.obRay = nil end
            return
        end
        h.obRay = nil
        if status == 2 and (hit == 1 or hit == true) then
            local dx, dy = at.x - h.obX, at.y - h.obY
            h.obDist, h.obSeenAt = sqrt(dx * dx + dy * dy), now
        else
            h.obDist = nil
        end
    end
    if now - (h.obAt or 0) < OB_MS then return end
    local veh = h.veh
    local sign = h.vc < -0.05 and -1 or 1
    local reach = clamp(abs(h.vc) * 1.8 + 6.0, 7.0, 40.0)
    -- From the end of the car it is going: the back when it reverses.
    local from = GetOffsetFromEntityInWorldCoords(veh, 0.0, h.gear > 0 and h.front + 0.6 or h.back - 0.6, 0.3)
    local to = T.at(h.path, h.s + sign * reach, h.tmpOb)
    h.obX, h.obY, h.obAt = from.x, from.y, now
    h.obRay = StartShapeTestCapsule(from.x, from.y, from.z, to.x, to.y, to.z + 0.4, 1.0, OB_FLAGS, veh, 7)
    if h.obSeenAt and now - h.obSeenAt > 600 then h.obDist = nil end
end

--- The fastest he may go for what is in his way: stopping at his own braking, 4 m short of it.
local function obstacleCap(h)
    if not h.obDist then return math.huge end
    return sqrt(2.0 * DECEL * max(0.0, h.obDist - 4.0))
end

--- Every frame in his car: speed toward h.vWant (along the trail; back is negative), steering for a point ahead.
local function drive(h, dt)
    local veh = h.veh
    local path = h.path
    local pos = GetEntityCoords(veh)
    local s, off = T.nearest(path, pos.x, pos.y, pos.z, h.s - 6.0, h.s + 6.0)
    if s then h.s, h.off = s, off end

    -- Speed: what the brain wants, at the car's own pace, and never far over what it really does (bumped, blocked).
    local want, vc = h.vWant, h.vc
    local rate = ((vc >= 0 and want < vc) or (vc <= 0 and want > vc)) and (h.hardBrake and DECEL_HARD or DECEL) or ACCEL
    vc = vc + clamp(want - vc, -rate * dt, rate * dt)
    local vel = GetEntityVelocity(veh)
    local f = GetEntityForwardVector(veh)
    local fx, fy = f.x, f.y
    local fn = sqrt(fx * fx + fy * fy)
    if fn > 1e-3 then fx, fy = fx / fn, fy / fn end
    local real = abs(vel.x * fx + vel.y * fy)
    if abs(vc) > real + 3.0 then vc = (vc < 0 and -1 or 1) * (real + 3.0) end
    h.vc = vc
    h.speed = real

    -- Parked: GTA holds it (handbrake), nothing is set.
    if abs(vc) < 0.05 and abs(want) < 0.05 then
        if not h.parked then
            h.parked = true
            SetVehicleHandbrake(veh, true)
        end
        SetVehicleBrakeLights(veh, true)
        return
    end
    if h.parked then
        h.parked = false
        SetVehicleHandbrake(veh, false)
    end
    if IsEntityInAir(veh) then return end

    -- The way he goes along the trail, and whether the car goes nose first (gear 1) or backs (-1).
    local sign = vc < 0 and -1 or 1
    local tx, ty, _, ok = T.dir(path, h.s, 1.5)
    if ok then
        local d = (tx * fx + ty * fy) * sign
        if d < -0.3 then h.gear = -1 elseif d > 0.3 then h.gear = 1 end
    end
    local gear = h.gear
    local speed = abs(vc)

    -- Steer for a point along the trail (pure pursuit): turn rate from the angle to it.
    local look = clamp(3.0 + 0.35 * speed, LOOK_MIN, LOOK_MAX)
    if h.off and h.off * 1.5 > look then look = min(h.off * 1.5, 25.0) end
    local p = T.at(path, h.s + sign * look, h.tmpLook)
    local mx, my = fx * gear, fy * gear
    local ax, ay = p.x - pos.x, p.y - pos.y
    local an = sqrt(ax * ax + ay * ay)
    local w = 0.0
    if an > 0.5 then
        local alpha = atan(mx * ay - my * ax, mx * ax + my * ay)
        w = 2.0 * speed * sin(alpha) / max(an, 1.0)
        local wMax = speed / R_MIN
        w = clamp(w, -wMax, wMax)
    end

    SetEntityVelocity(veh, mx * speed, my * speed, vel.z)
    local spin = GetEntityRotationVelocity(veh)
    SetEntityAngularVelocity(veh, spin.x, spin.y, w)

    -- What it shows: the wheels' turn and spin, the revs, the brake lights.
    local steer = 0.0
    if speed > 0.5 then steer = atan(w * WHEELBASE / (gear * speed)) end
    h.steer = (h.steer or 0.0) + (clamp(steer, -0.6, 0.6) - (h.steer or 0.0)) * min(1.0, dt * 8.0)
    SetVehicleSteeringAngle(veh, STEER_SIGN * math.deg(h.steer))
    local braking = abs(want) < abs(vc) - 0.3
    SetVehicleBrakeLights(veh, braking)
    local rpm
    if gear < 0 then rpm = 0.3 + 0.3 * min(speed / 4.0, 1.0)
    else rpm = 0.25 + 0.6 * ((speed % 11.0) / 11.0) + ((not braking and abs(want) > speed + 0.5) and 0.1 or 0.0) end
    SetVehicleCurrentRpm(veh, clamp(rpm, 0.2, 0.95))
    local turn = gear * speed * dt / h.wheelR
    for i = 0, h.wheels - 1 do
        local a2 = (h.wheelAng[i] or 0.0) + turn
        h.wheelAng[i] = a2
        SetVehicleWheelRotationSpeed(veh, i, (a2 + math.pi) % (2 * math.pi) - math.pi)
    end
end

--- The gap he keeps, by how he goes now: further after being spotted, closer when the player is slow in traffic.
local function gapFor(h)
    if h.mode == CAR then
        local g = h.opts.gap + h.caution
        if h.tHow == CAR then g = max(h.opts.gapMin, g * min(1.0, 0.6 + (h.tSpeed or 0.0) / 25.0)) end
        return g
    end
    return h.opts.footGap + h.caution * 0.4
end

--- The way straight on from just before a corner, as a little trail of its own, if a car can go there: an
--- overshoot's path, out past the side the player turned into. nil when it can't (a wall, a pavement, a car there).
local function overshootPath(h, entry, exit)
    local tr = h.trail
    local back = 8.0
    local dx, dy, _, ok = T.dir(tr, entry - back, 3.0)
    if not ok then return nil end
    local p0 = T.at(tr, entry - back, {})
    local over = (exit - entry) * 0.6 + randf(6.0, 10.0)
    local len = back + over
    local ex, ey = p0.x + dx * len, p0.y + dy * len
    if not IsPointOnRoad(ex, ey, p0.z, h.veh) then return nil end
    if IsAnyVehicleNearPoint(ex, ey, p0.z, 4.0) or IsAnyVehicleNearPoint(p0.x + dx * (back + over * 0.5),
        p0.y + dy * (back + over * 0.5), p0.z, 4.0) then return nil end
    local d = T.new()
    local n = math.ceil(len / 2.0)
    for i = 0, n do
        local f = len * i / n
        T.add(d, p0.x + dx * f, p0.y + dy * f, p0.z, CAR, 10.0)
    end
    return d, back
end

local function carTail(h, now)
    local tr = h.trail
    h.vFree = 0.0
    local head = tr.headS
    local headFirst = T.stretchEnd(tr, head, -1)
    local endS, why = T.stretchEnd(tr, h.s, 1, CAR)
    local onHeads = h.s >= headFirst - 0.5 and why == 'head'
    local gapWant = gapFor(h)
    local gap = head - h.s
    local want, stopAt = V_MAX, nil

    if onHeads then
        local tv = h.tSpeed or 0.0
        want = tv + 0.3 * (gap - gapWant)
        if gap < gapWant * 0.6 then want = min(want, tv * 0.8) end
        stopAt = tv < 1.0 and head - gapWant or head - max(12.0, gapWant * 0.35)
    else
        local p1, p2 = T.at(tr, endS, {}), T.at(tr, headFirst, {})
        local dx, dy = p1.x - p2.x, p1.y - p2.y
        if tr.headHow == CAR and why == 'change' and dx * dx + dy * dy < BRIDGE_M * BRIDGE_M then
            -- The player got out and back into their car, which hardly moved: he drives on, onto the new stretch.
            if h.s >= endS - 3.0 then
                h.s = headFirst + 0.5
                note(h, 'Drives on')
            end
        elseif tr.headHow == FOOT and why == 'change' and abs(endS - headFirst) < 1.0 then
            -- The player got out and walks: he parks short of their car and, once they are away from it, gets out.
            stopAt = endS - CAR_STOP_SHORT
            if h.parked and h.s >= stopAt - 4.0 and head - headFirst > 10.0 then
                setState(h, 'getout')
                return
            end
        else
            stopAt = endS - 2.0
            h.isLost = true
        end
    end

    local look = max(25.0, h.vc * h.vc / (2.0 * DECEL) + 15.0)
    local cap = min(T.speedCap(tr, h.s, 1, look, DECEL, A_SIDE, stopAt), V_MAX)
    want = clamp(want, 0.0, cap)
    h.vFree = want   -- (what he would do with nothing in his way: held back by it, he is stuck)
    want = min(want, obstacleCap(h))
    if want < 0.4 and h.vc < 0.6 then want = 0.0 end
    h.vWant, h.hardBrake = want, false

    -- A corner ahead the player went round: decided once. A slip-up when one is due and the player could see it,
    -- else perhaps a peek.
    if onHeads and h.vc > 3.0 then
        local e, x, _ = T.cornerAhead(tr, h.s, 45.0, 12.0, math.rad(55))
        if e and abs(e - (h.cornerAt or -1e9)) > 8.0 and head - x > 25.0 then
            h.cornerAt = e
            local p = T.at(tr, e, {})
            if slipDue(h, now) and (not h.opts.slipsSeenOnly or inSight(p.x, p.y, p.z, 4.0)) then
                local d, back = overshootPath(h, e, x)
                if d then
                    setState(h, 'overshoot', { path = d, entry = e, back = back, phase = 'toward' })
                    return
                end
            end
            if math.random() < h.opts.peekChance then
                setState(h, 'peek', { entry = e, phase = 'approach' })
                note(h, 'Peek at a corner')
            end
        end
    end

    -- Held behind a stopped player in their view: now and then he creeps up and brakes (a slip-up).
    if onHeads and h.parked and (h.tSpeed or 0.0) < 0.5 and h.seen and not h.watched and slipDue(h, now)
        and gap > gapWant * 0.8 then
        setState(h, 'creep', { untilAt = now + math.floor(randf(900, 1500)) })
    end
end

local function thinkCar(h, now)
    local tr, st, plan = h.trail, h.state, h.plan
    if st == 'tail' then
        carTail(h, now)
    elseif st == 'peek' then
        if plan.phase == 'approach' then
            local cap = min(T.speedCap(tr, h.s, 1, 30.0, DECEL, A_SIDE, plan.entry - 5.0), obstacleCap(h))
            h.vWant = clamp(h.tSpeed + 8.0, 0.0, cap)
            if h.vWant < 0.4 and h.vc < 0.6 then h.vWant = 0.0 end
            if h.parked or (h.vc < 0.3 and h.s >= plan.entry - 7.0) then
                plan.phase, plan.untilAt = 'creep', now + 5000
            end
        elseif plan.phase == 'creep' then
            h.vWant = min(1.4, obstacleCap(h))
            if h.s >= plan.entry + 1.5 or now >= plan.untilAt then
                plan.phase, plan.untilAt = 'look', now + math.floor(randf(1200, 2600))
                h.vWant = 0.0
            end
        else
            h.vWant = 0.0
            if h.watched then
                setState(h, 'backoff', { to = h.s - 8.0, phase = 'reverse', untilAt = now + 6000 })
                note(h, 'Seen peeking: backs off')
            elseif now >= plan.untilAt then
                setState(h, 'tail')
            end
        end
    elseif st == 'backoff' then
        if plan.phase == 'reverse' then
            local first = T.stretchEnd(tr, h.s, -1, CAR)
            local to = max(plan.to, first + 1.0)
            local cap = min(T.speedCap(tr, h.s, -1, 10.0, DECEL, A_SIDE, to), obstacleCap(h))
            h.vWant = -min(REVERSE_V, cap)
            if h.vWant > -0.4 then h.vWant = 0.0 end
            if (h.vWant == 0.0 and h.vc > -0.3) or now >= plan.untilAt then
                plan.phase = 'wait'
                h.vWant = 0.0
            end
        else
            h.vWant = 0.0
            if unseenFor(h, now) > 3000 and h.meter < 0.4 then setState(h, 'tail') end
        end
    elseif st == 'overshoot' then
        local d = plan.path
        local len = select(2, T.span(d))
        if plan.phase == 'toward' then
            -- Along the trail to where the way straight on leaves it, slowing for the corner as if to take it.
            local cap = min(T.speedCap(tr, h.s, 1, 30.0, DECEL, A_SIDE), obstacleCap(h))
            h.vWant = clamp(max(h.vc, 6.0), 0.0, cap)
            if h.s >= plan.entry - plan.back - 1.0 then
                local pos = GetEntityCoords(h.veh)
                h.path = d
                h.s = T.nearest(d, pos.x, pos.y, pos.z, 0.0, 6.0) or 0.0
                plan.phase = 'in'
                note(h, 'Misses the turn')
            elseif h.s < plan.entry - 60.0 or now - h.stateAt > 20000 then
                setState(h, 'tail')
            end
        elseif plan.phase == 'in' then
            h.hardBrake = true
            local cap = min(T.speedCap(d, h.s, 1, 30.0, DECEL_HARD, A_SIDE, len - 0.5), obstacleCap(h))
            h.vWant = clamp(max(h.vc, 6.0), 0.0, cap)
            if h.vWant < 0.4 and h.vc < 0.6 then
                h.vWant = 0.0
                if h.vc < 0.2 then plan.phase, plan.untilAt = 'stop', now + 700 end
            end
        elseif plan.phase == 'stop' then
            h.vWant = 0.0
            if now >= plan.untilAt then
                plan.phase, plan.untilAt = 'back', now + 8000
                slipped(h, now, 'overshot a corner')
            end
        elseif plan.phase == 'back' then
            h.hardBrake = false
            local cap = min(T.speedCap(d, h.s, -1, 10.0, DECEL, A_SIDE, plan.back - 1.0), obstacleCap(h))
            h.vWant = -min(REVERSE_V * 1.2, cap)
            if h.vWant > -0.4 or now >= plan.untilAt then
                h.vWant = 0.0
                if h.vc > -0.2 then plan.phase, plan.untilAt = 'pause', now + 400 end
            end
        else
            h.vWant = 0.0
            if now >= plan.untilAt then
                local pos = GetEntityCoords(h.veh)
                h.path = tr
                h.s = T.nearest(tr, pos.x, pos.y, pos.z, plan.entry - 14.0, plan.entry + 3.0) or plan.entry
                setState(h, 'tail')
            end
        end
    elseif st == 'creep' then
        h.vWant = min(2.5, obstacleCap(h), T.speedCap(tr, h.s, 1, 15.0, DECEL_HARD, A_SIDE, tr.headS - 12.0))
        if now >= plan.untilAt then
            h.vWant, h.hardBrake = 0.0, true
            if h.vc < 0.2 then
                slipped(h, now, 'crept up and braked')
                setState(h, 'tail')
            end
        end
    elseif st == 'getout' then
        h.vWant = 0.0
        if not plan.asked then
            plan.asked = true
            h.carS = h.s
            SetVehicleEngineOn(h.veh, false, true, true)
            TaskLeaveVehicle(h.ped, h.veh, 0)
        elseif not IsPedInAnyVehicle(h.ped, false) then
            -- On foot from where the player got out: he walks there first (thinkFoot keeps s until he is on it).
            local endS = T.stretchEnd(tr, h.s, 1, CAR)
            h.mode, h.s, h.go, h.idle = FOOT, endS + 0.5, nil, nil
            setState(h, 'tail')
            note(h, 'Out of his car')
        elseif now - h.stateAt > 8000 then
            setState(h, 'tail')
        end
    end
end

-- ---- on foot ----

--- Walk him toward a point. A new task only when the point or the pace changed enough, or the last is old.
local function goTo(h, x, y, z, ratio, now)
    local g = h.go
    if g and g.ratio == ratio and now - g.at < 1500 then
        local dx, dy = g.x - x, g.y - y
        if dx * dx + dy * dy < 1.2 * 1.2 then return end
    end
    if h.idle then ClearPedTasks(h.ped); h.idle = nil end
    TaskGoStraightToCoord(h.ped, x, y, z, ratio + 0.0, 20000, 40000.0, 0.25)
    g = g or {}
    g.x, g.y, g.z, g.ratio, g.at = x, y, z, ratio, now
    h.go = g
end

local function standStill(h)
    if h.go then
        ClearPedTasks(h.ped)
        h.go = nil
    end
end

--- Stand looking busy: a phone, a cigarette or impatience, after a moment still.
local function loiter(h, now)
    standStill(h)
    if not h.idle and now - h.stateAt > 1500 then
        h.idle = IDLES[math.random(#IDLES)]
        TaskStartScenarioInPlace(h.ped, h.idle, 0, true)
    end
end

local function faceAway(h)
    local me = GetEntityCoords(h.ped)
    local t = GetEntityCoords(h.tPed)
    local dx, dy = me.x - t.x, me.y - t.y
    -- Away and to one side: not straight away, which is a tell too.
    local a = atan(dy, dx) + (math.random() < 0.5 and 0.9 or -0.9)
    TaskTurnPedToFaceCoord(h.ped, me.x + cos(a) * 5.0, me.y + sin(a) * 5.0, me.z, 1500)
end

--- How far behind the player he is: along the trail, plus the way still to go to reach it on foot.
local function gapNow(h)
    local g = h.trail.headS - trailS(h)
    if h.mode == FOOT and (h.off or 0.0) >= 5.0 then g = g + h.off end
    return g
end

local function footTail(h, now)
    local tr = h.trail
    local head = tr.headS
    local headFirst = T.stretchEnd(tr, head, -1)
    local endS, why = T.stretchEnd(tr, h.s, 1, FOOT)
    local onHeads = h.s >= headFirst - 0.5 and why == 'head'
    local gapWant = gapFor(h)
    local gap = gapNow(h)

    if not onHeads then
        -- The player drove off: back to his car if it is near, else (out of sight) he is moved.
        if tr.headHow == CAR and h.veh and DoesEntityExist(h.veh) then
            local c, me = GetEntityCoords(h.veh), GetEntityCoords(h.ped)
            local dx, dy = c.x - me.x, c.y - me.y
            if not h.carHidden and dx * dx + dy * dy < 45.0 * 45.0 then
                setState(h, 'tocar')
                return
            end
        end
        h.isLost = true
    end

    local stopAt = (not onHeads) and endS - 1.0 or nil
    local ratio
    if gap > gapWant + 35.0 then ratio = SPRINT
    elseif gap > gapWant + 12.0 then ratio = RUN
    elseif gap > gapWant + 4.0 then ratio = BRISK
    elseif gap > gapWant - 4.0 and (h.go or gap > gapWant) then ratio = WALK end
    if stopAt and h.s >= stopAt - 0.5 then ratio = nil end
    if (h.tSpeed or 0.0) < 0.3 and gap < gapWant + 2.0 then ratio = nil end

    if not ratio then
        loiter(h, now)
    else
        local to = h.s + LEAD_M
        if stopAt then to = min(to, stopAt) end
        local p = T.at(tr, to, h.tmpLook)
        goTo(h, p.x, p.y, p.z, ratio, now)
        h.stateAt = now   -- (loiter counts its moment still from here)
    end

    -- Corners ahead the player went round: decided once.
    if onHeads and ratio then
        local e, x = T.cornerAhead(tr, h.s, 8.0, 4.0, math.rad(60))
        if e and abs(e - (h.cornerAt or -1e9)) > 4.0 and head - x > 8.0 then
            h.cornerAt = e
            local p = T.at(tr, e, {})
            if slipDue(h, now) and (not h.opts.slipsSeenOnly or inSight(p.x, p.y, p.z, 2.0)) then
                local dx, dy, _, ok = T.dir(tr, e - 2.0, 1.5)
                if ok then
                    local out = 4.5 + (x - e) * 0.5   -- (out past the side the player turned into)
                    setState(h, 'overshoot', { entry = e, phase = 'out',
                        x = p.x + dx * out, y = p.y + dy * out, z = p.z })
                    return
                end
            end
            if math.random() < h.opts.peekChance then
                setState(h, 'peek', { entry = e, phase = 'up' })
                note(h, 'Peek round a corner')
            end
        end
    end

    -- Standing near a stopped player who can see him: now and then he stares a moment too long (a slip-up).
    if not ratio and h.seen and not h.watched and h.dist and h.dist < 45.0 and slipDue(h, now) then
        setState(h, 'stare', { untilAt = now + math.floor(randf(1800, 2800)) })
        standStill(h)
        if h.idle then ClearPedTasks(h.ped); h.idle = nil end
        TaskTurnPedToFaceEntity(h.ped, h.tPed, 3000)
    end
end

local function arrived(h, x, y, r)
    local me = GetEntityCoords(h.ped)
    local dx, dy = me.x - x, me.y - y
    return dx * dx + dy * dy < r * r
end

local function thinkFoot(h, now)
    local tr, st, plan = h.trail, h.state, h.plan
    local me = GetEntityCoords(h.ped)
    -- Where he is along the trail: on its walked part only, and only once he is on it (walking to it from his
    -- car, it stays where he heads, and h.off is how far he still has to go).
    local first = T.stretchEnd(tr, h.s, -1, FOOT)
    local s, off = T.nearest(tr, me.x, me.y, me.z, max(h.s - 3.0, first), h.s + 8.0)
    h.off = off
    if s and off < 5.0 and (st == 'tail' or st == 'peek') then h.s = s end
    h.speed = GetEntitySpeed(h.ped)
    if st == 'tail' then
        footTail(h, now)
    elseif st == 'peek' then
        local p = T.at(tr, plan.entry + 0.8, h.tmpLook)
        if plan.phase == 'up' then
            goTo(h, p.x, p.y, p.z, WALK, now)
            if arrived(h, p.x, p.y, 0.8) or now - h.stateAt > 8000 then
                standStill(h)
                TaskTurnPedToFaceEntity(h.ped, h.tPed, 2500)
                plan.phase, plan.untilAt = 'look', now + math.floor(randf(1200, 2200))
            end
        elseif h.watched then
            setState(h, 'hide', { to = plan.entry - 2.5 })
            note(h, 'Seen peeking: ducks back')
        elseif now >= plan.untilAt then
            setState(h, 'tail')
        end
    elseif st == 'overshoot' then
        if plan.phase == 'out' then
            goTo(h, plan.x, plan.y, plan.z, BRISK, now)
            if arrived(h, plan.x, plan.y, 0.8) or now - h.stateAt > 6000 then
                standStill(h)
                TaskTurnPedToFaceEntity(h.ped, h.tPed, 1200)
                plan.phase, plan.untilAt = 'look', now + 900
            end
        elseif plan.phase == 'look' then
            if now >= plan.untilAt then
                plan.phase = 'back'
                slipped(h, now, 'stepped out round a corner')
            end
        else
            local p = T.at(tr, plan.entry - 1.0, h.tmpLook)
            goTo(h, p.x, p.y, p.z, RUN, now)
            if arrived(h, p.x, p.y, 0.9) or now - h.stateAt > 9000 then
                standStill(h)
                h.s = plan.entry - 1.0
                setState(h, 'tail')
            end
        end
    elseif st == 'hide' then
        local p = T.at(tr, plan.to, h.tmpLook)
        if not plan.there then
            goTo(h, p.x, p.y, p.z, BRISK, now)
            if arrived(h, p.x, p.y, 0.9) or now - h.stateAt > 7000 then
                plan.there = true
                standStill(h)
                h.s = plan.to
            end
        elseif unseenFor(h, now) > 3000 and h.meter < 0.3 then
            setState(h, 'tail')
        end
    elseif st == 'innocent' then
        if not plan.started then
            plan.started = true
            standStill(h)
            if h.idle then ClearPedTasks(h.ped); h.idle = nil end
            faceAway(h)
            plan.idleAt = now + 1600
        elseif not h.idle and now >= plan.idleAt then
            h.idle = IDLES[1]
            TaskStartScenarioInPlace(h.ped, h.idle, 0, true)
        end
        if now - h.stateAt > 4000 and (h.meter < 0.3 or tr.headS - h.s > gapFor(h) + 15.0) then
            setState(h, 'tail')
        end
    elseif st == 'stare' then
        if now >= plan.untilAt then
            slipped(h, now, 'stared too long')
            faceAway(h)
            setState(h, 'tail')
        end
    elseif st == 'tocar' then
        if not plan.asked then
            plan.asked = true
            standStill(h)
            if h.idle then ClearPedTasks(h.ped); h.idle = nil end
            TaskEnterVehicle(h.ped, h.veh, 15000, -1, 2.0, 1, 0)
        elseif IsPedInVehicle(h.ped, h.veh, false) then
            local c = GetEntityCoords(h.veh)
            local from = (h.carS or h.s) - 40.0
            h.mode, h.path, h.vc, h.gear, h.parked = CAR, tr, 0.0, 1, false
            h.s = T.nearest(tr, c.x, c.y, c.z, from, from + 80.0) or h.s
            SetVehicleEngineOn(h.veh, true, true, false)
            setState(h, 'tail')
            note(h, 'Back in his car')
        elseif now - h.stateAt > 16000 then
            setState(h, 'tail')
        end
    end
end

-- ---- spotted ----

--- Watched long enough: he notices, keeps further back for a while, and gets out of sight or acts innocent.
local function spotted(h, now)
    h.spotted = h.spotted + 1
    h.meter = 0.5
    h.caution = min(h.caution + 15.0, 60.0)
    h.cautionAt = now
    if h.opts.onSpotted then pcall(h.opts.onSpotted, h.spotted) end
    if h.mode == CAR then
        if (h.tSpeed or 0.0) < 2.0 and h.state ~= 'overshoot' and h.state ~= 'getout' then
            setState(h, 'backoff', { to = h.s - 8.0, phase = 'reverse', untilAt = now + 6000 })
            note(h, 'Spotted: backs off')
        else
            note(h, 'Spotted: drops back')
        end
        return
    end
    if h.state == 'overshoot' or h.state == 'tocar' then return end
    -- A corner just behind him: back round it. Else he looks away and gets his phone out.
    local tr = h.trail
    local first = T.stretchEnd(tr, h.s, -1, FOOT)
    local behind = max(first + 0.5, h.s - 10.0)
    local found = nil
    local a = h.s - 1.0
    while a > behind do
        local e = T.cornerAhead(tr, a - 4.0, 4.0, 4.0, math.rad(60))
        if e and e < h.s then found = e break end
        a = a - 2.0
    end
    if found then
        setState(h, 'hide', { to = max(first + 0.5, found - 2.5) })
        note(h, 'Spotted: ducks back round the corner')
    else
        setState(h, 'innocent')
        note(h, 'Spotted: acts innocent')
    end
end

-- ---- the brain ----

local function think(h, now)
    local tr = h.trail
    T.trim(tr, min(trailS(h), tr.headS) - TRAIL_BEHIND_M)
    if h.caution > 0 and now - (h.cautionAt or 0) > 20000 then
        h.caution = max(0.0, h.caution - 2.0)
    end

    if h.hidden then
        place(h, now)
        return
    end

    -- Noticed once per look: the player must look away (the meter low again) before it counts again.
    if h.spotHeld and h.meter < 0.3 then h.spotHeld = false end
    if not h.spotHeld and h.meter >= SPOT_AT[kindOf(h)] then
        h.spotHeld = true
        spotted(h, now)
    end

    h.isLost = false
    if h.mode == CAR then thinkCar(h, now) else thinkFoot(h, now) end

    -- Too far behind, stuck, lost, or the player went off a way he can't follow: moved, once out of sight.
    if h.state ~= 'tail' then
        h.stuckSince, h.lostSince = nil, nil
        return
    end
    local gap = gapNow(h)
    local far = h.mode == CAR and gapFor(h) * 2.0 + 50.0 or gapFor(h) + 50.0
    local moving = (h.mode == CAR and (h.vFree or 0.0) > 1.5) or (h.mode == FOOT and h.go ~= nil)
    local slow = (h.speed or 0.0) < 0.4
    if moving and slow then h.stuckSince = h.stuckSince or now else h.stuckSince = nil end
    local stuck = h.stuckSince ~= nil and now - h.stuckSince > 5000
    if h.mode == CAR and (IsEntityUpsidedown(h.veh) or IsEntityInWater(h.veh)) then stuck = true end
    -- (On foot he may be off it walking to it from his car: stuck covers him.)
    local offLine = h.mode == CAR and (h.off or 0.0) > 10.0
    if h.isLost then h.lostSince = h.lostSince or now else h.lostSince = nil end
    local lost = h.lostSince ~= nil and now - h.lostSince > 1500
    if (gap > far or stuck or offLine or lost) and unseenFor(h, now) > UNSEEN_MS then
        place(h, now)
    end
end

local function frame(h, now, dt)
    if not DoesEntityExist(h.ped) or IsPedDeadOrDying(h.ped, true) then
        h.on = false
        note(h, 'Gone')
        return
    end
    readTarget(h)
    if now - h.sightAt >= SIGHT_MS then
        sight(h, now, (now - h.sightAt) / 1000)
        h.sightAt = now
    end
    if now - h.thinkAt >= THINK_MS then
        h.thinkAt = now
        think(h, now)
    end
    if h.mode == CAR and not h.hidden and h.on and DoesEntityExist(h.veh) then
        carOf(h)
        probeAhead(h, now)
        drive(h, dt)
    end
end

local function loop(h)
    local last = GetGameTimer()
    while h.on do
        local now = GetGameTimer()
        local dt = min(0.1, (now - last) / 1000)
        last = now
        local cost = WhipCost.start()
        local ok, err = pcall(frame, h, now, dt)
        WhipCost.stop('stalker: following (every frame in his car, 20 a second on foot)', cost)
        if not ok then
            print(('^1[whip_core:stalker] stopped: %s^7'):format(tostring(err)))
            h.on = false
        end
        Wait((h.mode == CAR and not h.hidden) and 0 or 50)
    end
    if h.veh and DoesEntityExist(h.veh) then SetVehicleHandbrake(h.veh, true) end
end

-- ---- the API ----

--- Start a stalker on this game's player. `ped` is him, `veh` his car (a ped and car this game controls: he drives
--- it when the player drives). `opts`:
---   gap (70) / gapMin (30)   metres along the trail he keeps behind in a car (closer, down to gapMin, in traffic)
---   footGap (28)             ...and on foot
---   peekChance (0.45)        how often he peeks round a corner the player went round
---   slipEvery (75)           seconds between slip-ups, about
---   slips (true)             any slip-ups at all
---   slipsSeenOnly (true)     a slip-up only where the player could see it
---   hidden                   he is not in the world yet (hidden, frozen): shown when first placed behind them
---   onSpotted(count)         called each time he notices he is watched
---   onSlip(kind)             called at each slip-up
--- Answers the stalker (Stalker.stop, Stalker.info).
function Stalker.start(ped, veh, opts)
    opts = type(opts) == 'table' and opts or {}
    for k, v in pairs(DEFAULTS) do if opts[k] == nil then opts[k] = v end end
    local now = GetGameTimer()
    local h = {
        on = true, ped = ped, veh = veh, opts = opts, trail = T.new(),
        mode = (veh and GetVehiclePedIsIn(ped, false) == veh) and CAR or FOOT, hidden = opts.hidden == true,
        carHidden = opts.hidden == true and veh ~= nil,
        state = 'tail', plan = {}, stateAt = now, s = 0.0, vc = 0.0, vWant = 0.0, gear = 1, parked = false,
        meter = 0.0, seen = false, watched = false, seenAt = 0, spotted = 0, slips = 0, places = 0, caution = 0.0,
        sightAt = 0, thinkAt = 0, tmpOb = {}, tmpLook = {},
    }
    h.path = h.trail
    slipLater(h, now)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedFleeAttributes(ped, 0, false)
    SetPedKeepTask(ped, true)
    SetPedCanBeDraggedOut(ped, false)
    CreateThread(function() loop(h) end)
    return h
end

--- Stop him following (his ped and car stay as they are: the caller's).
function Stalker.stop(h)
    if h then h.on = false end
end

--- Change his options while he follows (Stalker.start's opts); a new slipEvery counts from now.
function Stalker.tune(h, patch)
    if not h or type(patch) ~= 'table' then return end
    for k, v in pairs(patch) do h.opts[k] = v end
    if patch.slipEvery then slipLater(h, GetGameTimer()) end
end

--- What he is doing, for a debug card: { on, state, mode, gap, gapWant, speed, meter, spotAt, seen, watched,
--- spotted, slips, places, nextSlipIn (s), note }.
function Stalker.info(h)
    local now = GetGameTimer()
    return {
        on = h.on, state = h.hidden and 'waiting' or h.state, mode = h.mode, hidden = h.hidden,
        gap = gapNow(h), gapWant = gapFor(h), speed = h.speed or 0.0,
        meter = h.meter, spotAt = SPOT_AT[kindOf(h)], seen = h.seen, watched = h.watched,
        spotted = h.spotted, slips = h.slips, places = h.places,
        nextSlipIn = max(0, (h.nextSlipAt - now) / 1000), note = h.note,
    }
end

--- His trail (StalkTrail) and where he is on it, for drawing.
function Stalker.trailOf(h) return h.trail, h.s, h.path end
