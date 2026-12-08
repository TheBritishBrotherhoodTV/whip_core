-- ============================================
-- STALK TRAIL — where this game's player has been, for a stalker to follow (client/stalker.lua)
-- ============================================
--
-- A trail is the line the player went along: a point every STEP metres (closer on foot, and wherever they turned
-- sharply), each with how far along the trail it is (s, metres from where it began), how the player went there
-- (HOW: in a land vehicle, on foot, or neither: a boat, an aircraft, a ladder), and how fast. A stalker follows it by
-- distance, not by time: the player's stops are not in it, the stalker makes his own.
--
-- A STRETCH is a run of segments of one HOW with no break: a stalker follows only his own HOW's stretch, and stops
-- short of where it ends. A BREAK is a teleport (a jump of more than JUMP_M between two reads): nobody can go along
-- it, so a stalker crosses one only by being moved.
--
-- Plain Lua, no natives (the test harness loads it as it is).

StalkTrail = {}

StalkTrail.CAR, StalkTrail.FOOT, StalkTrail.OTHER = 'car', 'foot', 'other'

local STEP = { car = 2.0, foot = 0.75, other = 4.0 }   -- metres between two kept points
local TURN_KEEP = math.rad(25)    -- the way the player goes turned this much since the last point: kept sooner
local TURN_MIN_M = 0.3            -- ...but never closer than this
local JUMP_M = 40.0               -- further than this between two reads: a teleport, a break
local BREAK_S = 0.5               -- the length a break counts as along the trail
local MAX_POINTS = 4000

local sqrt, atan, abs, pi = math.sqrt, math.atan, math.abs, math.pi

--- A new, empty trail.
function StalkTrail.new()
    return { x = {}, y = {}, z = {}, s = {}, how = {}, spd = {}, brk = {}, lo = 1, hi = 0,
             headS = 0.0, headHow = nil }
end

--- How many points it holds.
function StalkTrail.count(tr) return tr.hi - tr.lo + 1 end

--- The angle (radians, -pi to pi) from a to b, the short way round.
local function angDiff(a, b)
    local d = (b - a) % (2 * pi)
    if d > pi then d = d - 2 * pi end
    return d
end
StalkTrail.angDiff = angDiff

--- A read of where the player is now. Kept as a point when it is STEP from the last (by how they went), when how
--- they go changed, at a sharp turn, or at a teleport. Always moves the head (headS: how far along the player is
--- now, between points). Answers whether a point was kept.
function StalkTrail.add(tr, x, y, z, how, spd)
    local hi = tr.hi
    tr.headHow = how
    if hi < tr.lo then
        hi = 1
        tr.lo, tr.hi = 1, 1
        tr.x[1], tr.y[1], tr.z[1], tr.s[1], tr.how[1], tr.spd[1], tr.brk[1] = x, y, z, 0.0, how, spd or 0.0, false
        tr.headS = 0.0
        return true
    end
    local px, py, pz = tr.x[hi], tr.y[hi], tr.z[hi]
    local dx, dy, dz = x - px, y - py, z - pz
    local d = sqrt(dx * dx + dy * dy + dz * dz)
    local brk = d > JUMP_M
    local keep = brk or how ~= tr.how[hi] or d >= (STEP[how] or 2.0)
    if not keep and d >= TURN_MIN_M and hi > tr.lo then
        local ox, oy = px - tr.x[hi - 1], py - tr.y[hi - 1]
        if ox * ox + oy * oy > 0.01 and dx * dx + dy * dy > 0.01 then
            keep = abs(angDiff(atan(oy, ox), atan(dy, dx))) >= TURN_KEEP
        end
    end
    if not keep then
        tr.headS = tr.s[hi] + d
        return false
    end
    hi = hi + 1
    tr.hi = hi
    tr.x[hi], tr.y[hi], tr.z[hi], tr.how[hi], tr.spd[hi], tr.brk[hi] = x, y, z, how, spd or 0.0, brk
    tr.s[hi] = tr.s[hi - 1] + (brk and BREAK_S or math.max(d, 0.01))
    tr.headS = tr.s[hi]
    if hi - tr.lo + 1 > MAX_POINTS then StalkTrail.trim(tr, tr.s[hi - MAX_POINTS + 2]) end
    return true
end

