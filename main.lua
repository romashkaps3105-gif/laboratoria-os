------------------------------------------------------------------------------------------------
-- «Лаборатория» — приложение для MineOS
-- Папка: /Applications/Lab.app/Main.lua
------------------------------------------------------------------------------------------------

local GUI           = require("GUI")
local buffer        = require("doubleBuffering")
local component     = require("component")
local event         = require("event")
local filesystem    = require("filesystem")
local serialization = require("serialization")

-- Совместимость: в новых версиях MineOS библиотека называется System, в старых — MineOSInterface
local ok, system = pcall(require, "System")
if not ok then
  system = require("MineOSInterface")
end

------------------------------------------------------------------------------------------------
-- Конфигурация и журнал
------------------------------------------------------------------------------------------------

local configPath = "/Lab.cfg"
local logPath    = "/Journal.txt"

local config = { refreshInterval = 2, redstone = {} }
if filesystem.exists(configPath) then
  local okData, data = pcall(serialization.unserialize, filesystem.read(configPath))
  if okData and type(data) == "table" then
    for key, value in pairs(data) do config[key] = value end
  end
end

local function saveConfig()
  filesystem.write(configPath, serialization.serialize(config))
end

local journal = {}

local function addLog(message)
  table.insert(journal, os.date("%H:%M:%S") .. "  " .. message)
  if #journal > 200 then table.remove(journal, 1) end

  local file = io.open(logPath, "a")
  if file then
    file:write("[" .. os.date("%H:%M:%S") .. "] " .. message .. "\n")
    file:close()
  end
end

------------------------------------------------------------------------------------------------
-- Опрос устройств лаборатории
------------------------------------------------------------------------------------------------

