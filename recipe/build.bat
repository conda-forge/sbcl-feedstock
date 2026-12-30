@echo off

if not defined CONDA_BUILD_CROSS_COMPILATION (
  set CONDA_BUILD_CROSS_COMPILATION=0
)

:: Build and install SBCL (builds in _conda-build dir and installs in PREFIX)
mkdir %SRC_DIR%\_conda-build
if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%
cd /d "%SRC_DIR%\_conda-build"
if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%
  :: robocopy tolerates long paths (xcopy does not) and exit codes 0-7 are success
  robocopy %SRC_DIR%\sbcl-source . /E /NFL /NDL /NJH /NJS
  if %ERRORLEVEL% GEQ 8 exit /b %ERRORLEVEL%

  if not "%target_platform%"=="win-arm64" set "CC=x86_64-w64-mingw32-gcc"

  :: The dll target needs to be added to the GNUmakefile
  :: This cannot be done by patching the source due to the tabulation needed by Makefile syntax
  powershell -noprofile -nologo -command "Add-Content -ErrorAction Stop -Path src\runtime\GNUmakefile -Value \"libsbcl.dll: `$(PIC_OBJS)\""
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%
  :: The text after each \" is unquoted for cmd, which eats a single ^, so $^ must be written $^^ to reach make as $^
  powershell -noprofile -nologo -command "Add-Content -ErrorAction Stop -Path src\runtime\GNUmakefile -Value \"`t`$(CC) -shared -o `$@ `$(filter %%.o,`$^^) `$(LIBS) `$(SOFLAGS) -Wl,--export-all-symbols -Wl,--out-implib,libsbcl.lib\""
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%

  if "%target_platform%"=="win-arm64" goto :make_arm64

  bash make.sh --fancy > nul
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%
  goto :make_done

:make_arm64
  :: Bootstrap from the upstream arm64 binary MSI (extracted administratively, no install)
  start /wait "" msiexec /a "%SRC_DIR%\sbcl-bootstrap\sbcl-bootstrap.msi" /qn TARGETDIR="%SRC_DIR%\sbcl-bootstrap\x"
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%

  set "SBCL_BOOT_EXE="
  for /f "delims=" %%F in ('dir /s /b "%SRC_DIR%\sbcl-bootstrap\x\sbcl.exe"') do set "SBCL_BOOT_EXE=%%F"
  if not defined SBCL_BOOT_EXE (
    echo ERROR: sbcl.exe not found in extracted bootstrap MSI
    exit /b 1
  )
  for %%I in ("%SBCL_BOOT_EXE%") do set "SBCL_BOOT_SRC=%%~dpI"
  :: Copy to a space-free location (robocopy exit codes below 8 are success)
  robocopy "%SBCL_BOOT_SRC%." "%SRC_DIR%\sbcl-bootstrap\bin" /E /NFL /NDL /NJH /NJS
  if %ERRORLEVEL% GEQ 8 exit /b %ERRORLEVEL%

  :: Config.arm64-win32 is patched (0005) to set CC = clang only when CC has make's default origin, so CC from the environment wins.
  :: CC points at the zig C compiler from the zig_win-arm64 activation (forward slashes for make/sh).
  if not defined ZIG_CC (
    echo ERROR: ZIG_CC is not defined; zig_win-arm64 activation is required
    exit /b 1
  )
  set "CC=%ZIG_CC:\=/%"
  echo Using CC=%CC%

  set "BOOT=%SRC_DIR:\=/%/sbcl-bootstrap/bin"
  :: --arch is mandatory: make-config.sh guesses from uname -m, which reports x86_64 under emulated msys
  bash make.sh --fancy --arch=arm64 --xc-host="%BOOT%/sbcl.exe --core %BOOT%/sbcl.core --dynamic-space-size 4096 --disable-debugger --no-userinit --no-sysinit"
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%

:make_done

  set "INSTALL_ROOT=%PREFIX%"
  set "SBCL_HOME=%PREFIX%\lib\sbcl"
  bash install.sh > nul
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%

  :: Install dynamic library. The dll target needs to be added to the GNUmakefile
  bash make-shared-library.sh > nul
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%

  copy /Y "src\runtime\libsbcl.dll" "%PREFIX%\bin\libsbcl.dll" > nul
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%
  copy /Y "src\runtime\libsbcl.lib" "%PREFIX%\lib\libsbcl.lib" > nul
  if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%

cd %SRC_DIR%

:: Copy the license files for conda-recipe compliance
copy %SRC_DIR%\sbcl-source\COPYING %SRC_DIR%\COPYING > nul
copy %SRC_DIR%\sbcl-source\CREDITS %SRC_DIR%\CREDITS > nul

:: Setting conda host environment variables
if not exist "%PREFIX%\etc\conda\activate.d\" mkdir "%PREFIX%\etc\conda\activate.d\"
if not exist "%PREFIX%\etc\conda\deactivate.d\" mkdir "%PREFIX%\etc\conda\deactivate.d\"

copy "%RECIPE_DIR%\scripts\activate.bat" "%PREFIX%\etc\conda\activate.d\sbcl-activate.bat" > nul
if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%
copy "%RECIPE_DIR%\scripts\deactivate.bat" "%PREFIX%\etc\conda\deactivate.d\sbcl-deactivate.bat" > nul
if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%

:: Provide sbclrc that loads files from sbclrc.d directory
if not exist "%PREFIX%\lib\sbcl\sbclrc.d\" mkdir "%PREFIX%\lib\sbcl\sbclrc.d\"
if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%

copy "%RECIPE_DIR%\sbclrc" "%PREFIX%\lib\sbcl\sbclrc" > nul
if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%
copy "%RECIPE_DIR%\sbclrc.d\00-README.lisp" "%PREFIX%\lib\sbcl\sbclrc.d\" > nul
if %ERRORLEVEL% neq 0 exit /b %ERRORLEVEL%
