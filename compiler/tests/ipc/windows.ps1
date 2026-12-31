# windows.ps1 — tests/ipc/windows.sh's cases, run on a Windows host in one
# session (a worker started from one ssh command would end with it). Each
# case prints "=== <case>" and then what the client printed; windows.sh
# checks it. Run in the folder holding worker.exe and client.exe:
#
#   powershell -File windows.ps1 <name>
param([string]$name)
$ErrorActionPreference = "Continue"
function Start-Worker([string[]]$wargs) {
    $env:XC_IPC_SERVE = $name
    $p = Start-Process -FilePath .\worker.exe -ArgumentList (@($name) + $wargs) -PassThru -WindowStyle Hidden -RedirectStandardError w.log -RedirectStandardOutput w.out
    Remove-Item Env:XC_IPC_SERVE
    # The pipe answers once the worker serves.
    for ($i = 0; $i -lt 100; $i++) {
        if ((.\client.exe status $name) -eq "status running") { break }
        Start-Sleep -Milliseconds 50
    }
    return $p
}
function Stop-Worker($p) { if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force; $p.WaitForExit() } }
function Case([string]$c, [string[]]$cargs) { Write-Output "=== $c"; & .\client.exe @cargs 2>&1 }

$w = Start-Worker @()
Case W1 @("calls", $name)
Case W2 @("caller", $name)
$h = (Get-FileHash -Algorithm SHA256 .\worker.exe).Hash.ToLower()
Write-Output "=== HASH"; Write-Output $h
Case W3 @("hash", $name, $h)
Case W3b @("hash", $name, "1111111111111111111111111111111111111111111111111111111111111111")
Write-Output "=== IMAGE"; Write-Output (Get-Item .\worker.exe).FullName
Case W4 @("at", $name, "C:\Windows\System32\cmd.exe")
Case W4b @("at", $name, (Get-Item .\worker.exe).FullName)
Case W5 @("none", $name)
Case W6 @("gonecount", $name)
Case W7 @("limits", $name)
Case W13 @("shm", $name)
Case W18 @("seal", $name)
Case W14 @("signed", $name, "Microsoft Windows")
# A file with an embedded Authenticode signature (the Python launcher): its
# signer and certificate as Windows reports them, accepted.
$py = (Get-Command py -ErrorAction SilentlyContinue).Source
if ($py) {
    $sig = Get-AuthenticodeSignature $py
    Case W14b @("signerof", $py, $sig.SignerCertificate.GetNameInfo("SimpleName", $false), $sig.SignerCertificate.GetCertHashString("SHA256").ToLower())
}
Case W15 @("status", $name)
# A second worker for the same name: the pipe is another process's.
$env:XC_IPC_SERVE = $name
$w2 = Start-Process -FilePath .\worker.exe -ArgumentList $name -PassThru -WindowStyle Hidden -RedirectStandardError w2.log -RedirectStandardOutput w2.out
Remove-Item Env:XC_IPC_SERVE
Start-Sleep -Milliseconds 1500
Stop-Worker $w2
Write-Output "=== W12"; Get-Content w2.log
Case W8 @("events", $name)
$w.WaitForExit(5000) | Out-Null
Case W15b @("status", $name)

$w = Start-Worker @("old")
Case W9 @("older", $name)
Stop-Worker $w

$w = Start-Worker @("deny")
Case W10 @("refused", $name)
Start-Sleep -Milliseconds 300
Stop-Worker $w
Write-Output "=== W10log"; Get-Content w.log

