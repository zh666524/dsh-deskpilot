<#
  desktop.ps1 - JSON front end for the DeskPilot plugin.

  Two modes:
    one-shot : -Action capture ...            prints one JSON object, exits.
    server   : -Server                        reads one JSON request per stdin
              line, answers one JSON line each, keeps the UI Automation
              runtime warm between calls (startup is ~600 ms otherwise).

  Every response is { id, ok, result } / { id, ok:false, error } in server
  mode, and the bare result object in one-shot mode.
  Source stays ASCII-only so Windows PowerShell 5.1 parses it in any code page.

  Reliability rules:
    - UIA patterns (invoke/select) before synthesized clicks.
    - every element search has a deadline; a modal dialog cannot hang a call.
    - a control that sits outside the window is scrolled into view first.
    - screenshots are pruned on every capture.
#>
[CmdletBinding()]
param(
  [string]$Action = '',
  [string]$Window = '',
  [string]$Process = '',
  [int]$X = 0, [int]$Y = 0, [int]$W = 0, [int]$H = 0,
  [double]$Scale = 1,
  [string]$Name = '',
  [string]$Text = '',
  [string]$Keys = '',
  [string]$TextOnly = 'true',
  [int]$Max = 300,
  [string]$Replace = 'false',
  [string]$Double = 'false',
  [double]$Timeout = 6,
  [int]$Notches = 3,
  [int]$RetainMinutes = 30,
  [int]$MaxKeep = 20,
  [switch]$Server
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = $utf8
[Console]::InputEncoding = $utf8

# Fresh class name per run: PowerShell caches type lookups per process.
$pcName = 'Pcx' + ([guid]::NewGuid().ToString('N').Substring(0, 6))
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cs = [System.IO.File]::ReadAllText((Join-Path $here 'native.cs'), [System.Text.Encoding]::UTF8)
Add-Type -TypeDefinition ($cs.Replace('__NAME__', $pcName))
$PC = $pcName -as [type]
if (-not $PC) { throw 'native helpers failed to load' }
$PC::SetProcessDPIAware() | Out-Null

# Assemblies load after the DPI call: loading WinForms can pin the process DPI
# context, which would make window rectangles logical while CopyFromScreen
# stays physical, and every window capture would be cropped.
Add-Type -AssemblyName System.Windows.Forms | Out-Null
Add-Type -AssemblyName System.Drawing | Out-Null
Add-Type -AssemblyName UIAutomationClient | Out-Null
Add-Type -AssemblyName UIAutomationTypes | Out-Null

$CaptureDir = Join-Path $env:TEMP 'dsh-screen'
$KeepTypes = 'Text', 'Button', 'Edit', 'Hyperlink', 'ListItem', 'MenuItem', 'CheckBox', 'RadioButton', 'ComboBox', 'TabItem', 'DataItem', 'Document'

function Emit($payload) {
  $payload | ConvertTo-Json -Depth 8 -Compress
}

function Get-Prop($obj, [string]$name, $default) {
  if ($null -eq $obj) { return $default }
  $p = $obj.PSObject.Properties[$name]
  if (-not $p -or $null -eq $p.Value -or $p.Value -eq '') { return $default }
  return $p.Value
}

function Get-Win([string]$pattern) {
  $all = @(Get-Process | Where-Object { $_.MainWindowTitle -and $_.MainWindowTitle -match $pattern })
  if ($all.Count -eq 0) { throw "no window matching '$pattern'" }
  $exact = @($all | Where-Object { $_.MainWindowTitle -eq $pattern })
  if ($exact.Count -ge 1) { return $exact[0] }
  return $all[0]
}

# A named control may be aimed at the focused window when no title is given.
function Resolve-Window([string]$pattern) {
  if ($pattern) { return Get-Win $pattern }
  $h = $PC::GetForegroundWindow()
  if ($h -eq [IntPtr]::Zero) { throw 'no foreground window' }
  return [pscustomobject]@{ MainWindowHandle = $h; ProcessName = ''; Id = 0; MainWindowTitle = '' }
}

function Focus-Win($proc) {
  if ($PC::IsIconic($proc.MainWindowHandle)) { $PC::ShowWindow($proc.MainWindowHandle, 9) | Out-Null }
  $PC::SetForegroundWindow($proc.MainWindowHandle) | Out-Null
  Start-Sleep -Milliseconds 180
}

function Get-WindowRect($proc) {
  $r = New-Object ($PC.Name + '+RECT')
  $PC::GetWindowRect($proc.MainWindowHandle, [ref]$r) | Out-Null
  return $r
}

function Remove-OldCaptures([int]$minutes, [int]$keep) {
  if (-not (Test-Path $CaptureDir)) { return 0 }
  $removed = 0
  $now = Get-Date
  Get-ChildItem $CaptureDir -Filter 'cap-*.png' -ErrorAction SilentlyContinue |
    Where-Object { ($now - $_.LastWriteTime).TotalMinutes -ge $minutes } |
    ForEach-Object {
      Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
      $removed++
    }
  $rest = @(Get-ChildItem $CaptureDir -Filter 'cap-*.png' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
  if ($rest.Count -gt $keep) {
    $rest | Select-Object -Skip $keep | ForEach-Object {
      Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
      $removed++
    }
  }
  return $removed
}

function Search-Control($root, [string]$pattern, [int]$index) {
  $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
  $stack = New-Object System.Collections.Stack
  $stack.Push(@($root, 0))
  $seen = 0
  $hits = 0
  while ($stack.Count -gt 0 -and $seen -lt 4000) {
    $item = $stack.Pop(); $el = $item[0]; $d = $item[1]
    $seen++
    if ($d -gt 60) { continue }
    $nm = ''; $tp = ''
    try { $nm = $el.Current.Name } catch { }
    try { $tp = ($el.Current.ControlType.ProgrammaticName -replace 'ControlType\.', '') } catch { }
    if ($nm -and $nm -match $pattern) {
      $r = $el.Current.BoundingRectangle
      if (-not $r.IsEmpty) {
        $hits++
        if ($hits -ge $index) { return $el }
      }
    } else {
      # A text field is often unnamed; its label is the value or placeholder.
      $label = Describe-Element $el $tp $nm
      if ($label -and $label -match $pattern) {
        $r = $el.Current.BoundingRectangle
        if (-not $r.IsEmpty) {
          $hits++
          if ($hits -ge $index) { return $el }
        }
      }
    }
    $c = $walker.GetFirstChild($el)
    while ($c) { $stack.Push(@($c, $d + 1)); $c = $walker.GetNextSibling($c) }
  }
  return $null
}

function Wait-Control($root, [string]$pattern, [double]$seconds, [int]$index) {
  $deadline = (Get-Date).AddSeconds([math]::Max($seconds, 0.5))
  while ($true) {
    $el = Search-Control $root $pattern ([math]::Max($index, 1))
    if ($el) { return $el }
    if ((Get-Date) -ge $deadline) { return $null }
    Start-Sleep -Milliseconds 250
  }
}

# Label plus state: radio/checkbox selection and edit values are what answering
# a form needs, and neither shows up in the plain Name.
function Describe-Element($el, [string]$tp, [string]$nm) {
  if ($tp -eq 'Edit') {
    $val = ''
    try {
      $vp = $null
      if ($el.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$vp)) { $val = $vp.Current.Value }
    } catch { }
    if ($val) {
      if ($val.Length -gt 160) { $val = $val.Substring(0, 160) + '...' }
      if ($nm) { return "$nm = $val" }
      return $val
    }
    return $nm
  }
  if ($tp -eq 'RadioButton' -or $tp -eq 'CheckBox') {
    $state = ''
    try {
      $sp = $null
      if ($el.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$sp)) {
        $state = if ($sp.Current.IsSelected) { ' [x]' } else { ' [ ]' }
      } else {
        $tgp = $null
        if ($el.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$tgp)) {
          $state = if ($tgp.Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On) { ' [x]' } else { ' [ ]' }
        }
      }
    } catch { }
    return "$nm$state"
  }
  return $nm
}

