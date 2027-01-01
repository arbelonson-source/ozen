param(
    [string]$Dir = 'C:\ozen',
    [string]$TaskName = 'Ozen server',
    # Skips every question (and the away-from-home setup), for a re-run
    # that only updates the server, and for testing.
    [switch]$Quiet,
    # Removes what this script set up (asks first unless -Yes). The speech models stay unless -RemoveModels.
    [switch]$Uninstall,
    [switch]$Yes,
    [switch]$RemoveModels
)
$ErrorActionPreference = 'Stop'
# Set only by the CI check of this script (.github/workflows/windows-setup.yml): no downloads of Python or the speech libraries, no service start.
$dryRun = $env:OZEN_SETUP_DRY_RUN -eq '1' -and $env:GITHUB_ACTIONS -eq 'true'
if ($dryRun) { Write-Output 'DRY RUN: nothing was installed' }
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
if ($Uninstall -and -not $PSBoundParameters.ContainsKey('Dir') -and ((Test-Path -LiteralPath (Join-Path $here 'run.cmd')) -or (Test-Path -LiteralPath (Join-Path $here '.ozen-install')))) { $Dir = $here }
# Everything printed here is also saved, so a person can send this file
# when something goes wrong. The launcher writes to the same file.
$setupLog = if ($env:OZEN_SETUP_LOG) { $env:OZEN_SETUP_LOG } else { Join-Path $env:USERPROFILE 'Ozen\setup.log' }
try {
    New-Item -Force -ItemType Directory (Split-Path -Parent $setupLog) | Out-Null
    Start-Transcript -Path $setupLog -Append | Out-Null
} catch {
    $failed = $_.Exception.Message
    $setupLog = Join-Path ([IO.Path]::GetTempPath()) 'ozen-setup.log'
    Write-Host "Could not save the setup log ($failed). Trying $setupLog instead."
    try { Start-Transcript -Path $setupLog -Append | Out-Null } catch { Write-Host "Could not save a setup log there either: $($_.Exception.Message)" }
}
trap {
    Write-Host ''
    Write-Host "Setting up stopped: $($_.Exception.Message)"
    Write-Host "Where: $($_.InvocationInfo.PositionMessage)"
    Write-Host "Please send this file to whoever gave you Ozen: $setupLog"
    break
}
function Step([int]$n, [string]$text) {
    Write-Host ''
    Write-Host "Step $n of 8: $text"
}
# PowerShell's own progress bar makes big downloads many times slower.
function Download([string]$url, [string]$file, [string]$what) {
    $old = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try { Invoke-WebRequest -UseBasicParsing $url -OutFile $file } finally { $ProgressPreference = $old }
    Write-Host ("Downloaded $what ({0:N0} MB)." -f ((Get-Item $file).Length / 1MB))
}
# Runs a program, shows its output and also saves it (errors included) in the log.
function RunLogged([scriptblock]$command) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $command 2>&1 | ForEach-Object { "$_" } | Out-Host } finally { $ErrorActionPreference = $old }
}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Windows.Forms

# Dialogs from a process Windows elevated can open behind other windows,
# and the setup then looks frozen; a topmost owner keeps them in front.
$dialogOwner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }

function Tell([string]$text, [string]$icon = 'Information') {
    if ($icon -eq 'Warning') { $text += "`n`nLog file, to send to whoever gave you Ozen: $setupLog" }
    if ($Quiet) { Write-Output $text; return }
    Write-Host $text
    [System.Windows.Forms.MessageBox]::Show($dialogOwner, $text, 'Ozen', 'OK', $icon) | Out-Null
}

function Ask([string]$text) {
    if ($Quiet) { return $false }
    [System.Windows.Forms.MessageBox]::Show($dialogOwner, $text, 'Ozen', 'YesNo', 'Question') -eq 'Yes'
}

