<#
.SYNOPSIS
    Pokazuje zalogowanemu użytkownikowi okno z przypomnieniem o ponownym uruchomieniu komputera.

.NOTES
    Windows PowerShell 5.1, Windows 11, program SCCM uruchamiany jako SYSTEM.

    %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Show-RestartReminder.ps1

    Paczka: ten skrypt i opcjonalnie logo.png albo logo.ico.
    Kodów 1, 1001 i 1004 nie dodawaj jako sukces programu SCCM.
    Sukces to 0.
#>

#Requires -Version 5.1

[CmdletBinding()]
param(
    [ValidateSet('Glowny', 'Okno')]
    [string]$Tryb = 'Glowny',

    [string]$PlikZlecenia = ''
)


$Tytul = 'Dział IT - Duża firma informatyczna S.A.'
$Komunikat = @'
Może być wymagane ponowne uruchomienie komputera w związku z koniecznością instalacji aktualizacji obrazu Windows 11 25H2. 
Proszę o wykonanie ponownego uruchomienia komputera po zakończeniu pracy. 
Proszę nie pozostawiać komputera uśpionego przez kolejne kilka dni aby instalacja aktualizacji mogła zakończyć się poprawnie.
'@
$KolorTlaTytulu = '#2271EE'
$NazwaPlikuLogo = 'logo.png'

$script:KodWyjsciaOkna = 1
$script:SciezkaLogu = $null
$script:Utf8BezBom = New-Object System.Text.UTF8Encoding $false


function Write-Wpis {
    param(
        [string]$Nazwa,
        [string]$Wynik,
        [string]$Szczegoly
    )

    $wiersze = @(
        ('{0:yyyy-MM-dd HH:mm:ss} | {1} | {2}' -f (Get-Date), $Nazwa, $Wynik)
    )
    if ($Szczegoly) {
        $wiersze += $Szczegoly.TrimEnd()
    }

    $tekstHost = $wiersze -join [Environment]::NewLine
    Write-Host $tekstHost
    if (-not [string]::IsNullOrWhiteSpace($script:SciezkaLogu)) {
        $tekst = $tekstHost + [Environment]::NewLine + ('-' * 40) + [Environment]::NewLine
        [System.IO.File]::AppendAllText($script:SciezkaLogu, $tekst, $script:Utf8BezBom)
    }
}


function Stop-ZKodem {
    param(
        [int]$Kod,
        [string]$Szczegoly
    )

    $opis = "Kod wyjścia: {0}" -f $Kod
    if (-not [string]::IsNullOrWhiteSpace($script:SciezkaLogu)) {
        $opis = $opis + "`r`nLog: " + $script:SciezkaLogu
    }
    if (-not [string]::IsNullOrWhiteSpace($Szczegoly)) {
        $opis = $opis + "`r`n" + $Szczegoly.TrimEnd()
    }

    Write-Wpis -Nazwa '-' -Wynik 'Koniec' -Szczegoly $opis
    return $Kod
}


function Format-ArgumentPowloki {
    param([string]$Wartosc)

    if ($null -eq $Wartosc) {
        $Wartosc = ''
    }

    $bezpieczna = $Wartosc.Replace('`', '``').Replace('"', '`"')
    return '"' + $bezpieczna + '"'
}


function Get-KatalogStanu {
    return (Join-Path $env:ProgramData 'SccmRestartReminder')
}


function Get-SciezkaPidOkna {
    return (Join-Path (Get-KatalogStanu) 'okno.pid')
}


function Test-KontoSystem {
    $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    if ($null -eq $sid) {
        return $false
    }

    return $sid.Value -eq 'S-1-5-18'
}


function Test-SesjaZerowa {
    return ([System.Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0)
}


function Test-Konfiguracja {
    if ([string]::IsNullOrWhiteSpace($Tytul) -or [string]::IsNullOrWhiteSpace($Komunikat)) {
        return 'Pusty tytuł albo pusty komunikat.'
    }

    if ($KolorTlaTytulu -notmatch '^#[0-9A-Fa-f]{6}$') {
        return 'Kolor tła tytułu musi mieć postać #RRGGBB.'
    }

    return $null
}


function Get-SciezkaLogo {
    if ([string]::IsNullOrWhiteSpace($NazwaPlikuLogo)) {
        return ''
    }

    if ([System.IO.Path]::IsPathRooted($NazwaPlikuLogo)) {
        return $NazwaPlikuLogo
    }

    return (Join-Path $PSScriptRoot $NazwaPlikuLogo)
}


function Set-UprawnieniaTylkoAdministratorzy {
    param([string]$Sciezka)

    $katalog = Test-Path -LiteralPath $Sciezka -PathType Container
    if ($katalog) {
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
    }
    else {
        $acl = New-Object System.Security.AccessControl.FileSecurity
    }

    $acl.SetAccessRuleProtection($true, $false)
    foreach ($sidTekst in @('S-1-5-18', 'S-1-5-32-544')) {
        $sid = New-Object System.Security.Principal.SecurityIdentifier $sidTekst
        if ($katalog) {
            $regula = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'
            )
        }
        else {
            $regula = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $sid, 'FullControl', 'Allow'
            )
        }
        $acl.AddAccessRule($regula)
    }

    Set-Acl -LiteralPath $Sciezka -AclObject $acl
}


