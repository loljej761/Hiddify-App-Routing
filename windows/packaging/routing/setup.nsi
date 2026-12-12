Unicode true
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"

!define NAME "Hiddify App Routing"
!define VERSION "5.9.15-r9"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\HiddifyAppRouting"
!define RUN_KEY "Software\Microsoft\Windows\CurrentVersion\Run"
!define STARTUP_APPROVED "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"
!define SERVICE_KEY "SYSTEM\CurrentControlSet\Services\HiddifyAdminBG"

Name "${NAME}"
OutFile "${OUTPUT}"
InstallDir "$PROGRAMFILES64\Hiddify App Routing"
RequestExecutionLevel admin
SetCompressor /SOLID lzma
ShowInstDetails show
ShowUninstDetails show
VIProductVersion "5.9.15.9"
VIAddVersionKey "ProductName" "${NAME}"
VIAddVersionKey "FileDescription" "Hiddify App Routing Setup"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "CompanyName" "Local build based on the Hiddify project"
VIAddVersionKey "LegalCopyright" "Hiddify project contributors"

!define MUI_ABORTWARNING
!define MUI_LANGDLL_REGISTRY_ROOT HKLM
!define MUI_LANGDLL_REGISTRY_KEY "${UNINSTALL_KEY}"
!define MUI_LANGDLL_REGISTRY_VALUENAME "InstallerLanguage"
!define MUI_ICON "${ICON}"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "${PAYLOAD}\LICENSE-Hiddify.txt"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "Russian"

LangString NeedX64 ${LANG_ENGLISH} "This installer requires 64-bit Windows."
LangString NeedX64 ${LANG_RUSSIAN} "Требуется 64-разрядная Windows."
LangString CloseHiddify ${LANG_ENGLISH} "Exit Hiddify through the system tray, then run this installer again."
LangString CloseHiddify ${LANG_RUSSIAN} "Полностью выйдите из Hiddify через трей и запустите установщик снова."
LangString ServiceError ${LANG_ENGLISH} "The VPN service could not be removed. Close Hiddify or restart Windows and try again."
LangString ServiceError ${LANG_RUSSIAN} "Не удалось удалить службу VPN. Закройте Hiddify или перезагрузите Windows и повторите попытку."

!macro StopOwnedService
  ReadRegStr $0 HKLM "${SERVICE_KEY}" "ImagePath"
  ${If} $0 == "$\"$INSTDIR\HiddifyAdmin.exe$\" admin_bgservice run"
  ${OrIf} $0 == "$INSTDIR\HiddifyAdmin.exe admin_bgservice run"
    ExecWait '$\"$INSTDIR\HiddifyAdmin.exe$\" admin_bgservice uninstall' $1
    ${If} $1 != 0
      MessageBox MB_ICONSTOP "$(ServiceError)" /SD IDOK
      Abort
    ${EndIf}
  ${EndIf}
!macroend

!macro CheckAppClosed
  FindWindow $0 "FLUTTER_RUNNER_WIN32_WINDOW" "Hiddify"
  ${If} $0 != 0
    MessageBox MB_ICONSTOP "$(CloseHiddify)" /SD IDOK
    Abort
  ${EndIf}
!macroend

Function .onInit
  SetRegView 64
  !insertmacro MUI_LANGDLL_DISPLAY
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "$(NeedX64)" /SD IDOK
    Abort
  ${EndIf}
  StrCpy $INSTDIR "$PROGRAMFILES64\Hiddify App Routing"
  ReadRegStr $0 HKLM "${UNINSTALL_KEY}" "InstallLocation"
  ${If} $0 != ""
    StrCpy $INSTDIR $0
  ${EndIf}
  !insertmacro CheckAppClosed
FunctionEnd

Section "Application"
  !insertmacro StopOwnedService
  SetOutPath "$INSTDIR"
  File /r "${PAYLOAD}\*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  SetShellVarContext all
  CreateDirectory "$SMPROGRAMS\Hiddify App Routing"
  CreateShortcut "$SMPROGRAMS\Hiddify App Routing\Hiddify App Routing.lnk" "$INSTDIR\Hiddify.exe"
  WriteRegStr HKLM "${UNINSTALL_KEY}" "DisplayName" "${NAME}"
  WriteRegStr HKLM "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKLM "${UNINSTALL_KEY}" "Publisher" "Local build based on Hiddify"
  WriteRegStr HKLM "${UNINSTALL_KEY}" "URLInfoAbout" "https://github.com/hiddify/hiddify-app"
  WriteRegStr HKLM "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\Hiddify.exe"
  WriteRegStr HKLM "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${UNINSTALL_KEY}" "UninstallString" "$\"$INSTDIR\Uninstall.exe$\""
  WriteRegDWORD HKLM "${UNINSTALL_KEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNINSTALL_KEY}" "NoRepair" 1
SectionEnd

Function un.onInit
  SetRegView 64
  !insertmacro MUI_UNGETLANGUAGE
  !insertmacro CheckAppClosed
FunctionEnd

Section "Uninstall"
  !insertmacro StopOwnedService
  ReadRegStr $0 HKCU "${RUN_KEY}" "hiddify"
  ${If} $0 == "$\"$INSTDIR\Hiddify.exe$\" --autostart"
    DeleteRegValue HKCU "${RUN_KEY}" "hiddify"
    DeleteRegValue HKCU "${STARTUP_APPROVED}" "hiddify"
  ${EndIf}
  !include "${UNINSTALL_LIST}"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  SetShellVarContext all
  Delete "$SMPROGRAMS\Hiddify App Routing\Hiddify App Routing.lnk"
  RMDir "$SMPROGRAMS\Hiddify App Routing"
  DeleteRegKey HKLM "${UNINSTALL_KEY}"
SectionEnd
