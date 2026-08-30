local Util = loadModule("lib.util")

local Date = {}

local function days_from_civil(y, m, d)
    y = m <= 2 and (y - 1) or y
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

local function civil_from_days(z)
    z = z + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp + (mp < 10 and 3 or -9)
    return (m <= 2 and y + 1 or y), m, d
end

function Date.now()
    return Util.unix_time()
end

function Date.local_offset()
    local ok, offset = pcall(function()
        return math.floor((os.epoch("local") - os.epoch("utc")) / 1000)
    end)
    if not ok or type(offset) ~= "number" then
        return 0
    end
    return math.floor(offset / 60 + 0.5) * 60
end

function Date.to_epoch(fields)
    local days = days_from_civil(fields.year, fields.month, fields.day)
    return days * 86400
        + (fields.hour or 0) * 3600
        + (fields.min or 0) * 60
        + (fields.sec or 0)
        - (fields.offset or 0)
end

function Date.from_epoch(epoch)
    local days = math.floor(epoch / 86400)
    local rest = epoch - days * 86400
    local year, month, day = civil_from_days(days)
    return {
        year = year,
        month = month,
        day = day,
        hour = math.floor(rest / 3600),
        min = math.floor(rest % 3600 / 60),
        sec = rest % 60,
    }
end

local weekdays = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
local months = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

function Date.format_ident(epoch, zone)
    zone = zone or "+0000"
    local sign = zone:sub(1, 1) == "-" and -1 or 1
    local offset = sign * (tonumber(zone:sub(2, 3)) * 3600 + tonumber(zone:sub(4, 5)) * 60)
    local fields = Date.from_epoch(epoch + offset)
    local weekday = weekdays[(math.floor((epoch + offset) / 86400) + 4) % 7 + 1]
    return string.format("%s %s %d %02d:%02d:%02d %d %s",
        weekday, months[fields.month], fields.day, fields.hour, fields.min, fields.sec, fields.year, zone)
end

function Date.zone_offset(zone)
    zone = zone or "+0000"
    local sign = zone:sub(1, 1) == "-" and -1 or 1
    return sign * (tonumber(zone:sub(2, 3)) * 3600 + tonumber(zone:sub(4, 5)) * 60)
end

function Date.format_iso(epoch, zone)
    zone = zone or "+0000"
    local fields = Date.from_epoch(epoch + Date.zone_offset(zone))
    return string.format("%04d-%02d-%02d %02d:%02d:%02d %s",
        fields.year, fields.month, fields.day, fields.hour, fields.min, fields.sec, zone)
end

function Date.format_iso_strict(epoch, zone)
    zone = zone or "+0000"
    local fields = Date.from_epoch(epoch + Date.zone_offset(zone))
    return string.format("%04d-%02d-%02dT%02d:%02d:%02d%s:%s",
        fields.year, fields.month, fields.day, fields.hour, fields.min, fields.sec, zone:sub(1, 3), zone:sub(4, 5))
end

local fixed_units = {
    second = 1, seconds = 1, sec = 1, secs = 1, s = 1,
    minute = 60, minutes = 60, min = 60, mins = 60,
    hour = 3600, hours = 3600, hr = 3600, hrs = 3600,
    day = 86400, days = 86400,
    week = 604800, weeks = 604800,
    fortnight = 1209600, fortnights = 1209600,
}

local calendar_units = {
    month = 1, months = 1,
    year = 12, years = 12,
}

local month_lengths = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function shift_months(epoch, months)
    local t = Date.from_epoch(epoch)
    local total = (t.year * 12 + (t.month - 1)) - months
    local year = math.floor(total / 12)
    local month = total % 12 + 1
    local last = month_lengths[month]
    if month == 2 and (year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)) then
        last = 29
    end
    local day = t.day > last and last or t.day
    return Date.to_epoch({ year = year, month = month, day = day, hour = t.hour, min = t.min, sec = t.sec })
end

local function parse_zone(text)
    if not text or text == "" then
        return nil
    end
    if text == "Z" or text == "z" then
        return 0
    end
    local sign, hours, minutes = text:match("^([%+%-])(%d%d):?(%d%d)$")
    if not sign then
        sign, hours = text:match("^([%+%-])(%d%d)$")
        minutes = "00"
    end
    if not sign then
        return nil
    end
    local offset = tonumber(hours) * 3600 + tonumber(minutes) * 60
    return sign == "-" and -offset or offset
end

local function parse_absolute(text)
    local year, month, day, rest = text:match("^(%d%d%d%d)[%-%./](%d%d?)[%-%./](%d%d?)(.*)$")
    if not year then
        local a, b, c, tail = text:match("^(%d%d?)%.(%d%d?)%.(%d%d%d%d)(.*)$")
        if a then
            day, month, year, rest = a, b, c, tail
        else
            a, b, c, tail = text:match("^(%d%d?)/(%d%d?)/(%d%d%d%d)(.*)$")
            if not a then
                return nil
            end
            month, day, year, rest = a, b, c, tail
        end
    end
    local fields = {
        year = tonumber(year),
        month = tonumber(month),
        day = tonumber(day),
        hour = 0, min = 0, sec = 0,
    }
    rest = (rest or ""):gsub("^[T ]", "")
    if rest ~= "" then
        local hour, min, sec, tail = rest:match("^(%d%d?):(%d%d)(:?%d*)(.*)$")
        if not hour then
            return nil
        end
        fields.hour = tonumber(hour)
        fields.min = tonumber(min)
        fields.sec = tonumber((sec or ""):match("%d+") or 0)
        tail = (tail or ""):gsub("^%s+", "")
        if tail ~= "" then
            local offset = parse_zone(tail)
            if not offset then
                return nil
            end
            fields.offset = offset
        end
    end
    if fields.month < 1 or fields.month > 12 or fields.day < 1 or fields.day > 31 then
        return nil
    end
    if not fields.offset then
        fields.offset = Date.local_offset()
    end
    return Date.to_epoch(fields)
end

local function midnight(epoch)
    local offset = Date.local_offset()
    return math.floor((epoch + offset) / 86400) * 86400 - offset
end

local function parse_relative(text, now)
    local total = 0
    local months = 0
    local matched = false
    local words = {}
    for word in text:gmatch("[^%s%.]+") do
        words[#words + 1] = word
    end
    local i = 1
    while i <= #words do
        local word = words[i]:lower()
        if word == "ago" then
            i = i + 1
        elseif word == "now" then
            matched = true
            i = i + 1
        elseif word == "today" then
            matched = true
            now = midnight(now)
            i = i + 1
        elseif word == "yesterday" then
            matched = true
            now = midnight(now)
            total = total + 86400
            i = i + 1
        else
            local count = word == "last" and 1 or tonumber(word)
            local unit = words[i + 1] and words[i + 1]:lower()
            if not count or not unit then
                return nil
            end
            if fixed_units[unit] then
                total = total + count * fixed_units[unit]
            elseif calendar_units[unit] then
                months = months + count * calendar_units[unit]
            else
                return nil
            end
            matched = true
            i = i + 2
        end
    end
    if not matched then
        return nil
    end
    local epoch = now - total
    if months ~= 0 then
        epoch = shift_months(epoch, months)
    end
    return epoch
end

function Date.parse(text, now)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then
        return nil
    end
    now = now or Date.now()
    local epoch = text:match("^@(%-?%d+)$")
    if epoch then
        return tonumber(epoch)
    end
    if text:match("^%d+$") and #text >= 9 then
        return tonumber(text)
    end
    local absolute = parse_absolute(text)
    if absolute then
        return absolute
    end
    return parse_relative(text, now)
end

return Date
