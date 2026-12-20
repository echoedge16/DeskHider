#SingleInstance, Force
#Persistent

; --- Tunables ---------------------------------------------------------------
FadeDuration  := 300 ; ms spent fading out / fading in
FadeStepMs    := 16  ; ms between alpha updates (~60 fps)
DoubleClickMs := 300 ; max gap between the two clicks of the double-click

; System tray menu setup
Menu, Tray, NoStandard
Menu, Tray, Add, Hide or Show Icons, ToggleIconsHandler
Menu, Tray, Add, Exit              , QuitScript

; Specify a tooltip for the system tray icon
Menu, Tray, Tip , DeskHider

DesktopIconsIsShow := 1


#If IsDesktopUnderMouse()
~LButton::
	LButton_presses++
	if (LButton_presses=2)
		if (!IsObject(GetDesktopIconUnderMouse()) or DesktopIconsIsShow=0)
			DesktopIconsIsShow:=ToggleDesktopIcons()
	SetTimer, KeyLButton, -%DoubleClickMs%
return

KeyLButton:
	LButton_presses := 0
return

IsDesktopUnderMouse()
{
	MouseGetPos, , , OutputVarWin
	WinGetClass, OutputVarClass, % "ahk_id" OutputVarWin
	if (OutputVarClass="WorkerW" or OutputVarClass="Progman")
		return, 1
	else
		return, 0
}

; Desktop icons live in the SysListView321 control inside Progman/WorkerW. Since
; Windows 8.1 a child window may carry WS_EX_LAYERED, so the control's own alpha
; is animated and the window is only hidden once it is already invisible. The
; layered style is dropped again afterwards to leave Explorer's control in the
; state Explorer created it in.
ToggleDesktopIcons()
{
	global DesktopIconsIsShow
	static IsFading := 0
	if (IsFading or !(hwnd := GetIconsListViewHwnd()))
		return, DesktopIconsIsShow
	IsFading := 1
	if DllCall("IsWindowVisible", "Ptr", hwnd)
	{
		FadeIconsWindow(hwnd, 255, 0)
		WinHide, ahk_id %hwnd%
		result := 0
	}
	else
	{
		SetIconsAlpha(hwnd, 0)
		WinShow, ahk_id %hwnd%
		FadeIconsWindow(hwnd, 0, 255)
		result := 1
	}
	ResetIconsStyle(hwnd)
	IsFading := 0
	return, result
}

GetIconsListViewHwnd()
{
	ControlGet, OutputVarHwnd, Hwnd,, SysListView321, ahk_class WorkerW
	if (OutputVarHwnd="")
		ControlGet, OutputVarHwnd, Hwnd,, SysListView321, ahk_class Progman
	return, OutputVarHwnd
}

FadeIconsWindow(hwnd, fromAlpha, toAlpha)
{
	global FadeDuration, FadeStepMs
	SetIconsAlpha(hwnd, fromAlpha)
	frames := Round(FadeDuration / FadeStepMs)
	if (frames < 1)
		frames := 1
	loop, % frames
	{
		t := A_Index / frames
		SetIconsAlpha(hwnd, Round(fromAlpha + (toAlpha - fromAlpha) * t * t * (3 - 2 * t)))
		Sleep, % FadeStepMs
	}
	SetIconsAlpha(hwnd, toAlpha)
}

SetIconsAlpha(hwnd, alpha)
{
	static WS_EX_LAYERED := 0x00080000, LWA_ALPHA := 0x2
	styles := GetIconsExStyle(hwnd)
	if !(styles & WS_EX_LAYERED)
	{
		SetIconsExStyle(hwnd, styles | WS_EX_LAYERED)
		RedrawIconsWindow(hwnd)
	}
	DllCall("SetLayeredWindowAttributes", "Ptr", hwnd, "UInt", 0, "UChar", alpha, "UInt", LWA_ALPHA)
}

