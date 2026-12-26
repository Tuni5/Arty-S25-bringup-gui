@echo off
rem Builds the bitstream. Takes a few minutes. Result: out\arty_gui_test.bit
cd /d "%~dp0"
set VIVADO=C:\AMDDesignTools\2026.1\Vivado\bin\vivado.bat
if not exist "%VIVADO%" (
  echo Vivado not found at %VIVADO%
  echo Adjust the path in the "set VIVADO=" line of this file.
  pause
  exit /b 1
)
if not exist out mkdir out
call "%VIVADO%" -mode batch -nojournal -source build.tcl -log out\vivado.log
echo.
if exist out\arty_gui_test.bit (
  echo DONE: out\arty_gui_test.bit is ready. Next: 2_program.bat
) else (
  echo ERROR: no bitstream. The messages are in out\vivado.log
)
pause
