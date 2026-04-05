-- BeamRadio v0.7.9 — Server-coordinated synchronized radio for BeamMP
-- https://github.com/musanajam11/BeamRadio
-- MIT License | Copyright (c) 2026 Justmusa
--
-- Single-file-per-station architecture.
-- Each station is one long OGG file that loops.
-- All clients compute offset = os.time() % duration for sync.

local M = {}

local imgui = ui_imgui

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local stations         = {}     -- { {name, file, duration}, ... }
local currentStation   = 0      -- 0 = radio off
local currentVolume    = 70     -- 0-100
local currentSourceId  = nil    -- Engine.Audio source ID
local currentSound     = nil    -- SFXSource from scenetree
local trackTimer       = 0      -- elapsed seconds since play started
local initialized      = false
local handlersRegistered = false

local radioOn          = false  -- power button state
local radioVehicleId   = nil    -- vehicle the radio is bound to
local ignitionLevel    = 0      -- 0=off, 1=acc, 2=on, 3=start
local ignPollTimer     = 0

-- Proximity radio
local remoteRadios     = {}     -- [serverPlayerID] = stationIdx
local remoteSources    = {}     -- [gameVehicleID] = { stationIdx, sourceId, timer }
local PROXIMITY_RANGE  = 20
local PROXIMITY_REF    = 1.5
local PROXIMITY_VOL    = 0.6
local PROXIMITY_CHECK  = 1.0
local proximityTimer   = 0

-- 3D audio for own radio
local RADIO_REF_DIST   = 1.5    -- full volume within this radius
local RADIO_MAX_DIST   = 20     -- inaudible beyond this
local distanceFactor   = 1      -- 0..1 multiplier from distance (2D fallback)
local use3DAudio       = false  -- set true once 3D audio is confirmed working
local smoothedSrcPos   = nil    -- smoothed 3D source position for gradual panning
local AUDIO_LERP_SPEED = 3      -- how fast the source position catches up (lower = smoother)
local doorsOpen        = false  -- true when any vehicle door is open
local doorPollTimer    = 0
local muffled          = false  -- current muffle state for own radio
local muffleFactor     = 1      -- 1 = clear, MUFFLE_VOL = muffled
local MUFFLE_VOL       = 0.35   -- volume multiplier when muffled (simulates car body blocking)
local MUFFLE_SMOOTH    = 4      -- lerp speed for muffle transitions

---------------------------------------------------------------------------
-- 3D Audio Setup
---------------------------------------------------------------------------

-- Try to create a 3D source; returns sourceId or nil
local function tryCreate3DSource(file)
    local ok, sourceId = pcall(function()
        return Engine.Audio.createSource('AudioDefault3D', file)
    end)
    if ok and sourceId and sourceId ~= 0 then
        if not use3DAudio then
            use3DAudio = true
            log('I', 'beamradio', '3D audio active (AudioDefault3D)')
        end
        return sourceId
    end
    return nil
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function stationDisplayName(filepath)
    local name = tostring(filepath):match("([^/\\]+)$") or "Unknown"
    name = name:match("(.+)%.[^%.]+$") or name
    name = name:gsub("^%d+[%.%-%s]+", "")
    return name
end

local function stationOffset(stIdx)
    local st = stations[stIdx]
    if not st or not st.duration or st.duration <= 0 then return 0 end
    return os.time() % st.duration
end

---------------------------------------------------------------------------
-- Vehicle State
---------------------------------------------------------------------------

local function isRealVehicle(veh)
    if not veh then return false end
    local ok, name = pcall(function() return veh:getJBeamFilename() end)
    return ok and name ~= nil and name ~= 'unicycle'
end

local function pollVehicleIgnition(dtReal)
    ignPollTimer = ignPollTimer + dtReal
    if ignPollTimer < 0.5 then return end
    ignPollTimer = 0
    if not radioVehicleId then ignitionLevel = 0 return end
    local veh = be:getObjectByID(radioVehicleId)
    if not veh then
        radioVehicleId = nil
        ignitionLevel = 0
        return
    end
    pcall(function()
        veh:queueLuaCommand('local ign=0;if electrics and electrics.values then ign=electrics.values.ignitionLevel or 0 end;obj:queueGameEngineLua("extensions.beamradio.onIgnitionUpdate("..tostring(ign)..")")') 
    end)