# Removes what this script created. Only the install folder and the named
# items below are touched; the models are kept unless -RemoveModels is given.
function Uninstall-Ozen {
    $resolved = [IO.Path]::GetFullPath($Dir)
    $isRoot = $resolved -eq [IO.Path]::GetPathRoot($resolved)
    $full = $resolved.TrimEnd('\')
    $protected = @($env:SystemDrive, $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA, $env:TEMP, $env:HOME) |
        Where-Object { $_ } | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\') }
    $holdsProtected = $protected | Where-Object { $_ -eq $full -or $_.StartsWith($full + '\', [StringComparison]::OrdinalIgnoreCase) }
    if ($isRoot -or $holdsProtected) {
        Write-Host "Refusing to remove ${Dir}: it is a Windows or personal folder, not an Ozen folder. Nothing was removed."
        return 1
    }
    $folderExists = Test-Path -LiteralPath $full
    if ($folderExists) {
        $looksLikeOzen = @('run.cmd', 'ozen_server.py') | Where-Object { Test-Path -LiteralPath (Join-Path $full $_) }
        $onlyModelsLeft = @(Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('hf', '.ozen-install', 'setup-windows.ps1') }).Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $full 'hf')) -and (Test-Path -LiteralPath (Join-Path $full '.ozen-install'))
        if ($onlyModelsLeft) { $looksLikeOzen = @('.ozen-install') }
        if (-not (Test-Path -LiteralPath $full -PathType Container) -or -not $looksLikeOzen) {
            Write-Host "Refusing to remove ${Dir}: it does not look like an Ozen folder (no run.cmd or ozen_server.py in it). Nothing was removed."
            return 1
        }
    }
    $models = Join-Path $full 'hf'
    $hasModels = $folderExists -and (Test-Path -LiteralPath $models)
    $modelsGB = 0
    if ($hasModels) {
        $bytes = (Get-ChildItem -LiteralPath $models -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        $modelsGB = [math]::Round($bytes / 1GB, 1)
    }
    # The task, the shortcut and the firewall rules are found by name, so each
    # is touched only if it belongs to the folder asked about; an install in
    # another folder keeps its own.
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task) {
        $taskText = (@($task.Actions) | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' '
        if ($taskText.IndexOf($full + '\', [StringComparison]::OrdinalIgnoreCase) -lt 0) { $task = $null }
    }
    $shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Ozen - pair a phone.lnk'
    $hasShortcut = Test-Path -LiteralPath $shortcut
    if ($hasShortcut) {
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
        if (("$($link.TargetPath) $($link.Arguments)").IndexOf($full + '\', [StringComparison]::OrdinalIgnoreCase) -lt 0) { $hasShortcut = $false }
    }
    $ruleNames = if ($folderExists -or $task) { @('Ozen server', 'Ozen server (encrypted)') | Where-Object { Get-NetFirewallRule -DisplayName $_ -ErrorAction SilentlyContinue } } else { @() }
    if (-not ($folderExists -or $ruleNames -or $task -or $hasShortcut)) {
        Write-Host "Ozen is not installed here ($full), so there is nothing to remove."
        return 0
    }
    $plan = @()
    if ($task) { $plan += "the startup task '$TaskName' (stopped, then removed)" }
    foreach ($r in $ruleNames) { $plan += "the firewall rule '$r'" }
    if ($hasShortcut) { $plan += "the Start menu shortcut 'Ozen - pair a phone'" }
    if ($folderExists) {
        $plan += $(if ($hasModels -and -not $RemoveModels) { "the folder $full, except its speech models (the 'hf' folder)" } else { "the folder $full" })
    }
    Write-Host 'This removes Ozen from this computer:'
    $plan | ForEach-Object { Write-Host "  - $_" }
    if ($hasModels -and $RemoveModels) { Write-Host "  - the speech models in $models ($modelsGB GB)" }
    if (-not $Yes) {
        if (-not (Ask ("This removes Ozen from this computer:`n`n- " + ($plan -join "`n- ") + "`n`nRemove it?"))) {
            Write-Host 'Nothing was removed.'
            return 0
        }
    }
    $literal = [WildcardPattern]::Escape($full)
    $workers = { @(Get-CimInstance Win32_Process -Filter "name='python.exe' or name='pythonw.exe' or name='cmd.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like "*$literal\*" }) }
    if ($task) {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    }
    if ($folderExists -or $task) {
        foreach ($w in (& $workers)) { Stop-Process -Id $w.ProcessId -Force -ErrorAction SilentlyContinue }
        $waited = 0
        while ($waited -lt 10 -and (((& $workers).Count -gt 0) -or ($task -and (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue).State -eq 'Running'))) { Start-Sleep 1; $waited++ }
        if (((& $workers).Count -gt 0) -or ($task -and (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue).State -eq 'Running')) {
            Write-Host "Could not stop the Ozen server that is running from $full. Nothing was removed; close it (or restart the computer) and run -Uninstall again."
            return 1
        }
    }
    if ($task) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    }
    if ($folderExists) {
        $hasModels = Test-Path -LiteralPath $models
        if ($hasModels) {
            $bytes = (Get-ChildItem -LiteralPath $models -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            $modelsGB = [math]::Round($bytes / 1GB, 1)
        }
    }
    foreach ($r in $ruleNames) { Remove-NetFirewallRule -DisplayName $r -ErrorAction SilentlyContinue }
    if ($hasShortcut) { Remove-Item -LiteralPath $shortcut -Force -ErrorAction SilentlyContinue }
    $retainedScript = Join-Path $full 'setup-windows.ps1'
    if ($folderExists) {
        if ($hasModels -and -not $RemoveModels) {
            if (-not (Test-Path -LiteralPath $retainedScript) -and $PSCommandPath) {
                Copy-Item -LiteralPath $PSCommandPath -Destination $retainedScript -Force -ErrorAction SilentlyContinue
            }
            $scriptKept = Test-Path -LiteralPath $retainedScript
            Get-ChildItem -LiteralPath $full -Force | Where-Object { $_.Name -notin @('hf', 'setup-windows.ps1') } | Remove-Item -Recurse -Force
            $keptWhat = if ($scriptKept) { 'only the speech models (hf) and this uninstall script were kept' } else { 'only the speech models (hf) were kept' }
            Set-Content -LiteralPath (Join-Path $full '.ozen-install') -Value "Ozen was installed here; $keptWhat. Remove this folder with -Uninstall -RemoveModels."
        } else {
            Remove-Item -LiteralPath $full -Recurse -Force
        }
    }
    $removed = @($plan)
    if ($folderExists -and (Test-Path -LiteralPath $full) -and -not ($hasModels -and -not $RemoveModels)) {
        Write-Host "Could not remove everything in $full (a file is still in use). Restart the computer and run -Uninstall again."
        return 1
    }
    $fullQuoted = $full -replace "'", "''"
    $summary = "Removed:`n"
    $summary += ($removed | ForEach-Object { "  - $_" }) -join "`n"
    if ($hasModels -and $RemoveModels) { $summary += "`n  - the speech models ($modelsGB GB freed)" }
    $summary += "`n`nLeft alone:`n"
    if ($hasModels -and -not $RemoveModels) {
        $hintScript = if (Test-Path -LiteralPath $retainedScript) { "$full\setup-windows.ps1" } elseif ($PSCommandPath) { $PSCommandPath } else { "$full\setup-windows.ps1" }
        $hintQuoted = $hintScript -replace "'", "''"
        $summary += "  - the speech models in $models ($modelsGB GB): removing them frees $modelsGB GB. Run: powershell -NoProfile -ExecutionPolicy Bypass -File '$hintQuoted' -Uninstall -RemoveModels -Dir '$fullQuoted'`n"
    }
    $summary += "  - Tailscale, if it was installed for the away-from-home address: remove it in Settings, Apps, and run 'tailscale funnel reset' first.`n"
    $summary += "  - the setup log $setupLog`n"
    $summary += "`nOn the phone: Settings, Home computer, Delete code."
    Tell $summary | Out-Host
    return 0
}
if ($Uninstall) {
    $uninstallCode = [int](@(Uninstall-Ozen) | Select-Object -Last 1)
    try { Stop-Transcript | Out-Null } catch { }
    exit $uninstallCode
}

Step 1 'checking this computer (graphics card and free space)...'
# The graphics card decides everything else: without an NVIDIA card the
# server can't run at all, and with a small one the second, more accurate
# model for finished lines doesn't fit next to the fast one (the two hold
# about 7 GB together on an RTX 2080 Ti). Checked before anything is
# downloaded, so a computer that can't do it is told so in a minute, not
# after several gigabytes.
# Some drivers don't put nvidia-smi where Windows looks for programs.
$gpu = $null
$smiCandidates = @('nvidia-smi', "$env:SystemRoot\System32\nvidia-smi.exe", "$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe")
foreach ($smi in $smiCandidates) {
    if ($gpu) { break }
    try {
        $line = & $smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1
        if ($line) {
            $name, $mib = $line -split ',\s*'
            $gpu = @{ Name = $name.Trim(); GB = [math]::Round([double]$mib / 1024, 1); Smi = $smi }
        }
    } catch { }
}
if (-not $gpu) {
    Tell ("This computer has no NVIDIA graphics card that Windows can use, so it can't write captions for Ozen.`n`n" +
        "Ozen needs an NVIDIA card with at least 6 GB of memory (for example an RTX 2060 or 3060) and its normal NVIDIA driver.`n`n" +
        "If this computer does have an NVIDIA card, its driver is probably missing: install it from nvidia.com/drivers, restart, and run this setup again.`n`n" +
        "Nothing was installed. The phone keeps writing captions by itself.") 'Warning'
    exit 1
}
# The server computes in 16-bit floats, which CTranslate2 refuses on cards
# before compute capability 7.0 (GTX 10-series and older): the setup
# would finish and the server then fail on every start. Drivers too old
# to report the capability are let through.
$capability = $null
try {
    $capLine = & $gpu.Smi --query-gpu=compute_cap --format=csv,noheader 2>$null | Select-Object -First 1
    if ($capLine -match '^\s*(\d+)\.(\d+)') { $capability = [double]"$($Matches[1]).$($Matches[2])" }
} catch { }
if ($capability -and $capability -lt 7.0) {
    Tell ("This computer's graphics card ($($gpu.Name)) is too old for Ozen: it needs an NVIDIA GTX 16-series or RTX 20-series card or newer.`n`n" +
        "Nothing was installed. The phone keeps writing captions by itself.") 'Warning'
    exit 1
}
if ($gpu.GB -lt 5.5) {
    Tell ("This computer's graphics card ($($gpu.Name), $($gpu.GB) GB) is too small for Ozen: it needs at least 6 GB.`n`n" +
        "Nothing was installed. The phone keeps writing captions by itself.") 'Warning'
    exit 1
}
$accurate = $gpu.GB -ge 7.5
# Python, the NVIDIA libraries and the models, plus room to unpack them.
# A first install on a nearly full disk otherwise stopped halfway with a
# raw download error; a second run skips what is already there.
# Leave room for a later model revision even when Windows needs a separate copy.
$copyGB = if ($accurate) { 5 } else { 2 }
$neededGB = $copyGB + $(if ($accurate) { 12 } else { 7 })
$modelDownloadGB = if ($accurate) { '4.6' } else { '1.6' }
if (-not (Test-Path (Join-Path $Dir 'venv'))) {
    $freeGB = [math]::Round((Get-PSDrive -Name $Dir.Substring(0, 1)).Free / 1GB, 1)
    if ($freeGB -lt $neededGB) {
        Tell ("Ozen needs about $neededGB GB of free space on drive $($Dir.Substring(0, 2)), and there is $freeGB GB.`n`n" +
            "Free some space (for example empty the Recycle Bin or remove programs you don't use) and run this setup again.`n`n" +
            "Nothing was installed. The phone keeps writing captions by itself.") 'Warning'
        exit 1
    }
}
if (-not $Quiet) {
    $what = if ($accurate) { 'the fast model for live words and the accurate one for finished lines' } else { 'the fast model (the accurate one needs 8 GB)' }
    if (-not (Ask ("Found $($gpu.Name) with $($gpu.GB) GB. Ozen will use $what.`n`n" +
            "A first install downloads about $modelDownloadGB GB for speech models alone. Python and other software add to the download.`n`n" +
            "Allow $neededGB GB of free disk space and 10-30 minutes. " +
            "The computer then writes captions whenever it is on, even before anyone logs in.`n`nContinue?"))) { exit 0 }
}

New-Item -Force -ItemType Directory $Dir | Out-Null
$userSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$trusted = @($userSid, 'S-1-5-18', 'S-1-5-32-544')
function CheckOwner($item) {
    $owner = (Get-Acl -LiteralPath $item.FullName).GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($owner -notin $trusted) { throw "The folder or a file in it has a different owner. Choose another folder for Ozen." }
}
Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;
public static class OzenPath {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security,
        uint creation, uint flags, IntPtr template);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern uint GetFinalPathNameByHandle(SafeFileHandle file, StringBuilder path, uint size, uint flags);
    public static string Final(string path) {
        using (var file = CreateFile(path, 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
            if (file.IsInvalid) throw new Win32Exception();
            var result = new StringBuilder(32768);
            uint length = GetFinalPathNameByHandle(file, result, (uint)result.Capacity, 0);
            if (length == 0 || length >= result.Capacity) throw new Win32Exception();
            return result.ToString();
        }
    }
}
'@
$root = Get-Item -LiteralPath $Dir -Force
if ($root.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Choose an installation folder that is not a link." }
$inside = [OzenPath]::Final($root.FullName).TrimEnd('\') + '\'
function CheckTree($folder) {
    foreach ($entry in (Get-ChildItem -LiteralPath $folder -Force)) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            $destination = [OzenPath]::Final($entry.FullName)
            if (!$destination.StartsWith($inside, [StringComparison]::OrdinalIgnoreCase)) {
                throw "A link leads outside the Ozen folder. Choose another installation folder."
            }
            continue
        }
        CheckOwner $entry
        if ($entry.PSIsContainer) { CheckTree $entry.FullName }
    }
}
CheckOwner $root
$children = @(Get-ChildItem -LiteralPath $Dir -Force)
if ($children.Count -and !($children.Name -match '^(run\.cmd|\.ozen-install|ozen_server\.py|python-installer\.exe|python|pairing-code)$')) {
    throw "Please choose an empty folder or an existing Ozen installation."
}
$acl = New-Object Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
foreach ($sid in $trusted) {
    $identity = [Security.Principal.SecurityIdentifier]::new($sid)
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($identity, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
}
Set-Acl -LiteralPath $Dir -AclObject $acl
if ($children.Count) {
    CheckTree $Dir
    icacls "$Dir\*" /reset /T /L | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not set permissions in $Dir." }
}
# SHA-256 of python-3.12.10-amd64.exe, as published by python.org (listed in the file's .spdx.json beside it).
$pythonInstallerSha256 = '67B5635E80EA51072B87941312D00EC8927C4DB9BA18938F7AD2D27B328B95FB'
$python = if ($dryRun) { (Get-Command python).Source } else { Join-Path $Dir 'python\python.exe' }
Step 2 'getting Python (about 25 MB)...'
if (Test-Path $python) { Write-Host 'Python is already here.' }
if (-not (Test-Path $python)) {
    $installer = Join-Path $Dir 'python-installer.exe'
    Download 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-amd64.exe' $installer 'Python'
    $pythonHash = (Get-FileHash -Algorithm SHA256 $installer).Hash
    if ($pythonHash -ne $pythonInstallerSha256) {
        Remove-Item -Force $installer -ErrorAction SilentlyContinue
        throw 'the Python file that was downloaded is not the one Python publishes, so it was deleted and not run. Please try again; if this keeps happening, send the setup log to whoever gave you Ozen.'
    }
    Write-Host 'Installing Python...'
    $setup = Start-Process -Wait -PassThru $installer -ArgumentList '/quiet', 'InstallAllUsers=0', 'PrependPath=0', 'Include_launcher=0', 'Include_test=0', 'Include_doc=0', 'Include_tcltk=0', 'Shortcuts=0', "TargetDir=$Dir\python"
    Remove-Item $installer
    if ($setup.ExitCode -ne 0 -or -not (Test-Path $python)) { throw "installing Python failed (code $($setup.ExitCode))" }
}

$venvPython = Join-Path $Dir 'venv\Scripts\python.exe'
$ServerPort = 8765
Step 3 'downloading and installing the parts Ozen needs (size varies, 5-20 minutes)...'
Write-Host 'Each line below is one part being downloaded, with its size. It is not stuck while a line stays on screen.'
if (-not (Test-Path $venvPython)) { RunLogged { & $python -m venv (Join-Path $Dir 'venv') } }
RunLogged { & $venvPython -m pip install --quiet --upgrade pip }
$packages = if ($dryRun) { @('qrcode>=7,<9', 'cryptography>=42,<51') } else { @('-r', (Join-Path $here 'requirements.txt'), 'nvidia-cublas-cu12', 'nvidia-cudnn-cu12==9.*') }
RunLogged { & $venvPython -m pip install --progress-bar off @packages }
# A re-run after a setup closed halfway finds the venv already there and
# skips the space check above, so a full disk shows up only here.
if ($LASTEXITCODE -ne 0) {
    $freeGB = [math]::Round((Get-PSDrive -Name $Dir.Substring(0, 1)).Free / 1GB, 1)
    Tell ("Installing the parts Ozen needs didn't finish. Usually the disk is full (Ozen needs about $neededGB GB, and drive $($Dir.Substring(0, 2)) has $freeGB GB free) or the internet dropped.`n`n" +
        "Free some space or check the internet, then run this setup again. The phone keeps writing captions by itself.") 'Warning'
    exit 1
}
Write-Host 'The parts are installed.'
Step 4 "downloading the speech model$(if ($accurate) { 's' }) (about $modelDownloadGB GB, 2-15 minutes)..."
if ($dryRun) {
    Write-Host 'DRY RUN: the speech model is not downloaded'
} else {
    $env:HF_HOME = Join-Path $Dir 'hf'
    $modelArgs = if ($accurate) { @('--accurate') } else { @() }
    RunLogged { & $venvPython (Join-Path $here 'download_models.py') @modelArgs }
    if ($LASTEXITCODE -ne 0) {
        Tell ("Downloading the speech model didn't finish. Usually the disk is full or the internet dropped.`
`
" +
            "Free some space or check the internet, then run this setup again; it carries on where it stopped. The phone keeps writing captions by itself.") 'Warning'
        exit 1
    }
    Write-Host 'The speech model is downloaded.'
}
Step 5 'setting up the server to start with Windows...'
Copy-Item (Join-Path $here 'ozen_server.py'), (Join-Path $here 'enhance.py'), (Join-Path $here 'try_server.py'), (Join-Path $here 'pairing.py'), (Join-Path $here 'lan_tls.py'), (Join-Path $here 'link_status.py'), (Join-Path $here 'download_models.py'), (Join-Path $here 'wait_ready.py'), (Join-Path $here 'setup-windows.ps1') $Dir -Force
$license = Join-Path $here 'LICENSE'
$source = Split-Path -Parent $here
if (-not (Test-Path -LiteralPath $license) -and (Split-Path -Leaf $here) -eq 'server' -and
    (Test-Path -LiteralPath (Join-Path $source 'Sources\OzenKit') -PathType Container)) {
    $license = Join-Path $source 'LICENSE'
}
if (Test-Path -LiteralPath $license -PathType Leaf) { Copy-Item -LiteralPath $license -Destination $Dir -Force }
# What the server tells the phone it runs: the release zip carries it, a copy of the repository does not.
if (Test-Path -LiteralPath (Join-Path $here 'VERSION')) {
    Copy-Item (Join-Path $here 'VERSION') $Dir -Force
} else {
    Set-Content -Encoding ascii -LiteralPath (Join-Path $Dir 'VERSION') -Value 'dev'
}

$codeFile = Join-Path $Dir 'pairing-code'
if (-not (Test-Path $codeFile)) {
    $code = & $venvPython -c "import secrets; print(secrets.token_urlsafe(12), end='')"
    if ($LASTEXITCODE -ne 0 -or $code.Length -lt 16) { throw 'A new pairing code needs at least 16 characters. Run setup again.' }
    [IO.File]::WriteAllText($codeFile, $code)
}

$site = Join-Path $Dir 'venv\Lib\site-packages\nvidia'
$options = if ($accurate) { ' --final-model ivrit-ai/whisper-large-v3-ct2' } else { '' }
& $venvPython (Join-Path $here 'start_options.py') (Join-Path $Dir 'run.cmd')
if ($LASTEXITCODE -ne 0) { throw 'Could not save the server options from run.cmd.' }
$run = @(
    '@echo off'
    "cd /d `"$Dir`""
    "set PATH=$site\cublas\bin;$site\cudnn\bin;%PATH%"
    "set HF_HOME=$Dir\hf"
    "set /p OZEN_TOKEN=<`"$codeFile`""
    ':start'
    "if exist `"$Dir\server.err`" for %%F in (`"$Dir\server.err`") do if %%~zF GTR 5000000 move /y `"$Dir\server.err`" `"$Dir\server.err.1`" >nul"
    "`"$venvPython`" `"$Dir\ozen_server.py`"$options @options.txt --log-file `"$Dir\server.log`" >> `"$Dir\server.err`" 2>&1"
    'ping -n 6 127.0.0.1 >nul'
    'goto start'
) -join "`r`n"
[IO.File]::WriteAllText((Join-Path $Dir 'run.cmd'), $run + "`r`n")

# On the home Wi-Fi the phone connects straight to this computer, which
# Windows' firewall blocks unless it's let in (home networks only).
if (-not (Get-NetFirewallRule -DisplayName 'Ozen server' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName 'Ozen server' -Direction Inbound -Protocol TCP -LocalPort $ServerPort -Profile Private -Action Allow | Out-Null
}
# The encrypted home link (lan_tls.py) listens on its own port.
if (-not (Get-NetFirewallRule -DisplayName 'Ozen server (encrypted)' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName 'Ozen server (encrypted)' -Direction Inbound -Protocol TCP -LocalPort 8766 -Profile Private -Action Allow | Out-Null
}
# Windows often files a home Wi-Fi as "Public", where the rule above
# doesn't apply and the phone at home finds nothing.
$publicNets = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { $_.NetworkCategory -eq 'Public' })
if ($publicNets.Count -gt 0) {
    $names = $publicNets.Name -join "`n"
    if (Ask ("Windows marks these networks as public, so the phone may not reach this computer:`n$names`n`n" +
            "Choose Yes to mark all of them as private. Choose No if any is a cafe, office or other shared network.")) {
        $publicNets | ForEach-Object { Set-NetConnectionProfile -InterfaceIndex $_.InterfaceIndex -NetworkCategory Private -ErrorAction SilentlyContinue }
    } elseif ($Quiet) {
        # A quiet re-run asks nothing, but a network Windows re-filed as
        # public (after a new router, say) still has to be reported.
        Tell "Warning: Windows marks these networks as public:`n$names`nA phone on them may not reach this computer. Run the setup without -Quiet to fix it." 'Warning'
    }
}
# Asleep, the computer answers nothing, and nothing wakes it for the phone.
if (Ask ("Captions from this computer only work while it is awake.`n`n" +
        "Choose Yes to stop it going to sleep by itself while it is plugged in (the screen can still turn off). Choose No to keep your current sleep setting.")) {
    powercfg /change standby-timeout-ac 0 | Out-Null
    powercfg /change hibernate-timeout-ac 0 | Out-Null
}

if (-not $dryRun) {
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument "/c `"$Dir\run.cmd`""
# A computer where Windows already refused the start-before-sign-in task
# refuses it again on every re-run; it keeps its sign-in task, without
# repeating the warning it was shown the first time.
$existingTask = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
$signInOnly = $existingTask -and "$($existingTask.Principal.LogonType)" -eq 'Interactive'
$trigger = if ($signInOnly) { New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME } else { New-ScheduledTaskTrigger -AtStartup }
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType $(if ($signInOnly) { 'Interactive' } else { 'S4U' }) -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "name='python.exe'" |
    Where-Object { $_.CommandLine -like "*$Dir\ozen_server.py*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep 3
for ($i = 0; $i -lt 5 -and (Get-ScheduledTask -TaskName $TaskName).State -ne 'Running'; $i++) {
    Start-ScheduledTask -TaskName $TaskName
    Start-Sleep 2
}
# Running before anyone signs in (S4U) can be refused for a Microsoft
# account, the usual sign-in on a home PC. Then it starts at sign-in
# instead, which works for every account: the computer only has to be
# signed in, as it is after a normal start-up with auto sign-in.
if ((Get-ScheduledTask -TaskName $TaskName).State -ne 'Running' -and $signInOnly) {
    throw 'the Ozen server could not be started by Windows (Task Scheduler refused it)'
}
if ((Get-ScheduledTask -TaskName $TaskName).State -ne 'Running') {
    $atLogon = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $interactive = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $atLogon -Principal $interactive -Settings $settings -Force | Out-Null
    for ($i = 0; $i -lt 5 -and (Get-ScheduledTask -TaskName $TaskName).State -ne 'Running'; $i++) {
        Start-ScheduledTask -TaskName $TaskName
        Start-Sleep 2
    }
    if ((Get-ScheduledTask -TaskName $TaskName).State -ne 'Running') {
        throw 'the Ozen server could not be started by Windows (Task Scheduler refused it)'
    }
    Tell ("The Ozen server runs whenever $env:USERNAME is signed in to this computer.`n`n" +
        "Windows wouldn't let it start before anyone signs in, so after a restart someone has to sign in (or turn on automatic sign-in) for the phone to get captions from it.") 'Warning'
}
}

Step 6 'away-from-home address (optional)...'
# Away from home the phone needs an address it can reach from anywhere.
# Tailscale Funnel gives the computer one with a real certificate; only
# the pairing code lets anyone use it. It needs a free Tailscale account,
# signed in once in the browser, so it's offered, not assumed.
$tailscale = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
$pairArgs = @('--lan')
$awayReady = $false
# Signing in and turning Funnel on each wait on a page in the browser,
# and Tailscale may only print that page's address: it is opened here.
# Neither waits for ever, so a closed browser tab can't hang the setup.
function RunTailscale([string[]]$arguments) {
    $out = Join-Path $env:TEMP "ozen-tailscale-$($arguments[0]).txt"
    $proc = Start-Process $tailscale -ArgumentList $arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError "$out.err"
    $opened = $false
    for ($i = 0; $i -lt 300 -and -not $proc.HasExited; $i++) {
        Start-Sleep 1
        if (-not $opened) {
            $text = (Get-Content $out, "$out.err" -Raw -ErrorAction SilentlyContinue) -join ' '
            if ($text -match 'https://login\.tailscale\.com/\S+') {
                Start-Process $Matches[0]
                $opened = $true
            }
        }
    }
    if (-not $proc.HasExited) { $proc.Kill() }
}

# Only a Funnel the pairing page would put in the QR code counts: one
# with Ozen at the root of its public address, not another program's
# public port or a tailnet-only one that happens to reach Ozen.
function FunnelIsOn {
    & $venvPython (Join-Path $Dir 'pairing.py') --funnel-check --port $ServerPort | Out-Null
    $LASTEXITCODE -eq 0
}
if (Test-Path $tailscale) { $awayReady = FunnelIsOn }
if (-not $awayReady -and (Ask ("Should the phone also get captions from this computer away from home (at the doctor, on a visit)?`n`n" +
        "This installs Tailscale, a free service that gives the computer a safe address on the internet. " +
        "A browser window will open once to sign in or make a free account (Google, Microsoft or Apple sign-in works).`n`n" +
        "If you pair with that internet address, both devices need internet access for captions from this computer, even on your home Wi-Fi.`n`n" +
        "Choose No to use it only on this home's Wi-Fi. You can run this setup again later to add it."))) {
    # Captions at home already work by now: nothing here may stop the
    # setup before the pairing code is shown.
    try {
        if (-not (Test-Path $tailscale) -and (Get-Command winget -ErrorAction SilentlyContinue)) {
            winget install --id Tailscale.Tailscale -e --silent --accept-package-agreements --accept-source-agreements | Out-Null
        }
        if (Test-Path $tailscale) {
            Tell "Next, a browser window opens to sign in to Tailscale. Come back here when it says you are connected."
            RunTailscale @('up')
            Tell ("If the browser now asks to turn on 'Funnel' for this computer, allow it: that is what lets the phone reach it from outside.")
            RunTailscale @('funnel', '--bg', "$ServerPort")
            $awayReady = FunnelIsOn
        }
    } catch {
        $awayReady = $false
    }
    if (-not $awayReady) {
        Tell "Setting up the away-from-home address didn't finish. Captions work on this home's Wi-Fi; run this setup again to try once more." 'Warning'
    }
}
if ($awayReady) { $pairArgs = @() }

Step 7 'making the page that pairs the phone...'
$pairingPage = Join-Path $Dir 'pairing.html'
& $venvPython (Join-Path $Dir 'pairing.py') --code-file $codeFile --out $pairingPage --no-open @pairArgs | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'could not make the pairing page' }

$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Ozen - pair a phone.lnk'
$link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
# The shortcut makes the page again each time rather than opening the one
# saved now: after a new router the computer's home address changes, and
# a saved page would send a new phone to the old one.
$link.TargetPath = Join-Path $Dir 'venv\Scripts\pythonw.exe'
$link.Arguments = (@("`"$(Join-Path $Dir 'pairing.py')`"", '--code-file', "`"$codeFile`"", '--out', "`"$pairingPage`"") + $pairArgs) -join ' '
$link.WorkingDirectory = $Dir
$link.Save()

Step 8 'starting the server and waiting until it answers (the first start loads the speech model, up to 5 minutes)...'
if ($dryRun) {
    Write-Host 'DRY RUN: the server is not started and not waited for'
} else {
    RunLogged { & $venvPython (Join-Path $Dir 'wait_ready.py') $codeFile $ServerPort 300 }
    if ($LASTEXITCODE -ne 0) {
        Write-Host ''
        Write-Host 'The server did not answer within 5 minutes, so captions from this computer are not working yet.'
        Write-Host 'The last lines of its log:'
        $serverLog = Join-Path $Dir 'server.log'
        if (Test-Path $serverLog) { Get-Content $serverLog -Tail 15 | ForEach-Object { Write-Host "$_" } } else { Write-Host '(there is no server log yet)' }
        $serverErr = Join-Path $Dir 'server.err'
        if ((Test-Path $serverErr) -and (Get-Item $serverErr).Length -gt 0) {
            Write-Host 'The last lines of server.err:'
            Get-Content $serverErr -Tail 15 | ForEach-Object { Write-Host "$_" }
        }
        Write-Host ''
        Write-Host "Run this setup again, or send these lines and the setup log to whoever gave you Ozen. Setup log: $setupLog"
        Write-Host "Server log: $serverLog"
        try { Stop-Transcript | Out-Null } catch { }
        exit 1
    }
    Write-Host 'The server answers: captions from this computer work.'
}

Write-Host ''
Write-Host "Done. Set up in $Dir. The server starts with Windows and restarts itself if it stops."
Write-Host "Setup log (send this file if anything went wrong): $setupLog"
# The log is closed before the pairing code is shown, so a log that is sent
# to someone never contains it.
try { Stop-Transcript | Out-Null } catch { }
Write-Output "Pairing code: $(Get-Content $codeFile)"
Write-Output ('Server log: ' + (Join-Path $Dir 'server.log'))
if (-not $Quiet) {
    Tell ("Done. The server is running and answering, so captions from this computer work.`n`n" +
        "On the page that opens, scan the QR code with the camera or QR scanner on Android, or with Camera on iPhone or iPad. Tap the Ozen link and check the computer name or address before connecting.`n`n" +
        "To show the code again later: Start menu, 'Ozen - pair a phone'.")
    Start-Process $pairingPage
}