function Set-UprawnieniaKataloguBiezacego {
    param(
        [string]$Sciezka,
        [string]$SidUzytkownika
    )

    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)

    foreach ($sidTekst in @('S-1-5-18', 'S-1-5-32-544')) {
        $sid = New-Object System.Security.Principal.SecurityIdentifier $sidTekst
        $regula = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $sid,
            'FullControl',
            'ContainerInherit,ObjectInherit',
            'None',
            'Allow'
        )
        $acl.AddAccessRule($regula)
    }

    $sidUzytkownikaObiekt = New-Object System.Security.Principal.SecurityIdentifier $SidUzytkownika
    $regulaUzytkownika = New-Object System.Security.AccessControl.FileSystemAccessRule(
        $sidUzytkownikaObiekt,
        'Modify',
        'ContainerInherit,ObjectInherit',
        'None',
        'Allow'
    )
    $acl.AddAccessRule($regulaUzytkownika)
    Set-Acl -LiteralPath $Sciezka -AclObject $acl
}


function Test-ProcesOknaZyje {
    param([int]$IdProcesu)

    if ($IdProcesu -lt 1) {
        return $false
    }

    $proces = Get-Process -Id $IdProcesu -ErrorAction SilentlyContinue
    if ($null -eq $proces) {
        return $false
    }

    return $proces.ProcessName -eq 'powershell'
}


function Read-PidOkna {
    $sciezka = Get-SciezkaPidOkna
    if (-not (Test-Path -LiteralPath $sciezka -PathType Leaf)) {
        return 0
    }

    $tekst = [System.IO.File]::ReadAllText($sciezka, $script:Utf8BezBom).Trim()
    $pidOkna = 0
    if (-not [int]::TryParse($tekst, [ref]$pidOkna)) {
        return 0
    }

    return $pidOkna
}


function Save-PidOkna {
    param([int]$IdProcesu)

    $katalog = Get-KatalogStanu
    if (-not (Test-Path -LiteralPath $katalog -PathType Container)) {
        New-Item -ItemType Directory -Path $katalog -Force | Out-Null
    }
    Set-UprawnieniaTylkoAdministratorzy -Sciezka $katalog

    $sciezka = Get-SciezkaPidOkna
    [System.IO.File]::WriteAllText($sciezka, [string]$IdProcesu, $script:Utf8BezBom)
    Set-UprawnieniaTylkoAdministratorzy -Sciezka $sciezka
}


function Remove-PidOkna {
    $sciezka = Get-SciezkaPidOkna
    if (Test-Path -LiteralPath $sciezka -PathType Leaf) {
        Remove-Item -LiteralPath $sciezka -Force
    }
}


function Wait-ProcesOkna {
    param([int]$IdProcesu)

    while (Test-ProcesOknaZyje -IdProcesu $IdProcesu) {
        Start-Sleep -Milliseconds 200
    }
}


function Get-KodPonowienia64 {
    if (-not [Environment]::Is64BitOperatingSystem -or [Environment]::Is64BitProcess) {
        return $null
    }

    $powershell = Join-Path $env:WinDir 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $powershell -PathType Leaf)) {
        return 1
    }

    $argument = @(
        '-NoLogo',
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', (Format-ArgumentPowloki -Wartosc $PSCommandPath),
        '-Tryb', (Format-ArgumentPowloki -Wartosc $Tryb),
        '-PlikZlecenia', (Format-ArgumentPowloki -Wartosc $PlikZlecenia)
    ) -join ' '

    $proces = Start-Process -FilePath $powershell -ArgumentList $argument -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
    if ($null -eq $proces -or $null -eq $proces.ExitCode) {
        return 1
    }

    return [int]$proces.ExitCode
}


function Get-KodPonowieniaSta {
    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA') {
        return $null
    }

    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argument = @(
        '-NoLogo',
        '-NoProfile',
        '-STA',
        '-WindowStyle', 'Hidden',
        '-ExecutionPolicy', 'Bypass',
        '-File', (Format-ArgumentPowloki -Wartosc $PSCommandPath),
        '-Tryb', (Format-ArgumentPowloki -Wartosc $Tryb),
        '-PlikZlecenia', (Format-ArgumentPowloki -Wartosc $PlikZlecenia)
    ) -join ' '

    $proces = Start-Process -FilePath $powershell -ArgumentList $argument -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
    if ($null -eq $proces -or $null -eq $proces.ExitCode) {
        return 1
    }

    return [int]$proces.ExitCode
}


function Get-PolecenieOkna {
    param(
        [string]$Aplikacja,
        [string]$Skrypt,
        [string]$PlikZleceniaOkna
    )

    $czesci = @(
        (Format-ArgumentPowloki -Wartosc $Aplikacja),
        '-NoLogo',
        '-NoProfile',
        '-STA',
        '-WindowStyle',
        'Hidden',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        (Format-ArgumentPowloki -Wartosc $Skrypt),
        '-Tryb',
        'Okno',
        '-PlikZlecenia',
        (Format-ArgumentPowloki -Wartosc $PlikZleceniaOkna)
    )
    return ($czesci -join ' ')
}


