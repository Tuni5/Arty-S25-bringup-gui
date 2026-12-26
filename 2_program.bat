@echo off
rem Loads the bitstream into the FPGA over USB. It is gone after a power cycle.
cd /d "%~dp0"
set VIVADO=C:\AMDDesignTools\2026.1\Vivado\bin\vivado.bat
if not exist out\arty_gui_test.bit (
  echo No bitstream found. Run 1_build.bat first.
  pause
  exit /b 1
)
call "%VIVADO%" -mode batch -nojournal -source program.tcl -log out\program.log
echo.
echo If there is no ERROR above, the design is running. Next: 3_gui.bat
pause
