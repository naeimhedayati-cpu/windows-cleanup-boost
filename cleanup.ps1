#Requires -Version 5.1
<#
.SYNOPSIS
    بهینه‌سازی ویندوز — پاک‌سازی فضای C + بوست پرفورمنس
.DESCRIPTION
    بخش ۱ — پاک‌سازی فضا (امن، فقط فایل‌های موقت):
      - کش مرورگرها (Chrome / Edge / Firefox / Opera)
      - فایل‌های موقت، کرش‌دامپ‌ها، کش آیکون و تامبنیل
      - کش آپدیترها و بقایای برنامه‌ها در AppData
      - کش ویندوزآپدیت (بهترین تلاش)

    بخش ۲ — بوست پرفورمنس (با بکاپ خودکار + قابل بازگردانی):
      - حذف آیتم‌های startup غیرضروری (رجیستری + پوشه Startup)
      - غیرفعال‌سازی سرویس‌های سنگین/بی‌استفاده
      - اعمال افکت‌های بصری سبک (حذف شفافیت و انیمیشن)
      - گزارش پلان انرژی

    دست نمی‌زند به: بوکمارک، پسورد، تاریخچه، فایل‌های شخصی، Downloads.

    ⚠️ نکته: ویندوز بعد از آپدیت ممکنه بعضی سرویس‌ها و startup ها رو
       برگردونه — پس هر چند وقت یه‌بار دوباره اجرا کن.

.EXAMPLE
    .\cleanup.ps1                        # منوی تعاملی
    .\cleanup.ps1 -Everything            # پاک‌سازی + بوست
    .\cleanup.ps1 -Boost                 # فقط بوست
    .\cleanup.ps1 -Everything -DryRun    # فقط گزارش، هیچی تغییر نمی‌کنه
.NOTES
    اجرا با دسترسی Administrator بهتره (برای HKLM، سرویس‌ها، Temp ویندوز).
    بکاپ‌ها: پوشه backups کنار همین فایل — هر اجرا یک پوشه تاریخ‌دار می‌سازه.
    لاگ‌ها: پوشه logs
#>

[CmdletBinding()]
param(
    [switch]$Browsers,     # کش مرورگرها
    [switch]$Cookies,      # کوکی‌ها هم پاک بشه (نیازمند -Browsers)
    [switch]$TempFiles,    # فایل‌های موقت + کرش‌دامپ + کش سیستم
    [switch]$AppDataClean, # کش برنامه‌ها در AppData
    [switch]$Installers,   # فایل‌های نصب ذخیره‌شده (Downloaded Installations)
    [switch]$Boost,        # بوست پرفورمنس (startup + سرویس‌ها + افکت بصری)
    [switch]$Everything,   # همه موارد بالا
    [switch]$DryRun,       # فقط گزارش بده، چیزی تغییر نکنه
    [switch]$CloseBrowsers # مرورگرهای باز رو خودش ببنده
)

# نمایش درست متن فارسی در کنسول (UTF-8)
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch { }

$ErrorActionPreference = 'SilentlyContinue'
$script:FreedBytes     = [int64]0
$script:BoostApplied   = $false
$script:LogLines       = New-Object System.Collections.Generic.List[string]

# ================================================================
#  داده‌های بوست — همون لیست تأییدشده از بهینه‌سازی 2026-12-24
# ================================================================

# آیتم‌های startup که باید حذف بشن (با wildcard برای انواع نام‌ها)
$script:BoostHKCU = @('IDMan', 'Firefox*', 'Chrome*', 'Edge*', 'Opera*')
$script:BoostHKLM = @('S6000Mnt', 'OneKeyOptimizer*', 'BbInstallUser',
                       'BbPrintMonitor', 'WindowsMasterUI', 'pac*')
$script:BoostWOW  = @('Dropbox*', 'DropboxUpdate*')
# لینک‌های پوشه Startup که باید جابجا بشن
$script:BoostLnk  = @('AnyDesk.lnk', 'CCBService.lnk', 'Geph.lnk')

# سرویس‌هایی که باید غیرفعال بشن (طبق تأیید کاربر)
$script:BoostSvcPatterns = @(
    'PCManager*', 'MSPCManager*', '*PC Manager*',
    'FastbootService',
    '*OKO*',
    'AdskCER*', '*CER Service*',
    '*Foxit*',
    'vrswrm-service',
    'shecan-game', 'shecan-updater'
)

