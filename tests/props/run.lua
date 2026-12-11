-- whip_core prop finder tests (plain Lua 5.4, no game): lua54 tests/props/run.lua
--   Walks a player past props (a row of dyno stands, a tight row of ATMs, a gas station with a car ride, a prop deleted
--   and made again, a kind defined late, refreshed and taken away, props the object list does not hold) through
--   client/prop_finder.lua in a stand-in game (tests/props/harness.lua), and checks:
--     * every prop of a prompt kind in sight has its prompt, on its live entity, its id the same prop's every time (of
--       props the object list does not hold, the nearest of each model);
--     * everything tests/props/expected.lua holds is still done: each prompt there, on its entity while that lives,
--       and each onFound / onLost, the same ones, none more than a beat later;
--     * how many natives it calls, printed beside the counts recorded in expected.lua.
-- lua54 tests/props/run.lua --record <finder file>   writes tests/props/expected.lua from that finder: only after a
--                                                     change to what the walks must do that is meant

local here = (arg[0]:gsub('[\\/][^\\/]*$', ''))
local root = here .. '/../..'

local record = nil
for i = 1, #arg do
    if arg[i] == '--record' then record = arg[i + 1] end
end
local FINDER = record or (root .. '/client/prop_finder.lua')

local SAMPLE_MS = 100
local TICK_MS = 500       -- the finder's beat: an onFound / onLost may come up to one beat after a watch is added

local failures, passes = 0, 0
local function check(ok, what)
    if ok then passes = passes + 1 else
        failures = failures + 1
        if failures <= 40 then print('    FAIL ' .. what) end
    end
end

