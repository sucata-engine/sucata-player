@echo off
setlocal

set ROOT_DIR=%~dp0..\..

for /f "delims=" %%i in ('odin root') do set ODIN_ROOT=%%i

if not exist "%ODIN_ROOT%\vendor\ENet\lib\enet64.lib" (
	echo ENet library not found at %ODIN_ROOT%\vendor\ENet\lib\enet64.lib
	exit /b 1
)

if not exist "%ROOT_DIR%\src\enet\lib\windows" mkdir "%ROOT_DIR%\src\enet\lib\windows"
copy /y "%ODIN_ROOT%\vendor\ENet\lib\enet64.lib" "%ROOT_DIR%\src\enet\lib\windows\enet64.lib" || exit /b 1

echo ENet installed at src\enet\lib\windows\enet64.lib
