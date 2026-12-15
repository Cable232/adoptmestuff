-- Discord Bridge
-- Make sure SERVER_URL and API_KEY match your 'discord-bot/config.json'.

local SERVER_URL = "http://localhost:3000" -- Change to your VPS IP if running remotely
local API_KEY = "API_KEY_V205"
local HEARTBEAT_INTERVAL = 5 -- Interval in seconds to poll for Discord commands (no embed sent)
local STATS_LOG_INTERVAL = 300 -- Post a stats embed every 5 minutes (300 seconds)

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")

local LocalPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()

local httpRequest = (syn and syn.request)
    or (http and http.request)
    or http_request
    or request
    or (fluxus and fluxus.request)

if not httpRequest then
    warn("[DISCORD BRIDGE] No supported HTTP request function found in this executor environment!")
    return
end

-- Resolve PlaceId to actual Game Name
local gameName = string.format("Place %d", game.PlaceId)
local infoSuccess, productInfo = pcall(function()
    return MarketplaceService:GetProductInfo(game.PlaceId)
end)
if infoSuccess and productInfo and productInfo.Name then
    gameName = productInfo.Name
end

print(string.format("[DISCORD BRIDGE] Initializing connection for %s (UserId: %d) in %s...", LocalPlayer.Name, LocalPlayer.UserId, gameName))

local sessionStartTime = os.time()
local initialBucks = nil
local lastBucks = nil
local totalBucksEarned = 0
local lastPeriodicBucks = nil

local initialGingerbread = nil
local lastGingerbread = nil
local totalGingerbreadEarned = 0
local lastPeriodicGingerbread = nil

local function formatNumber(number)
    local formatted = tostring(math.floor(tonumber(number) or 0))
    while true do
        local result, count = formatted:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
        formatted = result
        if count == 0 then
            break
        end
    end
    return formatted
end

local function parseGuiNumber(textValue)
    if textValue == nil then
        return nil
    end
    local cleaned = tostring(textValue):gsub(",", ""):gsub("[^%d%-]", "")
    return tonumber(cleaned)
end

local function getBucks()
    local success, value = pcall(function()
        local playerGui = LocalPlayer:WaitForChild("PlayerGui", 5)
        local bucksApp = playerGui and playerGui:FindFirstChild("BucksIndicatorApp")
        local indicator = bucksApp and bucksApp:FindFirstChild("CurrencyIndicator")
        local container = indicator and indicator:FindFirstChild("Container")
        local amountLabel = container and container:FindFirstChild("Amount")

        if not amountLabel then
            return nil
        end

        return parseGuiNumber(amountLabel.Text)
    end)

    if success then
        return value
    end

    return nil
end

local function getGingerbread()
    local success, value = pcall(function()
        local playerGui = LocalPlayer:WaitForChild("PlayerGui", 5)
        local altApp = playerGui and playerGui:FindFirstChild("AltCurrencyIndicatorApp")
        local indicator = altApp and altApp:FindFirstChild("CurrencyIndicator")
        local container = indicator and indicator:FindFirstChild("Container")
        local amountLabel = container and container:FindFirstChild("Amount")

        if not amountLabel then
            return nil
        end

        return parseGuiNumber(amountLabel.Text)
    end)

    if success then
        return value
    end

    return nil
end

local function getUptime()
    local seconds = math.max(0, os.time() - sessionStartTime)
    local hours = math.floor(seconds / 3600)
    local minutes = math.floor((seconds % 3600) / 60)
    local remainingSeconds = seconds % 60

    if hours > 0 then
        return string.format("%dh %dm %ds", hours, minutes, remainingSeconds)
    elseif minutes > 0 then
        return string.format("%dm %ds", minutes, remainingSeconds)
    end

    return string.format("%ds", remainingSeconds)
end

local function buildStats()
    local bucks = getBucks()
    local gingerbread = getGingerbread()

    if bucks ~= nil then
        if initialBucks == nil then
            initialBucks = bucks
        end

        if lastBucks ~= nil and bucks > lastBucks then
            totalBucksEarned = totalBucksEarned + (bucks - lastBucks)
        end

        lastBucks = bucks
    end

    if gingerbread ~= nil then
        if initialGingerbread == nil then
            initialGingerbread = gingerbread
        end

        if lastGingerbread ~= nil and gingerbread > lastGingerbread then
            totalGingerbreadEarned = totalGingerbreadEarned + (gingerbread - lastGingerbread)
        end

        lastGingerbread = gingerbread
    end

    return {
        ["Game"] = gameName,
        ["Bucks"] = bucks ~= nil and formatNumber(bucks) or "Unavailable",
        ["Bucks Earned"] = formatNumber(totalBucksEarned),
        ["Starting Bucks"] = initialBucks ~= nil and formatNumber(initialBucks) or "Unavailable",
        ["Gingerbread"] = gingerbread ~= nil and formatNumber(gingerbread) or "Unavailable",
        ["Gingerbread Earned"] = formatNumber(totalGingerbreadEarned),
        ["Starting Gingerbread"] = initialGingerbread ~= nil and formatNumber(initialGingerbread) or "Unavailable",
        ["Uptime"] = getUptime()
    }, bucks, gingerbread
end

