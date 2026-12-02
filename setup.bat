@echo off
REM setup.bat - B14: Create virtual environment, install dependencies, verify setup.
if not exist .venv (
    echo Creating Python virtual environment...
    python -m venv .venv
)
call .venv\Scripts\activate.bat
echo Installing requirements...
pip install -r requirements.txt
if not exist .env (
    copy .env.example .env >nul
    echo Created .env from .env.example — edit DB_SERVER if needed.
)
echo Running setup check...
python check_setup.py
pause
