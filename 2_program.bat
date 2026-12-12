@echo off
rem Laedt den Bitstream ueber USB ins FPGA. Nach Aus-/Einschalten ist er wieder weg.
cd /d "%~dp0"
set VIVADO=C:\AMDDesignTools\2026.1\Vivado\bin\vivado.bat
if not exist out\arty_gui_test.bit (
  echo Kein Bitstream vorhanden. Zuerst 1_build.bat starten.
  pause
  exit /b 1
)
call "%VIVADO%" -mode batch -nojournal -source program.tcl -log out\program.log
echo.
echo Wenn oben kein ERROR steht, laeuft das Design. Weiter mit 3_gui.bat
pause
