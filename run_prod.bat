@echo off
REM BlackBoxDB Production / Viva WSGI Launcher (Waitress)
echo Starting BlackBoxDB on http://127.0.0.1:5000 (Waitress WSGI, 8 threads)...
python -m waitress --listen=127.0.0.1:5000 --threads=8 app:app
if errorlevel 1 (
    echo Waitress not installed; falling back to Flask dev server...
    python app.py
)
