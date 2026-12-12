@echo off
rem Baut den Bitstream. Dauer: einige Minuten. Ergebnis: out\arty_gui_test.bit
cd /d "%~dp0"
set VIVADO=C:\AMDDesignTools\2026.1\Vivado\bin\vivado.bat
if not exist "%VIVADO%" (
  echo Vivado nicht gefunden unter %VIVADO%
  echo Pfad in dieser Datei in der Zeile "set VIVADO=" anpassen.
  pause
  exit /b 1
)
if not exist out mkdir out
call "%VIVADO%" -mode batch -nojournal -source build.tcl -log out\vivado.log
echo.
if exist out\arty_gui_test.bit (
  echo FERTIG: out\arty_gui_test.bit ist da. Weiter mit 2_program.bat
) else (
  echo FEHLER: kein Bitstream. Die Meldungen stehen in out\vivado.log
)
pause