function Read-Nodes($walker, $root, [string]$textOnly, [int]$max, $seen) {
  $lines = New-Object System.Collections.Generic.List[string]
  $stack = New-Object System.Collections.Stack
  $stack.Push(@($root, 0))
  $count = 0
  while ($stack.Count -gt 0 -and $count -lt $max) {
    $item = $stack.Pop(); $el = $item[0]; $d = $item[1]
    if ($d -gt 60) { continue }
    $nm = ''; $tp = ''
    try { $nm = $el.Current.Name } catch { }
    try { $tp = ($el.Current.ControlType.ProgrammaticName -replace 'ControlType\.', '') } catch { }
    $show = if ($textOnly -eq 'true') { $KeepTypes -contains $tp } else { $true }
    if ($tp -eq 'Edit' -and $textOnly -eq 'true') { $show = $true }
    if ($show) {
      $label = Describe-Element $el $tp $nm
      if ($label) {
        # The same control can appear in both views; keep the first sighting.
        $key = "$tp|$label"
        if (-not $seen -or $seen.Add($key)) {
          $lines.Add(("{0}{1}`t{2}" -f ('  ' * $d), $tp, $label))
          $count++
        }
      }
    }
    $c = $walker.GetFirstChild($el)
    while ($c -and $count -lt $max) { $stack.Push(@($c, $d + 1)); $c = $walker.GetNextSibling($c) }
  }
  return [pscustomobject]@{ lines = $lines; count = $count }
}