--- The prop id a kind gives a prop where it stands (the finder's own rule: its place to 10 cm).
local function idAt(kind, e)
    return ('%s_%d_%d_%d'):format(kind, math.floor(e.x * 10 + 0.5), math.floor(e.y * 10 + 0.5),
        math.floor(e.z * 10 + 0.5))
end

-- ---- the kinds, as client/actions.lua and client/atm.lua define them ----

local function actionKind(kind, models, faces, off, see)
    local offsets = {}
    for _, m in ipairs(models) do offsets[m] = off end
    local len = math.sqrt(off.side ^ 2 + off.out ^ 2 + off.up ^ 2)
    return {
        kind = kind, faces = faces, models = models, offsets = offsets,
        searchRange = function() return math.max(30.0, len + see) end,
        seenFrom = function() return len + see end,
        billboard = true, group = 'actions',
        prompt = function() return { options = {}, visibleRange = see } end,
        see = see,
    }
end

local function atmKind()
    return {
        kind = 'atm', faces = 1, modelsKey = 'AtmProps', offsetKey = 'AtmBadgeOffset',
        defaultOffset = { side = 0.0, out = 0.4, up = 0.3, yaw = 0.0 },
        searchRange = function() return Config.AtmSearchRange or 30.0 end,
        visibleRange = function() return Config.AtmVisibleRange or 3.0 end,
        activeRange = function() return Config.AtmActiveRange or 1.4 end,
        prompt = function() return { options = {} } end,
        see = 3.0,
    }
end

local STAND = 'whip_dyno_screen'
local STAND_AT = { side = 0.0, out = 0.088, up = 1.14, yaw = 180.0 }
local PUMPS = { 'prop_gas_pump_1a', 'prop_gas_pump_1b' }

--- Things in the object list near the player that no kind wants, as a street has.
local function clutter(H, n, cx, cy)
    for i = 1, n do
        local a = i * 2.399
        local r = 4.0 + (i % 23) * 2.5
        H.spawn('clutter_' .. (i % 9), cx + math.cos(a) * r, cy + math.sin(a) * r, 0.0, (i * 37) % 360)
    end
end

-- ---- the walks ----

local SCENARIOS = {
    {
        name = 'dyno row',
        setup = function(S, H)
            for i = 0, 2 do H.spawn(STAND, i * 4.76, 0.0, 0.0, 0.0) end
            S.define(actionKind('act:dyno', { STAND }, 1, STAND_AT, 3.5), 0)
            return H.walk({ 4.76, -40 }, {
                { 0, -2.5 }, { wait = 3000 }, { 4.76, -2.5 }, { wait = 3000 }, { 9.52, -2.5 }, { wait = 6000 },
                { 4.76, -70, speed = 2.0 }, { wait = 2000 },
            })
        end,
    },
    {
        name = 'atm row',
        setup = function(S, H)
            Config.AtmProps = { 'prop_atm_01', 'prop_atm_02' }
            for i = 0, 3 do H.spawn('prop_atm_01', i * 0.9, 0.0, 0.0, 180.0) end
            H.spawn('prop_atm_02', 6.0, 0.0, 0.0, 180.0)
            clutter(H, 120, 1.0, 0.0)
            S.define(atmKind(), 0)
            return H.walk({ 1.35, -35 }, {
                { 0, -1.2 }, { wait = 2000 }, { 2.7, -1.2, speed = 0.5 }, { wait = 3000 }, { 6.0, -1.2 },
                { wait = 3000 }, { 1.35, -60, speed = 2.0 }, { wait = 2000 },
            })
        end,
    },
    {
        name = 'gas station',
        setup = function(S, H)
            for _, row in ipairs({ 0, 8 }) do
                for i = 0, 3 do
                    local m = ((row == 8 and i == 1) or (row == 0 and i == 3)) and PUMPS[2] or PUMPS[1]
                    H.spawn(m, i * 5.0, row, 0.0, 90.0)
                end
            end
            clutter(H, 250, 7.0, 4.0)
            S.define(actionKind('act:pump', PUMPS, 2, { side = 0.0, out = 0.4, up = 1.0 }, 3.5), 0)
            S.define(actionKind('act:nozzle', PUMPS, 2, { side = 0.35, out = -0.45, up = 0.8, yaw = 180.0 }, 3.5), 0)
            S.watch('act:pumpHolsters', PUMPS, 0)
            local stop = H.walk({ -40, 4 }, {
                { 2, 4 }, { wait = 2000 }, { 13, 4 }, { wait = 1000 }, { 7, 4, speed = 1.0 }, { wait = 2000 },
                { 7, 9.5 }, { wait = 3000 }, { 7, 90, speed = 3.0 }, { wait = 3000 },
            })
            local p = H.path
            -- in a car from half a second into the wait at (13, 4) until the wait at (7, 4) ends
            H.seats = { { from = p[4].t + 500, to = p[7].t } }
            S.exits = { p[7].t }
            return stop
        end,
    },
    {
        name = 'prop made again',
        setup = function(S, H)
            local a = H.spawn(STAND, 0.0, 0.0, 0.0, 0.0)
            local b = H.spawn(STAND, 4.76, 0.0, 0.0, 0.0)
            S.define(actionKind('act:dyno', { STAND }, 1, STAND_AT, 3.5), 0)
            local stop = H.walk({ 0, -30 }, {
                { 0, -2.5 }, { wait = 20000 }, { 4.76, -2.5 }, { wait = 4000 }, { 2, -70, speed = 2.5 }, { wait = 2000 },
            })
            local t = H.path[2].t + 3000
            S.at(t, function() H.delete(a) end)
            S.at(t + 500, function() H.spawn(STAND, 0.0, 0.0, 0.0, 0.0) end)
            S.at(t + 8000, function() H.delete(b) end)
            return stop
        end,
    },
    {
        name = 'kinds come and go',
        setup = function(S, H)
            Config.AtmProps = { 'prop_atm_01' }
            for i = 0, 3 do H.spawn(i == 2 and 'prop_atm_02' or 'prop_atm_01', i * 0.9, 0.0, 0.0, 180.0) end
            S.define(atmKind(), 2000)
            S.at(8000, function()
                Config.AtmProps = { 'prop_atm_01', 'prop_atm_02' }
                S.M.refresh('atm')
                S.quiet(8000)
            end)
            S.undefine('atm', 14000)
            S.watch('w', { 'prop_atm_01' }, 16000)
            S.unwatch('w', 24000)
            return H.walk({ 1.35, -1.2 }, { { wait = 30000 } })
        end,
    },
    {
        name = 'props the object list lacks',
        setup = function(S, H)
            Config.AtmProps = { 'prop_atm_01' }
            for i = 0, 3 do H.spawn('prop_atm_01', i * 0.9, 0.0, 0.0, 180.0, false) end
            S.define(atmKind(), 0)
            S.nearestOnly = true
            return H.walk({ 1.35, -35 }, {
                { 0, -1.2 }, { wait = 2000 }, { 2.7, -1.2, speed = 0.5 }, { wait = 3000 }, { 1.35, -60, speed = 2.0 },
                { wait = 2000 },
            })
        end,
    },
}

-- ---- one walk ----

--- Runs a scenario through the finder in `file`: the prompts it had (as intervals), the onFound / onLost it told, the
--- natives it called, and the props in sight that had no prompt.
local function runScenario(sc, file)
    package.loaded.harness = nil
    local H = dofile(here .. '/harness.lua')
    dofile(file)
    local M = rawget(_G, 'PropFinder')
    assert(M, file .. ' defines no PropFinder')

    local S = { M = M, kinds = {}, exits = {}, quietUntil = 0, lastNearest = {}, nearestSince = {} }
    local watchLog = {}
    function S.at(t, fn) H.events[#H.events + 1] = { t = t, fn = fn } end
    function S.quiet(ms) S.quietUntil = H.now + ms end
    function S.define(spec, t)
        S.at(t, function()
            M.define(spec)
            S.kinds[spec.kind] = { spec = spec, since = H.now }
            S.quiet(600)
        end)
    end
    function S.undefine(kind, t)
        S.at(t, function()
            M.undefine(kind)
            S.kinds[kind] = nil
        end)
    end
    function S.watch(key, models, t)
        S.at(t, function()
            M.watch(key, {
                models = models,
                found = function(p) watchLog[#watchLog + 1] = { t = H.now, what = 'found', key = key, id = p.prop, entity = p.entity } end,
                lost = function(p) watchLog[#watchLog + 1] = { t = H.now, what = 'lost', key = key, id = p.prop, entity = p.entity } end,
            })
        end)
    end
    function S.unwatch(key, t) S.at(t, function() M.unwatch(key) end) end

    local stop = sc.setup(S, H)

    local intervals, open, samples = {}, {}, {}
    local unseen = {}
    local function sample(t)
        local now = {}
        for id in pairs(H.registered) do
            local rec = M.get(id)
            now[id] = rec and rec.entity or false
        end
        samples[t] = now
        for id, o in pairs(open) do
            if now[id] ~= o.entity then
                intervals[#intervals + 1] = { id = id, from = o.from, to = t, entity = o.entity }
                open[id] = nil
            end
        end
        for id, ent in pairs(now) do
            if not open[id] then open[id] = { from = t, entity = ent } end
        end

        -- every prop of a kind in sight has its prompt: not in a car or just out of one, not just after a kind came or
        -- changed, the prop there a while
        if H.seated() or t < S.quietUntil then return end
        for _, x in ipairs(S.exits) do
            if t >= x and t < x + 600 then return end
        end
        local me = H.playerPos()
        local function d2(e) return (e.x - me.x) ^ 2 + (e.y - me.y) ^ 2 + (e.z - me.z) ^ 2 end
        for kind, k in pairs(S.kinds) do
            if t - k.since >= 600 then
                local models = {}
                for _, m in ipairs(k.spec.models or Config[k.spec.modelsKey] or {}) do models[m] = true end
                -- props the object list does not hold: only the nearest of each model can be found, within a beat of
                -- becoming the nearest
                local nearest = {}
                if S.nearestOnly then
                    for h, e in pairs(H.entities) do
                        local n = nearest[e.model]
                        if e.alive and (not n or d2(e) < d2(H.entities[n])) then nearest[e.model] = h end
                    end
                    for model, h in pairs(nearest) do
                        if S.lastNearest[model] ~= h then S.lastNearest[model], S.nearestSince[h] = h, t end
                    end
                end
                for h, e in pairs(H.entities) do
                    if e.alive and models[e.model] and t - e.born >= 6000
                        and (not S.nearestOnly or (nearest[e.model] == h and t - S.nearestSince[h] > TICK_MS + 100)) then
                        local d = math.sqrt((e.x - me.x) ^ 2 + (e.y - me.y) ^ 2 + (e.z - me.z) ^ 2)
                        if d <= k.spec.see - 0.3 then
                            local id = idAt(kind, e) .. ((k.spec.faces == 2) and '_a' or '')
                            if now[id] ~= h then
                                unseen[#unseen + 1] = ('%.1fs %s (%.1f m away) has no prompt%s'):format(t / 1000, id, d,
                                    now[id] and ' on its live prop' or '')
                            end
                        end
                    end
                end
            end
        end
    end

    H.run(stop, SAMPLE_MS, sample)
    for id, o in pairs(open) do
        intervals[#intervals + 1] = { id = id, from = o.from, to = H.now, entity = o.entity }
    end
    table.sort(intervals, function(a, b)
        if a.from ~= b.from then return a.from < b.from end
        return a.id < b.id
    end)
    return { intervals = intervals, watch = watchLog, calls = H.calls, samples = samples, unseen = unseen, H = H }
end

-- ---- writing expected.lua ----

local function serialize(v, indent)
    indent = indent or ''
    local t = type(v)
    if t == 'string' then return ('%q'):format(v) end
    if t ~= 'table' then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then return a < b end
        return type(a) == 'number'
    end)
    local inner = indent .. '    '
    local parts = {}
    local isList = #v == #keys
    for _, k in ipairs(keys) do
        local key = isList and '' or (type(k) == 'string' and k:match('^[%a_][%w_]*$') and (k .. ' = ')
            or ('[' .. serialize(k) .. '] = '))
        parts[#parts + 1] = inner .. key .. serialize(v[k], inner)
    end
    if #parts == 0 then return '{}' end
    return '{\n' .. table.concat(parts, ',\n') .. ',\n' .. indent .. '}'
end

if record then
    local out = {}
    for _, sc in ipairs(SCENARIOS) do
        local r = runScenario(sc, record)
        local calls = {}
        for k, n in pairs(r.calls) do calls[k] = n end
        out[sc.name] = { intervals = r.intervals, watch = r.watch, calls = calls }
        print(('%-28s %3d prompt spans, %3d watch events, %4d props in sight with no prompt'):format(sc.name,
            #r.intervals, #r.watch, #r.unseen))
    end
    local f = assert(io.open(here .. '/expected.lua', 'wb'))
    f:write('-- What each of tests/props/run.lua\'s walks must still do (written by run.lua --record): each prompt and\n')
    f:write('-- when, on which prop; each onFound / onLost; and the natives called, for comparison.\n')
    f:write('return ' .. serialize(out) .. '\n')
    f:close()
    print('wrote ' .. here .. '/expected.lua')
    return
end

-- ---- checking ----

local expected = dofile(here .. '/expected.lua')

for _, sc in ipairs(SCENARIOS) do
    local before = failures
    print(sc.name)
    local r = runScenario(sc, FINDER)
    local old = expected[sc.name]
    assert(old, 'expected.lua has no ' .. sc.name)
    local H = r.H

    -- 1. a prop in sight has its prompt
    for i = 1, math.min(5, #r.unseen) do check(false, r.unseen[i]) end
    check(#r.unseen == 0, ('every prop in sight has its prompt (%d samples without)'):format(#r.unseen))

    -- 2. every prompt expected.lua holds, still there: on its prop while that lives
    local missing = 0
    for _, iv in ipairs(old.intervals) do
        for t = iv.from, iv.to - SAMPLE_MS, SAMPLE_MS do
            local now = r.samples[t] or {}
            local got = now[iv.id]
            local ok
            if iv.entity and H.aliveAt(iv.entity, t) then
                ok = got == iv.entity
            else
                -- its prop gone: no prompt, or one on the prop there now (within a beat of it going, still the old one)
                ok = got == nil or (got and (H.aliveAt(got, t) or t - (H.entities[got].died or t) <= TICK_MS + 100))
            end
            if not ok then
                missing = missing + 1
                if missing <= 5 then
                    check(false, ('%.1fs %s: expected on %s, is on %s'):format(t / 1000, iv.id, tostring(iv.entity),
                        tostring(got)))
                end
            end
        end
    end
    check(missing == 0, ('every prompt expected.lua holds (%d samples short)'):format(missing))

    -- 3. a prompt on a prop that has gone is moved to the live one, or taken down
    local dead = 0
    for t, now in pairs(r.samples) do
        for id, ent in pairs(now) do
            if ent and not H.aliveAt(ent, t) and t - (H.entities[ent].died or t) > 600 then
                dead = dead + 1
                if dead <= 3 then check(false, ('%.1fs %s is on a prop gone since %.1fs'):format(t / 1000, id, H.entities[ent].died / 1000)) end
            end
        end
    end
    check(dead == 0, 'no prompt stays on a prop that has gone')

    -- 4. onFound / onLost: the same ones, none later
    local function keyOf(e) return e.what .. '|' .. e.key .. '|' .. e.id .. '|' .. tostring(e.entity) end
    local oldBy, newBy = {}, {}
    for _, e in ipairs(old.watch) do oldBy[keyOf(e)] = oldBy[keyOf(e)] or {}; table.insert(oldBy[keyOf(e)], e.t) end
    for _, e in ipairs(r.watch) do newBy[keyOf(e)] = newBy[keyOf(e)] or {}; table.insert(newBy[keyOf(e)], e.t) end
    for k, ts in pairs(oldBy) do
        local nts = newBy[k] or {}
        check(#nts == #ts, ('%s told %d times (before %d)'):format(k, #nts, #ts))
        table.sort(ts); table.sort(nts)
        for i = 1, math.min(#ts, #nts) do
            check(nts[i] <= ts[i] + TICK_MS, ('%s told at %.1fs, expected by %.1fs'):format(k, nts[i] / 1000,
                (ts[i] + TICK_MS) / 1000))
        end
    end
    for k, nts in pairs(newBy) do
        if not oldBy[k] then check(false, ('%s told %d times, never in expected.lua'):format(k, #nts)) end
    end

    print(('    natives: nearest %d (recorded %d), object list %d (recorded %d), model reads %d (recorded %d); %s'):format(
        r.calls.GetClosestObjectOfType or 0, old.calls.GetClosestObjectOfType or 0,
        r.calls.GetGamePool or 0, old.calls.GetGamePool or 0,
        r.calls.GetEntityModel or 0, old.calls.GetEntityModel or 0,
        failures == before and 'ok' or 'FAILED'))
end

print(('%d passed, %d failed'):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
