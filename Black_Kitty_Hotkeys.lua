-- Black Kitty OBS v0.7.1: native hotkeys + fixed local tracker process.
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
local function emit(mood)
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
  counter = counter + 1
  local data = obs.obs_data_create()
  obs.obs_data_set_string(data, 'text', 'BK1|' .. mood .. '|' .. session .. '-' .. tostring(counter))
  obs.obs_source_update(source, data)
  obs.obs_data_release(data)
  obs.obs_source_release(source)
end
-- v0.7.1: only run the fixed companion EXE next to this script.
-- No shell commands, no arbitrary executable paths from browser messages.
local face_control = 'Black Kitty Face Control v1'
local tracker_job, tracker_process, next_launch = nil, nil, 0
local ffi, win
local native_ok, native_err = pcall(function()
  ffi = require('ffi')
  if ffi.os ~= 'Windows' or not ffi.abi('64bit') then error('Windows x64 required') end
  ffi.cdef[[
    typedef struct {
      uint32_t cb; uint16_t *lpReserved, *lpDesktop, *lpTitle;
      uint32_t dwX,dwY,dwXSize,dwYSize,dwXCountChars,dwYCountChars,dwFillAttribute,dwFlags;
      uint16_t wShowWindow,cbReserved2; uint8_t *lpReserved2;
      void *hStdInput,*hStdOutput,*hStdError;
    } BK_STARTUP;
    typedef struct {void *hProcess,*hThread; uint32_t dwProcessId,dwThreadId;} BK_PROC;
    typedef struct {int64_t PerProcessUserTimeLimit,PerJobUserTimeLimit; uint32_t LimitFlags;
      uintptr_t MinimumWorkingSetSize,MaximumWorkingSetSize; uint32_t ActiveProcessLimit;
      uintptr_t Affinity; uint32_t PriorityClass,SchedulingClass;
    } BK_JOB_BASIC;
    typedef struct {uint64_t ReadOperationCount,WriteOperationCount,OtherOperationCount,ReadTransferCount,WriteTransferCount,OtherTransferCount;} BK_IO;
    typedef struct {BK_JOB_BASIC BasicLimitInformation; BK_IO IoInfo; uintptr_t ProcessMemoryLimit,JobMemoryLimit,PeakProcessMemoryUsed,PeakJobMemoryUsed;} BK_JOB_EXT;
    int __stdcall MultiByteToWideChar(uint32_t,uint32_t,const char*,int,uint16_t*,int);
    uint32_t __stdcall GetLastError(void);
    uint32_t __stdcall GetFileAttributesW(const uint16_t*);
    void* __stdcall CreateJobObjectW(void*,const uint16_t*);
    int __stdcall SetInformationJobObject(void*,int,void*,uint32_t);
    int __stdcall AssignProcessToJobObject(void*,void*);
    int __stdcall CreateProcessW(const uint16_t*,uint16_t*,void*,void*,int,uint32_t,void*,const uint16_t*,BK_STARTUP*,BK_PROC*);
    uint32_t __stdcall ResumeThread(void*);
    uint32_t __stdcall WaitForSingleObject(void*,uint32_t);
    int __stdcall TerminateProcess(void*,uint32_t);
    int __stdcall CloseHandle(void*);
  ]]
  win=ffi.load('kernel32')
end)
local function tracker_log(level,msg) obs.script_log(level,'Black Kitty tracker: '..msg) end
local function wide(s)
  local n=win.MultiByteToWideChar(65001,8,s,-1,nil,0)
  if n==0 then error('Invalid UTF-8 path') end
  local b=ffi.new('uint16_t[?]',n)
  if win.MultiByteToWideChar(65001,8,s,-1,b,n)==0 then error('Path conversion failed') end
  return b
end
local function stop_tracker()
  if tracker_job~=nil then win.CloseHandle(tracker_job); tracker_job=nil end
  if tracker_process~=nil then win.CloseHandle(tracker_process); tracker_process=nil end
