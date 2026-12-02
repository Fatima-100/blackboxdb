@echo off
REM run.bat - B14: Start BlackBoxDB Flask application.
if exist .venv\Scripts\activate.bat (
    call .venv\Scripts\activate.bat
)
echo Starting BlackBoxDB on http://127.0.0.1:5000 ...
python app.py
