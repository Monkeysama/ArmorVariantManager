-- 只对本地猎人当前 AVM 单键做插值。切场后不从上一名角色或上一套网格续播。
local Motion = {}
local function seconds(timing, phase, duration)
    if not timing or timing.mode == "instant" then return 0 end
    if timing.mode == "dissolve" then return duration or 0 end
    return timing[phase] / 1000
end

local function ease(curve, t)
    if curve == "smooth" then return t*t*(3-2*t) end
    if curve == "in" then return t*t end
    if curve == "out" then return t*(2-t) end
    if curve == "step" then return 0 end
    return t
end

function Motion.new()
    local tracks, ready = {}, false
    local motion = {}
    function motion.reset() tracks, ready = {}, false end
    function motion.drop(name) tracks[name] = nil end

    function motion.sample(values, settings, read, underlying)
        local result, now = {}, os.clock()
        local timings = settings and settings.timings or {}
        local duration = settings and settings.duration
        for name, value in pairs(values) do
            local track = tracks[name]
            local timing = timings[name]
            local preview = settings and settings.preview == name
            if not track or track.exiting or value ~= track.target or preview then
                local span = ready and not preview and seconds(timing, "enter", duration) or 0
                local start = span > 0 and read(name) or value
                track = {start=start or value, target=value, time=now, span=span}
                tracks[name] = track
            end
            track.timing = timing
        end
        for name, track in pairs(tracks) do
            if values[name] == nil and not track.exiting then
                local span = seconds(track.timing, "exit", duration)
                local target = span > 0 and underlying(name)
                if type(target) == "number" then
                    track.start, track.target = track.last, target
                    track.time, track.span, track.exiting = now, span, true
                else tracks[name] = nil end
            end
            if tracks[name] then
                local t = track.span > 0 and (now - track.time) / track.span or 1
                if t >= 1 or not track.timing then
                    if track.exiting then tracks[name] = nil else result[name] = track.target end
                else
                    result[name] = track.start + (track.target-track.start)*ease(track.timing.curve,t)
                end
                track.last = result[name]
            end
        end
        ready = true
        return result
    end
    return motion
end

return Motion
