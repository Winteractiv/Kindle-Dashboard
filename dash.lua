-- Kindle dashboard: time, weather, downtown 4/5/6 at 110 St, 6 alerts
package.path = "/mnt/us/koreader/?.lua;" .. package.path
require("setupkoenv")
local json = require("rapidjson")

local FBINK = "/mnt/us/koreader/fbink"
local STOP = "623S" -- 110 St, downtown
local BASE = "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/"
local TRAINS = BASE .. "nyct%2Fgtfs"
local ALERTS = BASE .. "camsys%2Fsubway-alerts.json"
local WEATHER = "https://api.open-meteo.com/v1/forecast?latitude=40.795"
  .. "&longitude=-73.94&current=temperature_2m&temperature_unit=fahrenheit"
  .. "&hourly=temperature_2m,precipitation_probability,weather_code"
  .. "&forecast_days=2&timeformat=unixtime&timezone=America%2FNew_York"
local WX_ALERTS = "https://api.weather.gov/alerts/active?point=40.795,-73.94"

local function fetch(url)
  local path = "/tmp/dash_download"
  os.remove(path)
  local ok = os.execute("curl -sf -m 20 -A kindle-dashboard -o " .. path .. " '" .. url .. "'")
  local f = (ok == 0 or ok == true) and io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

-- Minimal Protocol Buffers reader
local function varint(s, i)
  local n, mult = 0, 1
  while true do
    local b = s:byte(i)
    i = i + 1
    n = n + (b % 128) * mult
    if b < 128 then return n, i end
    mult = mult * 128
  end
end

-- Calls fn(field_number, value) for each field in a message
local function fields(s, fn)
  local i = 1
  while i <= #s do
    local key, value
    key, i = varint(s, i)
    local field, kind = math.floor(key / 8), key % 8
    if kind == 0 then
      value, i = varint(s, i)
    elseif kind == 2 then
      local len
      len, i = varint(s, i)
      value = s:sub(i, i + len - 1)
      i = i + len
    elseif kind == 1 then
      i = i + 8
    elseif kind == 5 then
      i = i + 4
    else
      error("unexpected data in train feed")
    end
    fn(field, value)
  end
end

