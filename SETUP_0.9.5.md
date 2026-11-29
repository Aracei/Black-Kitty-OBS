# Black Kitty OBS 0.9.5 · Windows

1. Распакуйте ZIP в постоянную папку. Добавьте в OBS браузерный источник, установите флажок «Локальный файл» и выберите **Black_Kitty_OBS_0.9.5.html**.
2. В OBS откройте **Инструменты → Скрипты** и добавьте **Black_Kitty_Hotkeys.lua**. При обновлении замените путь к старому Lua на новый, чтобы сохранить одно назначение горячих клавиш.
3. Включите сервер OBS WebSocket в меню «Инструменты». В окне взаимодействия с котом откройте «Подключение», введите параметры своего OBS и нажмите «Создать служебный канал».
4. Для захвата откройте вкладку «Лицо» и выберите «Камера». Выберите камеру. Смотрите прямо, держите глаза открытыми, рот закрытым и нажмите «Калибровать».
5. В «Точной настройке каналов» можно отдельно ограничить поворот, кивок, взгляд, веки и мимику. Если камера не выдаёт кадры, временно деактивируйте другие источники этой камеры, затем попробуйте DirectShow MJPG. Чтобы освободить камеру, переключите источник лица на «Выключен».

Предпросмотр выключен при запуске. Он доступен во вкладке «Лицо» при открытом меню. Когда меню скрыто, кот продолжает получать данные мимики. Для работы без камеры оставьте источник лица выключенным. Для Stream Deck запустите com.aracei.blackkitty.streamDeckPlugin и следуйте STREAM_DECK.md.

Во вкладке «Живость» взгляд и движения головы включаются отдельно. Для прищура удерживайте NumPad 0. Если обновляете существующую установку, обновите HTML и LUA-скрипт, затем перезагрузите браузерный источник и скрипт OBS.

## English

Extract the ZIP to a permanent folder. Add **Black_Kitty_OBS_0.9.5.html** as an OBS Browser Source with Local file checked. Add **Black_Kitty_Hotkeys.lua** in Tools → Scripts. Enable OBS WebSocket with authentication, connect the avatar and create the control channel in its Connection tab. Select the local tracker in the Face tab to start it, then select your camera and calibrate with your face at rest. For voice-only use, keep Face capture off. See STREAM_DECK.md for the optional plugin.

In the Life tab, eye gaze and head motion have separate toggles. Hold NumPad 0 to squint. Reload the Browser Source and Lua script after updating them.
