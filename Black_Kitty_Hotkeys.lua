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
function script_description()
  return 'Black Kitty 0.6.1 — глобальные горячие клавиши эмоций. Сначала создайте служебный канал в HTML. Настройки → Горячие клавиши → Black Kitty. Num Lock включён.'
end
function script_load(settings)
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
  for _, id in pairs(ids) do obs.obs_hotkey_unregister(id) end
  ids = {}; callbacks = {}
end