function Initialize-TypSesji {
    if ('SccmSesjaPrzypomnienia' -as [type]) {
        return
    }

    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;

public class BrakSesjiUzytkownika : Exception {
    public BrakSesjiUzytkownika(string komunikat) : base(komunikat) {
    }
}

public class BladProcesuUzytkownika : Exception {
    public BladProcesuUzytkownika(string komunikat) : base(komunikat) {
    }
}

public sealed class WynikProcesuUzytkownika {
    public IntPtr Proces;
    public IntPtr Watek;
    public int Pid;
}

public sealed class SccmSesjaPrzypomnienia {
    [StructLayout(LayoutKind.Sequential)]
    struct WTS_SESSION_INFO {
        public uint SessionId;
        public IntPtr WinStation;
        public int State;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX;
        public int dwY;
        public int dwXSize;
        public int dwYSize;
        public int dwXCountChars;
        public int dwYCountChars;
        public int dwFillAttribute;
        public int dwFlags;
        public short wShowWindow;
        public short cbReserved2;
        public IntPtr lpReserved2;
        public IntPtr hStdInput;
        public IntPtr hStdOutput;
        public IntPtr hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION {
        public IntPtr hProcess;
        public IntPtr hThread;
        public uint dwProcessId;
        public uint dwThreadId;
    }

    const uint CREATE_UNICODE_ENVIRONMENT = 0x400;
    const uint WAIT_OBJECT_0 = 0x00000000;
    const uint WAIT_TIMEOUT = 0x00000102;

    IntPtr token;
    IntPtr proces;
    IntPtr watek;
    public int Pid;

    [DllImport("kernel32.dll")]
    static extern uint WTSGetActiveConsoleSessionId();

    [DllImport("wtsapi32.dll", SetLastError = true)]
    static extern bool WTSQueryUserToken(uint sessionId, out IntPtr phToken);

    [DllImport("wtsapi32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    static extern bool WTSEnumerateSessionsW(IntPtr hServer, uint reserved, uint version, out IntPtr ppSessionInfo, out uint pCount);

    [DllImport("wtsapi32.dll")]
    static extern void WTSFreeMemory(IntPtr pMemory);

    [DllImport("userenv.dll", SetLastError = true)]
    static extern bool CreateEnvironmentBlock(out IntPtr lpEnvironment, IntPtr hToken, bool bInherit);

    [DllImport("userenv.dll", SetLastError = true)]
    static extern bool DestroyEnvironmentBlock(IntPtr lpEnvironment);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    static extern bool CreateProcessAsUserW(
        IntPtr hToken,
        string lpApplicationName,
        StringBuilder lpCommandLine,
        IntPtr lpProcessAttributes,
        IntPtr lpThreadAttributes,
        bool bInheritHandles,
        uint dwCreationFlags,
        IntPtr lpEnvironment,
        string lpCurrentDirectory,
        ref STARTUPINFO lpStartupInfo,
        out PROCESS_INFORMATION lpProcessInformation);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetExitCodeProcess(IntPtr hProcess, out uint lpExitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr hObject);

    [DllImport("kernel32.dll")]
    static extern IntPtr GetCurrentProcess();

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DuplicateHandle(
        IntPtr hSourceProcessHandle,
        IntPtr hSourceHandle,
        IntPtr hTargetProcessHandle,
        out IntPtr lpTargetHandle,
        uint dwDesiredAccess,
        bool bInheritHandle,
        uint dwOptions);

    const uint DUPLICATE_SAME_ACCESS = 2;
    const int ERROR_NO_TOKEN = 1008;

    public string ZnajdzSidUzytkownika() {
        ZamknijUchwyty();
        uint konsola = WTSGetActiveConsoleSessionId();
        IntPtr znaleziony = IntPtr.Zero;
        bool odmowaPraw = false;
        int blad = 0;

        if (konsola != 0xFFFFFFFFu && konsola != 0u) {
            IntPtr tokenKonsoli;
            if (WTSQueryUserToken(konsola, out tokenKonsoli) && tokenKonsoli != IntPtr.Zero) {
                znaleziony = tokenKonsoli;
            }
            else {
                int kodKonsoli = Marshal.GetLastWin32Error();
                if (kodKonsoli != ERROR_NO_TOKEN) {
                    odmowaPraw = true;
                    blad = kodKonsoli;
                }
            }
        }

        if (znaleziony == IntPtr.Zero) {
            bool odmowaListy;
            int bladListy;
            IntPtr zListy = SzukajTokenuAktywnejSesji(out odmowaListy, out bladListy);
            if (zListy != IntPtr.Zero) {
                znaleziony = zListy;
            }
            else if (odmowaListy) {
                odmowaPraw = true;
                blad = bladListy;
            }
        }

        if (znaleziony == IntPtr.Zero) {
            if (odmowaPraw) {
                throw new BladProcesuUzytkownika("Sesja użytkownika istnieje, ale nie udało się pobrać jej tokenu. Kod Win32: " + blad.ToString() + ".");
            }

            throw new BrakSesjiUzytkownika("Brak interaktywnej sesji użytkownika.");
        }

        token = znaleziony;
        return OdczytajSid();
    }

    IntPtr SzukajTokenuAktywnejSesji(out bool bylaSesja, out int blad) {
        bylaSesja = false;
        blad = 0;
        IntPtr bufor;
        uint liczba;
        if (!WTSEnumerateSessionsW(IntPtr.Zero, 0u, 1u, out bufor, out liczba)) {
            blad = Marshal.GetLastWin32Error();
            throw new BladProcesuUzytkownika("Nie udało się wyliczyć sesji użytkownika. Kod Win32: " + blad.ToString() + ".");
        }

        try {
            int rozmiar = Marshal.SizeOf(typeof(WTS_SESSION_INFO));
            for (uint i = 0; i < liczba; i++) {
                IntPtr adres = new IntPtr(bufor.ToInt64() + ((long)i * rozmiar));
                WTS_SESSION_INFO info = (WTS_SESSION_INFO)Marshal.PtrToStructure(adres, typeof(WTS_SESSION_INFO));
                if (info.SessionId == 0u || info.State != 0) {
                    continue;
                }

                IntPtr tokenSesji;
                if (WTSQueryUserToken(info.SessionId, out tokenSesji) && tokenSesji != IntPtr.Zero) {
                    return tokenSesji;
                }

                int kodSesji = Marshal.GetLastWin32Error();
                if (kodSesji != ERROR_NO_TOKEN) {
                    bylaSesja = true;
                    blad = kodSesji;
                }
            }
        }
        finally {
            if (bufor != IntPtr.Zero) {
                WTSFreeMemory(bufor);
            }
        }

        return IntPtr.Zero;
    }

    string OdczytajSid() {
        IntPtr kopia;
        if (!DuplicateHandle(GetCurrentProcess(), token, GetCurrentProcess(), out kopia, 0, false, DUPLICATE_SAME_ACCESS) || kopia == IntPtr.Zero) {
            throw new BladProcesuUzytkownika("Nie udało się skopiować tokenu sesji. Kod Win32: " + Marshal.GetLastWin32Error().ToString() + ".");
        }

        WindowsIdentity tozsamosc = null;
        try {
            tozsamosc = new WindowsIdentity(kopia);
            if (tozsamosc.User == null) {
                throw new BladProcesuUzytkownika("Nie udało się odczytać identyfikatora użytkownika sesji.");
            }

            return tozsamosc.User.Value;
        }
        catch (BladProcesuUzytkownika) {
            throw;
        }
        catch (Exception) {
            throw new BladProcesuUzytkownika("Nie udało się odczytać identyfikatora użytkownika sesji.");
        }
        finally {
            if (tozsamosc != null) {
                tozsamosc.Dispose();
            }
            else if (kopia != IntPtr.Zero) {
                CloseHandle(kopia);
            }
        }
    }

    public WynikProcesuUzytkownika UruchomPowerShell(string aplikacja, string polecenie, string katalog) {
        if (token == IntPtr.Zero) {
            throw new BladProcesuUzytkownika("Brak tokenu sesji użytkownika.");
        }

        IntPtr srodowisko;
        if (!CreateEnvironmentBlock(out srodowisko, token, false)) {
            int bladSrodowiska = Marshal.GetLastWin32Error();
            throw new BladProcesuUzytkownika("Nie udało się utworzyć środowiska użytkownika. Kod Win32: " + bladSrodowiska.ToString() + ".");
        }

        try {
            STARTUPINFO start = new STARTUPINFO();
            start.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            start.lpDesktop = "winsta0\\default";

            PROCESS_INFORMATION info;
            StringBuilder linia = new StringBuilder(polecenie, 32768);
            bool utworzono = CreateProcessAsUserW(
                token,
                aplikacja,
                linia,
                IntPtr.Zero,
                IntPtr.Zero,
                false,
                CREATE_UNICODE_ENVIRONMENT,
                srodowisko,
                katalog,
                ref start,
                out info);

            if (!utworzono) {
                int bladProcesu = Marshal.GetLastWin32Error();
                throw new BladProcesuUzytkownika("Nie udało się utworzyć procesu w sesji użytkownika. Kod Win32: " + bladProcesu.ToString() + ".");
            }

            proces = info.hProcess;
            watek = info.hThread;
            Pid = unchecked((int)info.dwProcessId);

            WynikProcesuUzytkownika wynik = new WynikProcesuUzytkownika();
            wynik.Proces = info.hProcess;
            wynik.Watek = info.hThread;
            wynik.Pid = Pid;
            return wynik;
        }
        finally {
            if (srodowisko != IntPtr.Zero) {
                DestroyEnvironmentBlock(srodowisko);
            }
        }
    }

    public bool CzekajChwile() {
        if (proces == IntPtr.Zero) {
            throw new BladProcesuUzytkownika("Nie udało się czekać na proces okna.");
        }

        uint wynik = WaitForSingleObject(proces, 200);
        if (wynik == WAIT_TIMEOUT) {
            return true;
        }

        if (wynik == WAIT_OBJECT_0) {
            return false;
        }

        throw new BladProcesuUzytkownika("Nie udało się czekać na proces okna. Kod Win32: " + Marshal.GetLastWin32Error().ToString() + ".");
    }

    public int OdczytajKodIZamknij() {
        uint kod = 1;
        if (proces != IntPtr.Zero) {
            uint odczytany;
            if (GetExitCodeProcess(proces, out odczytany)) {
                kod = odczytany;
            }
        }

        ZamknijUchwyty();
        return unchecked((int)kod);
    }

    public void ZamknijUchwyty() {
        if (proces != IntPtr.Zero) {
            CloseHandle(proces);
            proces = IntPtr.Zero;
        }

        if (watek != IntPtr.Zero) {
            CloseHandle(watek);
            watek = IntPtr.Zero;
        }

        if (token != IntPtr.Zero) {
            CloseHandle(token);
            token = IntPtr.Zero;
        }
    }
}
'@
}


function Get-KodBleduSesji {
    param($Blad)

    <#
    PowerShell owija wyjątek metody .NET, więc typ jest też w InnerException.
    #>

    $wyjatek = $Blad.Exception
    while ($null -ne $wyjatek) {
        $nazwaTypu = $wyjatek.GetType().Name
        if ($nazwaTypu -eq 'BrakSesjiUzytkownika') {
            return 1001
        }
        if ($nazwaTypu -eq 'BladProcesuUzytkownika') {
            return 1004
        }
        $wyjatek = $wyjatek.InnerException
    }

    return $null
}


function Get-KomunikatSesji {
    param($Blad)

    $wyjatek = $Blad.Exception
    while ($null -ne $wyjatek) {
        $nazwaTypu = $wyjatek.GetType().Name
        if ($nazwaTypu -eq 'BrakSesjiUzytkownika' -or $nazwaTypu -eq 'BladProcesuUzytkownika') {
            return [string]$wyjatek.Message
        }
        $wyjatek = $wyjatek.InnerException
    }

    if ($null -ne $Blad.Exception) {
        return [string]$Blad.Exception.Message
    }

    return ''
}


function Save-PlikZlecenia {
    param(
        [string]$Sciezka,
        [string]$PlikSygnalu
    )

    $logo = ''
    $sciezkaLogo = Get-SciezkaLogo
    if (-not [string]::IsNullOrWhiteSpace($sciezkaLogo)) {
        try {
            $logo = [System.IO.Path]::GetFullPath($sciezkaLogo)
        }
        catch {
            $logo = $sciezkaLogo
        }
    }

    $zlecenie = [pscustomobject]@{
        Tytul = $Tytul.Trim()
        Komunikat = $Komunikat.Trim()
        KolorTlaTytulu = $KolorTlaTytulu
        PlikLogo = $logo
        PlikSygnalu = $PlikSygnalu
    }
    $json = $zlecenie | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText($Sciezka, $json, $script:Utf8BezBom)
}


function Get-ObrazLogo {
    param([string]$PlikLogo)

    if ([string]::IsNullOrWhiteSpace($PlikLogo) -or -not (Test-Path -LiteralPath $PlikLogo -PathType Leaf)) {
        return $null
    }

    $rozszerzenie = [System.IO.Path]::GetExtension($PlikLogo).ToLowerInvariant()
    $pelna = [System.IO.Path]::GetFullPath($PlikLogo)

    try {
        if ($rozszerzenie -eq '.png') {
            $obraz = New-Object System.Windows.Media.Imaging.BitmapImage
            $obraz.BeginInit()
            $obraz.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $obraz.UriSource = New-Object System.Uri $pelna
            $obraz.EndInit()
            if ($obraz.CanFreeze) {
                $obraz.Freeze()
            }
            return $obraz
        }

        if ($rozszerzenie -eq '.ico') {
            $strumien = [System.IO.File]::OpenRead($pelna)
            try {
                <#
                IconBitmapDecoder wybiera klatki ICO. Bierzemy największą, żeby logo nie było miniaturą pierwszej klatki.
                #>
                $dekoder = New-Object System.Windows.Media.Imaging.IconBitmapDecoder(
                    $strumien,
                    [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
                    [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                )
                $najlepsza = $null
                $najwieksza = -1
                foreach ($klatka in $dekoder.Frames) {
                    $pole = [int]$klatka.PixelWidth * [int]$klatka.PixelHeight
                    if ($pole -gt $najwieksza) {
                        $najwieksza = $pole
                        $najlepsza = $klatka
                    }
                }
                if ($null -ne $najlepsza -and $najlepsza.CanFreeze) {
                    $najlepsza.Freeze()
                }
                return $najlepsza
            }
            finally {
                $strumien.Dispose()
            }
        }
    }
    catch {
        return $null
    }

    return $null
}


function Start-TrybOkna {
    param([string]$SciezkaZlecenia)

    if ([string]::IsNullOrWhiteSpace($SciezkaZlecenia) -or -not (Test-Path -LiteralPath $SciezkaZlecenia -PathType Leaf)) {
        return 1
    }

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

    if (-not ('SccmPrzypomnienieNatywne' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class SccmPrzypomnienieNatywne {
    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr kontekst);

    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr okno, int atrybut, ref int wartosc, int rozmiar);
}
'@
    }

    <#
    Świadomość DPI na monitor musi być ustawiona przed pierwszym oknem.
    Niepowodzenie zostawia domyślne DPI i nie blokuje okna.
    #>

    try {
        [void][SccmPrzypomnienieNatywne]::SetProcessDpiAwarenessContext([IntPtr](-4))
    }
    catch {
    }

    $tekstZlecenia = [System.IO.File]::ReadAllText($SciezkaZlecenia, $script:Utf8BezBom)
    $zlecenie = $tekstZlecenia | ConvertFrom-Json
    $tytulTekst = [string]$zlecenie.Tytul
    $komunikatTekst = [string]$zlecenie.Komunikat
    $kolorTla = [string]$zlecenie.KolorTlaTytulu
    $plikLogo = [string]$zlecenie.PlikLogo
    $plikSygnalu = [string]$zlecenie.PlikSygnalu

    if ([string]::IsNullOrWhiteSpace($tytulTekst) -or [string]::IsNullOrWhiteSpace($komunikatTekst)) {
        return 1
    }
    if ($kolorTla -notmatch '^#[0-9A-Fa-f]{6}$') {
        $kolorTla = '#2271EE'
    }

    $nazwaCzcionki = 'Segoe UI'
    foreach ($rodzina in [System.Windows.Media.Fonts]::SystemFontFamilies) {
        if ($rodzina.Source -eq 'Segoe UI Variable Text') {
            $nazwaCzcionki = 'Segoe UI Variable Text'
            break
        }
        foreach ($wpis in $rodzina.FamilyNames.Values) {
            if ([string]$wpis -eq 'Segoe UI Variable Text') {
                $nazwaCzcionki = 'Segoe UI Variable Text'
                break
            }
        }
        if ($nazwaCzcionki -eq 'Segoe UI Variable Text') {
            break
        }
    }

    $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Przypomnienie o ponownym uruchomieniu"
        WindowStyle="None"
        ResizeMode="NoResize"
        Width="560"
        SizeToContent="Height"
        Topmost="True"
        ShowInTaskbar="True"
        WindowStartupLocation="Manual"
        SnapsToDevicePixels="True"
        UseLayoutRounding="True"
        Background="#FFFFFF">
    <Window.Resources>
        <Style x:Key="PrzyciskOk" TargetType="Button">
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}" CornerRadius="4" SnapsToDevicePixels="True">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="12,0"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="PrzyciskKrzyzyk" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FontSize" Value="18"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border x:Name="Ramka" BorderBrush="#E5E5E5" BorderThickness="1" Background="#FFFFFF">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>
            <Border x:Name="PasLogo" Grid.Row="0" Padding="16,16,16,8" Background="#FFFFFF">
                <Image x:Name="Logo" Stretch="Uniform" MaxWidth="496" MaxHeight="64" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <Border x:Name="PasTytulu" Grid.Row="1" Padding="20,14,48,14">
                <TextBlock x:Name="Tytul" Foreground="White" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap" TextAlignment="Center"/>
            </Border>
            <Button x:Name="Krzyzyk" Grid.Row="1" Width="40" Height="40" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,4,4,0" Content="&#x00D7;" Style="{StaticResource PrzyciskKrzyzyk}" Panel.ZIndex="2"/>
            <DockPanel Grid.Row="2" Margin="28,24,28,24" LastChildFill="True">
                <Button x:Name="PrzyciskOk" DockPanel.Dock="Bottom" Content="OK" MinWidth="120" Height="40" HorizontalAlignment="Center" Margin="0,24,0,0" Style="{StaticResource PrzyciskOk}"/>
                <ScrollViewer x:Name="Przewijanie" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                    <TextBlock x:Name="Komunikat" FontSize="14" Foreground="#1A1A1A" TextWrapping="Wrap"/>
                </ScrollViewer>
            </DockPanel>
        </Grid>
    </Border>
</Window>
'@

    [xml]$dokument = $xaml
    $czytnik = New-Object System.Xml.XmlNodeReader $dokument
    try {
        $okno = [System.Windows.Markup.XamlReader]::Load($czytnik)
    }
    finally {
        $czytnik.Close()
    }

    $okno.FontFamily = New-Object System.Windows.Media.FontFamily $nazwaCzcionki
    $okno.Title = $tytulTekst
    $pasLogo = $okno.FindName('PasLogo')
    $logo = $okno.FindName('Logo')
    $pasTytulu = $okno.FindName('PasTytulu')
    $tytulBlok = $okno.FindName('Tytul')
    $komunikatBlok = $okno.FindName('Komunikat')
    $przyciskOk = $okno.FindName('PrzyciskOk')
    $krzyzyk = $okno.FindName('Krzyzyk')
    $przewijanie = $okno.FindName('Przewijanie')

    $pedzelTytulu = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($kolorTla))
    $pedzelTytulu.Freeze()
    $pedzelPrzycisku = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($kolorTla))
    $pedzelPrzycisku.Freeze()

    $pasTytulu.Background = $pedzelTytulu
    $tytulBlok.Text = $tytulTekst
    $komunikatBlok.Text = $komunikatTekst
    $przyciskOk.Background = $pedzelPrzycisku
    $przyciskOk.IsDefault = $true
    $przyciskOk.IsCancel = $true

    $obrazLogo = Get-ObrazLogo -PlikLogo $plikLogo
    if ($null -ne $obrazLogo) {
        $logo.Source = $obrazLogo
        $logo.Visibility = 'Visible'
        $pasLogo.Visibility = 'Visible'
        try {
            $okno.Icon = $obrazLogo
        }
        catch {
        }
    }
    else {
        $logo.Source = $null
        $logo.Visibility = 'Collapsed'
        $pasLogo.Visibility = 'Collapsed'
    }

    $script:KodWyjsciaOkna = 1
    $kontekst = [pscustomobject]@{
        Okno = $okno
        PrzyciskOk = $przyciskOk
        Przewijanie = $przewijanie
        PlikSygnalu = $plikSygnalu
    }
    $okno.Tag = $kontekst
    $przyciskOk.Tag = $kontekst
    $krzyzyk.Tag = $kontekst

    $okno.Add_SourceInitialized({
        param($nadawca, $zdarzenie)

        $k = $nadawca.Tag
        try {
            $uchwyt = (New-Object System.Windows.Interop.WindowInteropHelper $k.Okno).Handle
            $preferencjaRogow = 2
            [void][SccmPrzypomnienieNatywne]::DwmSetWindowAttribute($uchwyt, 33, [ref]$preferencjaRogow, 4)
        }
        catch {
        }

        $k.Okno.Measure((New-Object System.Windows.Size 560, ([double]::PositiveInfinity)))
        $szerokosc = $k.Okno.DesiredSize.Width
        $wysokosc = $k.Okno.DesiredSize.Height
        if ($szerokosc -le 0) {
            $szerokosc = 560
        }

        $ekran = $null
        try {
            $ekran = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position)
        }
        catch {
        }
        if ($null -eq $ekran) {
            $ekran = [System.Windows.Forms.Screen]::PrimaryScreen
        }
        if ($null -eq $ekran) {
            return
        }

        $obszar = $ekran.WorkingArea
        $maksWysokosc = [Math]::Max(240, $obszar.Height - 48)
        if ($wysokosc -gt $maksWysokosc) {
            $k.Okno.MaxHeight = $maksWysokosc
            $wysokosc = $maksWysokosc
        }

        $k.Okno.Left = $obszar.Left + (($obszar.Width - $szerokosc) / 2)
        $k.Okno.Top = $obszar.Top + (($obszar.Height - $wysokosc) / 2)
    })

    $okno.Add_ContentRendered({
        param($nadawca, $zdarzenie)

        $k = $nadawca.Tag
        $script:KodWyjsciaOkna = 0
        if (-not [string]::IsNullOrWhiteSpace($k.PlikSygnalu)) {
            [System.IO.File]::WriteAllText($k.PlikSygnalu, '1', $script:Utf8BezBom)
        }
        $k.PrzyciskOk.Focus() | Out-Null
    })

    $zamknijOkno = {
        param($nadawca, $zdarzenie)
        $k = $nadawca.Tag
        $k.Okno.Close()
    }
    $przyciskOk.Add_Click($zamknijOkno)
    $krzyzyk.Add_Click($zamknijOkno)

    $null = $okno.ShowDialog()
    return [int]$script:KodWyjsciaOkna
}


