' AZonne Nightly: portable launcher.
' Keeps every file the app writes beside AZonne.exe (userdata\), so an
' uninstall leaves nothing behind in %APPDATA% or the system TEMP.
Option Explicit

Dim shell, fso, here, exePath, userData
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

here = fso.GetParentFolderName(WScript.ScriptFullName)
exePath = fso.BuildPath(here, "AZonne.exe")
userData = fso.BuildPath(here, "userdata")

If Not fso.FolderExists(userData) Then fso.CreateFolder(userData)

Dim tmp: tmp = fso.BuildPath(userData, "tmp")
If Not fso.FolderExists(tmp) Then fso.CreateFolder(tmp)

' WshEnvironment items are strings, not objects: assign without Set.
shell.Environment("PROCESS")("AZONNE_PORTABLE_DIR") = here
shell.Environment("PROCESS")("TEMP") = tmp
shell.Environment("PROCESS")("TMP") = tmp

shell.CurrentDirectory = here
shell.Run """" & exePath & """", 1, False
