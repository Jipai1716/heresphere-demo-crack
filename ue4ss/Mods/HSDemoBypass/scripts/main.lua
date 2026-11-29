--[[----------------------------------------------------------------------
  HSDemoBypass — HereSphere Demo 版「暂停/中途弹窗」屏蔽
  目标样本: Steam appid 1560410 / HereSphere VR Video Player Demo
             HereSphere-Win64-Shipping.exe (UE4 4.25, 无 steam_api 校验)

  实测（本机 UE4SS.log 已验证）:
    bIsDemo 存在于 BP_HSPlayerController_C、BP_HSPlayerPawn_C、
    HSPlaybackComponent、BP_GameMode_C、BP_HSWidgetCollection_C
    弹窗 widget: /Game/UI/WBP_DemoPrompt.WBP_DemoPrompt_C（含 CloseDemoPromptButton）

  做法（不改 exe，全在内存）:
    1. bIsDemo 强制 false，DemoPopupTime / MinutesBetweenDemoPopups 拉满
    2. 拦截名字带 DemoPrompt / DemoPopup 的 UFunction（PreHook 返回 true 跳过原函数）
    3. 兜底: 弹窗根 widget 若可见 → Collapsed（不销毁，避免引用失效）
----------------------------------------------------------------------]]--

local MODNAME = "HSDemoBypass"
local HUGE = 1e9
local VIS_VISIBLE = 0
local VIS_COLLAPSED = 1

local function log(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    print("[" .. MODNAME .. "] " .. (ok and s or tostring(fmt)))
end

-- 统一调度：v4 用 ExecuteInGameThreadWithDelay，老版退回 ExecuteWithDelay / ExecuteInGameThread
local function schedule(ms, cb)
    if type(ExecuteInGameThreadWithDelay) == "function" then
        local ok = pcall(ExecuteInGameThreadWithDelay, ms, cb); if ok then return true end
    end
    if type(ExecuteWithDelay) == "function" then
        local ok = pcall(ExecuteWithDelay, ms, cb); if ok then return true end
    end
    if type(ExecuteInGameThread) == "function" then
        local ok = pcall(ExecuteInGameThread, cb); if ok then return true end
    end
    return false
end

local CANDIDATE_CLASSES = {
    "HSPlayerController", "HSPlayerPawn", "HSPlaybackComponent",
    "HSGameModeBase", "HSWidgetCollection", "HSMenuWidget",
}
local BOOL_PROPS = { "bIsDemo" }
local NUM_PROPS  = { "DemoPopupTime", "MinutesBetweenDemoPopups" }

local logged_once = {}
local function once(key, fmt, ...)
    if logged_once[key] then return end
    logged_once[key] = true
    log(fmt, ...)
end

local function is_template(name)
    return name:find("Default__", 1, true) ~= nil
        or name:find("WidgetArchetype", 1, true) ~= nil
end

local function harden(obj)
    if obj == nil then return end
    local ok, name = pcall(function() return obj:GetFullName() end)
    if not ok or type(name) ~= "string" or is_template(name) then return end

    for _, p in ipairs(BOOL_PROPS) do
        local ok2, cur = pcall(function() return obj[p] end)
        if ok2 and type(cur) == "boolean" and cur ~= false then
            pcall(function() obj[p] = false end)
            once("bool:" .. name, "bIsDemo -> false @ %s", name)
        end
    end
    for _, p in ipairs(NUM_PROPS) do
        local ok2, cur = pcall(function() return obj[p] end)
        if ok2 and type(cur) == "number" and cur < HUGE then
            pcall(function() obj[p] = HUGE end)
            once("num:" .. p .. name, "%s -> %g @ %s", p, HUGE, name)
        end
    end
end

-- 1) 已知类扫描
local function sweep()
    for _, cls in ipairs(CANDIDATE_CLASSES) do
        local ok, objs = pcall(FindAllOf, cls)
        if ok and objs then
            for _, o in pairs(objs) do harden(o) end
        end
    end
end

