@echo off
rem Keeps the Express API running: starts it, and restarts it 10 seconds after it exits.
rem Started at boot by the "Jira Dashboard API" scheduled task (see install-api-service.ps1).
rem Output goes to logs\api.log in the repository root.

cd /d "%~dp0.."
if not exist logs mkdir logs

:loop
echo [%date% %time%] Starting Jira Dashboard API>> logs\api.log
node server\server.js >> logs\api.log 2>&1
echo [%date% %time%] API exited with code %errorlevel%; restarting in 10 seconds>> logs\api.log
rem ping is used as a delay because "timeout" needs a console, which a boot task does not have.
ping -n 11 127.0.0.1 > nul
goto loop
