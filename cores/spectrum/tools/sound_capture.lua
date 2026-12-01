-- MAME 48K Spectrum: records what drives the speaker.  Used by
-- tools/sound_capture.sh.  Output file $OUT: one line per change,
--     <time in T-states of 3.5 MHz> <ear> <mic> <tape>
-- ear/mic = bits 4/3 written to any even port; tape = bit 6 as read from
-- port FE while the cassette plays.
-- $KEYS: "frame:tag:mask:frames;..." holds a key matrix bit; "frame:type:TEXT;"
-- types text.  $FRAMES: when to stop.  $SNAP: picture every N frames.
local cpu = manager.machine.devices[":maincpu"]
local io_space = cpu.spaces["io"]
local out = io.open(os.getenv("OUT"), "w")
local stop = tonumber(os.getenv("FRAMES"))
local snap = tonumber(os.getenv("SNAP") or "250")
local tape = os.getenv("TAPE") == "1"
local ear, mic, tp = 0, 0, 0
local function now() return manager.machine.time:as_ticks(3500000) end
local function emit() out:write(string.format("%d %d %d %d\n", now(), ear, mic, tp)) end
w_tap = io_space:install_write_tap(0, 0xffff, "snd_w", function(offset, data, mask)
  if offset % 2 == 0 then
    local e, m = (data >> 4) & 1, (data >> 3) & 1
    if e ~= ear or m ~= mic then ear, mic = e, m; emit() end
  end
end)
if tape then
  r_tap = io_space:install_read_tap(0, 0xffff, "snd_r", function(offset, data, mask)
    if offset % 2 == 0 and manager.machine.cassettes[":cassette"].is_playing then
      local t = (data >> 6) & 1
      if t ~= tp then tp = t; emit() end
    end
  end)
end
local jobs = {}
for item in string.gmatch(os.getenv("KEYS") or "", "[^;]+") do
  local f, rest = item:match("^(%d+):(.*)$")
  jobs[#jobs + 1] = { at = tonumber(f), what = rest }
end
local frame = 0
local function field(tag, mask)
  for _, fl in pairs(manager.machine.ioport.ports[tag].fields) do
    if fl.mask == mask then return fl end
  end
end
sub = emu.add_machine_frame_notifier(function()
  frame = frame + 1
  for _, j in ipairs(jobs) do
    local text = j.what:match("^type:(.*)$")
    if text then
      if frame == j.at then manager.machine.natkeyboard:post((text:gsub("\\n", "\n"))) end
    elseif j.what == "play" then
      if frame == j.at then manager.machine.cassettes[":cassette"]:play() end
    else
      local tag, mask, len = j.what:match("^(.-):(%d+):(%d+)$")
      tag = ":" .. tag
      if frame == j.at then field(tag, tonumber(mask)):set_value(1) end
      if frame == j.at + tonumber(len) then field(tag, tonumber(mask)):clear_value() end
    end
  end
  if frame % snap == 0 then manager.machine.video:snapshot() end
  if frame >= stop then out:close(); manager.machine:exit() end
end)
