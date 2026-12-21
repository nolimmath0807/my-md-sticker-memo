# 임시 메모 폴더에서 Windows 수용 기준 아홉 가지를 검사합니다.
param([string]$StfDir)
$ErrorActionPreference = 'Stop'
$exe = Join-Path (Split-Path $PSScriptRoot) 'bin\Release\net10.0-windows\MemoApp.exe'
if (!(Test-Path -LiteralPath $exe)) { throw "Release executable missing. $exe" }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class MemoAccept {
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L,T,R,B; }
    [DllImport("user32")] public static extern bool GetCursorPos(out Point p);
    [DllImport("user32")] public static extern bool SetCursorPos(int x,int y);
    [DllImport("user32")] public static extern bool GetWindowRect(IntPtr h,out Rect r);
    [DllImport("user32")] public static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32")] public static extern IntPtr GetAncestor(IntPtr h,uint flags);
    [DllImport("user32")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32")] public static extern bool ShowWindow(IntPtr h,int cmd);
    [DllImport("user32")] public static extern bool PostMessage(IntPtr h,uint msg,IntPtr w,IntPtr l);
    [DllImport("user32",CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h,StringBuilder s,int length);
    [DllImport("user32")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint id);
    [DllImport("user32")] public static extern bool AttachThreadInput(uint a,uint b,bool attach);
    [DllImport("kernel32")] public static extern uint GetCurrentThreadId();
    [DllImport("user32")] static extern void mouse_event(uint f,uint x,uint y,uint d,UIntPtr e);
    public static void Button(bool down) { mouse_event(down ? 2u : 4u,0,0,0,UIntPtr.Zero); }
    public static string Caption(IntPtr h) { var s = new StringBuilder(512); GetWindowText(h,s,s.Capacity); return s.ToString(); }
    public static void Focus(IntPtr h) {
        uint unused;
        var here = GetCurrentThreadId();
        var other = GetWindowThreadProcessId(GetForegroundWindow(),out unused);
        var attached = here != other && other != 0 && AttachThreadInput(here,other,true);
        try { SetForegroundWindow(h); }
        finally { if (attached) AttachThreadInput(here,other,false); }
    }
}
'@

$utf8 = New-Object System.Text.UTF8Encoding($false)
$scratch = Join-Path 'C:\temp' ('memo-test-' + [Guid]::NewGuid().ToString('N'))
$root = Join-Path $scratch 'memos'
[void][IO.Directory]::CreateDirectory($root)
$cursor = New-Object MemoAccept+Point
[void][MemoAccept]::GetCursorPos([ref]$cursor)
$initialForeground = [MemoAccept]::GetForegroundWindow()
$script:app = $null
$script:notepad = [IntPtr]::Zero
$script:failures = 0
$script:noteHandle = [IntPtr]::Zero
$script:bodyAfterEdit = ''
$script:hideTitle = ''
$primary = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$single = [Windows.Automation.TreeScope]::Children
$tree = [Windows.Automation.TreeScope]::Descendants
$desktop = [Windows.Automation.AutomationElement]::RootElement

function Assert-True($value, [string]$message) {
    if (!$value) { throw $message }
}
function Wait-For([scriptblock]$predicate, [int]$milliseconds = 3000) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        try {
            $value = & $predicate
            if ($value -and $watch.ElapsedMilliseconds -le $milliseconds) { return $value }
        } catch [Windows.Automation.ElementNotAvailableException] {}
        Start-Sleep -Milliseconds 35
    } while ($watch.ElapsedMilliseconds -lt $milliseconds)
    throw "Timed out after ${milliseconds}ms."
}
function Check([string]$name, [scriptblock]$run) {
    try { & $run; Write-Host "PASS $name" }
    catch { $script:failures++; Write-Host "FAIL $name - $($_.Exception.Message)" }
    finally { [void][MemoAccept]::SetCursorPos($cursor.X,$cursor.Y) }
}
function Text-File([string]$path, [string]$text) { [IO.File]::WriteAllText($path,$text,$utf8) }
function Memo-File($name,$body,$x,$y,$w,$h,$color,$fold,$pin='normal') {
    $path = Join-Path $root "$name.md"
    $folded = $fold.ToString().ToLowerInvariant()
    $header = "---`ntitle: $name`nx: $x`ny: $y`nwidth: $w`nheight: $h`ncolor: $color`nfolded: $folded`npinned: $pin`nhidden: false`n---`n"
    Text-File $path ($header + $body)
    return $path
}
function Property-Is($property,$value) {
    return New-Object Windows.Automation.PropertyCondition($property,$value)
}
function App-Windows {
    if (!$script:app) { return }
    $byProcess = Property-Is ([Windows.Automation.AutomationElement]::ProcessIdProperty) ([int]$script:app.Id)
    return $desktop.FindAll($single,$byProcess)
}
function App-Window([string]$name) {
    foreach ($window in (App-Windows)) {
        if ($window.Current.Name -ceq $name) { return $window }
    }
}
function Element([IntPtr]$nativeHandle) {
    return [Windows.Automation.AutomationElement]::FromHandle($nativeHandle)
}
function Child($parent,[string]$name) {
    if (!$parent) { return }
    return $parent.FindFirst($tree,(Property-Is ([Windows.Automation.AutomationElement]::NameProperty) $name))
}
function Hwnd($window) { return [IntPtr]$window.Current.NativeWindowHandle }
function Rect([IntPtr]$nativeHandle) {
    $r = New-Object MemoAccept+Rect
    Assert-True ([MemoAccept]::GetWindowRect($nativeHandle,[ref]$r)) "Window rectangle unavailable."
    return $r
}
function Invoke-Button($element) {
    Assert-True $element 'Button missing.'
    $pattern = $element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
    $pattern.Invoke()
}
function Editor-Value([IntPtr]$nativeHandle) {
    $editor = Child (Element $nativeHandle) '본문'
    return $editor.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
}
function Start-Memos {
    $script:app = Start-Process -FilePath $exe -ArgumentList '--root', "`"$root`"" -PassThru
    [void](Wait-For { App-Window '메모 사이드바' } 6000)
}
function Stop-Memos {
    if ($script:app) {
        if (!$script:app.HasExited) { Stop-Process -Id $script:app.Id; [void]$script:app.WaitForExit(3000) }
        $script:app.Dispose()
        $script:app = $null
    }
}
function Click-At([int]$x,[int]$y) {
    [void][MemoAccept]::SetCursorPos($x,$y)
    [MemoAccept]::Button($true)
    [MemoAccept]::Button($false)
}
$t1 = Join-Path $root 't1.md'
try {
    Start-Memos
    Check '1 external Markdown opens within 3 seconds' {
        Text-File $t1 't1'
        $window = Wait-For { App-Window 't1' }
        $script:noteHandle = Hwnd $window
    }
    Check '2 external edit appears within 3 seconds' {
        Assert-True ($script:noteHandle -ne [IntPtr]::Zero) 'Test note unavailable.'
        Text-File $t1 "t1`n외부에서 바꾼 문장"
        [void](Wait-For { (Editor-Value $script:noteHandle) -ceq "t1`n외부에서 바꾼 문장" })
    }
    Check '3 typing saves within 2 seconds' {
        [MemoAccept]::Focus($script:noteHandle)
        $editor = Child (Element $script:noteHandle) '본문'
        $editor.SetFocus()
        [Windows.Forms.SendKeys]::SendWait('^{END}abc')
        [void](Wait-For { [IO.File]::ReadAllText($t1).EndsWith('abc') } 2000)
        $script:bodyAfterEdit = Editor-Value $script:noteHandle
        $script:hideTitle = (Element $script:noteHandle).Current.Name
    }
    Check '4 hidden row stays dimmed and reopens its memo' {
        Assert-True ($script:hideTitle.Length -gt 0) 'Note was not edited.'
        Invoke-Button (Child (Element $script:noteHandle) '숨기기')
        [void](Wait-For { !(App-Window $script:hideTitle) -and [IO.File]::ReadAllText($t1).Contains('hidden: true') })
        Invoke-Button (Child (App-Window '메모 사이드바') '사이드바 열기')
        $row = Wait-For { Child (App-Window '메모 사이드바') $script:hideTitle }
        Assert-True ($row.Current.HelpText -eq '숨긴 메모') 'Hidden accessibility state missing.'
        Invoke-Button $row
        $script:noteHandle = Hwnd (Wait-For { App-Window $script:hideTitle })
        Assert-True ([IO.File]::ReadAllText($t1).Contains('hidden: false')) 'Hidden flag was not cleared.'
    }
    Check '5 folded memo snaps to top and opens at its saved height' {
        [void](Memo-File 'fold-test' '접기 검사' ($primary.Left + 500) ($primary.Top + 250) 330 230 'mint' $false)
        $window = Wait-For { App-Window 'fold-test' }
        $h = Hwnd $window
        $before = Rect $h
        $x = [int](($before.L + $before.R) / 2)
        $y = $before.T + 13
        [MemoAccept]::Focus($h)
        Click-At $x $y
        Start-Sleep -Milliseconds 70
        Click-At $x $y
        [void](Wait-For { $r = Rect $h; ($r.B - $r.T) -le 30 })
        $folded = Rect $h
        $x = [int](($folded.L + $folded.R) / 2)
        [void][MemoAccept]::SetCursorPos($x,$y)
        [MemoAccept]::Button($true)
        try {
            Start-Sleep -Milliseconds 100
            [void][MemoAccept]::SetCursorPos($x,($primary.Top + 16))
            Start-Sleep -Milliseconds 180
        } finally { [MemoAccept]::Button($false) }
        [void](Wait-For { Child (Element $h) '<<fold-test>>' })
        $tag = Rect $h
        Assert-True ([Math]::Abs($tag.T - $primary.Top) -le 2) 'Tab did not snap to the monitor top.'
        Assert-True (($tag.B - $tag.T) -le 30) 'Tab height exceeds 30 pixels.'
        Click-At ([int](($tag.L + $tag.R) / 2)) ($tag.T + 13)
        [void](Wait-For {
            $r = Rect $h
            [Math]::Abs(($r.B - $r.T) - ($before.B - $before.T)) -le 2
        })
    }
    Check '6 three memos restore their rectangles and front matter after restart' {
        $secondary = [Windows.Forms.Screen]::AllScreens | Where-Object { !$_.Primary } | Select-Object -First 1
        $remote = if ($secondary) { $secondary.WorkingArea.Left + 180 } else { $primary.Left + 1030 }
        $cases = @(
            @{Name='restore-yellow'; X=$primary.Left + 55; Y=$primary.Top + 100; W=215; H=165; Color='yellow'; Fold=$false},
            @{Name='restore-pink'; X=$primary.Left + 720; Y=$primary.Top + 360; W=275; H=205; Color='pink'; Fold=$true},
            @{Name='restore-purple'; X=$remote; Y=$primary.Top + 190; W=310; H=280; Color='purple'; Fold=$false}
        )
        foreach ($case in $cases) {
            $case.Path = Memo-File $case.Name '복원 검사' $case.X $case.Y $case.W $case.H $case.Color $case.Fold
            $case.Before = Rect (Hwnd (Wait-For { App-Window $case.Name }))
            $case.File = [IO.File]::ReadAllText($case.Path)
            Assert-True ([Math]::Abs($case.Before.L - $case.X) -le 2 -and [Math]::Abs($case.Before.T - $case.Y) -le 2) "Initial position differs for $($case.Name)."
            $expectedWidth = if ($case.Fold) { 190 } else { $case.W }
            $expectedHeight = if ($case.Fold) { 26 } else { $case.H }
            Assert-True ([Math]::Abs($case.Before.R - $case.Before.L - $expectedWidth) -le 2 -and [Math]::Abs($case.Before.B - $case.Before.T - $expectedHeight) -le 2) "Initial size differs for $($case.Name)."
        }
        Stop-Memos
        Start-Memos
        foreach ($case in $cases) {
            $after = Rect (Hwnd (Wait-For { App-Window $case.Name }))
            foreach ($edge in @('L','T','R','B')) {
                Assert-True ([Math]::Abs($after.$edge - $case.Before.$edge) -le 2) "Rectangle changed for $($case.Name)."
            }
            Assert-True ([IO.File]::ReadAllText($case.Path) -ceq $case.File) "Front matter changed for $($case.Name)."
        }
    }
    Check '7 import preserves all 60 generated UTF-16 LE bodies' {
        $fixtures = Join-Path $scratch 'fixtures'
        $output = Join-Path $scratch 'import-output'
        [void][IO.Directory]::CreateDirectory($fixtures)
        $expected = @{}
        for ($i = 1; $i -le 60; $i++) {
            $title = '가져오기-{0:D2}' -f $i
            $body = "$title`r`n한글 $([char]::ConvertFromUtf32(0x1F600))`r`n- [ ] # ** ~~ & < >`r`n"
            $expected[$title] = $body
            [IO.File]::WriteAllText((Join-Path $fixtures "$title.stf"),($body + [char]0),[Text.Encoding]::Unicode)
        }
        $process = Start-Process -FilePath $exe -ArgumentList '--root', "`"$output`"", '--import', "`"$fixtures`"" -Wait -PassThru
        Assert-True ($process.ExitCode -eq 0) 'Importer returned a failure exit code.'
        $files = @(Get-ChildItem -LiteralPath (Join-Path $output '가져온 메모') -Filter '*.md')
        Assert-True ($files.Count -eq 60) "Expected 60 Markdown files, found $($files.Count)."
        foreach ($file in $files) {
            $contents = [IO.File]::ReadAllText($file.FullName)
            $body = [regex]::Replace($contents, '\A---\r?\n[\s\S]*?\r?\n---\r?\n', '')
            Assert-True ($body -ceq $expected[$file.BaseName]) "Body changed in $($file.Name)."
        }
        if ($StfDir) {
            $extraOutput = Join-Path $scratch 'optional-import-output'
            $process = Start-Process -FilePath $exe -ArgumentList '--root', "`"$extraOutput`"", '--import', "`"$StfDir`"" -Wait -PassThru
            Assert-True ($process.ExitCode -eq 0) 'Optional import failed.'
            $count = @(Get-ChildItem -LiteralPath (Join-Path $extraOutput '가져온 메모') -Filter '*.md').Count
            Assert-True ($count -eq @(Get-ChildItem -LiteralPath $StfDir -Filter '*.stf' -File).Count) 'Optional import count differs.'
        }
    }
    Check '8 Alt+F1 creates a memo while Notepad is focused' {
        $path = Join-Path $scratch ('MemoAccept-' + [Guid]::NewGuid().ToString('N') + '.txt')
        Text-File $path 'MemoApp keyboard test'
        $script:notepadName = [IO.Path]::GetFileNameWithoutExtension($path)
        $script:priorNotepad = @(Get-Process notepad -ErrorAction SilentlyContinue | ForEach-Object { $_.MainWindowHandle })
        Start-Process notepad.exe -ArgumentList "`"$path`""
        $script:notepad = Wait-For {
            $front = [MemoAccept]::GetForegroundWindow()
            if ([MemoAccept]::Caption($front).Contains($script:notepadName)) { $front }
        } 6000
        $beforeCount = @(Get-ChildItem -LiteralPath $root -Filter '*.md' -File).Count
        $beforeWindows = @(App-Windows).Count
        Assert-True ([MemoAccept]::GetForegroundWindow() -eq $script:notepad) 'Notepad is no longer focused.'
        [Windows.Forms.SendKeys]::SendWait('%{F1}')
        [void](Wait-For {
            @(Get-ChildItem -LiteralPath $root -Filter '*.md' -File).Count -eq $beforeCount + 1 -and @(App-Windows).Count -eq $beforeWindows + 1
        })
    }
    Check '9 sidebar handle wins WindowFromPoint over a topmost memo' {
        $sidebar = Wait-For { Child (App-Window '메모 사이드바') '사이드바 열기' }
        Assert-True $sidebar 'Sidebar handle missing.'
        $bar = Hwnd (App-Window '메모 사이드바')
        $handleRect = Rect $bar
        $point = New-Object MemoAccept+Point
        $point.X = [int](($handleRect.L + $handleRect.R) / 2)
        $point.Y = [int](($handleRect.T + $handleRect.B) / 2)
        [void](Memo-File 'stack-test' '손잡이 겹침 검사' ($primary.Right - 260) ($point.Y - 75) 260 150 'orange' $false 'top')
        $over = Hwnd (Wait-For { App-Window 'stack-test' })
        $r = Rect $over
        Assert-True ($point.X -ge $r.L -and $point.X -lt $r.R -and $point.Y -ge $r.T -and $point.Y -lt $r.B) 'Test memo does not overlap the handle.'
        [MemoAccept]::Focus($over)
        [void](Wait-For { [MemoAccept]::GetAncestor([MemoAccept]::WindowFromPoint($point),2) -eq $bar })
    }
}
finally {
    try {
        Stop-Memos
        if ($script:notepad -eq [IntPtr]::Zero -and $script:notepadName) {
            $possible = [MemoAccept]::GetForegroundWindow()
            if ([MemoAccept]::Caption($possible).Contains($script:notepadName)) { $script:notepad = $possible }
        }
        if ($script:notepad -ne [IntPtr]::Zero -and [MemoAccept]::Caption($script:notepad).Contains($script:notepadName)) {
            if ($script:priorNotepad -contains $script:notepad) {
                [MemoAccept]::Focus($script:notepad)
                if ([MemoAccept]::GetForegroundWindow() -eq $script:notepad) { [Windows.Forms.SendKeys]::SendWait('^w') }
            } else {
                [void][MemoAccept]::PostMessage($script:notepad,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
            }
        }
    } finally {
        [void][MemoAccept]::SetCursorPos($cursor.X,$cursor.Y)
        if ($initialForeground -ne [IntPtr]::Zero) { [MemoAccept]::Focus($initialForeground) }
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
if ($script:failures) { Write-Host "FAIL $($script:failures) of 9 checks"; exit 1 }
Write-Host 'PASS 9 of 9 checks'
exit 0
