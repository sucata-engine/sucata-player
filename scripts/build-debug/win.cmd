echo Building Sucata for Windows...

echo Building sucata-player.exe...
odin build src/ -out:sucata-player.exe -debug -linker:msvc -sanitize:address

echo Done!