$w = Start-Worker @("idle")
Case W11 @("caller", $name)
$gone = $w.WaitForExit(30000)
Write-Output "=== W11idle"; Write-Output ("exited " + $gone)
Stop-Worker $w
# IPC.install: recorded, started by the first call, again after a crash
# and after an idle exit; a changed executable is reported and not started;
# uninstall removes the record.
$img = (Get-Item .\worker.exe).FullName
Case W16 @("install", $name, $img, $name)
Case W16s @("status", $name)
Case W16c @("calls", $name)
Case W16r @("status", $name)
Case W16x @("restarted", $name)
Case W16i @("install", $name, $img, $name, "idle")
$p1 = ((.\client.exe pid $name) -split " ")[0]
$st = ""
for ($i = 0; $i -lt 120; $i++) { $st = .\client.exe status $name; if ($st -eq "status installed") { break }; Start-Sleep -Milliseconds 250 }
Write-Output "=== W16idle"; Write-Output $st
$p2 = ((.\client.exe pid $name) -split " ")[0]
Write-Output "=== W16again"; Write-Output ("started again " + ($p1 -ne $p2 -and [int]$p2 -gt 0))
Copy-Item .\worker.exe .\worker2.exe
Case W16y @("install", $name, (Get-Item .\worker2.exe).FullName, $name, "idle")
for ($i = 0; $i -lt 120; $i++) { if ((.\client.exe status $name) -ne "status running") { break }; Start-Sleep -Milliseconds 250 }
Copy-Item .\client.exe .\worker2.exe -Force
Case W16w @("status", $name)
Case W16z @("calls", $name)
Case W16u @("uninstall", $name)
Case W16n @("status", $name)
$rec = Join-Path $env:LOCALAPPDATA "xc-ipc"
Write-Output "=== W16rec"; Write-Output ("left " + (Test-Path (Join-Path $rec "$name.path")))

# W17: a system worker, a service under the Service Control Manager: only
# from an administrator's (elevated) session, and its executable in a folder
# only administrators may change.
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Write-Output "=== W17admin"; Write-Output ("admin " + $admin)
if ($admin) {
    $sn = "$name.sys"
    $sdir = Join-Path $env:ProgramFiles "xc-ipc-test-$PID"
    New-Item -ItemType Directory -Force $sdir | Out-Null
    Copy-Item .\worker.exe $sdir
    $simg = Join-Path $sdir "worker.exe"
    Case W17unsaid @("sysinstall", $sn, $simg, "unsaid", "own", $sn, "admins")
    Case W17open @("sysinstall", $sn, $img, "admins", "own", $sn, "admins")
    Case W17 @("sysinstall", $sn, $simg, "admins", "own", $sn, "admins", "idle")
    Write-Output "=== W17acct"; (sc.exe qc "xc-ipc.$sn" | Select-String "SERVICE_START_NAME").ToString().Trim()
    Case W17s @("status", $sn)
    Case W17c @("calls", $sn)
    Case W17shm @("shm", $sn)
    Case W17seal @("seal", $sn)
    Case W17x @("restarted", $sn)
    for ($i = 0; $i -lt 120; $i++) { $st = .\client.exe status $sn; if ($st -ne "status running") { break }; Start-Sleep -Milliseconds 250 }
    Write-Output "=== W17idle"; Write-Output $st
    Write-Output "=== W17stop"; (sc.exe query "xc-ipc.$sn" | Select-String "WIN32_EXIT_CODE").ToString().Trim()
    Case W17again @("pid", $sn)
    # Another user's process holding the system pipe while the service is
    # stopped (here the administrator's own): the client's default
    # requirement, the service's account, refuses it.
    Stop-Service "xc-ipc.$sn" -Force
    $env:XC_IPC_SERVE = $sn; $env:XC_IPC_SERVICE = "1"
    $sq = Start-Process -PassThru -WindowStyle Hidden $simg -ArgumentList $sn, "admins"
    Remove-Item Env:XC_IPC_SERVE, Env:XC_IPC_SERVICE
    for ($i = 0; $i -lt 40; $i++) { if ((.\client.exe status $sn) -eq "status running") { break }; Start-Sleep -Milliseconds 250 }
    Case W17sq @("calls", $sn)
    Stop-Process -Id $sq.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    # A worker for the users logged on here refuses this session (ssh's is
    # a network logon); as LocalSystem.
    Case W17u @("sysinstall", $sn, $simg, "users", "system", $sn, "users")
    Write-Output "=== W17uacct"; (sc.exe qc "xc-ipc.$sn" | Select-String "SERVICE_START_NAME").ToString().Trim()
    Case W17uc @("calls", $sn)
    Stop-Service "xc-ipc.$sn" -Force
    Copy-Item .\client.exe $simg -Force
    Case W17w @("status", $sn)
    Case W17z @("calls", $sn)
    Case W17d @("uninstall", $sn)
    Case W17n @("status", $sn)
    Write-Output "=== W17svc"; Write-Output ("left " + [bool](Get-Service "xc-ipc.$sn" -ErrorAction SilentlyContinue))
    Write-Output "=== W17rec"; Write-Output ("left " + (Test-Path (Join-Path $env:ProgramData "xc-ipc\$sn.path")))
    Remove-Item -Recurse -Force $sdir -ErrorAction SilentlyContinue
}
Write-Output "=== END"