local function arrivals(feed, now)
  local times = {}
  fields(feed, function(f, entity)
    if f ~= 2 then return end
    fields(entity, function(f2, update)
      if f2 ~= 3 then return end -- trip_update
      local route, stops = nil, {}
      fields(update, function(f3, v)
        if f3 == 1 then
          fields(v, function(f4, x) if f4 == 5 then route = x end end)
        elseif f3 == 2 then
          stops[#stops + 1] = v
        end
      end)
      if not ({["4"] = 1, ["5"] = 1, ["6"] = 1, ["6X"] = 1})[route] then return end
      for _, stop in ipairs(stops) do
        local id, arrive, depart
        fields(stop, function(f4, v)
          if f4 == 4 then
            id = v
          elseif f4 == 2 or f4 == 3 then
            fields(v, function(f5, t)
              if f5 == 2 then
                if f4 == 2 then arrive = t else depart = t end
              end
            end)
          end
        end)
        local t = arrive or depart
        if id == STOP and t and t >= now - 30 then
          times[#times + 1] = { t = t, route = route }
        end
      end
    end)
  end)
  table.sort(times, function(a, b) return a.t < b.t end)
  return times
end

local function is_active(alert, now)
  local periods = alert.active_period
  if not periods or #periods == 0 then return true end
  for _, p in ipairs(periods) do
    local start, stop = tonumber(p.start) or 0, tonumber(p["end"]) or 0
    if start <= now and (stop == 0 or now <= stop) then return true end
  end
  return false
end

local function six_alerts(text, now)
  local out, seen = {}, {}
  for _, entity in ipairs(json.decode(text).entity) do
    local alert = entity.alert
    if alert and is_active(alert, now) then
      local affects = false
      for _, e in ipairs(alert.informed_entity or {}) do
        if e.route_id == "6" or e.route_id == "6X" then affects = true end
      end
      if affects and alert.header_text then
        for _, t in ipairs(alert.header_text.translation) do
          if t.language == "en" and not seen[t.text] then
            seen[t.text] = true
            out[#out + 1] = t.text
          end
        end
      end
    end
  end
  return out
end

-- Weather icons (small PNGs stored as text)
local ICONS = {
  sun = "iVBORw0KGgoAAAANSUhEUgAAACgAAAAoCAAAAACpleexAAACg0lEQVR42o2Vz2oUQRDGv+6Z3bBrLivEgweJBxVCgkaTiPEggahPIAgmbDzMvoDeFNwnSO4GIeBTrGACHvWoxKNBPLpL/iwImar6PMxMprOZQPrUVH9UV1f9qtoRF1vxqIHu4x5WJ+nOHIws5V2gRxm1Fx6JExeXY9RLP4U9Li4s71BBGbgrjjwAwNzQWPEs0obOSiH94WLbWa70UZT7p7n24qFn8Riz/jSQUIyk8j7wiULShAkw3TcrHsOx2R+NTbw3ODg8bGICDiCjzmbj3+xYFiVJGpmggQ7VynyYsoMGEtJIMsujCRM00RalpkpShCptNIuACiFN2AHWVYXkYCCkiq4DnUJXCGnKtQ2q8vvrhVZr6mWPFG6slcGclNCMFGO3KMrzPtPMOiIkVcUSuNg75+MI839NtDwNoRB2US9qWceyhkkANU3TNE2Fyt1aVNa8hi0KVUREREOPKV+FeEZuTjXE7MuONzhOtr3s5ABkoODnn2vc23ME0LoDvsnsC+SghZBrj8/k22z/iD6EykYoM8CKXYwntexqsHnlwAVQsn4VuLUUKSKdC3tG2HbBY7y7cVzmmx6WJwBAO4Q84ouaOlq2cDrhz8q2inF9/3TCyxKKDuZRixzgfA2tb0yrSmhGpuw/BeA9gJtfeVwFRYZZSn54cAmIp97t87gKswJcMfL39vaukGkVuGUrWH4gVtUKZ5vLKpvLdLiKBhKqkcZf3e5WrkzQwOpQrRCGA0DYA+5RRwdAfvXBzEoejHAnjpepeegrMwdhXyuPNE+ZcBtYyoQ006N8m1HgOV45jx3ceE5ijosLBqmL4M8dpCHaqeIo8HnesHeYeIzbODPr3UW/j/82YSMki50XtgAAAABJRU5ErkJggg==",
  cloud = "iVBORw0KGgoAAAANSUhEUgAAACgAAAAoCAAAAACpleexAAABrElEQVR42tVUsYoUURCs7p65hRPURTg5UzXS1BMTM4ON/AOFw+jkgvuD+w4jMRAFEzHZ4MRcRFAEFc0EQdDV5RDZ3dddBrPLzYxvZw21w35Fv67q7hLi70Lx7wOLTI6ArAbSxQC6tv6SljxuwK8JTgKu0lHRbfrg8YtDnL968yLYQLIeicML8/za7phee2oAZ7wDmKmIFsDWiJEHJt6F2aL5EpcOPXJAj4/rda4lbjPlgIk3GtzEirdHbaJW8F2vrci2TxfPi6+YZnIw0YaqgaGW4Y1ZhxS90dOW+oHR/U9qXtMxcXbv+qncLhy7dlCJhAr38jJymwAFsBdpDnQ+76MwyVUUK7DPRIKM+LyRXbeF8vKMiSATb6HsWFnDgIlg8PtpkQ6gSP8rQxF4/UW6jpby4w1CAUxX3QunFf/jKy6MdgIAGZOzop09bv5kKBBr27Qu1hysu4AMn1xBuZS3af9DOEEy4tsWUJhkQgvg0XwypHO821tW8cxDJpKVghS8fzJ85X8SOTfY2Qg9MgCGAWOCbXvoV55Qc4oIzWlEn29VfXi5Ocoy7/mvrfk3ZQ9LiKaddW4AAAAASUVORK5CYII=",
  rain = "iVBORw0KGgoAAAANSUhEUgAAACgAAAAoCAAAAACpleexAAACnklEQVR42oWUS2xNURSG/7X3ubdJNaVEq2ImHSFMUBMDr6Q6MDFGhAkxMDMUQ0xFIhJNE6KJiHhEQxtNiIQI8Ugo0gHqrdzUrdx79lq/wbm9Pee4rTXajy9r7/XvvX4hskEVD1Cdy65LDlQP/KlgAaBO0htRnqtevPJoEl0b96wEMyTTETi4orZePFSiprYyYMwzgPdOxEXAuglaYzCwD95PX76AtZNqjUC1t83pWgs4yNAIDNyVqU189HLmmkglfNWUV2SvVqe3p49iiGWo4jKqGgZdwTSZ1ECTqGliOKe+YeLCe+c1pWNg3L9jERrEvK1DiUhIuMfrAci/nANw2EINVD5sQ+SlUUbxEY4ykCDNPrbn3zyNFuQOA0EG7kMBs4dHDwNB488OkTlAkbbvNAfDsy/5X5n9yvLrBcwBqOI/wWpSf6v7D+fnAyCtslzcnHfsLNMcYMW99HNVzZ5mFZCmlQ0ozFq3d21vTAmSZj/WAZGXBuEi4FLtZUhl6VDTbBmXDjCQTBSkYPTa4BMTCig0BwgoBtfVc6Dd3IwB0DygUxUvFLrmsnpCWCz8Xph4QqqvNQ53fyfD8v3a2runZGy5njF+ipYcmVKN9SpWndVgVTuMbSOm2Z6B4rZ+HmmCE3dZno85SqQ3cSvUv0H9aN0EGWBs/LoYLWPUwGEnq4Pl2lU5GqFzkhbzHNBLZeAu4CTjHBjzBLCbgcpeQZ/FxlIniq/qDlDPqN3ADQbjx1a0fqIFuw7p1rxTKN8U0VGixewHtlMZuAc4Xj95Gox5DNjPQOUW4Dxj4/d2NL/Oe49ZeZmPHjAon8InNZ2C701ZaaIj8aFVl66hJ9+26+YWFYfxou6k5a3ZWB3op5LGb6fvJYPR4+Mpy529/7JWj7+jbq0nTggBLgAAAABJRU5ErkJggg==",
  snow = "iVBORw0KGgoAAAANSUhEUgAAACgAAAAoCAAAAACpleexAAACcElEQVR42oVVv08UQRh9M7N7GEjQixGUwgaxUSsRNSRcZUEs7g8QjBIrDYUdFcFGEwtrY2UojCQWGgopINb+iIloogY6EqJRz7sgP+525nsWs8ft7i3wun3z9tvvvZn5VhFp0CkD0Gmd5lVG6AywXccRwGmVXAiyusbzlx82MDBy4yyYUjIJy4UzMV+YrNElllLCiE8AY7RSOgCGKpR8oeVTGNNsPsSFDSd5QiernUmvIe7Q5gktr6e8KRN8bbWJRMFvHdlEJlyjudz8FG2kFus6lapgQYfi/EMsFBV0VJYy6Qsqz9a0cYkcLaPZ8lHkoOvKog8JXvfxIgDVrtMA7oqNhY7vigiMyquoTIAZWhKkyHpPds+T0lC9oSVIy1sIsTcMRmkJCv/2KrWPUKnib4qGYPln9lSmj7KqfoFoAA0cADa8/259gM4cBkBKvV/pfXs8sUnRgBQmaPZzzdFOp0CKq19GuKdvo4sr4giSIn+GgMCoHOgAeBHvDOlYm+zYq2LfHC1JnyAVvs8vfHLtRk6N3u4R3RoAFAPUJBu8YtHPhMSkcFEhLyPH+FQlalABqYrKb1zqKpArU+rBeI3Y9QusTOkH4zVhcqREvI9Hvce2REjrKC5Nta6rbK4NQL/aivxTOxULHUuq04SF7grt9uP5+shriVqUkKSZ8X27c5//ybXycEFvlZZ/zZbOO7NL+VvXHCdzGOu6SrK++RAobWwziilJjRRn54cbN/t/WC6hS5tuTLMeU2kzJMnqDh1Xp8vAyXtLfjxVdzIVSeffFLL/ePnQW9pdyiNIJE8oQKqXBsdOvx9MULl/BY/1vjbqP1qfSAxrB00eAAAAAElFTkSuQmCC",
}

local function unbase64(s)
  local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  local out, bits, n = {}, 0, 0
  for c in s:gmatch("[%w+/]") do
    bits = bits * 64 + chars:find(c, 1, true) - 1
    n = n + 6
    if n >= 8 then
      n = n - 8
      out[#out + 1] = string.char(math.floor(bits / 2 ^ n))
      bits = bits % 2 ^ n
    end
  end
  return table.concat(out)
end

local function icon_for(code)
  if not code then return "cloud" end
  if (code >= 71 and code <= 77) or code == 85 or code == 86 then return "snow" end
  if code >= 51 then return "rain" end
  if code <= 1 then return "sun" end
  return "cloud"
end

local function draw_icon(name, x, y)
  local path = "/tmp/icon_" .. name .. ".png"
  local f = io.open(path, "wb")
  f:write(unbase64(ICONS[name]))
  f:close()
  os.execute(string.format("%s -q -b -X %d -Y %d -g file=%s", FBINK, x, y, path))
end

local function wrap(text, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    if line ~= "" and #line + #word + 1 > width then
      lines[#lines + 1] = line
      line = word
    else
      line = line == "" and word or line .. " " .. word
    end
  end
  lines[#lines + 1] = line
  return lines
end

local function quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local FONTS = "/mnt/us/koreader/fonts/noto/NotoSans-"

-- Draw text in a box, without refreshing yet
local function draw(text, px, top, opts)
  opts = opts or {}
  local font = FONTS .. (opts.bold and "Bold" or "Regular") .. ".ttf"
  os.execute(string.format(
    "%s -q -b %s -t regular=%s,px=%d,top=%d,left=%d,right=%d -- %s",
    FBINK, opts.left and "" or "-m", font, px, top,
    opts.left or opts.from or 0, opts.right or 0, quote(text)))
end

-- Fetch everything first, so the screen is only blank briefly
local weather, feed, alert_text = fetch(WEATHER), fetch(TRAINS), fetch(ALERTS)
local now = os.time()

local wx_text = fetch(WX_ALERTS)
local ok_wx, wx = pcall(json.decode, weather or "")
if not (ok_wx and type(wx) == "table" and wx.current and wx.hourly) then wx = nil end
local temp = wx and wx.current.temperature_2m

os.execute(FBINK .. " -q -b -c")
local DEG = "\194\176"
local bold = { bold = true }

draw((os.date("%I:%M %p", now):gsub("^0", "")), 108, 0, bold)
draw(os.date("%A, %B %d", now), 34, 112)
draw(temp and string.format("%.0f%sF", temp, DEG) or "--", 54, 148, bold)

local ok_a, warnings = pcall(function()
  local names, seen = {}, {}
  for _, f in ipairs(json.decode(wx_text).features) do
    local event = f.properties.event
    if not seen[event] then
      seen[event] = true
      names[#names + 1] = event
    end
  end
  return names
end)
if not ok_a then
  draw("Weather alerts unavailable", 24, 212)
elseif #warnings > 0 then
  local lines = wrap("ALERT: " .. table.concat(warnings, ", "), 44)
  if #lines > 2 then lines[2] = lines[2] .. " ..." end
  for i = 1, math.min(2, #lines) do
    draw(lines[i], 24, 186 + i * 26, bold)
  end
end

if wx then
  local h, first = wx.hourly, 1
  while h.time[first] and h.time[first] <= now do first = first + 1 end
  for col = 0, 3 do
    local i, x = first + col, col * 150
    if h.time[i] then
      local box = { from = x, right = 450 - x }
      draw((os.date("%I %p", h.time[i]):gsub("^0", "")), 28, 275, box)
      draw(string.format("%.0f%s", tonumber(h.temperature_2m[i]) or 0, DEG), 36, 306,
        { from = x, right = 450 - x, bold = true })
      draw_icon(icon_for(tonumber(h.weather_code[i])), x + 28, 350)
      draw(string.format("%d%%", tonumber(h.precipitation_probability[i]) or 0), 28, 354,
        { left = x + 76 })
    end
  end
else
  draw("Forecast unavailable", 28, 300)
end

draw("Downtown - 110 St", 36, 405, { left = 30, bold = true })
local ok, times = pcall(arrivals, feed or "", now)
if not feed or not ok then
  draw("Train times unavailable", 28, 450, { left = 30 })
  if not ok then print(times) end
elseif #times == 0 then
  draw("No trains listed", 28, 450, { left = 30 })
else
  for i = 1, math.min(4, #times) do
    local y = 408 + i * 42
    local mins = math.max(0, math.floor((times[i].t - now) / 60))
    local clock = os.date("%I:%M", times[i].t):gsub("^0", "")
    draw(times[i].route, 36, y, { left = 30, bold = true })
    draw(clock, 36, y, { left = 100 })
    draw(mins .. " min", 36, y, { left = 240 })
  end
end

draw("6 train alerts", 32, 624, { left = 30, bold = true })
local ok2, alerts = pcall(six_alerts, alert_text, now)
local lines = {}
if not ok2 then
  lines = { "Alerts unavailable" }
  print(alerts)
elseif #alerts == 0 then
  lines = { "None active" }
else
  for _, alert in ipairs(alerts) do
    for _, line in ipairs(wrap(alert, 44)) do lines[#lines + 1] = line end
  end
end
if #lines > 5 then lines[5] = lines[5] .. " ..." end
for i = 1, math.min(5, #lines) do
  draw(lines[i], 24, 638 + i * 26, { left = 30 })
end

os.execute(FBINK .. (arg[1] == "flash" and " -q -f -s" or " -q -s"))