# افکت‌های بصری (حالت Performance)
$script:BoostVisual = @(
    @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'
       Name = 'VisualFXSetting';      Value = 2;    Type = 'DWord'; Desc = 'حالت سفارشی (Performance)' }
    @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
       Name = 'EnableTransparency';   Value = 0;    Type = 'DWord'; Desc = 'شفافیت ویندوز' }
    @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
       Name = 'TaskbarAnimations';    Value = 0;    Type = 'DWord'; Desc = 'انیمیشن تسک‌بار' }
    @{ Path = 'HKCU:\Control Panel\Desktop\WindowMetrics'
       Name = 'MinAnimate';           Value = '0';  Type = 'String'; Desc = 'انیمیشن کمینه‌شدن پنجره' }
    @{ Path = 'HKCU:\Control Panel\Desktop'
       Name = 'ListviewAlphaSelect';  Value = '0';  Type = 'String'; Desc = 'شفافیت انتخاب آیتم' }
    @{ Path = 'HKCU:\Control Panel\Desktop'
       Name = 'ListviewShadow';       Value = '0';  Type = 'String'; Desc = 'سایه لیست‌ها' }
)

# ---------------------------------------------------------------- helpers
function Write-Log {
    param([string]$Message, [string]$Color = 'White')
    Write-Host $Message -ForegroundColor $Color
    $script:LogLines.Add($Message)
}

function Get-Size {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($item -and -not $item.PSIsContainer) { return [int64]$item.Length }
    $sum = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue |
            Measure-Object Length -Sum).Sum
    if ($null -eq $sum) { return [int64]0 } else { return [int64]$sum }
}

function Format-MB { param([int64]$Bytes) return ('{0:N0} MB' -f ($Bytes / 1MB)) }

function Remove-Target {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $size = Get-Size $Path
    if ($DryRun) {
        Write-Log ("  [پیش‌نمایش] {0,-48} {1}" -f $Label, (Format-MB $size)) 'DarkGray'
        $script:FreedBytes += $size
        return
    }
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
        Write-Log ("  [✓] {0,-48} {1}" -f $Label, (Format-MB $size)) 'Green'
        $script:FreedBytes += $size
    } catch {
        Write-Log ("  [✗] {0} — {1}" -f $Label, $_.Exception.Message) 'Yellow'
    }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ================================================================
#  بخش بوست پرفورمنس
# ================================================================
function Get-TargetBoostServices {
    $all   = Get-Service -ErrorAction SilentlyContinue
    $seen  = @{}
    $out   = @()
    foreach ($s in $all) {
        foreach ($pat in $script:BoostSvcPatterns) {
            if ($s.Name -like $pat -or $s.DisplayName -like $pat) {
                if (-not $seen.ContainsKey($s.Name)) { $seen[$s.Name] = $true; $out += $s }
                break
            }
        }
    }
    return $out
}

function Get-MatchingStartupValues {
    # خروجی: لیستی از [pscustomobject] Key / Name / Label
    $runKeys = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run';                    List = $script:BoostHKCU; Label = 'HKCU' },
        @{ Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run';                    List = $script:BoostHKLM; Label = 'HKLM' },
        @{ Path = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run';        List = $script:BoostWOW;  Label = 'HKLM_WOW6432' }
    )
    $found = @()
    $seen  = @{}
    foreach ($rk in $runKeys) {
        if (-not (Test-Path -LiteralPath $rk.Path)) { continue }
        if ($rk.Label -like 'HKLM*' -and -not $script:IsAdmin) { continue }  # بدون ادمین قابل خوندن نیست
        $props = Get-ItemProperty -LiteralPath $rk.Path -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        foreach ($name in $rk.List) {
            foreach ($p in $props.PSObject.Properties) {
                if ($p.Name -like $name) {
                    $key = "$($rk.Path)|$($p.Name)"
                    if (-not $seen.ContainsKey($key)) {
                        $seen[$key] = $true
                        $found += [pscustomobject]@{ Key = $rk.Path; Name = $p.Name; Label = $rk.Label }
                    }
                }
            }
        }
    }
    return $found
}

function Get-MatchingStartupLnks {
    $folders = @(
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\StartUp')
    )
    $found = @()
    foreach ($f in $folders) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        foreach ($lnk in $script:BoostLnk) {
            $p = Join-Path $f $lnk
            if (Test-Path -LiteralPath $p) { $found += $p }
        }
    }
    return $found
}

