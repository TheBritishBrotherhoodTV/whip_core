-- ============================================
-- Dev Tools — Stalker test (/stalker)
-- ============================================
--
-- Tries client/stalker.lua: a man in a black saloon who follows you from now on, in his car or on foot as you go,
-- keeping out of your sight, with a slip-up now and then. He is this game's own (not networked): only you see him.
-- Look back now and then.
--
--   /stalker           start him (he turns up behind you, out of sight, once you have gone a little way), or stop him
--   /stalker debug     a card over him (what he is doing, the gap, how near he is to noticing you) and his trail
--   /stalker clumsy    a slip-up every 20 seconds or so, where you can see it or not; again: back to normal
--   /stalker off       stop him
--
-- He goes when you die or log out, when he dies, and when whip_core stops.

local PED_MODEL, CAR_MODEL = 'a_m_m_business_01', 'fugitive'
local CARD_MS = 250
local DRAW_M, DRAW_STEP = 220.0, 3.0   -- his trail is drawn from him to you, this far at most

local STATES = {
    waiting = 'Waiting to turn up', tail = 'Following', peek = 'Peeking', backoff = 'Backing off',
    overshoot = 'Overshooting', creep = 'Creeping up', getout = 'Getting out', hide = 'Hiding',
    innocent = 'Acting innocent', stare = 'Staring', tocar = 'Back to his car',
}

local S = nil   -- the test while it runs: { h, ped, veh, debug, clumsy }
local gen = 0   -- one per start and stop: a start still loading its models after a stop gives up

local function deleteEnt(e)
    if e and DoesEntityExist(e) then
        SetEntityAsMissionEntity(e, true, true)
        DeleteEntity(e)
    end
end

--- Stop him and take him away. Never waits (a stop handler calls it).
local function stop(why)
    gen = gen + 1
    local s = S
    if not s then return end
    S = nil
    Stalker.stop(s.h)
    DebugCards.remove('stalker')
    deleteEnt(s.ped)
    deleteEnt(s.veh)
    if why then UI.Notify(why, 'info') end
end

local function card(info)
    local k = info.spotAt > 0 and math.min(100, math.floor(100 * info.meter / info.spotAt)) or 0
    local eyes = info.watched and 'Watched' or (info.seen and 'In view' or 'Unseen')
    return {
        title = 'Stalker',
        sub = ('%s · %s'):format(STATES[info.state] or info.state, info.mode == 'car' and 'in his car' or 'on foot'),
        rows = {
            { n = 'Gap', v = ('%d m (keeps %d)'):format(math.floor(info.gap + 0.5), math.floor(info.gapWant + 0.5)) },
            { n = 'Speed', v = ('%d km/h'):format(math.floor(info.speed * 3.6 + 0.5)) },
            { n = 'Noticing you', p = k, v = eyes, c = info.watched and '#f87171' or (info.seen and '#fbbf24' or '#4ade80') },
            { n = 'Spotted', v = tostring(info.spotted) },
            { n = 'Slip-ups', v = ('%d · next in %d s'):format(info.slips, math.floor(info.nextSlipIn + 0.5)) },
            { n = 'Moved unseen', v = tostring(info.places) },
        },
        note = info.note,
    }
end

local A, B = {}, {}
local COLOUR = { car = { 80, 160, 255 }, foot = { 80, 220, 120 }, other = { 160, 160, 160 } }

--- His trail from him to you, coloured by how you went (blue driving, green walking); an overshoot's own path orange.
local function drawTrail(h)
    local tr, s, path = Stalker.trailOf(h)
    local head = tr.headS
    local from = path == tr and s or math.max(s, 0.0)
    if path ~= tr then
        local _, len = StalkTrail.span(path)
        local a = StalkTrail.at(path, 0.0, A)
        local b = StalkTrail.at(path, len, B)
        DrawLine(a.x, a.y, a.z + 0.3, b.x, b.y, b.z + 0.3, 255, 150, 40, 230)
        return
    end
    local last = math.min(head, from + DRAW_M)
    local a = StalkTrail.at(tr, from, A)
    local x0, y0, z0 = a.x, a.y, a.z
    local t = from + DRAW_STEP
    while t <= last do
        local b = StalkTrail.at(tr, t, B)
        local c = COLOUR[b.how] or COLOUR.other
        if not b.brk then DrawLine(x0, y0, z0 + 0.3, b.x, b.y, b.z + 0.3, c[1], c[2], c[3], 200) end
        x0, y0, z0 = b.x, b.y, b.z
        t = t + DRAW_STEP
    end
