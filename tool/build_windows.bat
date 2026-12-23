@echo off
REM ===========================================================================
REM  بناء رصين/FinAxis لويندوز (إصدار Release)
REM  يغلق التطبيق أولاً إن كان يعمل — قفل WebView2Loader.dll من نسخة قيد
REM  التشغيل هو السبب الوحيد الشائع لفشل البناء (MSB3027/MSB3021).
REM
REM  إعدادات الترخيص (اختيارية لكنها مطلوبة للتحقق القوي في الإصدارات
REM  الموزّعة) — تُمرَّر كمتغيرات بيئة قبل التشغيل:
REM    set FINAXIS_SERVER=https://your-license-server.example
REM    set FINAXIS_PUBLIC_KEY=base64url-ed25519-public-key
REM    set FINAXIS_SUPPORT=@your_support_handle
REM    tool\build_windows.bat
REM
REM  الاستخدام:  tool\build_windows.bat   (أي معاملات إضافية تُمرَّر لـ flutter)
REM ===========================================================================
setlocal
taskkill /F /IM tima_one.exe >nul 2>&1
taskkill /F /IM raseen_one.exe >nul 2>&1
taskkill /F /IM finaxis.exe >nul 2>&1

set DEFINES=
if defined FINAXIS_SERVER set DEFINES=%DEFINES% --dart-define=FINAXIS_SERVER=%FINAXIS_SERVER%
if defined FINAXIS_PUBLIC_KEY set DEFINES=%DEFINES% --dart-define=FINAXIS_PUBLIC_KEY=%FINAXIS_PUBLIC_KEY%
if defined FINAXIS_SUPPORT set DEFINES=%DEFINES% --dart-define=FINAXIS_SUPPORT=%FINAXIS_SUPPORT%

flutter build windows --release %DEFINES% %*
if errorlevel 1 (
    echo.
    echo [فشل البناء] راجع الأخطاء أعلاه.
    exit /b 1
)
echo.
echo [نجح البناء] الملفات في: build\windows\x64\runner\Release\
endlocal
