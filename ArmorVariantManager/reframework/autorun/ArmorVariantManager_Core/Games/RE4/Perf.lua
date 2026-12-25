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
    -- 单独记录面板关闭的玩家复用帧，避免首次绑定和打开面板掩盖同一窗口的偶发尖峰。
    local steady, worst, probes = {}, {}, {tree=0}
    local function reset_steady()
        steady.n, steady.sum, steady.max = 0, 0, -1
        steady.over1, steady.over2, steady.over4 = 0, 0, 0
    end
    reset_steady()
    local function sample_steady(dt)
        steady.n, steady.sum = steady.n + 1, steady.sum + dt
        if dt > 0.001 then steady.over1 = steady.over1 + 1 end
        if dt > 0.002 then steady.over2 = steady.over2 + 1 end
        if dt > 0.004 then steady.over4 = steady.over4 + 1 end
        if dt <= steady.max then return end
        steady.max, steady.at = dt, count
        steady.tree, steady.menu, steady.drift = probes.tree, probes.menu, probes.drift
        steady.rewrite = probes.rewrite
        for _, name in ipairs(sections) do worst[name] = current[name] end
    end
    function p.detail(name, startTime)
        local dt = clock() - startTime
        if name == "treeNative" or name == "treeLua" then probes.tree = probes.tree + dt
        elseif name == "menuProbe" then probes.menu = dt
        elseif name == "driftFound" or name == "driftCheck" then
            probes.drift, probes.rewrite = dt, name == "driftFound"
        end
        local stat = details[name]
        if not stat then stat = {count=0,sum=0,max=0}; details[name] = stat end
        stat.count, stat.sum = stat.count + 1, stat.sum + dt
        stat.max = math.max(stat.max, dt)
    end
    function p.begin()
        start = clock()
        last, targets = start, 0
        probes.tree, probes.menu, probes.drift, probes.rewrite = 0, 0, 0, false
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
    function p.finish(panel, reused_player)
        p.mark("panel")
        local dt = last - start
        count, sum = count + 1, sum + dt
        samples[count] = dt
        if reused_player and not panel and targets == 1 then sample_steady(dt) end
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
        if steady.n > 0 then
            emit(prefix .. ("steady ms frames=%d avg=%.3f max=%.3f over1=%d over2=%d over4=%d " ..
                "at=%d tree=%.3f probe=%.3f drift=%.3f driftFound=%s "):format(
                steady.n, steady.sum*1000/steady.n, steady.max*1000, steady.over1, steady.over2, steady.over4,
                steady.at, steady.tree*1000, steady.menu*1000, steady.drift*1000, tostring(steady.rewrite))
                .. describe(worst, 1000))
            reset_steady()
        end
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