function Start-OknoWSesji {
    Initialize-TypSesji
    $sesja = New-Object SccmSesjaPrzypomnienia
    $katalogBiezacy = $null
    try {
        try {
            $sid = $sesja.ZnajdzSidUzytkownika()
        }
        catch {
            $kodSesji = Get-KodBleduSesji -Blad $_
            if ($null -ne $kodSesji) {
                return (Stop-ZKodem -Kod $kodSesji -Szczegoly (Get-KomunikatSesji -Blad $_))
            }
            throw
        }

        $katalogBiezacy = Join-Path (Get-KatalogStanu) ('biezace\' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $katalogBiezacy -Force | Out-Null
        Set-UprawnieniaKataloguBiezacego -Sciezka $katalogBiezacy -SidUzytkownika $sid

        $plikZleceniaOkna = Join-Path $katalogBiezacy 'zlecenie.json'
        $plikSygnalu = Join-Path $katalogBiezacy 'widoczne.txt'
        Save-PlikZlecenia -Sciezka $plikZleceniaOkna -PlikSygnalu $plikSygnalu

        $aplikacja = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $polecenie = Get-PolecenieOkna -Aplikacja $aplikacja -Skrypt $PSCommandPath -PlikZleceniaOkna $plikZleceniaOkna

        <#
        Proces SYSTEM nie dziedziczy pulpitu użytkownika.
        Token z WTSQueryUserToken jest primary i już należy do sesji interaktywnej, więc DACL pulpitu z sesji 0 nie jest zmieniany.
        #>

        try {
            $wynikProcesu = $sesja.UruchomPowerShell($aplikacja, $polecenie, $PSScriptRoot)
        }
        catch {
            $kodSesji = Get-KodBleduSesji -Blad $_
            if ($null -ne $kodSesji) {
                return (Stop-ZKodem -Kod $kodSesji -Szczegoly (Get-KomunikatSesji -Blad $_))
            }
            throw
        }

        Save-PidOkna -IdProcesu $wynikProcesu.Pid

        do {
            $nadalZyje = $sesja.CzekajChwile()
        } while ($nadalZyje)

        $kodOkna = $sesja.OdczytajKodIZamknij()
        $oknoWidoczne = Test-Path -LiteralPath $plikSygnalu -PathType Leaf
        Write-Wpis -Nazwa 'Okno' -Wynik ([string]$kodOkna) -Szczegoly ('Widoczne: {0}' -f $oknoWidoczne)

        if (-not $oknoWidoczne) {
            return (Stop-ZKodem -Kod 1 -Szczegoly 'Okno zakończyło się, zanim stało się widoczne.')
        }

        if ($kodOkna -ne 0) {
            return (Stop-ZKodem -Kod 1 -Szczegoly ('Okno zakończyło się kodem {0}.' -f $kodOkna))
        }

        return (Stop-ZKodem -Kod 0)
    }
    finally {
        if ($null -ne $sesja) {
            try {
                $sesja.ZamknijUchwyty()
            }
            catch {
            }
        }

        $pidZapisany = Read-PidOkna
        $oknoNadalZyje = Test-ProcesOknaZyje -IdProcesu $pidZapisany
        if (-not $oknoNadalZyje) {
            Remove-PidOkna
        }

        <#
        Katalog zlecenia zostaje, gdy okno jeszcze żyje. Proces użytkownika czyta z niego JSON.
        #>
        if (-not $oknoNadalZyje -and -not [string]::IsNullOrWhiteSpace($katalogBiezacy) -and (Test-Path -LiteralPath $katalogBiezacy)) {
            try {
                Remove-Item -LiteralPath $katalogBiezacy -Recurse -Force -ErrorAction Stop
            }
            catch {
            }
        }
    }
}


function Invoke-TrybGlowny {
    Write-Wpis -Nazwa 'Start' -Wynik 'Uruchomiono' -Szczegoly 'Tryb główny SYSTEM.'

    if ($PSVersionTable.PSEdition -ne 'Desktop') {
        return (Stop-ZKodem -Kod 1004 -Szczegoly 'Wymagany jest Windows PowerShell 5.1.')
    }

    $bladKonfiguracji = Test-Konfiguracja
    if ($null -ne $bladKonfiguracji) {
        return (Stop-ZKodem -Kod 1004 -Szczegoly $bladKonfiguracji)
    }

    if (-not (Test-KontoSystem)) {
        return (Stop-ZKodem -Kod 1004 -Szczegoly 'Tryb główny wymaga konta SYSTEM.')
    }

    $katalog = Get-KatalogStanu
    if (-not (Test-Path -LiteralPath $katalog -PathType Container)) {
        New-Item -ItemType Directory -Path $katalog -Force | Out-Null
    }
    Set-UprawnieniaTylkoAdministratorzy -Sciezka $katalog

    $pidIstniejacy = Read-PidOkna
    if (Test-ProcesOknaZyje -IdProcesu $pidIstniejacy) {
        <#
        Poprzednie okno nadal wisi, także po ubiciu procesu SYSTEM przez limit czasu SCCM.
        Drugiego komunikatu nie pokazujemy.
        #>
        Write-Wpis -Nazwa 'Okno' -Wynik 'Czekam' -Szczegoly ('Istniejący proces: {0}' -f $pidIstniejacy)
        Wait-ProcesOkna -IdProcesu $pidIstniejacy
        Remove-PidOkna
        return (Stop-ZKodem -Kod 0)
    }

    if ($pidIstniejacy -gt 0) {
        Remove-PidOkna
    }

    return (Start-OknoWSesji)
}


function Start-PodgladLokalny {
    $bladKonfiguracji = Test-Konfiguracja
    if ($null -ne $bladKonfiguracji) {
        Write-Wpis -Nazwa '-' -Wynik 'Konfiguracja' -Szczegoly $bladKonfiguracji
        return 1004
    }

    $katalog = Join-Path $env:TEMP ('SccmRestartReminder-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $katalog -Force | Out-Null
    $plikZleceniaLokalny = Join-Path $katalog 'zlecenie.json'
    try {
        Save-PlikZlecenia -Sciezka $plikZleceniaLokalny -PlikSygnalu ''
        return (Start-TrybOkna -SciezkaZlecenia $plikZleceniaLokalny)
    }
    finally {
        if (Test-Path -LiteralPath $katalog) {
            Remove-Item -LiteralPath $katalog -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}


function Start-TrybGlowny {
    $script:SciezkaLogu = Join-Path $env:SystemRoot ('Temp\Show-RestartReminder_{0:yyyyMMdd_HHmmss_fff}.log' -f (Get-Date))
    try {
        return (Invoke-TrybGlowny)
    }
    catch {
        $komunikat = ''
        if ($null -ne $_.Exception) {
            $komunikat = [string]$_.Exception.Message
        }
        Write-Wpis -Nazwa '-' -Wynik 'Błąd' -Szczegoly $komunikat
        return (Stop-ZKodem -Kod 1 -Szczegoly $komunikat)
    }
}


$kod64 = Get-KodPonowienia64
if ($null -ne $kod64) {
    exit $kod64
}

if ($Tryb -eq 'Okno' -or -not (Test-SesjaZerowa)) {
    $kodSta = Get-KodPonowieniaSta
    if ($null -ne $kodSta) {
        exit $kodSta
    }
}

if ($Tryb -eq 'Okno') {
    try {
        exit (Start-TrybOkna -SciezkaZlecenia $PlikZlecenia)
    }
    catch {
        exit 1
    }
}

if (-not (Test-SesjaZerowa)) {
    <#
    Lokalny podgląd na pulpicie zalogowanego użytkownika, bez SCCM i bez konta SYSTEM.
    #>
    try {
        exit (Start-PodgladLokalny)
    }
    catch {
        exit 1
    }
}

exit (Start-TrybGlowny)