function Invoke-PerformanceBoost {
    Write-Log "`n--- بوست پرفورمنس (startup + سرویس‌ها + افکت بصری) ---" 'Cyan'

    if (-not $script:IsAdmin) {
        Write-Log "  [!] بدون دسترسی Administrator — بخش HKLM و سرویس‌ها انجام نمیشه." 'Yellow'
        Write-Log "      (راست‌کلیک روی cleanup.cmd → Run as administrator)" 'Yellow'
    }

    # ---------- تشخیص (فقط خواندنی) ----------
    $vals    = Get-MatchingStartupValues
    $lnks    = Get-MatchingStartupLnks
    $svcs    = Get-TargetBoostServices
    $svcLeft = @($svcs | Where-Object { $_.StartType -ne 'Disabled' })

    # ---------- حالت پیش‌نمایش ----------
    if ($DryRun) {
        Write-Log "`n  [۱] آیتم‌های startup که حذف می‌شدن:" 'White'
        if ($vals.Count -eq 0 -and $lnks.Count -eq 0) { Write-Log "      همه قبلاً حذف شدن ✓" 'DarkGray' }
        foreach ($v in $vals) { Write-Log "      حذف $($v.Label) → $($v.Name)" 'DarkGray' }
        foreach ($l in $lnks) { Write-Log "      جابجایی لینک → $(Split-Path $l -Leaf)" 'DarkGray' }

        Write-Log "`n  [۲] سرویس‌هایی که غیرفعال می‌شدن:" 'White'
        if ($svcLeft.Count -eq 0) { Write-Log "      همه قبلاً غیرفعال شدن ✓" 'DarkGray' }
        foreach ($s in $svcLeft) { Write-Log "      غیرفعال → $($s.Name) ($($s.DisplayName))" 'DarkGray' }

        Write-Log "`n  [۳] افکت‌های بصری:" 'White'
        foreach ($v in $script:BoostVisual) {
            $cur = Get-ItemProperty -LiteralPath $v.Path -Name $v.Name -ErrorAction SilentlyContinue
            $curVal = if ($null -ne $cur) { $cur.$($v.Name) } else { '(تعریف نشده)' }
            if ("$curVal" -eq "$($v.Value)") {
                Write-Log "      ✓ $($v.Desc) = $curVal (درسته)" 'DarkGray'
            } else {
                Write-Log "      تنظیم $($v.Desc): $curVal → $($v.Value)" 'DarkGray'
            }
        }
        return
    }

    # ============================================================
    #  بکاپ — قبل از هر تغییری
    # ============================================================
    $stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
    $bdir   = Join-Path (Join-Path $PSScriptRoot 'backups') "boost_$stamp"
    New-Item -ItemType Directory -Path $bdir -Force | Out-Null
    Write-Log "`n  [بکاپ] $bdir" 'DarkCyan'

    # خروجی رجیستری (قبل از تغییر)
    $regKeys = @(
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKCU_Run.reg'),
        @('HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM_Run.reg'),
        @('HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKLM_WOW6432_Run.reg'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced', 'HKCU_Explorer_Advanced.reg'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects', 'HKCU_VisualEffects.reg'),
        @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'HKCU_Personalize.reg'),
        @('HKCU:\Control Panel\Desktop', 'HKCU_ControlPanel_Desktop.reg'),
        @('HKCU:\Control Panel\Desktop\WindowMetrics', 'HKCU_WindowMetrics.reg')
    )
    foreach ($rk in $regKeys) {
        if (Test-Path -LiteralPath $rk[0]) {
            & reg.exe export $rk[0] (Join-Path $bdir $rk[1]) /y 2>&1 | Out-Null
        }
    }

    # وضعیت سرویس‌ها (قبل از تغییر)
    $svcState = @()
    foreach ($s in $svcs) {
        $svcState += [pscustomobject]@{ Name = $s.Name; StartType = "$($s.StartType)"; DisplayName = $s.DisplayName }
    }
    if ($svcState.Count -gt 0) {
        $svcState | Export-Csv -LiteralPath (Join-Path $bdir 'services_state.csv') -NoTypeInformation -Encoding UTF8
    }

    # ============================================================
    #  اعمال تغییرات
    # ============================================================

    # ---- ۱) حذف startup از رجیستری ----
    Write-Log "`n  [۱] آیتم‌های startup:" 'White'
    $removed = 0
    foreach ($v in $vals) {
        if ($v.Label -like 'HKLM*' -and -not $script:IsAdmin) { continue }
        try {
            Remove-ItemProperty -LiteralPath $v.Key -Name $v.Name -Force -ErrorAction Stop
            Write-Log "      [✓] حذف $($v.Label) → $($v.Name)" 'Green'
            $removed++
        } catch {
            Write-Log "      [✗] $($v.Name) — $($_.Exception.Message)" 'Yellow'
        }
    }

    # ---- ۲) جابجایی لینک‌های پوشه Startup ----
    $lnkDir = Join-Path $bdir 'lnk'
    foreach ($l in $lnks) {
        try {
            New-Item -ItemType Directory -Path $lnkDir -Force | Out-Null
            Move-Item -LiteralPath $l -Destination (Join-Path $lnkDir (Split-Path $l -Leaf)) -Force -ErrorAction Stop
            Write-Log "      [✓] جابجایی لینک → $(Split-Path $l -Leaf)" 'Green'
            $removed++
        } catch {
            Write-Log "      [✗] $(Split-Path $l -Leaf) — $($_.Exception.Message)" 'Yellow'
        }
    }
    if ($removed -eq 0) { Write-Log "      همه قبلاً حذف شدن ✓" 'DarkGray' }

    # ---- ۳) غیرفعال‌سازی سرویس‌ها ----
    Write-Log "`n  [۲] سرویس‌ها:" 'White'
    $disabled = 0
    foreach ($s in $svcLeft) {
        if (-not $script:IsAdmin) { break }
        try {
            Stop-Service -Name $s.Name -Force -ErrorAction Stop
        } catch { }  # اگه از قبل stop شده بود اشکالی نداره
        try {
            Set-Service -Name $s.Name -StartupType Disabled -ErrorAction Stop
            Write-Log "      [✓] غیرفعال → $($s.Name)" 'Green'
            $disabled++
        } catch {
            Write-Log "      [✗] $($s.Name) — $($_.Exception.Message)" 'Yellow'
        }
    }
    if ($svcLeft.Count -eq 0) { Write-Log "      همه قبلاً غیرفعال شدن ✓" 'DarkGray' }
    elseif ($disabled -eq 0 -and -not $script:IsAdmin) { Write-Log "      (نیاز به Administrator)" 'DarkGray' }

    # ---- ۴) افکت‌های بصری ----
    Write-Log "`n  [۳] افکت‌های بصری:" 'White'
    foreach ($v in $script:BoostVisual) {
        try {
            if (-not (Test-Path -LiteralPath $v.Path)) {
                New-Item -Path $v.Path -Force | Out-Null
            }
            $cur = Get-ItemProperty -LiteralPath $v.Path -Name $v.Name -ErrorAction SilentlyContinue
            $curVal = if ($null -ne $cur) { "$($cur.$($v.Name))" } else { $null }
            if ($curVal -eq "$($v.Value)") {
                Write-Log "      ✓ $($v.Desc) (از قبل درسته)" 'DarkGray'
            } else {
                New-ItemProperty -LiteralPath $v.Path -Name $v.Name -Value $v.Value `
                    -PropertyType $v.Type -Force -ErrorAction Stop | Out-Null
                Write-Log "      [✓] $($v.Desc) → $($v.Value)" 'Green'
            }
        } catch {
            Write-Log "      [✗] $($v.Desc) — $($_.Exception.Message)" 'Yellow'
        }
    }

    # ---- ۵) گزارش پلان انرژی ----
    Write-Log "`n  [۴] پلان انرژی:" 'White'
    $scheme = & powercfg /getactivescheme 2>&1
    Write-Log "      $scheme" 'DarkGray'

    # ============================================================
    #  ساخت فایل بازگردانی
    # ============================================================
    $restoreTemplate = @'
# ============================================================
#  بازگردانی تغییرات بوست (Startup / سرویس‌ها / افکت بصری)
#  اجرا: راست‌کلیک → Run as Administrator
# ============================================================
$bdir = '__BDIR__'
Write-Host "بازگردانی از: $bdir" -ForegroundColor Cyan

# 1) رجیستری
Get-ChildItem -LiteralPath $bdir -Filter '*.reg' -ErrorAction SilentlyContinue | ForEach-Object {
    & reg.exe import "$($_.FullName)" | Out-Null
    Write-Host "  import: $($_.Name)" -ForegroundColor DarkGray
}

# 2) سرویس‌ها
$csv = Join-Path $bdir 'services_state.csv'
if (Test-Path -LiteralPath $csv) {
    Import-Csv -LiteralPath $csv | ForEach-Object {
        try {
            Set-Service -Name $_.Name -StartupType $_.StartType -ErrorAction Stop
            Write-Host "  service: $($_.Name) -> $($_.StartType)" -ForegroundColor DarkGray
        } catch {
            Write-Host "  service fail: $($_.Name)" -ForegroundColor Yellow
        }
    }
}

# 3) لینک‌های پوشه Startup
$lnkDir = Join-Path $bdir 'lnk'
$dest = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
if (Test-Path -LiteralPath $lnkDir) {
    Get-ChildItem -LiteralPath $lnkDir -Filter '*.lnk' -ErrorAction SilentlyContinue | ForEach-Object {
        Move-Item -LiteralPath $_.FullName -Destination $dest -Force
        Write-Host "  lnk: $($_.Name)" -ForegroundColor DarkGray
    }
}

Write-Host ""
Write-Host "بازگردانی انجام شد. برای اعمال کامل، سیستم رو ری‌استارت کن." -ForegroundColor Green
'@
    $restorePath = Join-Path $bdir 'restore.ps1'
    Set-Content -LiteralPath $restorePath -Value ($restoreTemplate.Replace('__BDIR__', $bdir)) -Encoding UTF8

    Write-Log "`n  [بکاپ] فایل بازگردانی ساخته شد:" 'DarkCyan'
    Write-Log "      $restorePath" 'DarkCyan'
    Write-Log "      (برای بازگردانی: راست‌کلیک → Run as administrator)" 'DarkCyan'

    # نکته درباره بکاپ قبلی
    $oldBackup = Join-Path $PSScriptRoot 'backups'
    if (Test-Path -LiteralPath $oldBackup) {
        $other = Get-ChildItem -LiteralPath $oldBackup -Directory -ErrorAction SilentlyContinue |
                 Where-Object { $_.FullName -ne $bdir }
        if ($other) {
            Write-Log "      نکته: این بکاپ، وضعیت فعلی (boost شده) رو ذخیره می‌کنه." 'DarkGray'
            Write-Log "      برای برگشت به حالت اولیه‌تر، بکاپ‌های قبلی: $oldBackup" 'DarkGray'
        }
    }

    $script:BoostApplied = $true
}

# ================================================================
#  مرورگرها
# ================================================================
function Get-RunningBrowsers {
    $found = @()
    foreach ($n in @('chrome', 'msedge', 'firefox', 'opera', 'brave', 'vivaldi')) {
        if (Get-Process -Name $n -ErrorAction SilentlyContinue) { $found += $n }
    }
    return $found
}

function Close-AllBrowsers {
    foreach ($n in @('chrome', 'msedge', 'firefox', 'opera', 'brave', 'vivaldi')) {
        $procs = Get-Process -Name $n -ErrorAction SilentlyContinue
        if (-not $procs) { continue }
        $procs | Where-Object { $_.MainWindowHandle -ne 0 } | ForEach-Object { $null = $_.CloseMainWindow() }
        Start-Sleep -Seconds 5
        $again = Get-Process -Name $n -ErrorAction SilentlyContinue
        if ($again) { $again | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2 }
    }
}

function Clear-BrowserCaches {
    param([bool]$IncludeCookies)

    $running = Get-RunningBrowsers
    if ($running.Count -gt 0) {
        if ($CloseBrowsers) {
            Write-Log "  مرورگرها بازن ($($running -join ', ')) — دارم می‌بندمشون..." 'Cyan'
            Close-AllBrowsers
        } elseif ($script:Interactive) {
            $ans = Read-Host "  مرورگرها بازن ($($running -join ', ')). ببندمشون؟ (y/n)"
            if ($ans -eq 'y') { Close-AllBrowsers }
        }
        $running = Get-RunningBrowsers
        if ($running.Count -gt 0) {
            Write-Log "  [!] مرورگرها بازن — کش‌شون پاک نشد: $($running -join ', ')" 'Yellow'
            Write-Log "      راه‌حل: مرورگرها رو ببند و دوباره اجرا کن، یا با -CloseBrowsers" 'Yellow'
            return
        }
    }

    Write-Log "`n--- کش مرورگرها ---" 'Cyan'

    $browserRoots = @(
        @{ Name = 'Chrome'; Path = (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data') },
        @{ Name = 'Edge';   Path = (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data') }
    )
    foreach ($b in $browserRoots) {
        foreach ($prof in @('Default', 'Profile 1', 'Profile 2', 'Guest Profile')) {
            $base = Join-Path $b.Path $prof
            if (-not (Test-Path -LiteralPath $base)) { continue }
            foreach ($sub in @('Cache', 'Code Cache', 'GPUCache',
                               (Join-Path 'Service Worker' 'CacheStorage'),
                               (Join-Path 'Service Worker' 'ScriptCache'))) {
                Remove-Target (Join-Path $base $sub) "$($b.Name) $prof — $sub"
            }
            if ($IncludeCookies) {
                foreach ($ck in @((Join-Path $base (Join-Path 'Network' 'Cookies')),
                                  (Join-Path $base (Join-Path 'Network' 'Cookies-journal')),
                                  (Join-Path $base 'Cookies'), (Join-Path $base 'Cookies-journal'))) {
                    Remove-Target $ck "$($b.Name) $prof — Cookies"
                }
            }
        }
    }

    # Firefox
    $ffCache = Join-Path $env:LOCALAPPDATA 'Mozilla\Firefox\Profiles'
    if (Test-Path -LiteralPath $ffCache) {
        Get-ChildItem -LiteralPath $ffCache -Directory -Force | ForEach-Object {
            Remove-Target (Join-Path $_.FullName 'cache2') "Firefox $($_.Name) — cache2"
            Remove-Target (Join-Path $_.FullName 'startupCache') "Firefox $($_.Name) — startupCache"
        }
    }
    if ($IncludeCookies) {
        $ffData = Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles'
        if (Test-Path -LiteralPath $ffData) {
            Get-ChildItem -LiteralPath $ffData -Directory -Force | ForEach-Object {
                foreach ($f in @('cookies.sqlite', 'cookies.sqlite-wal', 'cookies.sqlite-shm')) {
                    Remove-Target (Join-Path $_.FullName $f) "Firefox $($_.Name) — $f"
                }
            }
        }
    }

    # Opera
    $opera = Join-Path $env:LOCALAPPDATA 'Opera Software\Opera Stable'
    if (Test-Path -LiteralPath $opera) {
        Remove-Target (Join-Path $opera 'Cache') 'Opera — Cache'
        Remove-Target (Join-Path $opera 'Code Cache') 'Opera — Code Cache'
        if ($IncludeCookies) {
            Remove-Target (Join-Path $opera (Join-Path 'Network' 'Cookies')) 'Opera — Cookies'
        }
    }

    if ($IncludeCookies) {
        Write-Log "  نکته: با پاک شدن کوکی‌ها از سایت‌ها خارج میشی (پسوردهای ذخیره‌شده سر جاشه)." 'DarkYellow'
    } else {
        Write-Log "  کوکی‌ها دست نخوردن (برای پاک‌کردنشون: -Browsers -Cookies)" 'DarkGray'
    }
}

# ================================================================
#  فایل‌های موقت و کش سیستم
# ================================================================
function Clear-TempFiles {
    Write-Log "`n--- فایل‌های موقت و کش سیستم ---" 'Cyan'

    # Temp کاربر — به‌جز opencode (جای اجرای این ابزار)
    $ut = $env:TEMP
    if (Test-Path -LiteralPath $ut) {
        $keep = @('opencode')
        $items = Get-ChildItem -LiteralPath $ut -Force | Where-Object { $keep -notcontains $_.Name }
        $size = ($items | ForEach-Object { Get-Size $_.FullName } | Measure-Object -Sum).Sum
        if ($DryRun) {
            Write-Log ("  [پیش‌نمایش] {0,-48} {1}" -f 'Temp کاربر (به‌جز opencode)', (Format-MB ([int64]$size))) 'DarkGray'
            $script:FreedBytes += [int64]$size
        } else {
            $freed = [int64]0
            foreach ($i in $items) {
                $s = Get-Size $i.FullName
                try { Remove-Item -LiteralPath $i.FullName -Recurse -Force -ErrorAction Stop; $freed += $s } catch { }
            }
            Write-Log ("  [✓] {0,-48} {1}" -f 'Temp کاربر (به‌جز opencode)', (Format-MB $freed)) 'Green'
            $script:FreedBytes += $freed
        }
    }

    Remove-Target (Join-Path $env:LOCALAPPDATA 'CrashDumps')        'CrashDumps'
    Remove-Target (Join-Path $env:LOCALAPPDATA 'Minidump')          'Minidump'
    Remove-Target (Join-Path $env:LOCALAPPDATA 'D3DSCache')         'D3DSCache (کش شیدر ویندوز)'
    Remove-Target (Join-Path $env:LOCALAPPDATA 'NVIDIA\GLCache')    'NVIDIA GLCache'
    Remove-Target (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache')    'NVIDIA DXCache'
    Remove-Target (Join-Path $env:LOCALAPPDATA 'AMD\DxCache')       'AMD DxCache'
    Remove-Target (Join-Path $env:LOCALAPPDATA 'AMD\GLCache')       'AMD GLCache'

    $wer = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\WER'
    Remove-Target (Join-Path $wer 'ReportArchive') 'گزارش‌های کرش ویندوز (Archive)'
    Remove-Target (Join-Path $wer 'ReportQueue')   'گزارش‌های کرش ویندوز (Queue)'
    Remove-Target (Join-Path $wer 'Temp')          'گزارش‌های کرش ویندوز (Temp)'

    # تامبنیل‌ها (ممکنه اکسپلورر قفلشون کنه)
    $thumbs = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
    if (Test-Path -LiteralPath $thumbs) {
        $tb = Get-ChildItem -LiteralPath $thumbs -Filter 'thumbcache_*.db' -Force -ErrorAction SilentlyContinue
        $size = ($tb | Measure-Object Length -Sum).Sum
        if ($size) {
            if ($DryRun) {
                Write-Log ("  [پیش‌نمایش] {0,-48} {1}" -f 'کش تامبنیل اکسپلورر', (Format-MB ([int64]$size))) 'DarkGray'
                $script:FreedBytes += [int64]$size
            } else {
                $freed = [int64]0
                foreach ($f in $tb) {
                    $s = $f.Length
                    try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $freed += $s } catch { }
                }
                Write-Log ("  [✓] {0,-48} {1}" -f 'کش تامبنیل اکسپلورر', (Format-MB $freed)) 'Green'
                $script:FreedBytes += $freed
            }
        }
    }

    # فقط با دسترسی Administrator
    if ($script:IsAdmin) {
        Remove-Target 'C:\Windows\Temp' 'Temp ویندوز'
        Remove-Target 'C:\Windows\SoftwareDistribution\Download' 'کش دانلود ویندوزآپدیت'
        Remove-Target 'C:\Windows\LiveKernelReports' 'LiveKernelReports'
    } else {
        Write-Log "  (Temp ویندوز و WU با دسترسی Administrator پاک میشن — الان اجرا نشد)" 'DarkGray'
    }
}

# ================================================================
#  کش برنامه‌ها (AppData)
# ================================================================
function Clear-AppDataCaches {
    Write-Log "`n--- کش برنامه‌ها (AppData) ---" 'Cyan'

    # کش آپدیترها (فقط installer ذخیره‌شده — دوباره دانلود میشه)
    foreach ($d in @('deepai-code-desktop-updater', 'antigravity-updater',
                     'qwen-updater', 'geniusping-updater', 'geph5-dl')) {
        Remove-Target (Join-Path $env:LOCALAPPDATA $d) "کش آپدیتر $d"
    }

    # بقایای برنامه‌ای که دیگه نصبن (با چک رجیستری)
    $installed = (Get-ItemProperty @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    ) -ErrorAction SilentlyContinue | Select-Object -ExpandProperty DisplayName -ErrorAction SilentlyContinue)

    if ($installed -notcontains 'Steam') {
        Remove-Target (Join-Path $env:LOCALAPPDATA 'Steam') 'بقایای Steam (نصب نیست)'
    }

    # کش WebView برنامه‌های داخلی
    Remove-Target (Join-Path $env:LOCALAPPDATA 'PC Manager')  'PC Manager — webview cache'
    Remove-Target (Join-Path $env:APPDATA 'EBWebView')         'shecan — EBWebView cache'
    Remove-Target (Join-Path $env:LOCALAPPDATA 'pip\cache')    'pip cache (پایتون)'
    Remove-Target (Join-Path $env:LOCALAPPDATA 'npm-cache')    'npm cache'

    # گزارش‌های کرش اتودسک (cer.log رو باز میذاره چون پروسه اتودسک قفلش میکنه)
    $cer = Join-Path $env:LOCALAPPDATA 'Autodesk\CER'
    if (Test-Path -LiteralPath $cer) {
        $files = Get-ChildItem -LiteralPath $cer -Recurse -Force -File |
                 Where-Object { $_.Name -ne 'cer.log' }
        $size = ($files | Measure-Object Length -Sum).Sum
        if ($size) {
            if ($DryRun) {
                Write-Log ("  [پیش‌نمایش] {0,-48} {1}" -f 'گزارش‌های کرش اتودسک (CER)', (Format-MB ([int64]$size))) 'DarkGray'
                $script:FreedBytes += [int64]$size
            } else {
                $freed = [int64]0
                foreach ($f in $files) {
                    $s = $f.Length
                    try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $freed += $s } catch { }
                }
                Write-Log ("  [✓] {0,-48} {1}" -f 'گزارش‌های کرش اتودسک (CER)', (Format-MB $freed)) 'Green'
                $script:FreedBytes += $freed
            }
        }
    }

    if ($Installers) {
        Remove-Target (Join-Path $env:LOCALAPPDATA 'Downloaded Installations') 'فایل‌های نصب ذخیره‌شده (MSI)'
    } else {
        Write-Log "  (Downloaded Installations دست نخورد — با -Installers پاک میشه)" 'DarkGray'
    }
}

# ================================================================
#  منوی تعاملی
# ================================================================
function Show-Menu {
    Write-Host ''
    Write-Host '  =================================================' -ForegroundColor Cyan
    Write-Host '       بهینه‌سازی ویندوز — پاک‌سازی + بوست'          -ForegroundColor Cyan
    Write-Host '  =================================================' -ForegroundColor Cyan
    Write-Host '   1) کامل: پاک‌سازی فضا + بوست پرفورمنس'          -ForegroundColor White
    Write-Host '   2) فقط پاک‌سازی فضا'                            -ForegroundColor White
    Write-Host '   3) فقط بوست پرفورمنس (با بکاپ)'                 -ForegroundColor White
    Write-Host '   4) فقط کش مرورگرها'                            -ForegroundColor White
    Write-Host '   5) فقط پیش‌نمایش — گزارش، بدون تغییر'           -ForegroundColor Yellow
    Write-Host '   0) خروج'                                        -ForegroundColor White
    Write-Host '  -------------------------------------------------' -ForegroundColor DarkGray
}

# ================================================================
#  اجرای اصلی
# ================================================================
$script:IsAdmin = Test-Admin

$knownParams = @('Everything', 'Browsers', 'TempFiles', 'AppDataClean',
                 'Boost', 'DryRun', 'Cookies', 'Installers', 'CloseBrowsers')
$script:Interactive = -not ($PSBoundParameters.Keys | Where-Object { $_ -in $knownParams })

if ($script:Interactive) {
    $choice = ''
    while ($true) {
        Show-Menu
        $choice = Read-Host '   انتخابت'
        if ($choice -eq '0') { Write-Host '  خروج.'; exit 0 }
        if ($choice -in @('1', '2', '3', '4', '5')) { break }
        Write-Host '   نامعتبر، دوباره.' -ForegroundColor Yellow
    }
    switch ($choice) {
        '1' { $Everything = $true }
        '2' { $Browsers = $true; $TempFiles = $true; $AppDataClean = $true }
        '3' { $Boost = $true }
        '4' {
            $Browsers = $true
            $ans = Read-Host '   کوکی‌ها هم پاک بشن؟ (y/n)'
            if ($ans -eq 'y') { $Cookies = $true }
        }
        '5' { $Everything = $true; $DryRun = $true }
    }
}

if ($Everything) { $Browsers = $true; $TempFiles = $true; $AppDataClean = $true; $Boost = $true }
if ($Cookies)    { $Browsers = $true }

$cFreeBefore = (Get-Volume -DriveLetter C).SizeRemaining
$stamp       = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$mode        = if ($DryRun) { 'پیش‌نمایش (هیچی تغییر نمیشه)' } else { 'اجرای واقعی' }

Write-Log "=============================================="
Write-Log " بهینه‌سازی ویندوز — $stamp"
Write-Log " حالت: $mode"
Write-Log " دسترسی Administrator: $($script:IsAdmin)"
Write-Log " فضای آزاد C قبل: $('{0:N1}' -f ($cFreeBefore/1GB)) GB"
Write-Log "=============================================="

if ($Browsers)     { Clear-BrowserCaches -IncludeCookies:$Cookies.IsPresent }
if ($TempFiles)    { Clear-TempFiles }
if ($AppDataClean) { Clear-AppDataCaches }
if ($Boost)        { Invoke-PerformanceBoost }

$cFreeAfter    = (Get-Volume -DriveLetter C).SizeRemaining
$actuallyFreed = $cFreeAfter - $cFreeBefore

Write-Log ""
Write-Log "==============================================" 'Cyan'
if ($DryRun) {
    Write-Log (" پیش‌نمایش: در مجموع حدود {0} قابل آزادسازیه." -f (Format-MB $script:FreedBytes)) 'Cyan'
} else {
    Write-Log (" آزادشده در این اجرا: {0}" -f (Format-MB $actuallyFreed)) 'Green'
}
Write-Log (" فضای آزاد C الان: {0} GB ({1}%)" -f @(
    '{0:N1}' -f ($cFreeAfter / 1GB),
    [math]::Round($cFreeAfter / (Get-Volume -DriveLetter C).Size * 100, 0))) 'Cyan'
if ($script:BoostApplied -and -not $DryRun) {
    Write-Log " بوست اعمال شد — ری‌استارت کن تا کامل لود بشه." 'Green'
    Write-Log " بازگردانی: پوشه backups → پوشه تاریخ‌دار → راست‌کلیک restore.ps1" 'DarkCyan'
}
Write-Log "==============================================" 'Cyan'

# ذخیره لاگ
try {
    $logDir = Join-Path $PSScriptRoot 'logs'
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $logFile = Join-Path $logDir ("cleanup_{0:yyyyMMdd_HHmmss}.log" -f (Get-Date))
    $script:LogLines | Set-Content -LiteralPath $logFile -Encoding UTF8
    Write-Host "`n  لاگ ذخیره شد: $logFile" -ForegroundColor DarkGray
} catch { }