--- Forget the points before `sMin` (the first one at or before it stays, so `sMin` can still be read).
function StalkTrail.trim(tr, sMin)
    local lo, S = tr.lo, tr.s
    while lo < tr.hi - 1 and S[lo + 1] <= sMin do
        tr.x[lo], tr.y[lo], tr.z[lo], S[lo], tr.how[lo], tr.spd[lo], tr.brk[lo] = nil, nil, nil, nil, nil, nil, nil
        lo = lo + 1
    end
    tr.lo = lo
end

--- How far along the trail its first and last points are.
function StalkTrail.span(tr)
    if tr.hi < tr.lo then return 0.0, 0.0 end
    return tr.s[tr.lo], tr.s[tr.hi]
end

--- The segment `s` lies on: i, with s[i] <= s < s[i + 1] (clamped to the trail).
local function segOf(tr, s)
    local lo, hi, S = tr.lo, tr.hi - 1, tr.s
    if hi <= lo or s <= S[lo] then return lo end
    if s >= S[hi] then return hi end
    while lo < hi do
        local mid = (lo + hi + 1) // 2
        if S[mid] <= s then lo = mid else hi = mid - 1 end
    end
    return lo
end
StalkTrail.segOf = segOf

--- The point `s` metres along (clamped to the trail) into `out`: x, y, z, spd, how (the segment's: the point it
--- leads to), brk (the segment is a teleport), i (the segment). Answers out (all 0 on an empty trail).
---@return table
function StalkTrail.at(tr, s, out)
    out = out or {}
    if tr.hi < tr.lo then
        out.x, out.y, out.z, out.spd, out.how, out.brk, out.i = 0.0, 0.0, 0.0, 0.0, nil, false, tr.lo
        return out
    end
    local i = segOf(tr, s)
    local j = math.min(i + 1, tr.hi)
    local S = tr.s
    local a = 0.0
    if j > i and S[j] > S[i] then a = math.max(0.0, math.min(1.0, (s - S[i]) / (S[j] - S[i]))) end
    out.x = tr.x[i] + (tr.x[j] - tr.x[i]) * a
    out.y = tr.y[i] + (tr.y[j] - tr.y[i]) * a
    out.z = tr.z[i] + (tr.z[j] - tr.z[i]) * a
    out.spd = tr.spd[i] + (tr.spd[j] - tr.spd[i]) * a
    out.how = tr.how[j]
    out.brk = tr.brk[j] == true
    out.i = i
    return out
end

local tmpA, tmpB = {}, {}

