Unicode true
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"

!define NAME "Hiddify App Routing"
!define VERSION "5.9.15-r13"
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
VIProductVersion "5.9.15.13"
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
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE CheckDirectory
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_SHOWREADME
!define MUI_FINISHPAGE_SHOWREADME_TEXT "$(DesktopShortcut)"
!define MUI_FINISHPAGE_SHOWREADME_NOTCHECKED
!define MUI_FINISHPAGE_SHOWREADME_FUNCTION CreateDesktopShortcut
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "Russian"

LangString NeedX64 ${LANG_ENGLISH} "This installer requires 64-bit Windows."
LangString NeedX64 ${LANG_RUSSIAN} "Требуется 64-разрядная Windows."
LangString CloseHiddify ${LANG_ENGLISH} "Exit Hiddify through the system tray, then choose Retry."
LangString CloseHiddify ${LANG_RUSSIAN} "Полностью выйдите из Hiddify через трей и нажмите «Повторить»."
LangString ServiceError ${LANG_ENGLISH} "The VPN service could not be removed. Close Hiddify or restart Windows and try again."
LangString ServiceError ${LANG_RUSSIAN} "Не удалось удалить службу VPN. Закройте Hiddify или перезагрузите Windows и повторите попытку."

LangString MoveInstall ${LANG_ENGLISH} "To change the installation folder, uninstall the previous version first. Back up your profiles before uninstalling."
LangString MoveInstall ${LANG_RUSSIAN} "Чтобы сменить папку, сначала удалите прежнюю версию. Перед удалением сохраните резервную копию профилей."
LangString UseEmptyDir ${LANG_ENGLISH} "Select an empty folder or create a new folder for Hiddify App Routing."
LangString UseEmptyDir ${LANG_RUSSIAN} "Выберите пустую папку или создайте новую для Hiddify App Routing."

LangString DesktopShortcut ${LANG_ENGLISH} "Create a desktop shortcut"
LangString DesktopShortcut ${LANG_RUSSIAN} "Создать ярлык на рабочем столе"

Function CreateDesktopShortcut
  SetShellVarContext all
  IfFileExists "$DESKTOP\Hiddify App Routing.lnk" done
  ClearErrors
  SetOutPath "$INSTDIR"
  CreateShortcut "$DESKTOP\Hiddify App Routing.lnk" "$INSTDIR\Hiddify.exe"
  ${IfNot} ${Errors}
    WriteRegDWORD HKLM "${UNINSTALL_KEY}" "DesktopShortcut" 1
  ${EndIf}
  done:
FunctionEnd

Function CheckDirectory
  ReadRegStr $0 HKLM "${UNINSTALL_KEY}" "InstallLocation"
  ${If} $0 == $INSTDIR
    Return
  ${EndIf}
  ${If} $0 != ""
    MessageBox MB_ICONSTOP "$(MoveInstall)" /SD IDOK
    Abort
  ${EndIf}
  FindFirst $1 $2 "$INSTDIR\*"
  ${DoWhile} $2 != ""
    ${If} $2 != "."
    ${AndIf} $2 != ".."
      FindClose $1
      MessageBox MB_ICONSTOP "$(UseEmptyDir)" /SD IDOK
      Abort
    ${EndIf}
    FindNext $1 $2
  ${Loop}
  FindClose $1
FunctionEnd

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
  retry_close:
  FindWindow $0 "FLUTTER_RUNNER_WIN32_WINDOW" "Hiddify"
  ${If} $0 != 0
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "$(CloseHiddify)" /SD IDCANCEL IDRETRY retry_close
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
  Call CheckDirectory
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
  ReadRegDWORD $0 HKLM "${UNINSTALL_KEY}" "DesktopShortcut"
  ${If} $0 == 1
    Delete "$DESKTOP\Hiddify App Routing.lnk"
  ${EndIf}
  Delete "$SMPROGRAMS\Hiddify App Routing\Hiddify App Routing.lnk"
  RMDir "$SMPROGRAMS\Hiddify App Routing"
  DeleteRegKey HKLM "${UNINSTALL_KEY}"
SectionEnd
