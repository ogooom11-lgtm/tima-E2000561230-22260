@echo off
REM ===========================================================================
REM  بناء رصين المالي لويندوز (إصدار Release)
REM  يغلق التطبيق أولاً إن كان يعمل — قفل WebView2Loader.dll من نسخة قيد
REM  التشغيل هو السبب الوحيد الشائع لفشل البناء (MSB3027/MSB3021).
REM  الاستخدام:  tool\build_windows.bat   (أي معاملات إضافية تُمرَّر لـ flutter)
REM ===========================================================================
taskkill /F /IM tima_one.exe >nul 2>&1
taskkill /F /IM raseen_one.exe >nul 2>&1
flutter build windows --release %*
if errorlevel 1 (
    echo.
    echo [فشل البناء] راجع الأخطاء أعلاه.
    exit /b 1
)
echo.
echo [نجح البناء] الملفات في: build\windows\x64\runner\Release\
