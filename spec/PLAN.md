# 메모앱 구현 계획 (SPEC.md만 보고 세운 계획)

All paths are under `C:\marketing-agent-runner\개인도구\메모앱\app\` unless noted. SPEC.md in this folder is the only requirement source.

## Fixed decisions
- Stack: C# WPF on .NET 10 (SDK installed). `UseWindowsForms=true` only for `NotifyIcon` and `Screen.AllScreens`; add `<Using Remove="System.Windows.Forms"/>` and `<Using Remove="System.Drawing"/>`. No NuGet packages. Front matter is flat `key: value`; hand-written parser (~40 lines).
- Body editor: plain `TextBox` holding raw markdown (round-trips exactly). Line breaks and bullets as typed; clicking `[ ]`/`[x]` toggles; Ctrl+click opens links; `**`/`~~` stay visible as text (allowed by SPEC §3).
- Memo identity = file path. Write UTF-8 without BOM via temp file + `File.Move(overwrite)`. Recognise own writes by comparing content with last-written text.
- Root pointer lives in `%APPDATA%\메모앱\root.txt` (rest of settings in `<root>\.설정.json`). Default root `C:\marketing-agent-runner\메모`.
- Switches: `--root <path>`, `--import <folder>` (headless import then exit), `--selfcheck` (exit 0/1).
- Each memo window's `Window.Title` = display title (scripts find windows by title).
- Build from WSL by `cd` into the app folder and running `cmd.exe /c dotnet build` (never pass the Korean path as an argument).
- Every new code file starts with a one-line Korean comment stating its role. Korean sentences end with "." not ":".

## Phase 1: Skeleton
- 1-2: `dotnet new wpf -n MemoApp -o app -f net10.0`; delete MainWindow; csproj tweaks above; App.xaml without StartupUri, `ShutdownMode="OnExplicitShutdown"`. Build passes.

## Phase 2: Core logic, no UI
- 2-1 `Memo.cs`: model (Path, Title, Body, Color, X, Y, Width, Height, Folded, Pinned top/normal/desktop, Hidden, Important, Created, Locked, Origin); unknown keys preserved; Parse/Serialize incl. trailing `# comment` and quoted values; file without front matter gets defaults; 8-colour palette (노랑·분홍·보라·하늘·민트·연두·주황·흰색) with body + darker title-bar colour; DisplayTitle; `FileNameFor` (strip invalid chars, trailing dots/spaces, reserved names, cap 50, fallback first line then `yyyyMMdd_HHmm`); `UniquePath` adds ` (2)`, ` (3)`.
- 2-2 `Settings.cs`: root, sidebar side, auto-hide, hotkeys (command → `"Alt+F1"`, empty = none), default font, autostart; System.Text.Json; root.txt pointer; `ApplyAutostart` via `HKCU\...\Run`.
- 2-3 `Layout.cs` (pure geometry): `Arrange` rows from work-area top-left without overlap, overflow cascades; `EnsureVisible` (title bar must overlap some monitor ≥40×12 else move to primary); `Cascade(i)`; `MonitorTopAt(x)`.
- 2-4 `Native.cs`: SetWindowPos, `ForceTopmost` (TOPMOST|NOMOVE|NOSIZE|NOACTIVATE); WM_WINDOWPOSCHANGING hook forcing HWND_BOTTOM for desktop-pinned memos; `HotkeyHost` (message-only HwndSource, parse strings, RegisterHotKey, event, report failed combos).
- 2-5 `MemoStore.cs`: LoadAll (recursive `*.md`, skip segments starting with `.`), Folders; Create (timestamp name), Save (atomic, record written text, one-time rename from timestamp name to first line on first non-empty save), Rename, MoveTo, Trash (set origin, move to `.휴지통\`), Restore, Purge, AddFolder, RenameFolder (flush saves first); FileSystemWatcher on root incl. subfolders, no filter; per-path 300ms debounce on Dispatcher; read with FileShare.ReadWrite, 3 retries 100ms; ignore own writes; Renamed updates path; folder events or watcher Error → `Reconcile()` full rescan by path; events Added/Changed/Removed/Moved.
- 2-6 `Importer.cs`: `*.stf` read with `Encoding.Unicode`, trim trailing NULs; mtime → created; default colour; `Layout.Cascade` positions; output to `가져온 메모\`; return count; tray command confirms if folder non-empty.
- 2-7 `SelfCheck.cs`: round-trip parse/serialize (comment, Korean, no front matter); naming rules; EnsureVisible with x=-3000 and with secondary monitor removed; Arrange no overlaps.

## Phase 3: Memo window and app core
- 3-1 `MemoWindow.xaml(.cs)`: WindowStyle None + WindowChrome (6px resize, CaptionHeight 0), no transparency, ShowInTaskbar false, ShowActivated false when opened by watcher. 24px title bar: `+`, title or modified time, `×` (hide); AutomationProperties.Name "새 메모"/"숨기기". DragMove on title bar (click vs drag by position compare); double-click folds/unfolds (folded height 26, stored height keeps unfolded size); save x/y/w/h 500ms after move/resize end; Locked disables move/resize. Top-edge tab: folded and Top within 10px of `MonitorTopAt` → snap to top edge, narrow `<<title>>` strip; click unfolds downward; tab mode derived from saved state. Autosave 1s after typing; save on close. "Being edited" = unsaved changes or keystroke < 3s ago → outside change shows yellow bar "바깥에서 바뀜, 불러오기" (click reloads); otherwise apply immediately keeping caret. Enter after a `- ` line continues the list. Context menu (title bar and body; body adds 잘라내기/복사/붙여넣기): 새 메모, 제목 입력 (inline in title bar), 색상 (8), 접기/펼치기, 중요 표시, 위치 (항상 위에, 보통, 바탕화면에 고정), 좌표 고정, 다른 폴더로 보내기 (from store.Folders), 파일 위치 열기 (`explorer /select,`), 숨기기, 삭제. No Esc handler at all.
- 3-2 `App.xaml.cs`: switches; single instance (named Mutex; second launch signals EventWaitHandle → open sidebar); memo→window registry synced with store events; commands NewMemo, ShowMemo (front, keep fold), HideMemo, DeleteMemo, MoveMemo, ShowAll, HideAll, FoldAll(bool), ArrangeAll, PinAll(mode), ShowOnlyFolder, HideFolder, OpenSidebar(tab?, focusSearch?), Exit (save all, dispose tray, unregister hotkeys). Startup restores non-hidden memos as saved, EnsureVisible on each and on DisplaySettingsChanged; apply autostart.

## Phase 4: Surrounding windows
- 4-1 `SidebarWindow.xaml(.cs)`: handle (~16×80, `◀`, edge of primary monitor per settings, vertically centred) or panel (340 wide, full work-area height; collapses on deactivate unless pinned). Toolbar: pin, `+`, settings; search (title+body); list: important first then most recently modified, colour dot, ellipsis, hidden at 0.45 opacity, click → ShowMemo. Left tabs: 전체, one per folder, 휴지통. Context menus: folder tab (새 메모, 폴더 추가, 이름 바꾸기, 이 폴더만 보기, 이 폴더 모두 숨기기), memo row (보기, 숨기기, 제목 입력, 중요 표시, 다른 폴더로 보내기, 삭제), trash row (되살리기, 완전 삭제). Small name prompt in code. Re-assert topmost every 1s and on memo activation / pin change (`ponytail:` timer; switch to foreground-change hook if flicker).
- 4-2 `Tray.cs`: NotifyIcon with a yellow square drawn in code; left click opens sidebar; menu = all SPEC §5 commands + "기존 메모 가져오기…" (OpenFolderDialog → Importer); items show hotkeys; balloon on hotkey registration failure ("Alt+F1을 다른 프로그램이 쓰고 있습니다.").
- 4-3 `SettingsWindow.xaml(.cs)`: root (OpenFolderDialog), sidebar side, auto-hide, default font, autostart; hotkey box per command (PreviewKeyDown records, Backspace clears); save re-registers hotkeys, reapplies autostart; root change asks for restart.

## Phase 5: Integration
- 5-1: wire Sidebar, Tray, HotkeyHost in App; activation/pin changes notify sidebar; 휴지통/설정/메모 찾기 commands. Build passes.
- 5-2: run with `--root C:\temp\memo-test`, exercise every menu item and command, fix wiring.

## Phase 6: Verification assets
- 6-1 `tests\accept.ps1` (UTF-8 with BOM, Windows PowerShell 5.1, UIAutomationClient + Add-Type user32 + SendKeys, nothing to install). Temp root, start `MemoApp.exe --root`, print PASS/FAIL per criterion:
  1. write `t1.md` without front matter → within 3s a window titled "t1".
  2. rewrite body from outside → within 3s UIA ValuePattern equals new text.
  3. focus body, SendKeys "abc" → within 2s file body contains "abc".
  4. invoke "숨기기" → window gone, file `hidden: true`, sidebar row remains, invoking row brings it back.
  5. double-click title bar, drag to monitor top → height ≤ 30, UIA text contains `<<`; one click restores saved height ±2px.
  6. 3 memos with different colour/size/fold → restart → rects ±2px and front matter identical.
  7. 60 generated UTF-16 LE `.stf` (Korean, emoji, CRLF, special chars) → `--import` → exactly 60 `.md`, bodies equal. `-StfDir <folder>` parameter lets the user run it on their real files.
  8. Notepad focused, send `%{F1}` → memo windows +1 and a new `.md`.
  Extra: memo with `pinned: top` over the handle → WindowFromPoint at handle centre returns the sidebar window.
- 6-2 `README.md` (Korean, for a non-technical user): run, hotkeys, where files live, turning off autostart, one-time import, short visual checklist.

## Phase 7: Acceptance
- 7-1: `MemoApp.exe --selfcheck`, then `accept.ps1`; fix at the source until all PASS and build is green.

## Risks
1. File sync races → own-write detection, debounce, retries, atomic writes, full rescan, "being edited" rule; criteria 1–3.
2. Window stacking (handle above topmost memos, desktop memos at bottom) → re-assert topmost, WM_WINDOWPOSCHANGING hook; WindowFromPoint check. Known limit: Win+D hides desktop-pinned memos.
3. Multi-monitor coordinates (negative x, monitor changes, per-monitor top edge) → pure geometry + selfcheck, EnsureVisible on display change; assumes equal DPI scaling on both monitors.