function Invoke-Request($req) {
  $action = [string]$req.action

  switch ($action) {

    'windows' {
      $procs = @(Get-Process | Where-Object { $_.MainWindowTitle })
      $pf = [string](Get-Prop $req 'process' '')
      if ($pf) { $procs = @($procs | Where-Object { $_.ProcessName -match $pf }) }
      $list = @($procs | Sort-Object ProcessName | ForEach-Object {
          [pscustomobject]@{ pid = $_.Id; process = $_.ProcessName; title = $_.MainWindowTitle }
        })
      return @{ windows = $list }
    }

    'capture' {
      $win = [string](Get-Prop $req 'window' '')
      $w = [int](Get-Prop $req 'width' 0)
      $h = [int](Get-Prop $req 'height' 0)
      $scale = [double](Get-Prop $req 'scale' 1)
      if ($w -gt 0 -and $h -gt 0) {
        $rect = @{ X = [int](Get-Prop $req 'x' 0); Y = [int](Get-Prop $req 'y' 0); W = $w; H = $h }
      } elseif ($win) {
        $p = Get-Win $win
        $r = Get-WindowRect $p
        $rect = @{ X = $r.Left; Y = $r.Top; W = $r.Right - $r.Left; H = $r.Bottom - $r.Top }
      } else {
        $v = [System.Windows.Forms.SystemInformation]::VirtualScreen
        $rect = @{ X = $v.X; Y = $v.Y; W = $v.Width; H = $v.Height }
      }
      if ($rect.W -le 0 -or $rect.H -le 0) { throw 'capture area is empty' }

      $src = New-Object System.Drawing.Bitmap $rect.W, $rect.H
      $g = [System.Drawing.Graphics]::FromImage($src)
      $g.CopyFromScreen($rect.X, $rect.Y, 0, 0, $src.Size)

      New-Item -ItemType Directory -Force $CaptureDir | Out-Null
      $file = Join-Path $CaptureDir ('cap-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '.png')

      if ($scale -gt 1) {
        $bw = [int]($rect.W * $scale)
        $bh = [int]($rect.H * $scale)
        $big = New-Object System.Drawing.Bitmap $bw, $bh
        $g2 = [System.Drawing.Graphics]::FromImage($big)
        $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g2.DrawImage($src, 0, 0, $bw, $bh)
        $big.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
        $g2.Dispose(); $big.Dispose()
      } else {
        $src.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
        $bw = $rect.W; $bh = $rect.H
      }
      $g.Dispose(); $src.Dispose()

      $pruned = Remove-OldCaptures ([int](Get-Prop $req 'retainMinutes' 30)) ([int](Get-Prop $req 'maxKeep' 20))
      return @{ path = $file; width = $bw; height = $bh; pruned = $pruned }
    }

    'cleanup' {
      $files = @()
      $bytes = 0
      if (Test-Path $CaptureDir) {
        $files = @(Get-ChildItem $CaptureDir -Filter 'cap-*.png' -ErrorAction SilentlyContinue)
        $bytes = ($files | Measure-Object Length -Sum).Sum
        foreach ($f in $files) { Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue }
      }
      return @{ removed = $files.Count; bytes = [int64]$bytes; dir = $CaptureDir }
    }

    'read' {
      $p = Resolve-Window ([string](Get-Prop $req 'window' ''))
      $root = [System.Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle)
      if (-not $root) { throw 'window has no automation element' }
      $textOnly = [string](Get-Prop $req 'textOnly' 'true')
      $max = [int](Get-Prop $req 'max' 300)

      # Both views are read: the control view carries window chrome, the content
      # view is where browser page text and form controls live. Merging with the
      # same-control check means one tree covers whatever the other cannot see.
      $seen = New-Object 'System.Collections.Generic.HashSet[string]'
      $control = Read-Nodes ([System.Windows.Automation.TreeWalker]::ControlViewWalker) $root $textOnly $max $seen
      $lines = New-Object System.Collections.Generic.List[string]
      foreach ($l in $control.lines) { $lines.Add($l) }
      $source = 'ControlView'
      $remaining = $max - $control.count
      # Once the control view already exposes a page document, its content is
      # there too and a second walk would only cost time.
      $hasDocument = @($control.lines | Where-Object { $_ -match "`tDocument$" -or $_ -match "`tDocument`t" }).Count -gt 0
      if ($remaining -gt 0 -and -not $hasDocument) {
        $content = Read-Nodes ([System.Windows.Automation.TreeWalker]::ContentViewWalker) $root $textOnly $remaining $seen
        foreach ($l in $content.lines) { $lines.Add($l) }
        if ($content.count -gt 0) { $source = 'ControlView+ContentView' }
      }
      return @{ text = ($lines -join "`n"); nodes = $lines.Count; source = $source }
    }

    'click' {
      $name = [string](Get-Prop $req 'name' '')
      $x = [int](Get-Prop $req 'x' 0)
      $y = [int](Get-Prop $req 'y' 0)
      if ($name) {
        $p = Resolve-Window ([string](Get-Prop $req 'window' ''))
        Focus-Win $p
        $root = [System.Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle)
        $timeout = [double](Get-Prop $req 'timeout' 6)
        $nth = [int](Get-Prop $req 'nth' 1)
        $el = Wait-Control $root $name $timeout $nth
        if (-not $el) { throw "no control matching '$name' (match $nth) within $timeout s" }

        $how = 'click'
        $pat = $null
        try {
          if ($el.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pat)) { $pat.Invoke(); $how = 'invoke' }
          elseif ($el.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$pat)) { $pat.Select(); $how = 'select' }
        } catch { }

        if ($how -eq 'click') {
          $wr = Get-WindowRect $p
          $r = $el.Current.BoundingRectangle
          $needScroll = $r.IsEmpty -or $r.Top -lt ($wr.Top + 40) -or $r.Bottom -gt ($wr.Bottom - 40)
          if ($needScroll) {
            try {
              $sp = $null
              if ($el.TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern, [ref]$sp)) {
                $sp.ScrollIntoView()
                Start-Sleep -Milliseconds 300
              }
            } catch { }
            $r = $el.Current.BoundingRectangle
          }
          if ($r.IsEmpty -or $r.Top -lt $wr.Top -or $r.Bottom -gt $wr.Bottom) {
            $cx = [int](($wr.Left + $wr.Right) / 2)
            $cy = [int](($wr.Top + $wr.Bottom) / 2)
            $PC::SetCursorPos($cx, $cy) | Out-Null
            $dir = if ($r.Top -lt $wr.Top) { 360 } else { -360 }
            $PC::Wheel($dir)
            Start-Sleep -Milliseconds 450
            $r = $el.Current.BoundingRectangle
          }
          if ($r.IsEmpty -or $r.Top -lt ($wr.Top - 2) -or $r.Bottom -gt ($wr.Bottom + 2)) {
            throw "control '$($el.Current.Name)' is outside the window; scroll the page and retry"
          }
          $cx = [int]($r.X + $r.Width / 2)
          $cy = [int]($r.Y + $r.Height / 2)
          $PC::SetCursorPos($cx, $cy) | Out-Null
          Start-Sleep -Milliseconds 100
          $PC::LeftClick()
          if ([string](Get-Prop $req 'double' 'false') -eq 'true') { Start-Sleep -Milliseconds 80; $PC::LeftClick() }
          $how = "$cx,$cy"
        }
        $nm = ''
        try { $nm = $el.Current.Name } catch { }
        return @{ clicked = "$nm ($how)" }
      } elseif ($x -ne 0 -or $y -ne 0) {
        $win = [string](Get-Prop $req 'window' '')
        if ($win) { Focus-Win (Get-Win $win) }
        $PC::SetCursorPos($x, $y) | Out-Null
        Start-Sleep -Milliseconds 100
        $PC::LeftClick()
        if ([string](Get-Prop $req 'double' 'false') -eq 'true') { Start-Sleep -Milliseconds 80; $PC::LeftClick() }
        return @{ clicked = "$x,$y" }
      } else {
        throw 'click needs a control name or x/y coordinates'
      }
    }

    'type' {
      $win = [string](Get-Prop $req 'window' '')
      if ($win) { Focus-Win (Get-Win $win) }
      $guard = ''
      try {
        $focused = [System.Windows.Automation.AutomationElement]::FocusedElement
        if ($focused -and $focused.Current.IsPassword) { $guard = 'password' }
      } catch { }
      if ($guard -eq 'password') { throw 'refusing to type into a password field' }

      if ([string](Get-Prop $req 'replace' 'false') -eq 'true') {
        [System.Windows.Forms.SendKeys]::SendWait('^a')
        Start-Sleep -Milliseconds 120
        [System.Windows.Forms.SendKeys]::SendWait('{DEL}')
        Start-Sleep -Milliseconds 120
      }
      $body = [string](Get-Prop $req 'text' '')
      $body = ($body -replace "`r`n", "`n") -replace "`r", "`n"
      $body = $body -replace "`n", "`r"
      $n = $PC::TypeUnicode($body)
      return @{ typed = [int]$n }
    }

    'key' {
      $win = [string](Get-Prop $req 'window' '')
      if ($win) { Focus-Win (Get-Win $win) }
      $k = [string](Get-Prop $req 'keys' '')
      if (-not $k) { throw 'keys is required' }
      [System.Windows.Forms.SendKeys]::SendWait($k)
      return @{ sent = $k }
    }

    'scroll' {
      $win = [string](Get-Prop $req 'window' '')
      if ($win) { Focus-Win (Get-Win $win) }
      $notches = [int](Get-Prop $req 'notches' 3)
      $PC::Wheel(-120 * $notches)
      return @{ scrolled = $notches }
    }

    default { throw "unknown action '$action'" }
  }
}

if ($Server) {
  $stdin = [Console]::In
  $stdout = [Console]::Out
  while ($null -ne ($line = $stdin.ReadLine())) {
    if (-not $line.Trim()) { continue }
    $id = $null
    try {
      $req = $line | ConvertFrom-Json
      $id = $req.id
      $result = Invoke-Request $req
      $out = [pscustomobject]@{ id = $id; ok = $true; result = $result }
    } catch {
      $out = [pscustomobject]@{ id = $id; ok = $false; error = $_.Exception.Message }
    }
    $stdout.WriteLine((Emit $out))
    $stdout.Flush()
  }
  exit 0
}

if (-not $Action) { throw 'either -Action or -Server is required' }
$oneShot = [pscustomobject]@{
  action = $Action; window = $Window; process = $Process
  x = $X; y = $Y; width = $W; height = $H; scale = $Scale
  name = $Name; text = $Text; keys = $Keys
  textOnly = $TextOnly; max = $Max; replace = $Replace; double = $Double
  timeout = $Timeout; notches = $Notches
  retainMinutes = $RetainMinutes; maxKeep = $MaxKeep
}
Emit (Invoke-Request $oneShot)