-- Black Kitty OBS v0.6.1: native OBS frontend hotkeys.
-- No network, filesystem writes, external dependencies or microphone access.
local obs = obslua
local control = 'Black Kitty Control v1'
local moods = {
  {'normal', 'Обычное', 5}, {'delight', 'Восторг', 8},
  {'panic', 'Лёгкая паника', 7}, {'angry', 'Злость', 4},
  {'crying', 'Плач', 2}, {'contempt', 'Презрение', 6},
  {'frustration', 'Фрустрация', 1}, {'break', 'Перерыв', 9}, {'surprise', 'Удивление', 3}
}
local ids = {}
local callbacks = {}
local counter = 0
local session = tostring(os.time()) .. '-' .. tostring({}):gsub('[^%w]', '')
-- Windows job object owns both the tracker and its camera workers.
local tracker, tracker_process, tracker_token
local retry_at = 0
local ok, ffi = pcall(require, 'ffi')
if ok and ffi.os == 'Windows' then
  ffi.cdef[[
    typedef struct {
      unsigned long cb; void *reserved, *desktop, *title;
      unsigned long x, y, xsize, ysize, xchars, ychars, fill, flags;
      unsigned short show, reserved_size; void *reserved2, *in, *out, *err;
    } BKStartup;
    typedef struct { void *process, *thread; unsigned long pid, tid; } BKProcess;
    typedef struct {
      long long process_time, job_time; unsigned long flags;
      size_t min_working_set, max_working_set;
      unsigned long active; size_t affinity; unsigned long priority, scheduling;
      unsigned long long io[6]; size_t memory[4];
    } BKJobLimits;
    int MultiByteToWideChar(unsigned int, unsigned long, const char *, int, wchar_t *, int);
    void *CreateJobObjectW(void *, const wchar_t *);
    int SetInformationJobObject(void *, int, void *, unsigned long);
    int CreateProcessW(const wchar_t *, wchar_t *, void *, void *, int, unsigned long,
                       void *, const wchar_t *, BKStartup *, BKProcess *);
    int AssignProcessToJobObject(void *, void *);
    unsigned long ResumeThread(void *);
    int TerminateProcess(void *, unsigned int);
    unsigned long WaitForSingleObject(void *, unsigned long);
    int CloseHandle(void *);
  ]]
end

local function stop_tracker()
  tracker_token = nil
  if tracker then ffi.C.CloseHandle(tracker); tracker = nil end
  if tracker_process then ffi.C.CloseHandle(tracker_process); tracker_process = nil end
end

local function start_tracker(token)
  if not ok or ffi.os ~= 'Windows' then return false end
  local exe = script_path() .. 'face-tracker/Black_Kitty_Tracker.exe'
  local function wide(text)
    local size = ffi.C.MultiByteToWideChar(65001, 0, text, -1, nil, 0)
    if size == 0 then return nil end
    local out = ffi.new('wchar_t[?]', size)
    if ffi.C.MultiByteToWideChar(65001, 0, text, -1, out, size) == 0 then return nil end
    return out
  end
  local exe_w = wide(exe)
  local command = wide('"' .. exe .. '" --token ' .. token)
  if not exe_w or not command then return false end

  tracker = ffi.C.CreateJobObjectW(nil, nil)
  if tracker == nil then tracker = nil; return false end
  local limits = ffi.new('BKJobLimits')
  limits.flags = 0x2000 -- JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
  if ffi.C.SetInformationJobObject(tracker, 9, limits, ffi.sizeof(limits)) == 0 then
    stop_tracker(); return false
  end
  local info, proc = ffi.new('BKStartup'), ffi.new('BKProcess')
  info.cb = ffi.sizeof(info)
  -- CREATE_NO_WINDOW | CREATE_SUSPENDED: no child can escape before assignment.
  if ffi.C.CreateProcessW(exe_w, command, nil, nil, 0, 0x08000004, nil, nil, info, proc) == 0 then
    stop_tracker(); return false
  end
  tracker_process = proc.process
  local started = ffi.C.AssignProcessToJobObject(tracker, proc.process) ~= 0
                    and ffi.C.ResumeThread(proc.thread) ~= 0xffffffff
  ffi.C.CloseHandle(proc.thread)
  if not started then
    ffi.C.TerminateProcess(proc.process, 1); stop_tracker()
  end
  if started then tracker_token = token end
  return started
end

