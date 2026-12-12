@echo off
setlocal
cd /d "%~dp0"

set "PYTHON=%~dp0.venv\Scripts\python.exe"
set "ENV_FILE=%~dp0.env"

if not exist "%ENV_FILE%" (
    if not exist "%~dp0.env.example" (
        echo Missing .env.example.
        goto failed
    )
    copy /y "%~dp0.env.example" "%ENV_FILE%" >nul
    if errorlevel 1 (
        echo Could not create .env from .env.example.
        goto failed
    )
    echo Created .env. Review its Supabase URL and anon/publishable key.
)

if not exist "%PYTHON%" (
    echo Missing .venv\Scripts\python.exe.
    echo Create a Python 3.12+ virtual environment and install requirements-dev.txt first.
    goto failed
)

for /f "usebackq eol=# tokens=1,* delims==" %%A in ("%ENV_FILE%") do (
    if not "%%A"=="" set "%%A=%%B"
)

if not defined LMS_API_PORT set "LMS_API_PORT=8002"

if not defined SUPABASE_URL (
    echo SUPABASE_URL is missing in .env.
    goto failed
)
if /i "%SUPABASE_URL%"=="https://your-project.supabase.co" (
    echo Replace the example SUPABASE_URL in .env with your project URL.
    goto failed
)
if not defined SUPABASE_ANON_KEY (
    echo SUPABASE_ANON_KEY is missing in .env.
    goto failed
)
if /i "%SUPABASE_ANON_KEY%"=="your-supabase-anon-key" (
    echo Replace the example SUPABASE_ANON_KEY in .env.
    goto failed
)

"%PYTHON%" -c "import django, supabase, debug_toolbar" >nul 2>&1
if errorlevel 1 (
    echo Installing Python development dependencies from requirements-dev.txt...
    "%PYTHON%" -m pip install -r requirements-dev.txt
    if errorlevel 1 goto failed
)

if /i "%DJANGO_SECRET_KEY%"=="replace-with-a-long-random-secret" set "DJANGO_SECRET_KEY="
if not defined DJANGO_SECRET_KEY (
    for /f "delims=" %%S in ('.venv\Scripts\python.exe -c "import secrets; print(secrets.token_urlsafe(50))"') do set "DJANGO_SECRET_KEY=%%S"
)
set "DJANGO_DEBUG=true"

"%PYTHON%" manage.py check
if errorlevel 1 goto failed

echo.
echo Techbridge API: http://127.0.0.1:%LMS_API_PORT%/api/
echo API documentation: API.md
echo Press Ctrl+C to stop the server.
echo.
"%PYTHON%" manage.py runserver 127.0.0.1:%LMS_API_PORT%
set "SERVER_EXIT_CODE=%ERRORLEVEL%"
pause
exit /b %SERVER_EXIT_CODE%

:failed
echo.
pause
exit /b 1
