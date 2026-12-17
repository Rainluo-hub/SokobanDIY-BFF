@echo off
setlocal
set "GODOT="
if exist "D:\Godot Engine\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64.exe" set "GODOT=D:\Godot Engine\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64.exe"
if not defined GODOT (
  for %%I in (godot.exe) do if not "%%~$PATH:I"=="" set "GODOT=%%~$PATH:I"
)
if not defined GODOT (
  echo Godot 4 was not found. Install Godot 4.7+ or add godot.exe to PATH.
  pause
  exit /b 1
)
pushd "%~dp0"
start "" "%GODOT%" -e --path "%CD%"
popd
exit /b 0
