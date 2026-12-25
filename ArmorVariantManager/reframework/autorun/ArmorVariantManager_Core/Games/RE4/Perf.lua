-- Optional RE diagnostics. Sequential marks partition on_frame; rendering is measured separately.
local Perf = {}
local sections = {"setup", "targets", "dissolve", "conditions", "resolve", "visibility", "palette", "other", "panel"}
local function describe(values, scale)
    local row = {}
    for _, name in ipairs(sections) do
        row[#row+1] = ("%s=%.3f"):format(name, (values[name] or 0) * scale)
    end
    return table.concat(row, " ")
end

function Perf.new(game, clock, emit)
    local native = rawget(_G, "sks_native")
    clock = clock or (type(native) == "table" and type(native.now) == "function" and native.now) or os.clock
    emit = emit or log.info
    local prefix = "[AVM " .. game .. "] "
    local current, slow, totals, samples = {}, {}, {}, {}
    local start, last, peak, count, sum = 0, 0, -1, 0, 0
    local opened, openTime, slowPanel, slowTargets, targets = 0, 0, false, 0, 0
    local renderSum, renderMax = 0, 0
    local p = {clock=clock}
    -- Inclusive sub-timings belong to an existing section. Do not move the mark
    -- or add these durations to the frame total a second time.
    local details = {}
    function p.detail(name, startTime)
        local dt = clock() - startTime
        local stat = details[name]
        if not stat then stat = {count=0,sum=0,max=0}; details[name] = stat end
        stat.count, stat.sum = stat.count + 1, stat.sum + dt
        stat.max = math.max(stat.max, dt)
    end
    function p.begin()
        start = clock()
        last, targets = start, 0
    end
    function p.mark(name, n)
        local now = clock()
        current[name] = (current[name] or 0) + (now - last)
        last = now
        if n then targets = n end
    end
    function p.render(dt)
        renderSum, renderMax = renderSum + dt, math.max(renderMax, dt)
    end
    function p.finish(panel)
        p.mark("panel")
        local dt = last - start
        count, sum = count + 1, sum + dt
        samples[count] = dt
        if panel then opened, openTime = opened+1, openTime+dt end
        for name, value in pairs(current) do totals[name] = (totals[name] or 0) + value end
        if dt > peak then
            peak, slowPanel, slowTargets = dt, panel, targets
            slow, current = current, slow
        end
        for name in pairs(current) do current[name] = nil end
        if count < 600 then return end
        table.sort(samples)
        local scale = 1000 / count
        emit(prefix .. ("%d frames avg %.3f ms p95=%.3f max=%.3f open=%d openAvg=%.3f closedAvg=%.3f clock=%s p99=%.3f"):format(
            count, sum*scale, samples[570]*1000, peak*1000, opened, openTime*1000/math.max(1,opened),
            (sum-openTime)*1000/math.max(1,count-opened), clock == os.clock and "os.clock" or "high-res", samples[594]*1000))
        emit(prefix .. "avg ms " .. describe(totals, scale) ..
            (" render/frame=%.3f renderCallbackMax=%.3f"):format(renderSum*scale, renderMax*1000))
        emit(prefix .. ("slowest ms panelOpen=%s targets=%d "):format(tostring(slowPanel), slowTargets) .. describe(slow, 1000))
        if next(details) then
            local row = {}
            for name, stat in pairs(details) do
                row[#row+1] = ("%s count=%d avg=%.3f max=%.3f"):format(
                    name, stat.count, stat.sum*1000/stat.count, stat.max*1000)
            end
            table.sort(row)
            emit(prefix .. "detail ms " .. table.concat(row, " | "))
            details = {}
        end
        for name in pairs(totals) do totals[name] = nil end
        peak, count, sum, opened, openTime, renderSum, renderMax = -1, 0, 0, 0, 0, 0, 0
    end
    return p
end
return Perf