ResetIconsStyle(hwnd)
{
	static WS_EX_LAYERED := 0x00080000
	SetIconsAlpha(hwnd, 255)
	styles := GetIconsExStyle(hwnd)
	if (styles & WS_EX_LAYERED)
		SetIconsExStyle(hwnd, styles & ~WS_EX_LAYERED)
	RedrawIconsWindow(hwnd)
}

GetIconsExStyle(hwnd)
{
	static GWL_EXSTYLE := -20
		fn := A_PtrSize=8 ? "GetWindowLongPtrW" : "GetWindowLongW"
	return, DllCall(fn, "Ptr", hwnd, "Int", GWL_EXSTYLE, "Ptr")
}

SetIconsExStyle(hwnd, styles)
{
	static GWL_EXSTYLE := -20
		fn := A_PtrSize=8 ? "SetWindowLongPtrW" : "SetWindowLongW"
	return, DllCall(fn, "Ptr", hwnd, "Int", GWL_EXSTYLE, "Ptr", styles, "Int")
}

RedrawIconsWindow(hwnd)
{
	; RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_UPDATENOW | RDW_FRAME
	return, DllCall("RedrawWindow", "Ptr", hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x585)
}


GetDesktopIconUnderMouse() {
	static MEM_COMMIT := 0x1000, MEM_RELEASE := 0x8000, PAGE_ReadWRITE := 0x04
		, PROCESS_VM_OPERATION := 0x0008, PROCESS_VM_READ := 0x0010
		, LVM_GETITEMCOUNT := 0x1004, LVM_GETITEMRECT := 0x100E

	Icon := ""
	MouseGetPos, x, y, hwnd
	if not (hwnd = WinExist("ahk_class Progman") || hwnd = WinExist("ahk_class WorkerW"))
		return
	ControlGet, hwnd, HWND, , SysListView321
	if not WinExist("ahk_id" hwnd)
		return
	WinGet, pid, PID
	if (hProcess := DllCall("OpenProcess" , "UInt", Process_VM_OPERATION|Process_VM_Read, "Int",  false, "UInt", pid)) {
		VarSetCapacity(iCoord, 16)
		SendMessage, %LVM_GETITEMCOUNT%, 0, 0
		loop, %ErrorLevel% {
			pItemCoord := DllCall("VirtualAllocEx", "Ptr", hProcess, "Ptr", 0, "UInt", 16, "UInt", MEM_COMMIT, "UInt", PAGE_ReadWRITE)
			SendMessage, %LVM_GETITEMRECT%, % A_Index-1, %pItemCoord%
			DllCall("ReadProcessMemory", "Ptr", hProcess, "Ptr", pItemCoord, "Ptr", &iCoord, "UInt", 16, "UInt", 0)
			DllCall("VirtualFreeEx", "Ptr", hProcess, "Ptr", pItemCoord, "UInt", 0, "UInt", MEM_RELEASE)
			left   := NumGet(iCoord,  0, "Int")
			top    := NumGet(iCoord,  4, "Int")
			Right  := NumGet(iCoord,  8, "Int")
			bottom := NumGet(iCoord, 12, "Int")
			if (left < x and x < Right and top < y and y < bottom) {
				ControlGet, list, List
				RegExMatch(StrSplit(list, "`n")[A_Index], "O)(.*)\t(.*)\t(.*)\t(.*)", Match)
				Icon := {left:left, top:top, Right:Right, bottom:bottom
					, name:Match[1], size:Match[2], type:Match[3]
				; Delete extraneous date characters (https://goo.gl/pMw6AM):
				; - Unicode LTR (Left-to-Right) mark (0x200E = 8206)
				; - Unicode RTL (Right-to-Left) mark (0x200F = 8207)
					, date:RegExReplace(Match[4], A_IsUnicode ? "[\x{200E}-\x{200F}]" : "\?")}
				break
			}
		}
		DllCall("CloseHandle", "Ptr", hProcess)
	}
	return Icon
}


ToggleIconsHandler:
	DesktopIconsIsShow := ToggleDesktopIcons()
return

; QuitScript subroutine
QuitScript:
	ExitApp
Return