end

local function pollDoorState(dtReal)
    doorPollTimer = doorPollTimer + dtReal
    if doorPollTimer < 0.3 then return end
    doorPollTimer = 0
    if not radioVehicleId then doorsOpen = false return end
    local veh = be:getObjectByID(radioVehicleId)
    if not veh then doorsOpen = false return end
    pcall(function()
        veh:queueLuaCommand(
            'local o=0;'
            .. 'if electrics and electrics.values then '
            .. '  local v=electrics.values;'
            .. '  if (v.door_FL_coupler_notAttached or 0)>0.5 then o=1 end;'
            .. '  if (v.door_FR_coupler_notAttached or 0)>0.5 then o=1 end;'
            .. '  if (v.door_RL_coupler_notAttached or 0)>0.5 then o=1 end;'
            .. '  if (v.door_RR_coupler_notAttached or 0)>0.5 then o=1 end;'
            .. 'end;'
            .. 'obj:queueGameEngineLua("extensions.beamradio.onDoorState("..tostring(o)..")")')
    end)
end

---------------------------------------------------------------------------
-- Station Discovery — scan folder for OGG files
---------------------------------------------------------------------------
local function discoverStations()
    stations = {}
    local searchDirs = {
        "sounds/beamradio/",
        "/sounds/beamradio/",
    }
    local files = {}
    local seen = {}
    for _, dir in ipairs(searchDirs) do
        local ok, result = pcall(function()
            return FS:findFiles(dir, "*.ogg", 0)
        end)
        if ok and type(result) == "table" then
            for _, f in ipairs(result) do
                local s = tostring(f)
                local key = s:lower():gsub("^/+", "")
                if not seen[key] then
                    seen[key] = true
                    table.insert(files, s)
                end
            end
        end
    end
    table.sort(files)

    for _, filepath in ipairs(files) do
        table.insert(stations, {
            name     = stationDisplayName(filepath),
            file     = filepath,
            duration = nil,   -- probed on first use
        })
    end
    log('I', 'beamradio', 'Discovered ' .. #stations .. ' stations')
end

-- Probe a station's duration via silent playOnce
local function probeDuration(stIdx)
    local st = stations[stIdx]
    if not st or st.duration then return end

    local ok, res = pcall(function()
        return Engine.Audio.playOnce('AudioGui', st.file, {volume = 0})
    end)
    if ok and res and res.len and res.len > 0 then
        st.duration = res.len
        log('I', 'beamradio', st.name .. ': duration = ' .. string.format("%.1f", res.len) .. 's')
    else
        st.duration = 3600
        log('W', 'beamradio', st.name .. ': probe failed, using 3600s default')
    end
end

---------------------------------------------------------------------------
-- Audio Control
---------------------------------------------------------------------------

local function stopSound()
    if currentSourceId then
        local snd = scenetree.findObjectById(currentSourceId)
        if snd then pcall(function() snd:stop(-1) end) end
        pcall(function() Engine.Audio.deleteSource(currentSourceId) end)
        currentSourceId = nil
        currentSound    = nil
    end
    trackTimer = 0
    smoothedSrcPos = nil
end

local function applyVolume()
    if not currentSound then return end
    pcall(function() currentSound:setVolume((currentVolume / 100) * distanceFactor * muffleFactor) end)
end

local function playStation(stIdx, offset)
    stopSound()
    local st = stations[stIdx]
    if not st then return end

    probeDuration(stIdx)
    offset = offset or stationOffset(stIdx)

    -- Try 3D first, fall back to 2D AudioGui
    local sourceId = tryCreate3DSource(st.file)
    if not sourceId then
        local ok2, sid2 = pcall(function()
            return Engine.Audio.createSource('AudioGui', st.file)
        end)
        if ok2 and sid2 then sourceId = sid2 end
    end

    if sourceId then
        currentSourceId = sourceId
        local snd = scenetree.findObjectById(sourceId)
        if snd then
            currentSound = snd
            distanceFactor = 1

            -- Position the 3D source at the vehicle
            if use3DAudio and radioVehicleId then
                local veh = be:getObjectByID(radioVehicleId)
                if veh then
                    pcall(function()
                        snd:setTransform(MatrixF(true):setPosition(veh:getPosition()))
                    end)
                end
            end

            snd:play(-1)
            if offset > 0.5 then
                pcall(function() snd:setPosition(offset) end)
                log('I', 'beamradio', 'Seeked to ' .. string.format("%.1f", offset) .. 's')
            end
            applyVolume()
            trackTimer = offset
            log('I', 'beamradio', 'Playing ' .. st.name .. ' @' .. string.format("%.0f", offset) .. 's (3D=' .. tostring(use3DAudio) .. ')')
        end
    else
        -- Fallback: 2D playOnce (no seek/position support)
        pcall(function()
            Engine.Audio.playOnce('AudioGui', st.file, {volume = currentVolume / 100})
        end)
        trackTimer = offset
        log('W', 'beamradio', 'createSource failed, using playOnce for ' .. st.name)
    end
end

---------------------------------------------------------------------------
-- Server Communication
---------------------------------------------------------------------------

local function isMultiplayer()
    return type(TriggerServerEvent) == "function"
end

---------------------------------------------------------------------------
-- Proximity Radio
---------------------------------------------------------------------------

local function stopRemoteSource(gvid)
    local rs = remoteSources[gvid]
    if not rs then return end
    if rs.sourceId then
        local snd = scenetree.findObjectById(rs.sourceId)
        if snd then pcall(function() snd:stop(-1) end) end
        pcall(function() Engine.Audio.deleteSource(rs.sourceId) end)
    end
    remoteSources[gvid] = nil
end

local function stopAllRemoteSources()
    for gvid in pairs(remoteSources) do stopRemoteSource(gvid) end
end

local function createRemoteSource(gvid, stIdx, offset, vehPos)
    local st = stations[stIdx]
    if not st then return end

    probeDuration(stIdx)

    -- Try 3D first, fall back to 2D
    local sourceId = tryCreate3DSource(st.file)
    if not sourceId then
        local ok2, sid2 = pcall(function()
            return Engine.Audio.createSource('AudioGui', st.file)
        end)
        if ok2 and sid2 then sourceId = sid2 end
    end
    if not sourceId then return end

    local snd = scenetree.findObjectById(sourceId)
    if not snd then
        pcall(function() Engine.Audio.deleteSource(sourceId) end)
        return
    end

    -- Configure 3D position at the remote vehicle
    if use3DAudio and vehPos then
        pcall(function()
            snd:setTransform(MatrixF(true):setPosition(vehPos))
        end)
    end

    snd:play(-1)
    if offset > 0.5 then pcall(function() snd:setPosition(offset) end) end

    if not use3DAudio then
        -- 2D fallback: manual volume by distance
        local vol = PROXIMITY_VOL
        if vehPos then
            local camPos = getCameraPosition and getCameraPosition() or nil
            if camPos then
                local dist = vec3(camPos):distance(vec3(vehPos))
                if dist <= PROXIMITY_REF then vol = PROXIMITY_VOL
                elseif dist >= PROXIMITY_RANGE then vol = 0
                else vol = PROXIMITY_VOL * PROXIMITY_REF / dist end
            end
        end
        pcall(function() snd:setVolume(vol) end)
    end

    remoteSources[gvid] = {
        stationIdx = stIdx,
        sourceId   = sourceId,
        timer      = offset,
    }
end

local function onRemoteRadioSync(rawData)
    local data = tostring(rawData)
    local parts = {}
    for p in data:gmatch("[^,]+") do parts[#parts + 1] = p end
    local pid   = tonumber(parts[1])
    local stIdx = tonumber(parts[2]) or 0
    if pid == nil then return end
    remoteRadios[pid] = stIdx > 0 and stIdx or nil
end

local function updateProximityRadio(dtReal)
    if not isMultiplayer() then return end
    if type(MPVehicleGE) ~= "table" or type(MPVehicleGE.getVehicles) ~= "function" then return end

    -- Advance timers on remote sources; destroy if file ended
    for gvid, rs in pairs(remoteSources) do
        rs.timer = rs.timer + dtReal
        local st = stations[rs.stationIdx]
        if st and st.duration and rs.timer >= st.duration then
            stopRemoteSource(gvid)
        end
    end

    proximityTimer = proximityTimer + dtReal
    if proximityTimer < PROXIMITY_CHECK then return end
    proximityTimer = 0

    local myPos
    local camPos = getCameraPosition and getCameraPosition() or nil
    if camPos then
        myPos = vec3(camPos)
    else
        local myVeh = be:getPlayerVehicle(0)
        if not myVeh then return end
        myPos = vec3(myVeh:getPosition())
    end

    local vehicles = MPVehicleGE.getVehicles()
    if not vehicles then return end

    local activeGVIDs = {}

    for _, v in pairs(vehicles) do
        if not v.isLocal and v.isSpawned and not v.isDeleted then
            local gvid  = v.gameVehicleID
            local pid   = v.ownerID
            local stIdx = remoteRadios[pid]

            if stIdx and stIdx > 0 and stIdx <= #stations then
                local veh = be:getObjectByID(gvid)
                if veh then
                    local vehPos = veh:getPosition()
                    local dist = myPos:distance(vec3(vehPos))
                    if dist < PROXIMITY_RANGE then
                        activeGVIDs[gvid] = true
                        local rs = remoteSources[gvid]
                        if rs and rs.stationIdx == stIdx then
                            -- Same station — update position/volume
                            if rs.sourceId then
                                local snd = scenetree.findObjectById(rs.sourceId)
                                if snd then
                                    if use3DAudio then
                                        pcall(function()
                                            snd:setTransform(MatrixF(true):setPosition(vehPos))
                                        end)
                                    end
                                    -- Always apply manual volume by distance
                                    local vol = PROXIMITY_VOL
                                    if dist <= PROXIMITY_REF then vol = PROXIMITY_VOL
                                    elseif dist >= PROXIMITY_RANGE then vol = 0
                                    else
                                        local t = (dist - PROXIMITY_REF) / (PROXIMITY_RANGE - PROXIMITY_REF)
                                        vol = PROXIMITY_VOL * (1 - t) * (1 - t)
                                    end
                                    pcall(function() snd:setVolume(vol * MUFFLE_VOL) end)
                                end
                            end
                        else
                            if rs then stopRemoteSource(gvid) end
                            createRemoteSource(gvid, stIdx, stationOffset(stIdx), vehPos)
                        end
                    else
                        if remoteSources[gvid] then stopRemoteSource(gvid) end
                    end
                end
            else
                if remoteSources[gvid] then stopRemoteSource(gvid) end
            end
        end
    end

    for gvid in pairs(remoteSources) do
        if not activeGVIDs[gvid] then stopRemoteSource(gvid) end
    end
end

---------------------------------------------------------------------------
-- Station Selection & Volume
---------------------------------------------------------------------------

local function selectStation(idx)
    if idx == currentStation then return end
    stopSound()

    if idx == 0 then
        if isMultiplayer() then
            pcall(function() TriggerServerEvent("beamradio_tuneOff", "") end)
        end
        currentStation = 0
        return
    end

    if idx < 1 or idx > #stations then return end
    currentStation = idx

    if radioOn and ignitionLevel >= 1 then
        playStation(idx)
    end

    if isMultiplayer() then
        pcall(function() TriggerServerEvent("beamradio_tune", tostring(idx)) end)
    end
end

local function changeVolume(vol)
    currentVolume = math.max(0, math.min(100, vol))
    applyVolume()
end

---------------------------------------------------------------------------
-- Event Handler Registration
---------------------------------------------------------------------------

local function tryRegisterHandlers()
    if handlersRegistered then return end
    if type(AddEventHandler) ~= "function" then return end

    pcall(function()
        AddEventHandler("beamradio_radioSync", onRemoteRadioSync)
    end)
    handlersRegistered = true
    log('I', 'beamradio', 'Registered BeamMP event handlers')
end

---------------------------------------------------------------------------
-- ImGui UI
---------------------------------------------------------------------------

local volPtr = imgui.IntPtr(70)

local function drawRadioUI()
    if not radioVehicleId or ignitionLevel < 1 then return end

    local io = imgui.GetIO()
    local winW = 310
    imgui.SetNextWindowPos(
        imgui.ImVec2(io.DisplaySize.x / 2 - winW / 2, io.DisplaySize.y - 105),
        imgui.Cond_FirstUseEver
    )
    imgui.SetNextWindowSize(imgui.ImVec2(winW, 0))

    local flags = imgui.WindowFlags_NoTitleBar
               + imgui.WindowFlags_AlwaysAutoResize
               + imgui.WindowFlags_NoScrollbar

    imgui.PushStyleColor2(imgui.Col_WindowBg, imgui.ImVec4(0.05, 0.05, 0.08, 0.94))

    if imgui.Begin("##beamradio", nil, flags) then
        local isOn = radioOn and currentStation > 0

        -- Power button with glow
        if isOn then
            local p = 0.7 + 0.3 * math.sin(os.clock() * 3)
            imgui.PushStyleColor2(imgui.Col_Button, imgui.ImVec4(0.05, 0.4 * p, 0.05, 1))
            imgui.PushStyleColor2(imgui.Col_ButtonHovered, imgui.ImVec4(0.08, 0.55, 0.08, 1))
            imgui.PushStyleColor2(imgui.Col_ButtonActive, imgui.ImVec4(0.05, 0.45, 0.05, 0.9))
        else
            imgui.PushStyleColor2(imgui.Col_Button, imgui.ImVec4(0.28, 0.05, 0.05, 1))
            imgui.PushStyleColor2(imgui.Col_ButtonHovered, imgui.ImVec4(0.4, 0.1, 0.1, 1))
            imgui.PushStyleColor2(imgui.Col_ButtonActive, imgui.ImVec4(0.2, 0.05, 0.05, 0.9))
        end
        if imgui.Button(isOn and " ON ##pwr" or " OFF##pwr", imgui.ImVec2(46, 28)) then
            if isOn then
                radioOn = false
                selectStation(0)
            else
                radioOn = true
                selectStation(currentStation > 0 and currentStation or 1)
            end
        end
        imgui.PopStyleColor(3)

        imgui.SameLine()

        -- Station dropdown
        imgui.PushStyleColor2(imgui.Col_FrameBg, imgui.ImVec4(0.12, 0.12, 0.18, 1))
        imgui.PushStyleColor2(imgui.Col_FrameBgHovered, imgui.ImVec4(0.22, 0.22, 0.32, 1))
        imgui.PushItemWidth(imgui.GetContentRegionAvailWidth())
        local preview = isOn and stations[currentStation].name or "---"
        if imgui.BeginCombo("##station", preview) then
            for i = 1, #stations do
                local selected = (i == currentStation)
                if imgui.Selectable1(stations[i].name, selected) then
                    if not radioOn then radioOn = true end
                    selectStation(i)
                end
                if selected then imgui.SetItemDefaultFocus() end
            end
            imgui.EndCombo()
        end
        imgui.PopItemWidth()
        imgui.PopStyleColor(2)

        -- Volume slider
        imgui.Spacing()
        volPtr[0] = currentVolume
        if imgui.SliderInt("Volume##vol", volPtr, 0, 100) then
            changeVolume(volPtr[0])
        end
    end
    imgui.End()
    imgui.PopStyleColor()
end

---------------------------------------------------------------------------
-- Extension Hooks
---------------------------------------------------------------------------

local function onExtensionLoaded()
    log('I', 'beamradio', 'BeamRadio loaded')
    discoverStations()
    initialized = true
    tryRegisterHandlers()
    log('I', 'beamradio', 'BeamRadio ready — ' .. #stations .. ' stations')
end

local function onPreRender(dtReal, dtSim, dtRaw)
    if not initialized then return end
    if not handlersRegistered then tryRegisterHandlers() end

    -- Track player vehicle
    local playerVeh = be:getPlayerVehicle(0)
    if playerVeh and isRealVehicle(playerVeh) then
        local newId = playerVeh:getID()
        if newId ~= radioVehicleId then
            if currentSourceId then stopSound() end
            radioVehicleId = newId
            ignitionLevel = 0
            ignPollTimer = 10  -- force immediate poll
        end
    end

    -- Poll ignition from tracked vehicle
    pollVehicleIgnition(dtReal)
    pollDoorState(dtReal)

    -- Check vehicle still exists
    if radioVehicleId then
        local veh = be:getObjectByID(radioVehicleId)
        if not veh then
            radioVehicleId = nil
            ignitionLevel = 0
            if currentSourceId then stopSound() end
        end
    end

    -- Auto-resume/pause based on ignition
    local shouldPlay = radioOn and currentStation > 0 and ignitionLevel >= 1
    if shouldPlay and not currentSourceId then
        playStation(currentStation)
    elseif not shouldPlay and currentSourceId then
        stopSound()
    end

    -- Loop detection: when file ends, restart with fresh offset
    if currentStation > 0 and currentSourceId then
        trackTimer = trackTimer + dtReal
        local st = stations[currentStation]
        if st and st.duration and trackTimer >= st.duration - 0.5 then
            log('I', 'beamradio', 'Looping ' .. st.name)
            playStation(currentStation)
        end
    end

    -- Update audio position and distance-based volume
    if currentSound and radioVehicleId then
        local veh = be:getObjectByID(radioVehicleId)
        if veh then
            -- Always apply manual distance-based volume attenuation
            local camPos = getCameraPosition and getCameraPosition() or nil
            if camPos then
                local dist = vec3(camPos):distance(vec3(veh:getPosition()))
                -- 3D: update source position for panning
                if use3DAudio then
                    if dist < 3 then
                        -- Cockpit: set large reference distance so the entire car interior
                        -- is inside the "no spatialization" zone — sound comes from everywhere
                        pcall(function() currentSound:setReferenceDistance(10) end)
                        smoothedSrcPos = vec3(veh:getPosition())
                    else
                        -- Outside: tight reference for directional panning
                        pcall(function() currentSound:setReferenceDistance(0.5) end)
                        local targetPos = veh:getPosition()
                        if smoothedSrcPos then
                            local alpha = math.min(1, AUDIO_LERP_SPEED * dtReal)
                            smoothedSrcPos = vec3(
                                smoothedSrcPos.x + (targetPos.x - smoothedSrcPos.x) * alpha,
                                smoothedSrcPos.y + (targetPos.y - smoothedSrcPos.y) * alpha,
                                smoothedSrcPos.z + (targetPos.z - smoothedSrcPos.z) * alpha
                            )
                        else
                            smoothedSrcPos = vec3(targetPos)
                        end
                    end
                    pcall(function()
                        currentSound:setTransform(MatrixF(true):setPosition(Point3F(smoothedSrcPos.x, smoothedSrcPos.y, smoothedSrcPos.z)))
                    end)
                end
                if dist <= RADIO_REF_DIST then
                    distanceFactor = 1
                elseif dist >= RADIO_MAX_DIST then
                    distanceFactor = 0
                else
                    local t = (dist - RADIO_REF_DIST) / (RADIO_MAX_DIST - RADIO_REF_DIST)
                    distanceFactor = (1 - t) * (1 - t)
                end
                -- Muffle: smoothly transition volume multiplier
                local shouldMuffle = dist >= 3 and not doorsOpen
                local targetMuffle = shouldMuffle and MUFFLE_VOL or 1
                local mAlpha = math.min(1, MUFFLE_SMOOTH * dtReal)
                muffleFactor = muffleFactor + (targetMuffle - muffleFactor) * mAlpha
                applyVolume()
            end
        end
    end

    updateProximityRadio(dtReal)
    drawRadioUI()
end

local function onExtensionUnloaded()
    stopSound()
    stopAllRemoteSources()
    if isMultiplayer() then
        pcall(function() TriggerServerEvent("beamradio_tuneOff", "") end)
    end
    log('I', 'beamradio', 'BeamRadio unloaded')
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------
M.onIgnitionUpdate = function(level) ignitionLevel = tonumber(level) or 0 end
M.onDoorState = function(open) doorsOpen = (tonumber(open) or 0) > 0.5 end
M.onDoorDebug = function(keys) log('I', 'beamradio', 'Door electrics: ' .. tostring(keys)) end
M.station  = selectStation
M.volume   = changeVolume

M.onExtensionLoaded   = onExtensionLoaded
M.onPreRender         = onPreRender
M.onExtensionUnloaded = onExtensionUnloaded

M.onInit = function() setExtensionUnloadMode(M, 'manual') end

return M
