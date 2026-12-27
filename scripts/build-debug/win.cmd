echo Building Sucata for Windows...

echo Building sucata-player.exe...
odin build src/ -out:sucata-player.exe -debug -linker:msvc -extra-linker-flags:"msvcrt.lib vcruntime.lib ucrt.lib /FORCE:MULTIPLE" -sanitize:address

echo Done!