-- 1b) 宽扫：所有含 HS / GameMode / WidgetCollection 的类实例（抓 BP_ 前缀的子类）
local function broad_sweep()
    local ok, classes = pcall(FindAllOf, "Class")
    if not ok or not classes then
        log("broad sweep: FindAllOf('Class') unavailable")
        return
    end
    local touched = 0
    for _, c in pairs(classes) do
        local ok2, cname = pcall(function() return c:GetFName():ToString() end)
        if ok2 and type(cname) == "string"
            and (cname:find("HS") or cname:find("GameMode") or cname:find("GameInstance")) then
            local ok3, insts = pcall(FindAllOf, cname)
            if ok3 and insts then
                for _, o in pairs(insts) do harden(o); touched = touched + 1 end
            end
        end
    end
    log("broad sweep done, %d instances touched", touched)
end

-- 2) 新对象通知
for _, cls in ipairs(CANDIDATE_CLASSES) do
    pcall(function()
        NotifyOnNewObject("/Script/HereSphere." .. cls, function(o) harden(o) end)
    end)
end

-- 3) UFunction 拦截
local BLOCK_CLASSES = { "HSPlayerController", "HSPlayerPawn", "HSPlaybackComponent",
                        "HSMenuWidget", "HSWidgetCollection" }
local BLOCK_FUNCS   = { "ShowDemoPrompt", "SetDemoPromptCountdown" }
local hooked = 0
for _, c in ipairs(BLOCK_CLASSES) do
    for _, f in ipairs(BLOCK_FUNCS) do
        local ok, rv = pcall(RegisterHook, "/Script/HereSphere." .. c .. ":" .. f, function()
            once("hook:" .. c .. f, "blocked %s:%s", c, f)
            return true
        end)
        if ok and rv == true then hooked = hooked + 1 end
    end
end
log("precise hooks: %d registered", hooked)

if type(RegisterProcessEventPreCallback) == "function" then
    RegisterProcessEventPreCallback(function(self, function_obj, params)
        local ok, full = pcall(function() return function_obj:GetFullName() end)
        if ok and type(full) == "string" and (full:find("DemoPrompt") or full:find("DemoPopup")) then
            once("pe:" .. full, "blocked(ProcessEvent) %s", full)
            return true
        end
        return false
    end)
    log("ProcessEvent filter active")
else
    log("RegisterProcessEventPreCallback unavailable")
end

-- 4) 兜底：只处理弹窗根 widget（不要动按钮等子控件）
local ROOT_WIDGET = "WBP_DemoPrompt_C"
local function close_popups()
    local ok, widgets = pcall(FindAllOf, "UserWidget")
    if not ok or not widgets then return end
    for _, w in pairs(widgets) do
        local ok2, n = pcall(function() return w:GetFullName() end)
        if ok2 and type(n) == "string"
            and n:find(ROOT_WIDGET, 1, true)
            and not n:find(":", 1, true)              -- 根对象没有 :WidgetTree 后缀
            and not is_template(n) then
            local vis
            local okv = pcall(function() vis = w:GetVisibility() end)
            if okv and vis == VIS_VISIBLE then
                pcall(function() w:SetVisibility(VIS_COLLAPSED) end)
                once("hide:" .. n, "popup visible -> Collapsed: %s", n)
            end
        end
    end
end

-- 5) 诊断：列出 demo 相关 UFunction 的真实所属类
local function diagnose()
    local ok, funcs = pcall(FindAllOf, "Function")
    if not ok or not funcs then
        log("DIAG: FindAllOf('Function') unavailable")
        return
    end
    local n = 0
    for _, f in pairs(funcs) do
        local ok2, full = pcall(function() return f:GetFullName() end)
        if ok2 and type(full) == "string"
            and (full:find("DemoPrompt") or full:find("DemoPopup") or full:find("Demo")) then
            log("DIAG func: %s", full)
            n = n + 1
        end
    end
    log("DIAG done, %d demo functions", n)
end

-- 6) 守护循环
local function guard()
    pcall(sweep)
    pcall(close_popups)
end

local scheduled = false
if type(LoopInGameThreadWithDelay) == "function" then
    pcall(function() LoopInGameThreadWithDelay(700, guard) end); scheduled = true
elseif type(LoopAsync) == "function" then
    pcall(function() LoopAsync(700, guard) end); scheduled = true
end

pcall(sweep)
schedule(1500, diagnose)
schedule(2500, broad_sweep)
schedule(4000, guard)
schedule(10000, guard)

log("loaded (loop=%s)", tostring(scheduled))
