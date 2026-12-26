@echo off
setlocal

pushd "%~dp0"

set "ISCC=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
if not exist "%ISCC%" set "ISCC=%LocalAppData%\Programs\Inno Setup 6\ISCC.exe"
if not exist "%ISCC%" (
    echo Inno Setup 6 was not found. Install it from https://jrsoftware.org/isdl.php and run this script again.
    popd
    exit /b 1
)

echo Building patched DLL...
dotnet build Assembly-CSharp.csproj --configuration Release
if errorlevel 1 (
    popd
    exit /b 1
)

echo Building Windows installer...
"%ISCC%" /Qp installer\DuckWorld-Offline.iss
if errorlevel 1 (
    popd
    exit /b 1
)

echo Built: %CD%\dist\DuckWorld-Offline-Installer.exe

popd
endlocal
