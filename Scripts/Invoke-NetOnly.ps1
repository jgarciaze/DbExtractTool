<#
.SYNOPSIS
    Runs a command with network-only credentials (equivalent to runas /netonly).
    Uses CreateProcessWithLogonW with LOGON_NETCREDENTIALS_ONLY (dwLogonFlags=2).
.PARAMETER Credential
    PSCredential with DOMAIN\user and password.
.PARAMETER CommandLine
    Full command line to execute (e.g. "sqlcmd -S server -E -Q ...").
.PARAMETER OutFile
    Path to capture stdout+stderr (cmd.exe redirect).
.PARAMETER WorkDir
    Working directory for the child process.
#>
param(
    [Parameter(Mandatory)][System.Management.Automation.PSCredential]$Credential,
    [Parameter(Mandatory)][string]$CommandLine,
    [string]$OutFile   = '',
    [string]$WorkDir   = 'C:\Windows\System32'
)

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class WinNetOnly {
    const int LOGON_NETCREDENTIALS_ONLY = 2;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct STARTUPINFO {
        public int    cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int    dwX, dwY, dwXSize, dwYSize;
        public int    dwXCountChars, dwYCountChars;
        public int    dwFillAttribute;
        public int    dwFlags;
        public short  wShowWindow;
        public short  cbReserved2;
        public IntPtr lpReserved2;
        public IntPtr hStdInput;
        public IntPtr hStdOutput;
        public IntPtr hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct PROCESS_INFORMATION {
        public IntPtr hProcess;
        public IntPtr hThread;
        public int    dwProcessId;
        public int    dwThreadId;
    }

    [DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    static extern bool CreateProcessWithLogonW(
        string lpUsername, string lpDomain, string lpPassword,
        int dwLogonFlags,
        string lpApplicationName, string lpCommandLine,
        int dwCreationFlags,
        IntPtr lpEnvironment, string lpCurrentDirectory,
        ref STARTUPINFO lpStartupInfo,
        out PROCESS_INFORMATION lpProcessInformation);

    [DllImport("kernel32.dll", SetLastError=true)]
    static extern int WaitForSingleObject(IntPtr hHandle, int dwMilliseconds);

    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetExitCodeProcess(IntPtr hProcess, out int lpExitCode);

    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool CloseHandle(IntPtr hObject);

    public static int Run(string username, string domain, string password,
                          string commandLine, string workDir) {
        var si = new STARTUPINFO();
        si.cb  = Marshal.SizeOf(typeof(STARTUPINFO));
        PROCESS_INFORMATION pi;

        bool ok = CreateProcessWithLogonW(
            username, domain, password,
            LOGON_NETCREDENTIALS_ONLY,
            null, commandLine,
            0,             // inherit parent console
            IntPtr.Zero,   // inherit environment
            workDir,
            ref si, out pi);

        if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error());

        WaitForSingleObject(pi.hProcess, -1);  // wait forever

        int exitCode = 0;
        GetExitCodeProcess(pi.hProcess, out exitCode);
        CloseHandle(pi.hProcess);
        CloseHandle(pi.hThread);
        return exitCode;
    }
}
'@ -Language CSharp

$nc     = $Credential.GetNetworkCredential()
$domain = if ($nc.Domain) { $nc.Domain } else { 'INTERMEXWIRE' }
$user   = $nc.UserName
$pass   = $nc.Password

# Wrap in cmd.exe so redirection works
$cmd = if ($OutFile) {
    "cmd.exe /c `"$CommandLine > `"$OutFile`" 2>&1`""
} else {
    "cmd.exe /c `"$CommandLine`""
}

Write-Host "Running as [$domain\$user] (netonly): $CommandLine"
$exit = [WinNetOnly]::Run($user, $domain, $pass, $cmd, $WorkDir)
Write-Host "Exit code: $exit"
return $exit