local function manage_tracker()
  local source = obs.obs_get_source_by_name(control)
  local until_time, token = 0, ""
  if source then
    local kind = obs.obs_source_get_id(source)
    if kind and (kind:match('^text_gdiplus') or kind:match('^text_ft2_source')) then
      local data = obs.obs_source_get_settings(source)
      until_time = obs.obs_data_get_int(data, 'bk_face_lease')
      token = obs.obs_data_get_string(data, 'bk_face_token')
      obs.obs_data_release(data)
    end
    obs.obs_source_release(source)
  end
  local now = os.time()
  if until_time <= now or until_time > now + 8 or #token ~= 64 or token:find("[^0-9a-f]") then stop_tracker(); return end
  if tracker_process and (tracker_token ~= token or ffi.C.WaitForSingleObject(tracker_process, 0) ~= 258) then stop_tracker() end
  if not tracker and retry_at <= now then
    retry_at = now + 4
    if not start_tracker(token) then
      obs.script_log(obs.LOG_WARNING, 'Black Kitty: could not start bundled face tracker.')
    end
  end
end

local function update_control(field, value)
  local source = obs.obs_get_source_by_name(control)
  if source == nil then
    obs.script_log(obs.LOG_WARNING, 'Black Kitty: create the control channel in the HTML settings first.')
    return
  end
  local kind = obs.obs_source_get_id(source)
  if not (kind and (kind:match('^text_gdiplus') or kind:match('^text_ft2_source'))) then
    obs.obs_source_release(source)
    obs.script_log(obs.LOG_WARNING, 'Black Kitty: control source is not a text source.')
    return
  end
  local data = obs.obs_data_create()
  if field == 'text' then
    obs.obs_data_set_string(data, field, value)
  else
    obs.obs_data_set_int(data, field, value)
  end
  obs.obs_source_update(source, data)
  obs.obs_data_release(data)
  obs.obs_source_release(source)
end
local function emit(mood)
  counter = counter + 1
  update_control('text', 'BK1|' .. mood .. '|' .. session .. '-' .. tostring(counter))
end

local squint_held = false
local function refresh_squint()
  if squint_held then update_control('bk_squint_until', os.time() + 3) end
end
local function set_squint(pressed)
  if squint_held == pressed then return end
  squint_held = pressed
  if pressed then
    refresh_squint()
    obs.timer_add(refresh_squint, 750)
  else
    obs.timer_remove(refresh_squint)
    update_control('bk_squint_until', 0)
  end
end

function script_description()
  return 'Black Kitty — глобальные горячие клавиши эмоций и прищур на удержание NumPad 0. Сначала создайте служебный канал в HTML. Настройки → Горячие клавиши → Black Kitty. Num Lock включён.'
end
function script_load(settings)
  obs.timer_add(manage_tracker, 400)
  local bindings = {{'squint', 'Прищур (удерживать)', 0}}
  for _, mood in ipairs(moods) do bindings[#bindings + 1] = mood end
  for _, entry in ipairs(bindings) do
    local mood, name, num = entry[1], entry[2], entry[3]
    local key = 'black_kitty_' .. mood
    local callback = mood == "squint" and set_squint or function(pressed) if pressed then emit(mood) end end
    callbacks[mood] = callback
    local id = obs.obs_hotkey_register_frontend(key, 'Black Kitty: ' .. name, callback)
    ids[mood] = id
    local array
    if obs.obs_data_has_user_value(settings, key) then
      array = obs.obs_data_get_array(settings, key)
      obs.obs_hotkey_load(id, array)
      obs.obs_data_array_release(array)
    else
      local data = obs.obs_data_create_from_json('{"bindings":[{"key":"OBS_KEY_NUM' .. tostring(num) .. '"}]}')
      array = obs.obs_data_get_array(data, 'bindings')
      obs.obs_hotkey_load(id, array)
      obs.obs_data_array_release(array)
      obs.obs_data_release(data)
    end
  end
end
function script_save(settings)
  for mood, id in pairs(ids) do
    local array = obs.obs_hotkey_save(id)
    obs.obs_data_set_array(settings, 'black_kitty_' .. mood, array)
    obs.obs_data_array_release(array)
  end
end
function script_unload()
  set_squint(false)
  obs.timer_remove(manage_tracker)
  stop_tracker()
  for _, id in pairs(ids) do obs.obs_hotkey_unregister(id) end
  ids = {}; callbacks = {}
end
