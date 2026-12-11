@echo off
chcp 65001 >nul
rem Запуск сервера магазина. Окно не закрывайте, пока пользуетесь приложением.
cd /d "%~dp0"
if not exist .venv\Scripts\python.exe (
  echo Сначала запустите setup_windows.bat
  pause & exit /b 1
)
call .venv\Scripts\activate.bat
rem Новые библиотеки, изменения структуры базы и демо-данные после git pull
rem применяются сами; уже сохранённые данные не теряются.
pip install -q -r requirements.txt || (pause & exit /b 1)
python -m alembic upgrade head || (pause & exit /b 1)
python seed.py || (pause & exit /b 1)
python server.py
pause