end

--- While he runs: notices when he is gone, and draws the debug view.
local function watch(my)
    local cardAt = 0
    while S == my do
        local info = Stalker.info(my.h)
        if not info.on then
            stop('The stalker is gone')
            break
        end
        if my.debug then
            drawTrail(my.h)
            local now = GetGameTimer()
            if now - cardAt >= CARD_MS then
                cardAt = now
                if info.hidden then
                    DebugCards.remove('stalker')
                else
                    DebugCards.set('stalker', info.mode == 'car' and my.veh or my.ped, card(info))
                end
            end
        end
        Wait(my.debug and 0 or 500)
    end
end

local function start(debug)
    gen = gen + 1
    local myGen = gen
    CreateThread(function()
        local ph = LoadModel(PED_MODEL)
        local vh = LoadModel(CAR_MODEL)
        if myGen ~= gen then return end
        if not ph or not vh then
            UI.Notify('The stalker would not load (his ped or car model)', 'error')
            return
        end
        -- Made out of the way, hidden and still: he turns up behind you once you have gone far enough.
        local me = GetEntityCoords(PlayerPedId())
        local veh = CreateVehicle(vh, me.x, me.y, me.z - 60.0, 0.0, false, false)
        SetModelAsNoLongerNeeded(vh)
        if not veh or veh == 0 then
            SetModelAsNoLongerNeeded(ph)
            UI.Notify('The stalker\'s car could not be made', 'error')
            return
        end
        SetEntityAsMissionEntity(veh, true, true)
        FreezeEntityPosition(veh, true)
        SetEntityVisible(veh, false, false)
        SetEntityCollision(veh, false, false)
        SetVehicleColours(veh, 0, 0)
        SetVehRadioStation(veh, 'OFF')
        local ped = CreatePedInsideVehicle(veh, 4, ph, -1, false, false)
        SetModelAsNoLongerNeeded(ph)
        if not ped or ped == 0 then
            deleteEnt(veh)
            UI.Notify('The stalker could not be made', 'error')
            return
        end
        SetEntityAsMissionEntity(ped, true, true)
        SetEntityVisible(ped, false, false)
        local my = { ped = ped, veh = veh, debug = debug == true, clumsy = false }
        my.h = Stalker.start(ped, veh, {
            hidden = true,
            onSpotted = function(n)
                if S == my and my.debug then UI.Notify(('He noticed you watching (%d)'):format(n), 'info') end
            end,
            onSlip = function(kind)
                if S == my and my.debug then UI.Notify('Slip-up: ' .. kind, 'info') end
            end,
        })
        S = my
        UI.Notify('Stalker on: he turns up behind you once you have gone a little way. /stalker off ends it.', 'info')
        watch(my)
    end)
end

DevCommand('stalker', function(_, args)
    local what = tostring(args[1] or ''):lower()
    if what == 'off' then
        stop('Stalker off')
    elseif what == 'debug' then
        if not S then start(true) return end
        S.debug = not S.debug
        if not S.debug then DebugCards.remove('stalker') end
        UI.Notify(S.debug and 'Stalker debug on' or 'Stalker debug off', 'info')
    elseif what == 'clumsy' then
        if not S then UI.Notify('Start him first: /stalker', 'error') return end
        S.clumsy = not S.clumsy
        Stalker.tune(S.h, S.clumsy and { slipEvery = 20.0, slipsSeenOnly = false } or { slipEvery = 75.0, slipsSeenOnly = true })
        UI.Notify(S.clumsy and 'Stalker clumsy: a slip-up every 20 s or so' or 'Stalker back to normal', 'info')
    elseif S then
        stop('Stalker off')
    else
        start(false)
    end
end)

AddEventHandler('whip_core:player:died', function() stop() end)
AddEventHandler('whip_core:player:logout', function() stop() end)
AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then stop() end
end)