end
local function start_tracker()
  if not native_ok then error('Native launcher unavailable: '..tostring(native_err)) end
  local dir=script_path()
  if not dir:match('[/\\]$') then dir=dir..'/' end
  local path=dir..'Black_Kitty_Tracker.exe'
  local exe=wide(path); local cwd=wide(dir); local cmd=wide('"'..path..'"')
  local attr=tonumber(win.GetFileAttributesW(exe)); if attr==4294967295 or math.floor(attr/16)%2==1 then error('EXE not found. Run Setup_Once.bat first.') end
  local job=win.CreateJobObjectW(nil,nil)
  if job==nil then error('CreateJobObject: '..tonumber(win.GetLastError())) end
  local limits=ffi.new('BK_JOB_EXT[1]'); limits[0].BasicLimitInformation.LimitFlags=0x2000 -- kill on close
  if win.SetInformationJobObject(job,9,limits,ffi.sizeof(limits))==0 then local e=tonumber(win.GetLastError());win.CloseHandle(job);error('SetInformationJobObject: '..e) end
  local si,pi=ffi.new('BK_STARTUP[1]'),ffi.new('BK_PROC[1]');si[0].cb=ffi.sizeof('BK_STARTUP')
  -- Suspended + no console. Assign to job before allowing execution.
  if win.CreateProcessW(exe,cmd,nil,nil,0,0x08000004,nil,cwd,si,pi)==0 then local e=tonumber(win.GetLastError());win.CloseHandle(job);error('CreateProcess: '..e) end
  if win.AssignProcessToJobObject(job,pi[0].hProcess)==0 then
    local e=tonumber(win.GetLastError());win.TerminateProcess(pi[0].hProcess,1);win.CloseHandle(pi[0].hThread);win.CloseHandle(pi[0].hProcess);win.CloseHandle(job);error('AssignProcessToJobObject: '..e)
  end
  if tonumber(win.ResumeThread(pi[0].hThread))==4294967295 then
    local e=tonumber(win.GetLastError());win.CloseHandle(pi[0].hThread);win.CloseHandle(job);win.CloseHandle(pi[0].hProcess);error('ResumeThread: '..e)
  end
  win.CloseHandle(pi[0].hThread);tracker_job,tracker_process=job,pi[0].hProcess
  tracker_log(obs.LOG_INFO,'started (owned by OBS).')
end
local function face_requested()
  local source=obs.obs_get_source_by_name(face_control)
  if source==nil then return false end
  local kind=obs.obs_source_get_id(source); local text=''
  if kind and (kind:match('^text_gdiplus') or kind:match('^text_ft2_source')) then
    local settings=obs.obs_source_get_settings(source)
    if settings~=nil then text=obs.obs_data_get_string(settings,'text') or '';obs.obs_data_release(settings) end
  end
  obs.obs_source_release(source)
  local stamp=tonumber(text:match('^BKF1|on|(%d+)$'))
  local now=os.time();return stamp~=nil and stamp<=now+1 and now-stamp<=6
end
local function tracker_tick()
  if not face_requested() then
    if tracker_job~=nil then stop_tracker();tracker_log(obs.LOG_INFO,'stopped (camera off / lease expired).') end
    next_launch=0;return
  end
  if tracker_process~=nil then
    if tonumber(win.WaitForSingleObject(tracker_process,0))==258 then return end
    stop_tracker();next_launch=os.time()+15;tracker_log(obs.LOG_WARNING,'exited; see tracker.log. Retry in 15 sec.');return
  end
  if os.time()<next_launch then return end
  next_launch=os.time()+15
  local ok,err=pcall(start_tracker)
  if not ok then tracker_log(obs.LOG_WARNING,tostring(err)) end
end

function script_description()
  return 'Black Kitty 0.7.1 — глобальные горячие клавиши и автоматический запуск трекера. Сначала создайте служебный канал в HTML. Настройки → Горячие клавиши → Black Kitty. Num Lock включён.'
end
function script_load(settings)
  obs.timer_add(tracker_tick,500)
  for _, entry in ipairs(moods) do
    local mood, name, num = entry[1], entry[2], entry[3]
    local key = 'black_kitty_' .. mood
    local callback = function(pressed) if pressed then emit(mood) end end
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
  obs.timer_remove(tracker_tick)
  stop_tracker()
  for _, id in pairs(ids) do obs.obs_hotkey_unregister(id) end
  ids = {}; callbacks = {}
end