--- The way the trail goes at `s` (horizontal, unit): dx, dy, its angle (radians, maths': 0 east, left positive),
--- and whether there is one (false where the trail does not move: past an end, or a player standing still).
--- Read over `half` metres each side (1.5 by default).
function StalkTrail.dir(tr, s, half)
    half = half or 1.5
    if tr.hi < tr.lo then return 0.0, 0.0, 0.0, false end
    local a = StalkTrail.at(tr, s - half, tmpA)
    local ax, ay = a.x, a.y
    local b = StalkTrail.at(tr, s + half, tmpB)
    local dx, dy = b.x - ax, b.y - ay
    local n = sqrt(dx * dx + dy * dy)
    if n < half * 0.5 then return 0.0, 0.0, 0.0, false end
    return dx / n, dy / n, atan(dy, dx), true
end

--- How sharply the trail turns at `s`: radians per metre (always 0 or more; 0 where it can't be read).
function StalkTrail.bend(tr, s)
    local _, _, a1, ok1 = StalkTrail.dir(tr, s - 2.0, 1.0)
    local _, _, a2, ok2 = StalkTrail.dir(tr, s + 2.0, 1.0)
    if not (ok1 and ok2) then return 0.0 end
    return abs(angDiff(a1, a2)) / 4.0
end

--- Where the stretch `s` is on ends, going forward (dirSign 1) or back (-1): the s of its last point that way, and
--- why it ends there: 'head' (the player is there), 'start' (the trail's first point), 'change' (how they went
--- changed) or 'break' (a teleport). `how` is the stretch's (default: the segment s is on).
function StalkTrail.stretchEnd(tr, s, dirSign, how)
    if tr.hi < tr.lo then return s, 'head' end
    local i = segOf(tr, s)
    local H, B, S = tr.how, tr.brk, tr.s
    if dirSign and dirSign < 0 then
        how = how or H[math.min(i + 1, tr.hi)]
        while i >= tr.lo do
            if i == tr.lo then return S[i], 'start' end
            if H[i] ~= how then return S[i], 'change' end
            if B[i] then return S[i], 'break' end
            i = i - 1
        end
        return S[tr.lo], 'start'
    end
    how = how or H[math.min(i + 1, tr.hi)]
    local j = i + 1
    while j <= tr.hi do
        if H[j] ~= how then return S[j - 1], 'change' end
        if B[j] then return S[j - 1], 'break' end
        j = j + 1
    end
    return tr.headS, 'head'
end

--- The next corner ahead of `s0` within `within` metres: the first place the trail turns `minTurn` radians or more
--- over `win` metres. Answers entry (where the turn starts), exit (where it is done), turn (radians, left positive),
--- or nil with none. Only along the stretch `s0` is on.
function StalkTrail.cornerAhead(tr, s0, within, win, minTurn)
    local last = StalkTrail.stretchEnd(tr, s0, 1) - 1.0
    local stop = math.min(s0 + within, last)
    local step = 1.0
    local a = s0
    while a <= stop and a + win <= last do
        local _, _, h1, ok1 = StalkTrail.dir(tr, a, 1.0)
        local _, _, h2, ok2 = StalkTrail.dir(tr, a + win, 1.0)
        local turn = (ok1 and ok2) and angDiff(h1, h2) or 0.0
        if abs(turn) >= minTurn then
            -- Entry: where the way first leaves h1; exit: where it first reaches h2.
            local entry, exit = a, a + win
            local b = a
            while b < a + win do
                local _, _, h = StalkTrail.dir(tr, b + step, 1.0)
                if abs(angDiff(h1, h)) > math.rad(10) then break end
                b = b + step
            end
            entry = b
            local c = entry
            while c < a + win + win do
                local _, _, h = StalkTrail.dir(tr, c, 1.0)
                if abs(angDiff(h, h2)) < math.rad(12) then break end
                c = c + step
            end
            exit = math.max(c, entry + 1.0)
            return entry, exit, turn
        end
        a = a + step
    end
    return nil
end

--- The point of the trail nearest to (x, y, z) between sFrom and sTo: its s, and how far it is (3D).
function StalkTrail.nearest(tr, x, y, z, sFrom, sTo)
    if tr.hi < tr.lo then return nil, math.huge end
    local i0, i1 = segOf(tr, sFrom), math.min(segOf(tr, sTo) + 1, tr.hi)
    if i0 == i1 then
        local dx, dy, dz = x - tr.x[i0], y - tr.y[i0], z - tr.z[i0]
        return tr.s[i0], sqrt(dx * dx + dy * dy + dz * dz)
    end
    local X, Y, Z, S = tr.x, tr.y, tr.z, tr.s
    local bestS, best = S[i0], math.huge
    for i = i0, i1 - 1 do
        local ax, ay, az = X[i], Y[i], Z[i]
        local ux, uy, uz = X[i + 1] - ax, Y[i + 1] - ay, Z[i + 1] - az
        local len2 = ux * ux + uy * uy + uz * uz
        local t = 0.0
        if len2 > 1e-6 then
            t = ((x - ax) * ux + (y - ay) * uy + (z - az) * uz) / len2
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
        end
        local px, py, pz = ax + ux * t, ay + uy * t, az + uz * t
        local dx, dy, dz = x - px, y - py, z - pz
        local d2 = dx * dx + dy * dy + dz * dz
        if d2 < best then best, bestS = d2, S[i] + (S[i + 1] - S[i]) * t end
    end
    return bestS, sqrt(best)
end

--- The fastest a stalker going along the trail from `s` (forward: dirSign 1, back: -1) may go now, and still take
--- everything ahead within `look` metres: each bend at most as fast as it allows sideways (`aSide` m/s/s), no
--- faster than the player took it with room to spare, braking at `decel` m/s/s to reach it. `stopAt` (optional):
--- an s he must have stopped by.
function StalkTrail.speedCap(tr, s, dirSign, look, decel, aSide, stopAt)
    local best = math.huge
    local sign = (dirSign and dirSign < 0) and -1 or 1
    local d = 0.0
    while d <= look do
        local at = s + sign * d
        local k = StalkTrail.bend(tr, at)
        local v = k > 1e-4 and sqrt(aSide / k) or math.huge
        if sign > 0 then
            local p = StalkTrail.at(tr, at, tmpA)
            v = math.min(v, math.max(p.spd * 1.4 + 4.0, 10.0))
        end
        local allowed = sqrt(v * v + 2.0 * decel * d)
        if allowed < best then best = allowed end
        d = d + 3.0
    end
    if stopAt then
        local room = (stopAt - s) * sign
        local v = room > 0 and sqrt(2.0 * decel * room) or 0.0
        if v < best then best = v end
    end
    return best
end
