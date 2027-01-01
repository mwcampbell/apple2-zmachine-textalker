-- MAME autoboot script: drives a talking-interpreter disk headlessly and logs
-- what Textalker is asked to say.
--   A2_SCRIPT  file of steps (see run_mame.py)     A2_LOG  output log
local steps = {}
for l in io.lines(os.getenv("A2_SCRIPT")) do steps[#steps+1] = l end
local log = io.open(os.getenv("A2_LOG"), "w")
local m = manager.machine
local cpu = m.devices[":maincpu"]
local mem = cpu.spaces["program"]

local nat = m.natkeyboard
local function now() return m.time:as_double() end
local function out(k, s) log:write(string.format("%8.2f %-6s %s\n", now(), k, s)); log:flush() end
local function asc(b) b = b & 0x7f; return (b < 32 or b == 127) and string.format("<%02X>", b) or string.char(b) end
local function main(a) return mem:read_u8(a) end   -- main RAM below $C000

local lastkey, idle_at, first_phoneme = 0, nil, nil
TAPS = {}
-- Textalker's "speak the buffer" routine at $DBA3 begins LDA $FD9E (the buffer
-- length). Taps see data reads but not opcode fetches, so trigger on that.
local inside = false
TAPS[1] = mem:install_read_tap(0xfd9e, 0xfd9e, "speak", function(o, d)
  if inside or cpu.state["CURPC"].value ~= 0xdba3 or d == 0 then return end
  inside = true
  local s = ""
  for i = 0, d - 1 do s = s .. asc(mem:read_u8(0xfdac + i)) end
  inside = false
  out("SAY", "[" .. s .. "]")
end)
-- keyboard polls: lots of these mean that it's waiting for input
local polls = 0
TAPS[2] = mem:install_read_tap(0xc000, 0xc000, "kbd", function(o, d)
  -- only the loops that wait for input: Textalker's (several, $D3CA-$D458) or
  -- the ROM's.  The interpreter's own polling during speech doesn't count.
  local pc = cpu.state["CURPC"].value
  if (pc >= 0xd300 and pc < 0xd500) or pc >= 0xfd00 or pc < 0xd000 and pc >= 0xc000 then polls = polls + 1 end
end)

-- Press keys on the keyboard matrix, for what the natural keyboard can't type
local held, release_at = {}, nil
local function press(...)
  for _, want in ipairs({...}) do
    local found
    for _, port in pairs(m.ioport.ports) do for name, f in pairs(port.fields) do
      if name:upper() == want:upper() or name:upper():match("^" .. want:upper():gsub("%p", "%%%0") .. "%s%s") then found = f end
    end end
    if found then found:set_value(1); held[#held + 1] = found else out("FAIL", "no key " .. want) end
  end
  release_at = now() + 0.1
end

local function screen()
  for r = 0, 23 do
    local base = 0x400 + (r % 8) * 0x80 + (r // 8) * 0x28
    local s = ""
    for c = 0, 39 do
      local b = main(base + c)
      if b < 0x20 then b = b + 0x40 elseif b >= 0x80 then b = b & 0x7f; if b < 0x20 then b = b + 0x40 end
      elseif b >= 0x60 then b = b - 0x40 end
      s = s .. string.char(b)
    end
    out("SCR", string.format("%02d|%s|", r, s))
  end
end

local i, waituntil, idlecnt, started = 1, 0, 0, nil
local busy = false
emu.register_periodic(function()
  local t = now()
  if release_at and t >= release_at then
    for _, f in ipairs(held) do f:set_value(0) end
    held, release_at = {}, nil
  end
  if t < waituntil then return end
  if i > #steps then out("END", ""); log:close(); m:exit(); i = -1e9; return end
  if i < 0 then return end
  local cmd, arg = steps[i]:match("^(%S+)%s?(.*)$")
  if cmd == nil then i = i + 1; return end
  if cmd == "idle" then       -- wait until CPU sits in a keyboard polling loop
    started = started or t
    if polls > 200 then idlecnt = idlecnt + 1 else idlecnt = 0 end
    polls = 0
    waituntil = t + 0.1
    if idlecnt >= 4 then idlecnt = 0; started = nil; i = i + 1
    elseif t - started > (tonumber(arg) or 300) then out("FAIL", "timeout waiting for idle"); screen(); i = #steps + 1 end
    return
  elseif cmd == "type" then out("TYPE", arg); nat:post((arg:gsub("\\r", "\r")))
    waituntil = t + 0.3
  elseif cmd == "keys" then   -- like type, but waits for idle before every key
    local k = arg:sub(1, 1); local rest = arg:sub(2)
    if k == "\\" then k = "\r"; rest = arg:sub(3) end
    table.remove(steps, i)
    if rest ~= "" then table.insert(steps, i, "keys " .. rest) end
    table.insert(steps, i, "post " .. k:byte()); table.insert(steps, i, "idle")
    return
  elseif cmd == "more" then   -- wait for input; press a key at each (MORE)
    local s = ""
    for c = 0, 5 do s = s .. string.char(main(0x7d0 + c) & 0x7f) end
    if s == "(MORE)" then
      nat:post(" "); table.insert(steps, i, "idle"); waituntil = t + 0.3; return
    end
  elseif cmd == "fast" then   -- type at a fixed pace: fast MILLISECONDS TEXT
    local ms, text = arg:match("^(%d+) (.*)$"); text = text:gsub("\\r", "\r")
    out("TYPE", arg); table.remove(steps, i)
    for k = #text, 1, -1 do table.insert(steps, i, string.format("postms %d %d", ms, text:byte(k))) end
    return
  elseif cmd == "postms" then local ms, c = arg:match("(%d+) (%d+)")
    nat:post(string.char(tonumber(c))); waituntil = t + ms / 1000
  elseif cmd == "post" then nat:post(string.char(tonumber(arg))); waituntil = t + 0.15
  elseif cmd == "ctrl" then out("TYPE", "ctrl-" .. arg); press("Control", arg); waituntil = t + 0.3
  elseif cmd == "key" then out("TYPE", arg); press(arg); waituntil = t + 0.3
  elseif cmd == "ports" then
    for tag, port in pairs(m.ioport.ports) do for name in pairs(port.fields) do out("PORT", tag .. " " .. name) end end
  elseif cmd == "wait" then waituntil = t + tonumber(arg)
  elseif cmd == "screen" then screen()
  elseif cmd == "swap" then   -- swap a disk image into drive 1
    out("SWAP", arg)
    for tag, img in pairs(m.images) do if tag:find("diskiing:0") then img:unload(); img:load(arg) end end
  elseif cmd == "peek" then
    local a, n = arg:match("(%x+) (%d+)"); a = tonumber(a, 16); local s = ""
    for k = 0, n - 1 do s = s .. string.format("%02x ", mem:read_u8(a + k)) end
    out("PEEK", string.format("%04X: %s", a, s))
  elseif cmd == "save" then   -- dump main 48K
    local f = io.open(arg, "wb"); for a = 0, 0xbfff do f:write(string.char(main(a))) end; f:close()
  else out("FAIL", "bad step " .. steps[i]) end
  i = i + 1
end)
