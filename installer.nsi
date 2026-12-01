; ─────────────────────────────────────────────────────────────────────────────
; Max Alsaqaf Player - NSIS Installer Script
; يُنشئ ملف تثبيت EXE يضغط على كل ملفات التطبيق
; ─────────────────────────────────────────────────────────────────────────────
!define APP_NAME     "Max Alsaqaf Player"
!define APP_VERSION  "1.0.0"
!define APP_EXE      "max_alsaqaf.exe"
!define PUBLISHER    "Max Alsaqaf"
!define INSTALL_DIR  "$PROGRAMFILES64\MaxAlsaqafPlayer"
!define REG_KEY      "Software\Microsoft\Windows\CurrentVersion\Uninstall\MaxAlsaqafPlayer"

; --- إعدادات عامة ---
Name            "${APP_NAME}"
OutFile         "MaxAlsaqafPlayer_Setup_v${APP_VERSION}.exe"
InstallDir      "${INSTALL_DIR}"
InstallDirRegKey HKLM "${REG_KEY}" "InstallLocation"
RequestExecutionLevel admin
SetCompressor   lzma

; --- واجهة جميلة ---
!include "MUI2.nsh"
!define MUI_ABORTWARNING
!define MUI_ICON "windows\runner\resources\app_icon.ico"
!define MUI_UNICON "windows\runner\resources\app_icon.ico"
!define MUI_WELCOMEFINISHPAGE_BITMAP_NOSTRETCH

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "Arabic"
!insertmacro MUI_LANGUAGE "English"

; ─── قسم التثبيت ─────────────────────────────────────────────────────────────
Section "Install"
  SetOutPath "$INSTDIR"
  
  ; نسخ كل محتوى مجلد build\windows\x64\runner\Release
  File /r "build\windows\x64\runner\Release\*.*"
  
  ; إنشاء اختصار في Start Menu
  CreateDirectory "$SMPROGRAMS\${APP_NAME}"
  CreateShortcut  "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk" \
                  "$INSTDIR\${APP_EXE}"
  CreateShortcut  "$SMPROGRAMS\${APP_NAME}\Uninstall.lnk" \
                  "$INSTDIR\Uninstall.exe"
  
  ; إنشاء اختصار على سطح المكتب
  CreateShortcut "$DESKTOP\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}"
  
  ; تسجيل التطبيق في Add/Remove Programs
  WriteRegStr HKLM "${REG_KEY}" "DisplayName"      "${APP_NAME}"
  WriteRegStr HKLM "${REG_KEY}" "DisplayVersion"   "${APP_VERSION}"
  WriteRegStr HKLM "${REG_KEY}" "Publisher"        "${PUBLISHER}"
  WriteRegStr HKLM "${REG_KEY}" "InstallLocation"  "$INSTDIR"
  WriteRegStr HKLM "${REG_KEY}" "UninstallString"  '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKLM "${REG_KEY}" "NoModify"       1
  WriteRegDWORD HKLM "${REG_KEY}" "NoRepair"       1
  
  ; تسجيل كمشغّل افتراضي للفيديوهات
  WriteRegStr HKCU "Software\Classes\.mp4" "" "MaxAlsaqafPlayer.mp4"
  WriteRegStr HKCU "Software\Classes\.mkv" "" "MaxAlsaqafPlayer.mkv"
  WriteRegStr HKCU "Software\Classes\.avi" "" "MaxAlsaqafPlayer.avi"
  WriteRegStr HKCU "Software\Classes\.mov" "" "MaxAlsaqafPlayer.mov"
  WriteRegStr HKCU "Software\Classes\.webm" "" "MaxAlsaqafPlayer.webm"
  
  WriteRegStr HKCU "Software\Classes\MaxAlsaqafPlayer.mp4" "" "${APP_NAME}"
  WriteRegStr HKCU "Software\Classes\MaxAlsaqafPlayer.mp4\shell\open\command" "" '"$INSTDIR\${APP_EXE}" "%1"'
  WriteRegStr HKCU "Software\Classes\MaxAlsaqafPlayer.mkv\shell\open\command" "" '"$INSTDIR\${APP_EXE}" "%1"'
  WriteRegStr HKCU "Software\Classes\MaxAlsaqafPlayer.avi\shell\open\command" "" '"$INSTDIR\${APP_EXE}" "%1"'
  WriteRegStr HKCU "Software\Classes\MaxAlsaqafPlayer.mov\shell\open\command" "" '"$INSTDIR\${APP_EXE}" "%1"'
  WriteRegStr HKCU "Software\Classes\MaxAlsaqafPlayer.webm\shell\open\command" "" '"$INSTDIR\${APP_EXE}" "%1"'
  
  ; إنشاء Uninstaller
  WriteUninstaller "$INSTDIR\Uninstall.exe"
SectionEnd

; ─── قسم إلغاء التثبيت ───────────────────────────────────────────────────────
Section "Uninstall"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir /r "$INSTDIR"
  
  Delete "$DESKTOP\${APP_NAME}.lnk"
  RMDir /r "$SMPROGRAMS\${APP_NAME}"
  
  DeleteRegKey HKLM "${REG_KEY}"
  DeleteRegKey HKCU "Software\Classes\MaxAlsaqafPlayer.mp4"
  DeleteRegKey HKCU "Software\Classes\MaxAlsaqafPlayer.mkv"
  DeleteRegKey HKCU "Software\Classes\MaxAlsaqafPlayer.avi"
  DeleteRegKey HKCU "Software\Classes\MaxAlsaqafPlayer.mov"
  DeleteRegKey HKCU "Software\Classes\MaxAlsaqafPlayer.webm"
SectionEnd