local function sendChat(message)
    if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
        local textChannels = TextChatService:FindFirstChild("TextChannels")
        if textChannels then
            local rbxGeneral = textChannels:FindFirstChild("RBXGeneral")
            if rbxGeneral then
                rbxGeneral:SendAsync(message)
                return
            end
        end
    end

    local chatEvents = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
    if chatEvents then
        local sayMsg = chatEvents:FindFirstChild("SayMessageRequest")
        if sayMsg then
            sayMsg:FireServer(message, "All")
            return
        end
    end

    warn("[DISCORD BRIDGE] Could not locate in-game chat event to send:", message)
end

local function executeCommand(cmd)
    if not cmd or not cmd.action then
        return
    end

    print(string.format("[DISCORD BRIDGE] Executing action: %s", cmd.action))

    if cmd.action == "rejoin" then
        TeleportService:Teleport(game.PlaceId, LocalPlayer)

    elseif cmd.action == "say" and cmd.payload then
        sendChat(tostring(cmd.payload))

    elseif cmd.action == "exec" and cmd.payload then
        local func, err = loadstring(tostring(cmd.payload))
        if func then
            task.spawn(func)
        else
            warn("[DISCORD BRIDGE] Failed to compile !exec code:", err)
        end
    end
end

local function postHeartbeat(statusText, messageText, extraData)
    local payload = {
        username = LocalPlayer.Name,
        userId = LocalPlayer.UserId,
        placeId = game.PlaceId,
        gameName = gameName,
        jobId = game.JobId,
        status = statusText or "Online",
        message = messageText or nil,
        data = extraData or nil
    }

    local success, response = pcall(function()
        return httpRequest({
            Url = SERVER_URL .. "/api/heartbeat",
            Method = "POST",
            Headers = {
                ["Content-Type"] = "application/json",
                ["Authorization"] = "Bearer " .. API_KEY
            },
            Body = HttpService:JSONEncode(payload)
        })
    end)

    if success and response and response.StatusCode == 200 then
        local decodeSuccess, data = pcall(function()
            return HttpService:JSONDecode(response.Body)
        end)

        if decodeSuccess and data and data.command then
            executeCommand(data.command)
        end

        return true
    end

    if not success then
        warn("[DISCORD BRIDGE] Heartbeat request failed:", response)
    elseif response then
        warn("[DISCORD BRIDGE] Heartbeat rejected:", response.StatusCode, response.Body)
    end

    return false
end

local function sendDisconnect(reason)
    pcall(function()
        return httpRequest({
            Url = SERVER_URL .. "/api/disconnect",
            Method = "POST",
            Headers = {
                ["Content-Type"] = "application/json",
                ["Authorization"] = "Bearer " .. API_KEY
            },
            Body = HttpService:JSONEncode({
                username = LocalPlayer.Name,
                gameName = gameName,
                reason = reason or "Script stopped or player left"
            })
        })
    end)
end

getgenv().DiscordDisconnect = sendDisconnect

pcall(function()
    game:BindToClose(function()
        sendDisconnect("Game closing")
    end)
end)

-- Call this from other scripts to send a custom event to the account's Discord channel.
getgenv().DiscordLog = function(status, message, data)
    task.spawn(function()
        postHeartbeat(status, message, data)
    end)
end

-- Initial connection and account information.
task.spawn(function()
    task.wait(1)

    local stats, currentBucks, currentGingerbread = buildStats()
    lastPeriodicBucks = currentBucks
    lastPeriodicGingerbread = currentGingerbread
    stats["Display Name"] = LocalPlayer.DisplayName
    stats["Account Age"] = string.format("%d days", LocalPlayer.AccountAge)

    local ok = postHeartbeat(
        "Ready",
        string.format("Account connected in **%s** (`%d`).", gameName, game.PlaceId),
        stats
    )

    if ok then
        print("[DISCORD BRIDGE] Successfully connected to Discord bot bridge!")
    else
        warn("[DISCORD BRIDGE] Initial connection to bridge server failed. Will retry in background.")
    end
end)

-- Silent heartbeat: polls for Discord commands & updates backend state without sending Discord embeds.
task.spawn(function()
    while true do
        task.wait(HEARTBEAT_INTERVAL)

        pcall(function()
            local stats = buildStats()
            postHeartbeat("Heartbeat", nil, stats)
        end)
    end
end)

-- Periodic embed log: sends a clean summary embed every 5 minutes.
task.spawn(function()
    while true do
        task.wait(STATS_LOG_INTERVAL)

        pcall(function()
            local stats, currentBucks, currentGingerbread = buildStats()

            if currentBucks ~= nil and lastPeriodicBucks ~= nil then
                local bucksDiff = currentBucks - lastPeriodicBucks
                local bucksSign = bucksDiff >= 0 and "+" or "-"
                stats["Bucks 5m Change"] = string.format("%s%s", bucksSign, formatNumber(math.abs(bucksDiff)))
            end
            lastPeriodicBucks = currentBucks

            if currentGingerbread ~= nil and lastPeriodicGingerbread ~= nil then
                local gbDiff = currentGingerbread - lastPeriodicGingerbread
                local gbSign = gbDiff >= 0 and "+" or "-"
                stats["Gingerbread 5m Change"] = string.format("%s%s", gbSign, formatNumber(math.abs(gbDiff)))
            end
            lastPeriodicGingerbread = currentGingerbread

            postHeartbeat(
                "Account Stats",
                string.format("5-minute update for **%s**.", gameName),
                stats
            )
        end)
    end
end)
