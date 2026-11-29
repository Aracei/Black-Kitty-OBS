# Rebuild the Windows tracker

Development only. Use Windows x64 with Python 3.12. Install the pinned runtime dependencies from requirements.txt and PyInstaller 6.22.3. Run Build_Windows.ps1 with the path to the Face Landmarker model and an output directory.

The build uses the Google MediaPipe Face Landmarker float16 v1 task bundle (SHA-256 64184e229b263107bc2b804c6625db1341ff2bb731874b0bcc2fe6544e0bc9ff). It is also present in the historical 0.7.4 source archive. The bundled tracker reads the local model and never downloads it at runtime.

Copy the contents of the resulting Black_Kitty_Tracker folder into face-tracker beside the Lua script, excluding tracker.log. Package the current HTML, Lua, instructions, tracker runtime and applicable third-party notices together. The bundled tracker requires the current Lua session token and listens on IPv4 loopback only.

Build the optional .streamDeckPlugin installer with Elgato CLI from the root com.aracei.blackkitty.sdPlugin directory. The package has no required profile or layout.
