param(
    [Parameter(Mandatory)] [string] $Build,
    [Parameter(Mandatory)] [ValidateSet('logon', 'direct')] [string] $Case,
    [Parameter(Mandatory)] [ValidateSet('appdata', 'short', 'case')] [string] $Layout
)
$ErrorActionPreference = 'Stop'
function Step($n) { Write-Output "`n===== $n  $(Get-Date -Format o)" }

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
public static class Lw {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct STARTUPINFO {
        public int cb; public string lpReserved; public string lpDesktop; public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcessWithLogonW(string user, string domain, string pw, int logonFlags,
        string app, StringBuilder cmd, int flags, IntPtr env, string cwd, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    // Same flags as RustDesk's create_process_with_logon: LOGON_WITH_PROFILE, CREATE_UNICODE_ENVIRONMENT.
    public static int Start(string user, string pw, string cmd, string cwd, bool wait) {
        var si = new STARTUPINFO(); si.cb = Marshal.SizeOf(si);
        PROCESS_INFORMATION pi;
        if (!CreateProcessWithLogonW(user, ".", pw, 1, null, new StringBuilder(cmd), 0x400, IntPtr.Zero, cwd, ref si, out pi))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        if (wait) WaitForSingleObject(pi.hProcess, 60000);
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
        return pi.dwProcessId;
    }
}
'@

Step "setup: build=$Build case=$Case layout=$Layout"
Set-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System PromptOnSecureDesktop 0
Get-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System |
    Select-Object EnableLUA, ConsentPromptBehaviorAdmin, PromptOnSecureDesktop | Format-List

function New-TestUser($name, [bool]$admin) {
    $pw = 'Aa1!' + [guid]::NewGuid().ToString('N')
    Write-Output "::add-mask::$pw" | Out-Host
    New-LocalUser -Name $name -Password (ConvertTo-SecureString $pw -AsPlainText -Force) -PasswordNeverExpires | Out-Null
    if ($admin) { Add-LocalGroupMember -Group Administrators -Member $name }
    # Load the profile once so C:\Users\<name> exists before RustDesk is placed in it.
    [Lw]::Start($name, $pw, 'cmd.exe /c exit', 'C:\Windows', $true) | Out-Null
    return $pw
}
New-Item -ItemType Directory -Force C:\Users\Public\e2e, C:\e2e-logs | Out-Null
# logon: a standard user runs RustDesk and asks a separate admin to elevate.
# direct: an admin with a split UAC token runs RustDesk and approves its own elevation.
$mainUser = if ($Case -eq 'logon') { 'e2ealice' } else { 'e2ecarol' }
$mainPw = New-TestUser $mainUser ($Case -eq 'direct')
$env:BOB_USER = 'e2ebob'
$env:BOB_PW = New-TestUser 'e2ebob' $true
$env:RD_PW = 'Rd' + [guid]::NewGuid().ToString('N').Substring(0, 12)
Write-Output "::add-mask::$env:RD_PW"

$home_ = "C:\Users\$mainUser"
[Lw]::Start($mainUser, $mainPw, "cmd.exe /c whoami /groups > C:\Users\Public\e2e\il-$mainUser.txt", 'C:\Windows', $true) | Out-Null
[Lw]::Start('e2ebob', $env:BOB_PW, 'cmd.exe /c whoami /groups > C:\Users\Public\e2e\il-e2ebob.txt', 'C:\Windows', $true) | Out-Null
foreach ($u in $mainUser, 'e2ebob') {
    Write-Output "-- token of $u"
    Get-Content "C:\Users\Public\e2e\il-$u.txt" | Select-String 'Mandatory Label|S-1-5-32-544'
}

$cfg = "$home_\AppData\Roaming\RustDesk\config"
New-Item -ItemType Directory -Force $cfg, "$home_\Downloads" | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText("$cfg\RustDesk.toml", "password = '$env:RD_PW'`n", $utf8)
[IO.File]::WriteAllText("$cfg\RustDesk2.toml", @"
[options]
direct-server = 'Y'
custom-rendezvous-server = '127.0.0.1'
verification-method = 'use-permanent-password'
approve-mode = 'password'
"@, $utf8)

if ($Layout -eq 'appdata') {
    # Where the packed release extracts itself: the user's LocalAppData, readable by that user only.
    $dir = "$home_\AppData\Local\rustdesk"
    New-Item -ItemType Directory -Force $dir | Out-Null
    Copy-Item build\* $dir -Recurse
    $exe = "$dir\rustdesk.exe"
} else {
    $dir = 'C:\RustDesk Portable Test'
    New-Item -ItemType Directory -Force $dir | Out-Null
    Copy-Item build\* $dir -Recurse
    if ($Layout -eq 'short') {
        $short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($dir).ShortPath
        Write-Output "short name of '$dir': $short"
        if ($short -eq $dir) { Write-Output 'RESULT skipped: 8.3 names are off on C:'; exit 0 }
        $exe = "$short\rustdesk.exe"
    } else {
        $exe = 'c:\rustdesk portable test\RUSTDESK.EXE'
    }
}
Write-Output "-- ACL of $dir before"
icacls $dir

Step "start RustDesk as $mainUser from '$exe', cwd $home_\Downloads"
$pid_ = [Lw]::Start($mainUser, $mainPw, "`"$exe`"", "$home_\Downloads", $false)
$deadline = (Get-Date).AddSeconds(120)
while (-not (Get-NetTCPConnection -LocalPort 21118 -State Listen -ErrorAction SilentlyContinue)) {
    if ((Get-Date) -gt $deadline) { Write-Output 'RustDesk did not open the direct access port'; break }
    Start-Sleep 2
}
Start-Sleep 5
function Show-Procs {
    Get-CimInstance Win32_Process -Filter "Name='rustdesk.exe'" | ForEach-Object {
        $o = Invoke-CimMethod -InputObject $_ -MethodName GetOwner
        "pid=$($_.ProcessId) ppid=$($_.ParentProcessId) s=$($_.SessionId) $($o.Domain)\$($o.User) exe=$($_.ExecutablePath) cmd=$($_.CommandLine)"
    }
}
Write-Output "main pid=$pid_"
Show-Procs

Step "probe: elevation request ($Case)"
$ErrorActionPreference = 'Continue'
$probe = python e2e\probe.py --mode $Case --wait 90 2>&1
$probe
Start-Sleep 5

Step "processes after"
Show-Procs
Write-Output "-- ACL of $dir after"
icacls $dir
Write-Output "-- helper copy dir (master Sciter Logon)"
Get-ChildItem "$home_\AppData\Local\rustdesk-sciter" -ErrorAction SilentlyContinue | Select-Object FullName, Length

Step "logs"
$roots = @('C:\Users\*\AppData\Roaming\RustDesk\log',
    'C:\Windows\System32\config\systemprofile\AppData\Roaming\RustDesk\log',
    'C:\Windows\SysWOW64\config\systemprofile\AppData\Roaming\RustDesk\log')
$files = Get-ChildItem $roots -Recurse -File -Force -ErrorAction SilentlyContinue
$pattern = 'portable|elevat|launcher|Logon|denied|does not match|handshake|ipc connection|CreateProcessWithLogonW|run as system|run_as_system'
foreach ($f in $files) {
    Write-Output "---- $($f.FullName)"
    Get-Content $f.FullName | Select-String -Pattern $pattern | Select-Object -First 60 | ForEach-Object { $_.Line }
    Copy-Item $f.FullName ("C:\e2e-logs\" + ($f.FullName -replace '[:\\]', '_'))
}

$json = $probe | Where-Object { $_ -like '{*' } | Select-Object -Last 1 | ConvertFrom-Json
$all = ($files | ForEach-Object { Get-Content $_.FullName }) -join "`n"
$ipc = ([regex]::Matches($all, 'Got portable service ipc connection')).Count
$mismatch = ([regex]::Matches($all, 'executable does not match|is not the launching process|creation time does not match|different session|token handshake failure')).Count
Write-Output ""
Write-Output ("RESULT build={0} case={1} layout={2} login={3} elevation_response='{4}' portable_running={5} ipc_connections={6} launcher_rejections={7}" -f `
    $Build, $Case, $Layout, $json.login, $json.elevation_response, $json.portable_service_running, $ipc, $mismatch)
