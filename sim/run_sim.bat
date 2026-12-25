@echo off
cd /d "%~dp0"

REM Temporarily add C:\iverilog if Windows PATH does not already include it
if exist "C:\iverilog\bin\iverilog.exe" (
    set "PATH=C:\iverilog\bin;C:\iverilog\gtkwave\bin;%PATH%"
)

echo ============================================================
echo  Step 1: Compiling AXI4-Lite Slave + Testbench (iverilog)
echo ============================================================
iverilog -g2012 -o axi_slave_sim.out ..\rtl\axi4_lite_slave.sv ..\tb\axi4_lite_if.sv ..\tb\tb_axi_slave.sv
if errorlevel 1 (
    echo.
    echo [ERROR] Compile failed. Check the messages above!
    pause
    exit /b 1
)

echo.
echo ============================================================
echo  Step 2: Running Simulation (vvp)
echo ============================================================
vvp axi_slave_sim.out
if errorlevel 1 (
    echo.
    echo [ERROR] Simulation failed. Check the messages above!
    pause
    exit /b 1
)

echo.
echo ============================================================
echo  Step 3: Opening GTKWave (axi_slave.vcd)
echo ============================================================
where gtkwave >nul 2>&1
if errorlevel 1 (
    echo [INFO] GTKWave not found automatically.
    echo        Open gtkwave.exe manually and load sim\axi_slave.vcd
) else (
    start "" gtkwave axi_slave.vcd
)

echo.
pause
