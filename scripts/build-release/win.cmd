echo Building Sucata for Windows...

echo Building sucata-player.exe...
odin build src/ -out:sucata-player.exe -o:speed -linker:msvc -extra-linker-flags:"/FORCE:MULTIPLE"
if errorlevel 1 exit /b 1

echo Done!

