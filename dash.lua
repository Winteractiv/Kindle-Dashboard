-- Kindle dashboard: time, weather, downtown 4/5/6 at 110 St, 6 alerts
package.path = "/mnt/us/koreader/?.lua;" .. package.path
require("setupkoenv")
local json = require("rapidjson")

local FBINK = "/mnt/us/koreader/fbink"
local ROTATE = "0" -- landscape; change to "2" if it is upside down
local FB_ROTATE = "/sys/class/graphics/fb0/rotate"
local STRIDE -- bytes per screen row, read after rotating
local STOP = "623S" -- 110 St, downtown
local BASE = "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/"
local TRAINS = BASE .. "nyct%2Fgtfs"
local ALERTS = BASE .. "camsys%2Fsubway-alerts.json"
local WEATHER = "https://api.open-meteo.com/v1/forecast?latitude=40.795"
  .. "&longitude=-73.94&current=temperature_2m&temperature_unit=fahrenheit"
  .. "&hourly=temperature_2m,precipitation_probability,weather_code,is_day"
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

-- Weather icons (40x40 grayscale pixels stored as text)
local ICONS = {
  sun = "///////////////////////////////////////////////////////////////////////////+/6KCgt///v///////////////////////////////////////////f8yAAC5//z///////////////////////////////7+//////////3/RAQEv//8//////////7+//////////////////7////////////9/0EAAL7//P////////////7///////////////3/8/3+/v///////f9BAAC+//z///////7+/fP//f////////////7/8S1c//z+//////3/QwMDv//8//////78/1wt8f/+//////////7+7SwAAGX//P7////9/zcAALr//P////78/2UAACzt/v7////////+/fRdAAkAZf/9/v///v9yQUHP//3///79/2UACQBd9P3+//////////7//2UACQBm//3+//////////////79/2YACQBl///+/////////////vz/ZQAKAF/8/f/9+/3////8/P/9/F8ACgBl//z+///////////////+/P9mAACO/f38////7u78///9/P2OAABm//z+//////////////////79/2CP//39/9N0NhERKmG5///8/49g//3+/////////////////////v7///z+/4AGAAAAAAAAAFjt//v///7+/////////////////////////f38/mUAAQQCAQECBAMANez+/P3////////////////////////////8/4AABgEAAAAAAAAABgBE/f3+///////////////9+/v7+/v7/P/9/9YFAwEAAAAAAAAAAAAFAKD//P/9/Pz8/Pz8/f//////////////+/9zAAQAAAAAAAAAAAAAAwE0/f3//////////////8GAgoCAgYCg//37MgECAAAAAAAAAAAAAAEBC+H//t6+v76+vr7P//97AAAAAAAANv//7hEAAQAAAAAAAAAAAAAAAgC9//98AAAAAAAAP///ewAAAAAAADb//+0PAAEAAAAAAAAAAAAAAAIAu///egAAAAAAAD3//8GAgoCAgYCg//73JQACAAAAAAAAAAAAAAABBtX//6FBREFBREF1///////////////8/18BBAAAAAAAAAAAAAACASX6/v7//////////////fv7+/v7+/z//P++AAQAAAAAAAAAAAAABQCA//v//v39/f39/f3////////////////8/1UABgAAAAAAAAAABAAh8P3+///////////////////////////9/P3uNQAFAwEAAAECBQARy//7/f////////////////////////7+///7/+1HAAAAAgIAAAAmyv/6///+/v////////////////////79/2CP//v//505CwAABCp/8P/6/49g//3+//////////////////78/2YAAI79/P7//+K+vtb8///7/Y4AAGb//P7///////////////78/2UACgBf/P3+/P7///////z+/fxfAAoAZf/8/v////////////7//2UACQBm//3+//////////7///79/2YACQBl///+//////////799F0ACQBl//3+///+/9+AgKD//v///v3/ZQAJAF30/f7////////+/u0sAABl//z+/////P+5AAAz//3////+/P9lAAAs7f7+//////////7/8S1c//z+//////z/vwQERP/9//////78/1wt8f/+/////////////f/z/f7+///////8/74AAEH//f///////v798//9///////////////+/////////////P++AABB//3////////////+//////////////////7+//////////z/vwMDQ//9//////////7+///////////////////////////////8/7oAADb//f///////////////////////////////////////////f/PRUV0//7//////////////////////////////////////////////////////////////////////////w==",
  cloud = "/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////v7+//////////////////////////////////////////////77/P////77/f////////////////////////////////////////z////27+/////8/v////////////////////////////////////z/+aFSHhERNnTT///+//////////////////////////////////z/uCsAAAAAAAAABm3x//3///////////////////////////////v/mgAAAwMCAQECBAAANu7//v////////////////////////////z/oAADAwAAAAAAAAABBQA18/3+//////////////////////////3+3AoCAgAAAAAAAAAAAAAFAGv//P/////////////////////////8/14ABAAAAAAAAAAAAAAAAQME1//9///////////////////////9/tgHAgEAAAAAAAAAAAAAAAAEAGL9+v////////////////////77+P+UAAQAAAAAAAAAAAAAAAAAAgAa///9/P////////////////3////tUQEDAAAAAAAAAAAAAAAAAAAACKXi///8//////////////z/+6JPEwAAAAAAAAAAAAAAAAAAAAAAAAAAC0W8//7///////////z/zjcAAAABAAAAAAAAAAAAAAAAAAAAAAAAAgAAAHH+/P////////3/yhEABAMBAAAAAAAAAAAAAAAAAAAAAAAAAAABAwQAgP/8//////7+5hYABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABBQG///z////8/2QABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMASf/8///+/+8XAQEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABARHs//7//P/BAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIBwP/8//z/uwACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACALr//P/8/8kCAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQPJ//z///75IwECAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQEZ9f/+///8/4UABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAYv/8/////v35OQAFAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMCEdv+/f/////+/u02AAAEAwEBAQEBAQEBAQEBAQEBAQEBAQEBAgQAAKz//P////////3/8W0HAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGqn//P///////////v//2ItDFBERERERERERERERERERERERERI2f+n//f/////////////+/P////Dv7+7u7u7u7u7u7u7u7u7u7u/u/////P/////////////////9+/3///////////////////////////77/v///////////////////////v7+/v7+/v7+/v7+/v7+/v7+/v7//////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////w==",
  rain = "//////////////////////77/P////77/f////////////////////////////////////////z////27+/////8/v////////////////////////////////////z/+aFRHRAQNXPT///+//////////////////////////////////z/uCsAAAAAAAAABm3x//3///////////////////////////////v/mgAAAwMCAQECBAAANu7//v////////////////////////////z/oAADAwAAAAAAAAABBQA18/3+//////////////////////////3+3AoCAgAAAAAAAAAAAAAFAGv//P/////////////////////////8/14ABAAAAAAAAAAAAAAAAQME1//9///////////////////////9/tgHAgEAAAAAAAAAAAAAAAAEAGL9+v////////////////////77+P+UAAQAAAAAAAAAAAAAAAAAAgAa///9/P////////////////3////tUQEDAAAAAAAAAAAAAAAAAAAACKXi///8//////////////z/+6JPEwAAAAAAAAAAAAAAAAAAAAAAAAAAC0W8//7///////////z/zjcAAAABAAAAAAAAAAAAAAAAAAAAAAAAAgAAAHH+/P////////3/yhEABAMBAAAAAAAAAAAAAAAAAAAAAAAAAAABAwQAgP/8//////7+5hYABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABBQG///z////8/2QABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMASf/8///+/+8XAQEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABARHs//7//P/BAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIBwP/8//z/uwACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACALr//P/8/8kCAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQPJ//z///75IwECAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQEZ9f/+///8/4UABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAYv/8/////v35OQAFAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMCEdv+/f/////+/u02AAAEAwEBAQEBAQEBAQEBAQEBAQEBAQEBAgQAAKz//P////////3/8W0HAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGqn//P///////////v//2ItDEhAREBEREBEQDhAQEBEREBEPDxE2f+n//f/////////////+/P////zy6+7v7u/u8Prv7O/u7u/u9Pnt/////P/////////////////9+/zD9P////////XG/////////+LR///7/v///////////////////v/nBBh49v39+/2yAC2c/fz++v5xAEbA/v3///////////////////v/ogEAOP39//z/YAEAev/7//77KAAAvP/8///////////////////9/UIAAan/+/7/6hUADN7//fz/vQIBL/z+///////////////////9/9kEABnz//77/58AAEv//f/8/14AAIz/+///////////////////+/+LAABf//z//f9LAQCg/vv+//EZAAbY//3///////////////////39OAAAtf/8/v/mDgAO5//+/P60AAE4/f3///////////////////3/2wYAF/H//vv/ogAASv/9//z/YAAAiv/7///////////////////7/4IAAGX//P/9/0QAAKX/+/7/7BYACtr//f/////////////////+/vUcAwTJ//z9/9EAAxnz//77/5UAA0v//f///////////////////f7ZKgAe+f7//P6tFgBc//z//f96BgCf/vv////////////////////+//qpov/9///+/+uXxP/9///+/9mK5f/+//////////////////////////////////////////////7//////////////////w==",
  moon = "/////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////vz7/v/////////////////////////////////////////////+/P/////////////////////////////////////////////////8///4s2mB//3////////////////////////////////////////7//B/KQAG2/79//////////////////////////////////////79/7gmAAAApP/8//////////////////////////////////////7+/4AAAAYCKPj9/v/////////////////////////////////////8/mUAAwIDAJ3/+//////////////////////////////////////7/4AABgEBAAzm//7////////////////////////////////////8/7wBBAEAAgAx/P7////////////////////////////////////+/fAjAAIAAAQAY//8////////////////////////////////////+/+AAAQAAAAEAIT/+////////////////////////////////////v72IgECAAAABAB+//v///////////////////////////////////z/swACAAAAAAQAgv/7///////////////////////////////////7/2wBBAAAAAADAFT//P///////////////////////////////////f9BAAMAAAAAAgAn+f7//////////////////////////////////v7yHgACAAAAAAABBtr+/f////////////////////////////////7/7Q8AAQAAAAAABACA//v////////////////////////////////+/+4RAAEAAAAAAAEBFO39/v///////////////////////////////v/vFQABAAAAAAAAAwB7//v////////////////////////////////9/joAAwAAAAAAAAECBsj/+////////////////////////////////P9dAQQAAAAAAAAAAgAi7v/7//////////////////////////////v/oAADAAAAAAAAAAACADXm//v9///////////////////////////+/+oUAQEAAAAAAAAAAAIAGrj///z8/f7////+/fv///////////////z/YwAEAAAAAAAAAAAAAwAAYtT//////f39///////////////////9/toNAwEAAAAAAAAAAAABAQAGXq7h/P////XWlNf//v////////////z/lQAFAAAAAAAAAAAAAAADAAAACSlBQEEhAEX5/P//////////////+/9UAAYAAAAAAAAAAAAAAAEEAwAAAAAAACHx//7///////////////797jUABQEAAAAAAAAAAAAAAAABAgMHABPM//3//////////////////f/uRwAAAwAAAAAAAAAAAAAAAAIDACXK//z////////////////////9//9/BAAABAIBAAAAAAECBAIAAFjs//z///////////////////////79/8hFBAAAAAECAgIAAAAALqf///3///////////////////////////z//9F0NREAAAAAECphufz//f7//////////////////////////////f7////vyr6+wev8/////P///////////////////////////////////fv+//////////z8/v////////////////////////////////////////78/Pz8/v7//////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////w==",
  partly = "//////////////////////3//f////v/fgAW8P/+/////f3///////////////////////////7/7P/9///8/68ECsz//f///f////////////////////////////3/zRqX//v//P+9AAC2//z/+/+OYP/+/v////////////////////7+6A8AAJv//f7+23t72/39/f+aAABg/P3//////////////////////fuXAAUAmf/6////////+/yOAAQAjv39///////////////////////+/5sAELz8//Kwe3ye5P/9XwAAmv/9//////////////////////////v/mb///5sbAAAAAA1w+/9gj//7/////////////////////////////f///2kAAAMEBAMAADv0///9/////////////////////////Pz8/P35/p0ABAIAAAAAAQUAYfz7/v7+/v7//////////////////////////vMSAgIAAAAAAAAABADJ//3///////////////////////vCvr++2/+vAQMAAAAAAAAAAAQBcf/37u/v7vr//////////////v/tCQAAAHb/eQAEAAAAAAAAAAADADz/wBUYFhW///////////////7/7QkAAAB2/3cABAAAAAAAAAAAAwA7/7UAAAAAs/////////////////vCvr++2/+bAAMAAAAAAAAAAAQCXP/bgYKBgdz/////////////////////////5wcCAQAAAAAAAAAEALX///////////////////////////z8/Pz9/v9wAAUAAAAAAAAEADj0+v37+/v7/v////////////////////7+/vn7/TkAAwQDAwQEABPb///9/////////////////////////Pz////ckPfwZAAAAAAAADvZ/76Z//v////////////////////+/f//9u/w///7///GdD8/YLH4/7sQAJv//v/////////////////+//+6Uh4RFkKh/P/7/////////f2ZAAUAl/v9///////////////+/+1YAAAAAAAAADfO//v3wbvb/P39/5sAAA/o/v7////////////+/fI1AAMDAgEBAwQAEdD/6gwAe//7//v/lxvN//3//////////////P9rAAYAAAAAAAAABQAv/O8UBIL/+////f/s//7//////////////f/WBAMBAAAAAAAAAAAEAKD9JgCE//v////+//3//////////////fj/cwAEAAAAAAAAAAAAAwEx/64ee//7//////7//////////////P///zEBAgAAAAAAAAAAAAEBC9b//97//v///////////////////f/TdDQBAAAAAAAAAAAAAAAAAAEPTK7//v/////////////////+/f+ABgAAAAAAAAAAAAAAAAAAAAAAAAAAZv/8/v///////////////f9nAAEEAgAAAAAAAAAAAAAAAAAAAAEDBABx//z//////////////P+9AAUBAAAAAAAAAAAAAAAAAAAAAAAAAAEDA9T//f////////////z+SQIDAAAAAAAAAAAAAAAAAAAAAAAAAAAABAB8//v///////////7/7xMAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAMBRv/9///////////+/+0PAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAADAD///f////////////37NAIDAAAAAAAAAAAAAAAAAAAAAAAAAAAABAFr//v////////////8/58ABgAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAvf/8/////////////v35OQAFAwEAAAAAAAAAAAAAAAAAAAAAAQYARv/9///////////////+/+1HAAAAAgICAgICAgICAgICAgICAgAANuv9/v////////////////7//504CQAAAAAAAAAAAAAAAAAAAAAbcPH//v///////////////////v7//+K/v7+/v7+/v7+/v7+/v7/C8v///v//////////////////////+/7////////////////////////8/v///////////////w==",
  sleet = "//////////////////////77/P////77/f////////////////////////////////////////z////27+/////8/v////////////////////////////////////z/+aFRHRAQNXPT///+//////////////////////////////////z/uCsAAAAAAAAABm3x//3///////////////////////////////v/mgAAAwMCAQECBAAANu7//v////////////////////////////z/oAADAwAAAAAAAAABBQA18/3+//////////////////////////3+3AoCAgAAAAAAAAAAAAAFAGv//P/////////////////////////8/14ABAAAAAAAAAAAAAAAAQME1//9///////////////////////9/tgHAgEAAAAAAAAAAAAAAAAEAGL9+v////////////////////77+P+UAAQAAAAAAAAAAAAAAAAAAgAa///9/P////////////////3////tUQEDAAAAAAAAAAAAAAAAAAAACKXi///8//////////////z/+6JPEwAAAAAAAAAAAAAAAAAAAAAAAAAAC0W8//7///////////z/zjcAAAABAAAAAAAAAAAAAAAAAAAAAAAAAgAAAHH+/P////////3/yhEABAMBAAAAAAAAAAAAAAAAAAAAAAAAAAABAwQAgP/8//////7+5hYABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABBQG///z////8/2QABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMASf/8///+/+8XAQEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABARHs//7//P/BAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIBwP/8//z/uwACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACALr//P/8/8kCAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQPJ//z///75IwECAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQEZ9f/+///8/4UABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAYv/8/////v35OQAFAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMCEdv+/f/////+/u02AAAEAwEBAQEBAQEBAQEBAQEBAQEBAQEBAgQAAKz//P////////3/8W0HAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGqn//P///////////v//2ItDEw4QEBAREREREREREREREBEPDxE2f+n//f/////////////+/P////b57e3v7u7u7u7u7u7u7u/u9Pnt/////P/////////////////9+v3h0f///////////////////+LR///7/v////////////////////v/cQBGwP38/v77+vr9/v7++v5xAEbA/v3////////////////////++ygAALz//P/9/////v////77KAAAvP/8///////////////////8/70CAS/8/v/+/71/o//+/vz/vQIBL/z+/////////////////////P9eAACM//v9/58AAABn/f37/14AAIz/+////////////////////v/xGQAG2P/8/vIUAQYEAMn//vEZAAbY//3///////////////////z+tAABOP39/v/uCwQEBgC9//60AAE4/f3////////////////////8/2AAAIr/+//8/nAAAAA59Pz/YAAAiv/7///////////////////+/+wWAAra//3//v7/hEJm7f/97BYACtr//f//////////////////+/+VAANL//3////////////7/5UAA0v//f////////////////////3/egYAn/77///////8/fz+/f56BgCf/vv//////////////////////v/ZiuX//v/////////////+/9mK5f/+///////////////////////+//////////////////////7//////////////////w==",
  fog = "//////////////////////3+/////////P////////////////////////////////////////z//8uSgoe++v/9//////////////////////////////////////z/yEQAAAAAACun//7///////////////////////////////////z/mgQAAQQEBAMAAGf+/P////////////////////////////////z/uwABAwAAAAAAAgUAgP/8//////////////////////////////7++CYBAwAAAAAAAAABAwXX//3////////////////////////////6/KMAAwAAAAAAAAAAAAQAY/z5/v////////////////////////78//9PAQQAAAAAAAAAAAABARn////9//////////////////////3//+OqEwEBAAAAAAAAAAAAAAEEb8b+//3///////////////////3/5WENAAAAAAAAAAAAAAAAAAAAAAAAOc7//f////////////////3/yhkAAAMBAAAAAAAAAAAAAAAAAAADAgARyv/9//////////////7+7BYABQEAAAAAAAAAAAAAAAAAAAAAAAAFACX3/v7////////////7/4AABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAQApv/7/////////////vckAQIAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAVz//P///////////v/sDgABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwA7//3///////////7/8xkBAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAMBUP/8/////////////P9jAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAJD/+/////////////3/1wECAwAAAAAAAAAAAAAAAAAAAAAAAAADAQ/o/v7//////////////f+bAAADBAMDAwMDAwMDAwMDAwMDAwMEAACg//3////////////////9/7grAAAAAAAAAAAAAAAAAAAAAAAAAA+d//z///////////////////z/+bFwQkJBQUFBQUFBQUFBQUJCR4vd//z//////////////fz8/Pz8+f3///////////////////////////n8/P3//////////////////////////////////////////////////////////////v/evr++vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+zv/+//////v/fAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADz//f/////7/3gAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA0//3//////f/AgIKAgICAgICAgICAgICAgICAgICAgICAgICAgIGAoP/+///////////////////////////////////////////////////9/f3///////37+/v///////////////////////////////////////////////////z/oUJFQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkVCc//9///////7/3cAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADT//P//////+/+KFBcUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFhRQ//z////9/Pz89Ovs6+vr6+vr6+vr6+vr6+vr6+vr6+vr7O7u7u/u8//////////////////////////////////////////////////////////+/96+v769vb29vb29vb29vb29vb29vb29vb29vb3N/v3+/v7+////+/98AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPP/9//////////v/eAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADT//f/////////9/79/gX9/f39/f39/f39/f39/f39/f39/f39/gX+g//7//////////////////////////////////////////////////////////////////fr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vz//////////w==",
  storm = "//////////////////////77/P////77/f////////////////////////////////////////z////27+/////8/v////////////////////////////////////z/+aFRHRAQNXPT///+//////////////////////////////////z/uCsAAAAAAAAABm3x//3///////////////////////////////v/mgAAAwMCAQECBAAANu7//v////////////////////////////z/oAADAwAAAAAAAAABBQA18/3+//////////////////////////3+3AoCAgAAAAAAAAAAAAAFAGv//P/////////////////////////8/14ABAAAAAAAAAAAAAAAAQME1//9///////////////////////9/tgHAgEAAAAAAAAAAAAAAAAEAGL9+v////////////////////77+P+UAAQAAAAAAAAAAAAAAAAAAgAa///9/P////////////////3////tUQEDAAAAAAAAAAAAAAAAAAAACKXi///8//////////////z/+6JPEwAAAAAAAAAAAAAAAAAAAAAAAAAAC0W8//7///////////z/zjcAAAABAAAAAAAAAAAAAAAAAAAAAAAAAgAAAHH+/P////////3/yhEABAMBAAAAAAAAAAAAAAAAAAAAAAAAAAABAwQAgP/8//////7+5hYABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABBQG///z////8/2QABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMASf/8///+/+8XAQEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABARHs//7//P/BAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIBwP/8//z/uwACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACALr//P/8/8kCAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQPJ//z///75IwECAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQEZ9f/+///8/4UABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAYv/8/////v35OQAFAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMCEdv+/f/////+/u02AAAEAwEBAQEBAQEBAQEBAQEBAQEBAQEBAgQAAKz//P////////3/8W0HAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGqn//P///////////v//2ItDFBEREREREBEPERUVFRYSEBERERI2f+n//f/////////////+/P////Dv7+7u7u/u8u7e3t/a5+/u7u/u/////P/////////////////9+/3///////////JBFhkVN/P///////77/v///////////////////////v7+/v79+/9TAAAAAML//P7+/v7////////////////////////////////++/9lAAUDAJX/+P3/////////////////////////////////////+v9wAAQDAHX/////////////////////////////////////////+/+aAAQBAQR1f4F1t//+/////////////////////////////////f+fAQcCAAAAAAAAVOj9/v///////////////////////////////f6zAAAAAAAABAASoP////////////////////////////////////77koCAgh8ABgAxzv/8/v///////////////////////////////////////+sSAwBW7v/7///////////////////////////////////////8+P1eAACP///8/////////////////////////////////////////f/dABu5//3+//////////////////////////////////////////z/UT/o//v///////////////////////////////////////////3/02b///z//////////////////////////w==",
  snow = "//////////////////////77/P////77/f////////////////////////////////////////z////27+/////8/v////////////////////////////////////z/+aFRHRAQNXPT///+//////////////////////////////////z/uCsAAAAAAAAABm3x//3///////////////////////////////v/mgAAAwMCAQECBAAANu7//v////////////////////////////z/oAADAwAAAAAAAAABBQA18/3+//////////////////////////3+3AoCAgAAAAAAAAAAAAAFAGv//P/////////////////////////8/14ABAAAAAAAAAAAAAAAAQME1//9///////////////////////9/tgHAgEAAAAAAAAAAAAAAAAEAGL9+v////////////////////77+P+UAAQAAAAAAAAAAAAAAAAAAgAa///9/P////////////////3////tUQEDAAAAAAAAAAAAAAAAAAAACKXi///8//////////////z/+6JPEwAAAAAAAAAAAAAAAAAAAAAAAAAAC0W8//7///////////z/zjcAAAABAAAAAAAAAAAAAAAAAAAAAAAAAgAAAHH+/P////////3/yhEABAMBAAAAAAAAAAAAAAAAAAAAAAAAAAABAwQAgP/8//////7+5hYABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABBQG///z////8/2QABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMASf/8///+/+8XAQEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABARHs//7//P/BAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIBwP/8//z/uwACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACALr//P/8/8kCAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQPJ//z///75IwECAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQEZ9f/+///8/4UABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAYv/8/////v35OQAFAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMCEdv+/f/////+/u02AAAEAwEBAQEBAQEBAQEBAQEBAQEBAQEBAgQAAKz//P////////3/8W0HAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGqn//P///////////v//2ItDFBERERERERERERERERERERERERI2f+n//f/////////////+/P////Du7+7u7u7u7u7u7u7u7u7u7u/u/////P/////////////////89/3///////////////////////////z7/v/////////////////////+/////v7+/v7+/v7+/v7+/v///f/////////////////////+/tp3/4Zc8P3+/////////////v7ad/+GXPD9/v//////////////+/+GAI4XFfb+/v///P3//v3///v/hgCOFxX2/v7///////////////714yUAArH2+////////v/////+9eMlAAKx9vv///////////////3/PwEKAwUGDu7//PeYs/k+t/77/z8BCgMFBg7u//7////////////+/5x7FQAAXoX0///xAy1+AJr/+v+cexUAAF6F9P/+//////////////z/qQBcC0v////59YoAAD/z9//7/6kAXAtL//7////////////////9/LM7+mEj6Pz/vQALAgMOAH7/+fyzO/phI+j+/v/////////////////////w+P/9/9x+TwAAHoG9//3/////8Pj//v///////////////////f7+//////7//yMYTwjJ//z///3+/v////////////////////////////7+///+/e1bj+sRlP38///////+/v//////////////////////////////////////5f///////////////////////w==",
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

local function icon_for(code, is_day)
  if not code then return "cloud" end
  if (code >= 71 and code <= 77) or code == 85 or code == 86 then return "snow" end
  if code == 56 or code == 57 or code == 66 or code == 67 then return "sleet" end
  if code >= 95 then return "storm" end
  if code >= 51 then return "rain" end
  if code == 45 or code == 48 then return "fog" end
  if code <= 1 then return is_day == 0 and "moon" or "sun" end
  if code == 2 and is_day ~= 0 then return "partly" end
  return "cloud"
end

-- Copy the icon's pixels into screen memory in landscape
local function draw_icon(name, x, y)
  local pixels = unbase64(ICONS[name])
  local fb = assert(io.open("/dev/fb0", "r+b"))
  for row = 0, 39 do
    fb:seek("set", (y + row) * STRIDE + x)
    fb:write(pixels:sub(row * 40 + 1, row * 40 + 40))
  end
  fb:close()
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

local function read(path)
  local f = assert(io.open(path, "r"))
  local value = f:read("*l")
  f:close()
  return value
end

local function rotate(value)
  local f = assert(io.open(FB_ROTATE, "w"))
  f:write(value)
  f:close()
end

local function render()
  os.execute(FBINK .. " -q -b -c")
  local DEG = "\194\176"

  -- Left side: time and weather
  draw((os.date("%I:%M", now):gsub("^0", "")), 170, 0, { right = 400, bold = true })
  draw(os.date("%A, %B %d", now), 30, 170, { right = 400 })
  draw(temp and string.format("%.0f%sF", temp, DEG) or "--", 52, 200, { right = 400, bold = true })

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
    draw("Weather alerts unavailable", 22, 256, { right = 400 })
  elseif #warnings > 0 then
    local lines = wrap("ALERT: " .. table.concat(warnings, ", "), 34)
    if #lines > 3 then lines[3] = lines[3] .. " ..." end
    for i = 1, math.min(3, #lines) do
      draw(lines[i], 22, 230 + i * 26, { right = 400, bold = true })
    end
  end

  if wx then
    local h, first = wx.hourly, 1
    while h.time[first] and h.time[first] <= now do first = first + 1 end
    for col = 0, 3 do
      local i, x = first + col, 8 + col * 96
      if h.time[i] then
        local box = { from = x, right = 800 - x - 96 }
        draw((os.date("%I %p", h.time[i]):gsub("^0", "")), 28, 340, box)
        draw(string.format("%.0f%s", tonumber(h.temperature_2m[i]) or 0, DEG), 36, 376,
          { from = x, right = 800 - x - 96, bold = true })
        draw_icon(icon_for(tonumber(h.weather_code[i]), tonumber(h.is_day[i])), x + 28, 428)
        draw(string.format("%d%%", tonumber(h.precipitation_probability[i]) or 0), 28, 480, box)
      end
    end
  else
    draw("Forecast unavailable", 28, 360, { right = 400 })
  end

  -- Right side: trains
  draw("Downtown - 110 St", 34, 14, { left = 420, bold = true })
  local ok, times = pcall(arrivals, feed or "", now)
  if not feed or not ok then
    draw("Train times unavailable", 28, 64, { left = 420 })
    if not ok then print(times) end
  elseif #times == 0 then
    draw("No trains listed", 28, 64, { left = 420 })
  else
    for i = 1, math.min(4, #times) do
      local y = 20 + i * 44
      local mins = math.max(0, math.floor((times[i].t - now) / 60))
      local clock = os.date("%I:%M", times[i].t):gsub("^0", "")
      draw(times[i].route, 36, y, { left = 420, bold = true })
      draw(clock, 36, y, { left = 490 })
      draw(mins .. " min", 36, y, { left = 630 })
    end
  end

  draw("6 train alerts", 30, 260, { left = 420, bold = true })
  local ok2, alerts = pcall(six_alerts, alert_text, now)
  local lines = {}
  if not ok2 then
    lines = { "Alerts unavailable" }
    print(alerts)
  elseif #alerts == 0 then
    lines = { "None active" }
  else
    for _, alert in ipairs(alerts) do
      for _, line in ipairs(wrap(alert, 34)) do lines[#lines + 1] = line end
    end
  end
  if #lines > 11 then lines[11] = lines[11] .. " ..." end
  for i = 1, math.min(11, #lines) do
    draw(lines[i], 22, 278 + i * 26, { left = 420 })
  end

  os.execute(FBINK .. (arg[1] == "flash" and " -q -f -s" or " -q -s"))
end

-- Turn the screen sideways, draw, then put it back for KOReader
local original = read(FB_ROTATE)
rotate(ROTATE)
STRIDE = tonumber(read("/sys/class/graphics/fb0/stride"))
local done, err
if STRIDE >= 800 then
  done, err = pcall(render)
  os.execute("sleep 2") -- let the refresh finish
else
  err = "screen did not rotate to landscape"
end
rotate(original)
if not done then print(err) end
