<#
Sets up this repository on a World of Warcraft 3.3.5a client:
addons, dungeon map patch, fix for FPS stuck at 120, saved game and addon
settings and (with -DevTools) developer tools.

  .\setup.ps1
  .\setup.ps1 -Account LOGINNAME -Realm Lordaeron -Character Name
  .\setup.ps1 -DevTools

Safe to run again: settings files it would change are first copied to WTF\settings-backup.
#>
[CmdletBinding()]
param(
    [string]$WowRoot,
    [string]$Account,
    [string]$Realm,
    [string]$Character,
    [switch]$SkipSettings,
    [switch]$SkipFpsFix,
    [switch]$DevTools,
    [string]$ToolsDir = (Join-Path $env:USERPROFILE 'wow-addon-tools')
)
$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$utf8 = New-Object Text.UTF8Encoding $false

# --- the game folder -------------------------------------------------------
if (-not $WowRoot) {
    $dir = $repo
    while ($dir -and -not (Test-Path (Join-Path $dir 'Wow.exe'))) { $dir = Split-Path $dir -Parent }
    if (-not $dir) { throw 'No Wow.exe above this folder. Pass -WowRoot "C:\path\to\World of Warcraft".' }
    $WowRoot = $dir
}
$WowRoot = (Resolve-Path $WowRoot).Path
if (Get-Process Wow -ErrorAction SilentlyContinue) {
    throw 'Close the game first: it overwrites its settings when it exits.'
}
$wtf = Join-Path $WowRoot 'WTF'
$backup = Join-Path $wtf ('settings-backup\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))

# Keeps a copy of a file in WTF as it was before this run.
function Backup-WtfFile($path) {
    $copy = Join-Path $backup $path.Substring($wtf.Length + 1)
    if (Test-Path -LiteralPath $copy) { return }
    New-Item -ItemType Directory -Force (Split-Path $copy) | Out-Null
    Copy-Item -LiteralPath $path -Destination $copy
}

# Sets "SET name value" lines in a settings file and keeps its other lines.
# Returns whether the file changed.
function Set-GameSetting($path, $lines) {
    $names = @($lines | ForEach-Object { ($_ -split ' ')[1] })
    $old = @()
    if (Test-Path -LiteralPath $path) { $old = @([IO.File]::ReadAllLines($path, $utf8)) }
    $new = @($old | Where-Object { $names -notcontains ($_ -split ' ')[1] }) + $lines
    # The game reorders lines, so compare them as sets.
    if ($old.Count -and -not (Compare-Object $old $new -CaseSensitive)) { return $false }
    if ($old.Count) { Backup-WtfFile $path }
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    [IO.File]::WriteAllText($path, ($new -join "`r`n") + "`r`n", $utf8)
    return $true
}

# --- addons ----------------------------------------------------------------
$addons = Join-Path $WowRoot 'Interface\AddOns'
New-Item -ItemType Directory -Force $addons | Out-Null
if ((Resolve-Path $addons).Path.TrimEnd('\') -ne $repo.TrimEnd('\')) {
    robocopy $repo $addons /E /XD .git __pycache__ /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copying the addons failed (robocopy exit $LASTEXITCODE)." }
    Write-Host "Addons: copied to $addons"
} else {
    Write-Host 'Addons: already in place'
}

# --- dungeon map patch -----------------------------------------------------
$data = Join-Path $WowRoot 'Data'
$locale = Get-ChildItem $data -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -cmatch '^[a-z]{2}[A-Z]{2}$' } | Select-Object -First 1 -ExpandProperty Name
$patches = Join-Path $repo "_WDM-patch\$locale"
if ($locale -and (Test-Path $patches)) {
    foreach ($patch in Get-ChildItem $patches -Filter *.MPQ) {
        $dest = Join-Path (Join-Path $data $locale) $patch.Name
        if ((Test-Path $dest) -and (Get-FileHash $dest).Hash -eq (Get-FileHash $patch.FullName).Hash) {
            Write-Host "Map patch: $($patch.Name) already installed"
        } else {
            Copy-Item -LiteralPath $patch.FullName -Destination $dest -Force
            Write-Host "Map patch: installed $($patch.Name)"
        }
    }
} else {
    Write-Warning "No map patch here for language '$locale'. See README, Requirements."
}

# --- FPS stuck at 120 ------------------------------------------------------
if (-not $SkipFpsFix) {
    # Game settings. No FPS limit is set, so this works with any monitor.
    $lines = 'SET gxApi "d3d9ex"', 'SET gxTripleBuffer "1"', 'SET timingMethod "2"', 'SET timingTestError "0"'
    if (Set-GameSetting (Join-Path $wtf 'Config.wtf') $lines) {
        Write-Host 'FPS fix: game settings written to WTF\Config.wtf'
    } else {
        Write-Host 'FPS fix: game settings already set'
    }

    # Windows graphics settings for Wow.exe: high performance GPU and
    # "Optimizations for windowed games". Other options there are kept.
    $exe = Join-Path $WowRoot 'Wow.exe'
    if (Test-Path -LiteralPath $exe) {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Microsoft\DirectX\UserGpuPreferences')
        $value = [string]$key.GetValue($exe, '')
        $options = @($value -split ';' | Where-Object { $_ -and $_ -notmatch '^(SwapEffectUpgradeEnable|GpuPreference)=' })
        $options += 'SwapEffectUpgradeEnable=1', 'GpuPreference=2'
        $key.SetValue($exe, ($options -join ';') + ';', 'String')
        $key.Close()
        Write-Host 'FPS fix: Windows graphics settings set for Wow.exe'
    }
}

# --- saved game and addon settings -----------------------------------------
if (-not $SkipSettings) {
    # Video and sound settings don't belong to a character.
    $saved = Join-Path $repo '_Settings\Config.wtf'
    if ((Test-Path -LiteralPath $saved) -and
        (Set-GameSetting (Join-Path $wtf 'Config.wtf') ([IO.File]::ReadAllLines($saved, $utf8)))) {
        Write-Host 'Video and sound settings: written to WTF\Config.wtf'
    }

    $accounts = Join-Path $WowRoot 'WTF\Account'
    $found = @(
        foreach ($a in Get-ChildItem $accounts -Directory -ErrorAction SilentlyContinue) {
            foreach ($r in Get-ChildItem $a.FullName -Directory | Where-Object Name -ne 'SavedVariables') {
                foreach ($c in Get-ChildItem $r.FullName -Directory) {
                    [pscustomobject]@{ Account = $a.Name; Realm = $r.Name; Character = $c.Name }
                }
            }
        }
    )
    $match = @($found | Where-Object {
        (-not $Account -or $_.Account -eq $Account) -and
        (-not $Realm -or $_.Realm -eq $Realm) -and
        (-not $Character -or $_.Character -eq $Character)
    })

    $target = $null
    if ($match.Count -eq 1) {
        $target = $match[0]
    } elseif ($match.Count -eq 0 -and $Account -and $Realm -and $Character) {
        # Not logged in yet: create the folders the way the game names them.
        $name = $Character.Substring(0, 1).ToUpper() + $Character.Substring(1).ToLower()
        $target = [pscustomobject]@{ Account = $Account.ToUpper(); Realm = $Realm; Character = $name }
    }

    if (-not $target) {
        Write-Warning 'Key bindings, interface and addon settings NOT installed. Run again with -Account, -Realm and -Character.'
        $found | ForEach-Object { Write-Host "  found: $($_.Account) / $($_.Realm) / $($_.Character)" }
    } else {
        $accountDir = Join-Path $accounts $target.Account
        $charDir = Join-Path (Join-Path $accountDir $target.Realm) $target.Character
        $written = 0
        foreach ($scope in @(@('_Settings\account', $accountDir), @('_Settings\character', $charDir))) {
            $from = Join-Path $repo $scope[0]
            foreach ($file in Get-ChildItem $from -Recurse -File -ErrorAction SilentlyContinue) {
                $dest = Join-Path $scope[1] $file.FullName.Substring($from.Length + 1)
                if ($file.Name -eq 'config-cache.wtf') {
                    # Interface options: the game keeps progress here too.
                    if (Set-GameSetting $dest ([IO.File]::ReadAllLines($file.FullName, $utf8))) { $written++ }
                    continue
                }
                $text = [IO.File]::ReadAllText($file.FullName, $utf8).Replace('{{CHARACTER}}', $target.Character).Replace('{{REALM}}', $target.Realm)
                if (Test-Path -LiteralPath $dest) {
                    if ([IO.File]::ReadAllText($dest, $utf8) -ceq $text) { continue }
                    Backup-WtfFile $dest
                }
                New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
                [IO.File]::WriteAllText($dest, $text, $utf8)
                $written++
            }
        }
        Write-Host "Character settings: $written files written for $($target.Character) - $($target.Realm)"
    }
}
if (Test-Path -LiteralPath $backup) { Write-Host "The files as they were before are in $backup" }

# --- developer tools -------------------------------------------------------
if ($DevTools) {
    function Get-CheckedDownload($url, $sha256, $file) {
        curl.exe -sSfL -o $file $url
        if ($LASTEXITCODE) { throw "Download failed: $url" }
        if ((Get-FileHash $file).Hash -ne $sha256) {
            Remove-Item $file
            throw "Checksum mismatch, not installed: $url"
        }
    }

    New-Item -ItemType Directory -Force $ToolsDir | Out-Null
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('wow-tools-' + [guid]::NewGuid())
    New-Item -ItemType Directory $temp | Out-Null
    try {
        if (-not (Test-Path "$ToolsDir\lua.exe")) {
            Get-CheckedDownload 'https://sourceforge.net/projects/luabinaries/files/5.1.5/Tools%20Executables/lua-5.1.5_Win64_bin.zip/download' `
                '5F34CF7D40A20A587EA351482A4207D93B92EF6F1983E910A13338253819FE93' "$temp\lua.zip"
            Expand-Archive "$temp\lua.zip" $ToolsDir -Force
            Copy-Item "$ToolsDir\lua5.1.exe" "$ToolsDir\lua.exe"
            Copy-Item "$ToolsDir\lua5.1.exe.manifest" "$ToolsDir\lua.exe.manifest"
            Copy-Item "$ToolsDir\luac5.1.exe" "$ToolsDir\luac.exe"
        }
        if (-not (Test-Path "$ToolsDir\luacheck.exe")) {
            Get-CheckedDownload 'https://github.com/lunarmodules/luacheck/releases/download/v1.2.0/luacheck.exe' `
                '0F1C69C4D09F1EBB4D8DF14C215E4553E2E639BD4CB7BF3C639B0DAA6198317B' "$temp\luacheck.exe"
            Copy-Item "$temp\luacheck.exe" $ToolsDir
        }
    } finally {
        Remove-Item $temp -Recurse -Force
    }

    # Python with lupa, for the tests and _Settings\export.py. The newest Python may
    # not have a lupa package yet, so versions known to have one come first.
    $python = "$ToolsDir\venv\Scripts\python.exe"
    if (-not (Test-Path $python)) {
        foreach ($candidate in @(@('py', '-3.14'), @('py', '-3.13'), @('py', '-3'), @('python'))) {
            if (-not (Get-Command $candidate[0] -ErrorAction SilentlyContinue)) { continue }
            $extra = @($candidate | Select-Object -Skip 1)
            & $candidate[0] @extra -m venv "$ToolsDir\venv"
            if (-not (Test-Path $python)) { continue }
            & $python -m pip install --quiet --disable-pip-version-check --only-binary=:all: lupa
            if (-not $LASTEXITCODE) { break }
            Remove-Item "$ToolsDir\venv" -Recurse -Force
        }
        if (-not (Test-Path $python)) { Write-Warning 'No Python that can install lupa. Install Python 3.14 and run again.' }
    }

    # Add the tools to the user PATH, keeping %VARIABLES% in it as they are.
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    $path = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    if (($path -split ';') -notcontains $ToolsDir) {
        $kind = if ($path) { $key.GetValueKind('Path') } else { 'ExpandString' }
        $key.SetValue('Path', ($path.TrimEnd(';') + ';' + $ToolsDir).TrimStart(';'), $kind)
        # Deleting a variable that does not exist tells Windows the environment changed.
        [Environment]::SetEnvironmentVariable('WOW_TOOLS_REFRESH', $null, 'User')
    }
    $key.Close()

    if (Get-Command code -ErrorAction SilentlyContinue) { code --install-extension sumneko.lua }
    Write-Host "Developer tools: ready in $ToolsDir (open a new terminal to use them)"
}
Write-Host 'Done.'
exit 0