local function deviceReadings(proxy)
  local readings = {}

  local okEnergy, energy = pcall(function() return proxy.getEnergyStored() end)
  if okEnergy and type(energy) == "number" then
    local line = "энергия: " .. tostring(math.floor(energy))
    local okMax, maxEnergy = pcall(function() return proxy.getMaxEnergyStored() end)
    if okMax and type(maxEnergy) == "number" then
      line = line .. "/" .. tostring(math.floor(maxEnergy))
    end
    readings[#readings + 1] = line
  end

  local okTemp, temp = pcall(function() return proxy.getTemperature() end)
  if okTemp and type(temp) == "number" then
    readings[#readings + 1] = "температура: " .. string.format("%.1f", temp)
  end

  return readings
end

local function scanDevices()
  local devices = {}
  for address, compType in component.list() do
    local proxy = component.proxy(address)
    devices[#devices + 1] = {
      address  = address,
      type     = compType,
      readings = proxy and deviceReadings(proxy) or {},
    }
  end
  return devices
end

------------------------------------------------------------------------------------------------
-- Окно и вкладки
------------------------------------------------------------------------------------------------

local mainContainer, window = system.addWindow(GUI.tabbedWindow(1, 1, 110, 32))
local tabBar = window.tabBar

local layout = window:addChild(GUI.layout(
  1, tabBar.height + 1,
  window.width, window.height - tabBar.height,
  1, 1
))

local currentTab   = 1
local overviewText = nil
local logText      = nil
local refreshLogText -- объявление заранее, чтобы видеть его из вкладки управления

local function rebuild(method)
  layout:deleteChildren()
  overviewText, logText = nil, nil
  method()
  mainContainer:draw()
  buffer.draw()
end

------------------------------------------------------------------------------------------------
-- Вкладка «Обзор»
------------------------------------------------------------------------------------------------

local function drawOverview()
  local header = layout:addChild(GUI.label(1, 1, layout.width, 1, 0x2D2D2D, "Устройства лаборатории"))
  header:setAlignment(GUI.alignment.horizontal.center, GUI.alignment.vertical.top)

  local lines = {}
  local devices = scanDevices()

  if #devices == 0 then
    lines[1] = "Устройства не найдены. Поставьте адаптер вплотную к машинам."
  else
    for i = 1, #devices do
      local device = devices[i]
      local line = device.type .. "  (" .. device.address:sub(1, 8) .. ")"
      if #device.readings > 0 then
        line = line .. "  —  " .. table.concat(device.readings, ", ")
      end
      lines[#lines + 1] = line
    end
  end

  overviewText = layout:addChild(GUI.text(1, 1, layout.width, 20, 0x0, table.concat(lines, "\n")))

  local button = layout:addChild(GUI.roundedButton(1, 1, 30, 3, 0xBBBBBB, 0xFFFFFF, 0x999999, 0xFFFFFF, "Обновить"))
  button.onTouch = function()
    rebuild(drawOverview)
  end
end

------------------------------------------------------------------------------------------------
-- Вкладка «Управление» (красный камень)
------------------------------------------------------------------------------------------------

local sideNames = {
  [0] = "Низ",  [1] = "Верх", [2] = "Задняя сторона",
  [3] = "Передняя сторона", [4] = "Право", [5] = "Лево",
}

local function drawControls()
  local header = layout:addChild(GUI.label(1, 1, layout.width, 1, 0x2D2D2D, "Сигналы на шести сторонах"))
  header:setAlignment(GUI.alignment.horizontal.center, GUI.alignment.vertical.top)

  if not component.isAvailable("redstone") then
    layout:addChild(GUI.text(1, 1, layout.width, 1, 0xCC4C4C,
      "Redstone-карта не найдена — вставьте её в компьютер."))
    return
  end

  local redstone = component.redstone

  for side = 0, 5 do
    local state = config.redstone[side + 1] or false
    local switch = layout:addChild(GUI.switch(
      1, 1, 40, 0xE1E1E1, 0x66DB80, 0xE1E1E1, sideNames[side], 0x0, state))

    switch.onStateChanged = function()
      config.redstone[side + 1] = switch.state
      redstone.setOutput(side, switch.state and 15 or 0)
      saveConfig()
      addLog("Сигнал «" .. sideNames[side] .. "»: " .. (switch.state and "включён" or "выключен"))
      if currentTab == 3 then
        refreshLogText()
      end
    end
  end
end

------------------------------------------------------------------------------------------------
-- Вкладка «Журнал»
------------------------------------------------------------------------------------------------

local function drawJournal()
  local header = layout:addChild(GUI.label(1, 1, layout.width, 1, 0x2D2D2D, "Журнал событий лаборатории"))
  header:setAlignment(GUI.alignment.horizontal.center, GUI.alignment.vertical.top)

  logText = layout:addChild(GUI.text(
    1, 1, layout.width, 20, 0x0,
    #journal > 0 and table.concat(journal, "\n") or "Журнал пуст."))

  local clearButton = layout:addChild(GUI.roundedButton(
    1, 1, 30, 3, 0xBBBBBB, 0xFFFFFF, 0x999999, 0xFFFFFF, "Очистить журнал"))

  clearButton.onTouch = function()
    journal = {}
    filesystem.remove(logPath)
    addLog("Журнал очищен")
    rebuild(drawJournal)
  end
end

refreshLogText = function()
  if logText then
    logText.text = #journal > 0 and table.concat(journal, "\n") or "Журнал пуст."
    mainContainer:draw()
    buffer.draw()
  end
end

------------------------------------------------------------------------------------------------
-- Навигация и автобновление
------------------------------------------------------------------------------------------------

local tabs = {
  { name = "Обзор",     draw = drawOverview  },
  { name = "Управление", draw = drawControls },
  { name = "Журнал",    draw = drawJournal   },
}

for i = 1, #tabs do
  tabBar:addItem(tabs[i].name).onTouch = function()
    currentTab = i
    rebuild(tabs[i].draw)
  end
end

rebuild(tabs[1].draw)
addLog("Приложение «Лаборатория» запущено")

local function update()
  if currentTab == 1 and overviewText then
    local devices = scanDevices()
    local lines = {}
    for i = 1, #devices do
      local device = devices[i]
      local line = device.type .. "  (" .. device.address:sub(1, 8) .. ")"
      if #device.readings > 0 then
        line = line .. "  —  " .. table.concat(device.readings, ", ")
      end
      lines[#lines + 1] = line
    end
    if #lines == 0 then lines[1] = "Устройства не найдены." end
    overviewText.text = table.concat(lines, "\n")
    mainContainer:draw()
  end
end

event.timer(config.refreshInterval, update, math.huge)
