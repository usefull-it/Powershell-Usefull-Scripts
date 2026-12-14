<#
Skrypt dla Windows PowerShell 5.1 (klient SCCM).
Metoda wykrywania aplikacji. Nie korzysta z innego pliku, bo ConfigMgr wkleja treść skryptu.
Stałe identyfikatora dodatku, adres Marketplace, flagi i katalog Users muszą być takie same w skrypcie instalacji.
#>

<#
Kontrakt wykrywania SCCM.
Zgodne: jeden krótki wiersz na stdout i kod 0. Niezgodne: brak jakiegokolwiek stdout i kod 0.
Tu zmień słowo, jeśli konsola ma wypisać inny krótki tekst.
#>

$TekstZgodnosci = 'Zgodne'


<#
Reguła zgodności, spójna z instalacją.
Brak katalogu ms-python.python-* = zgodne, bez pytania Marketplace.
Katalog jest, a użytkownik nie ma sesji explorer.exe = niezgodne (miał zostać usunięty).
Katalog jest, sesja jest, nazwa to najnowsza stabilna i nie ma starszych katalogów obok = zgodne.
Starsza wersja albo zostawione stare katalogi = niezgodne.
Błąd sieci przy sprawdzaniu wersji, gdy dodatek nadal leży w profilu, traktuj jak niezgodność.
Inny wyjątek ma wyjść ze skryptu: błąd wykrywania jest gorszy niż niezgodność.
#>

<#
Tu zmień identyfikator dodatku, jeśli ma dotyczyć innego rozszerzenia.
#>

$IdentyfikatorDodatku = 'ms-python.python'


<#
Adres zapytania Visual Studio Marketplace. Komputer potrzebuje internetu albo proxy systemowego.
W treści zapytania filterType 7 to identyfikator dodatku, a filterType 8 ogranicza wynik do VS Code.
#>

$AdresMarketplace = 'https://marketplace.visualstudio.com/_apis/public/gallery/extensionquery'


<#
Flagi zapytania Marketplace, zsumowane bitowo.
65536 zwraca tylko najnowszą stabilną i najnowszą przedpremierową, bez całej historii.
2 to pliki paczki, 16 to właściwości wersji (Microsoft.VisualStudio.Code.PreRelease), 128 to pełny adres pliku.
Paczka to asset Microsoft.VisualStudio.Services.VSIXPackage.
Nie dodawaj flagi 1 (IncludeVersions): razem z 65536 serwer oddaje całą historię wersji.
#>

$FlagiMarketplace = (65536 -bor 2 -bor 16 -bor 128)


<#
Profile spoza tego katalogu na dysku systemowym są pomijane.
#>

$KatalogUzytkownikow = Join-Path $env:SystemDrive 'Users'


$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$WarningPreference = 'SilentlyContinue'


<#
Profile z rejestru ProfileList, tylko SID S-1-5-21-.
Pomijane są Public, Default, Default User, All Users i WDAGUtilityAccount.
#>

function Pobierz-ProfileUzytkownikow {
    $pominiete = @('public', 'default', 'default user', 'all users', 'wdagutilityaccount')
    $korzen = [System.IO.Path]::GetFullPath($KatalogUzytkownikow).TrimEnd('\') + '\'
    $klucz = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $wynik = @()
    foreach ($wpis in @(Get-ChildItem -LiteralPath $klucz)) {
        $nazwaSid = $wpis.PSChildName
        if (-not $nazwaSid.StartsWith('S-1-5-21-', [System.StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        $surowe = (Get-ItemProperty -LiteralPath $wpis.PSPath -Name 'ProfileImagePath').ProfileImagePath
        if ([string]::IsNullOrWhiteSpace([string]$surowe)) {
            continue
        }
        $sciezka = [Environment]::ExpandEnvironmentVariables([string]$surowe)
        if (-not (Test-Path -LiteralPath $sciezka)) {
            continue
        }
        $pelna = [System.IO.Path]::GetFullPath($sciezka)
        if (-not $pelna.StartsWith($korzen, [System.StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        $nazwa = [System.IO.Path]::GetFileName($pelna)
        if ($pominiete -contains $nazwa.ToLowerInvariant()) {
            continue
        }
        $konto = New-Object PSObject
        $konto | Add-Member -NotePropertyName 'Sid' -NotePropertyValue $nazwaSid
        $konto | Add-Member -NotePropertyName 'Sciezka' -NotePropertyValue $pelna
        $wynik += $konto
    }
    return ,$wynik
}


<#
Sesja interaktywna: właściciel procesu explorer.exe, porównany z kontem SID profilu.
To działa, gdy skrypt wykrywania jest uruchomiony jako SYSTEM.
#>

function Pobierz-KluczeWlascicieli {
    param([string]$NazwaProcesu)
    $zbior = @{}
    $procesy = Get-CimInstance -ClassName Win32_Process -Filter ("Name = '{0}'" -f $NazwaProcesu)
    if ($null -eq $procesy) {
        return $zbior
    }
    foreach ($proces in @($procesy)) {
        if ($null -eq $proces) {
            continue
        }
        $wynik = Invoke-CimMethod -InputObject $proces -MethodName GetOwner
        if ($wynik.ReturnValue -ne 0) {
            continue
        }
        if ([string]::IsNullOrWhiteSpace([string]$wynik.User) -or [string]::IsNullOrWhiteSpace([string]$wynik.Domain)) {
            continue
        }
        $klucz = ($wynik.Domain + '\' + $wynik.User).ToLowerInvariant()
        $zbior[$klucz] = $true
    }
    return $zbior
}


function Pobierz-KluczKonta {
    param([string]$Sid)
    $identyfikator = New-Object System.Security.Principal.SecurityIdentifier $Sid
    $konto = $identyfikator.Translate([System.Security.Principal.NTAccount])
    return $konto.Value.ToLowerInvariant()
}


function Pobierz-KatalogiDodatku {
    param([string]$SciezkaProfilu)
    $katalog = Join-Path $SciezkaProfilu '.vscode\extensions'
    if (-not (Test-Path -LiteralPath $katalog)) {
        return ,@()
    }
    $surowe = Get-ChildItem -LiteralPath $katalog -Directory -Filter ($IdentyfikatorDodatku + '-*')
    if ($null -eq $surowe) {
        return ,@()
    }
    return ,@($surowe)
}


<#
Gdy najnowsza stabilna wersja nie ma paczki uniwersalnej, używana jest ta platforma.
Na ARM64 zwracane jest win32-arm64. Wymuszenie: zamień ciało funkcji na return 'win32-x64'.
#>

function Pobierz-PlatformeDocelowa {
    $architektura = $env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($architektura)) {
        $architektura = $env:PROCESSOR_ARCHITECTURE
    }
    if ($architektura -eq 'ARM64') {
        return 'win32-arm64'
    }
    return 'win32-x64'
}


function Test-WersjaPrzedpremierowa {
    param($WersjaObiektu)
    if ($null -eq $WersjaObiektu.properties) {
        return $false
    }
    foreach ($wlasciwosc in @($WersjaObiektu.properties)) {
        if ($null -eq $wlasciwosc) {
            continue
        }
        if ($wlasciwosc.key -eq 'Microsoft.VisualStudio.Code.PreRelease' -and [string]$wlasciwosc.value -eq 'true') {
            return $true
        }
    }
    return $false
}


function Test-PaczkaUniwersalna {
    param($WersjaObiektu)
    $platforma = [string]$WersjaObiektu.targetPlatform
    if ([string]::IsNullOrWhiteSpace($platforma)) {
        return $true
    }
    if ($platforma -eq 'undefined' -or $platforma -eq 'universal') {
        return $true
    }
    return $false
}


function Pobierz-DodatekZMarketplace {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $cialo = '{"filters":[{"criteria":[{"filterType":7,"value":"' + $IdentyfikatorDodatku + '"},{"filterType":8,"value":"Microsoft.VisualStudio.Code"}],"pageNumber":1,"pageSize":1,"sortBy":0,"sortOrder":0}],"assetTypes":["Microsoft.VisualStudio.Services.VSIXPackage"],"flags":' + $FlagiMarketplace + '}'
    $odpowiedz = Invoke-WebRequest -Uri $AdresMarketplace -Method Post -Body $cialo -ContentType 'application/json' -Headers @{ Accept = 'application/json;api-version=3.0-preview.1' } -UseBasicParsing -TimeoutSec 120
    $json = $odpowiedz.Content | ConvertFrom-Json
    $wyniki = @($json.results)
    if ($wyniki.Count -lt 1 -or $null -eq $wyniki[0]) {
        throw 'Marketplace nie zwrócił dodatku.'
    }
    $rozszerzenia = @($wyniki[0].extensions)
    if ($rozszerzenia.Count -lt 1 -or $null -eq $rozszerzenia[0]) {
        throw 'Marketplace nie zwrócił dodatku.'
    }
    return $rozszerzenia[0]
}


<#
Porównanie numerów przez [version], na przykład 2025.4.0.
Wersje przedpremierowe z przyrostkiem tekstowym nie są obsługiwane, bo świadomie bierzemy tylko stabilne.
Najpierw najwyższy numer stabilny. Przy tej samej wersji paczka uniwersalna
(targetPlatform puste, undefined albo universal) wygrywa z paczką platformy.
#>

function Wybierz-WersjeStabilna {
    param($Dodatek, [string]$Platforma)
    $najwyzszy = $null
    $kandydaci = @()
    foreach ($wersja in @($Dodatek.versions)) {
        if ($null -eq $wersja) {
            continue
        }
        if (Test-WersjaPrzedpremierowa $wersja) {
            continue
        }
        $numer = $null
        try {
            $numer = [version]$wersja.version
        } catch {
            continue
        }
        if ($null -eq $najwyzszy -or $numer -gt $najwyzszy) {
            $najwyzszy = $numer
            $kandydaci = @($wersja)
        } elseif ($numer -eq $najwyzszy) {
            $kandydaci += $wersja
        }
    }
    foreach ($wersja in $kandydaci) {
        if (Test-PaczkaUniwersalna $wersja) {
            return $wersja
        }
    }
    foreach ($wersja in $kandydaci) {
        if ([string]$wersja.targetPlatform -eq $Platforma) {
            return $wersja
        }
    }
    return $null
}


<#
VS Code dokleja platformę do nazwy katalogu, gdy paczka nie jest uniwersalna.
Uniwersalna zostaje przy ms-python.python-<wersja>. Tu zmień, jeśli nazwa ma być inna.
#>

function Pobierz-NazweKatalogu {
    param($WersjaObiektu)
    $nazwa = $IdentyfikatorDodatku + '-' + [string]$WersjaObiektu.version
    if (-not (Test-PaczkaUniwersalna $WersjaObiektu)) {
        $nazwa = $nazwa + '-' + [string]$WersjaObiektu.targetPlatform
    }
    return $nazwa
}


function Test-WyjatekSieci {
    param($Wyjatek)
    $biezacy = $Wyjatek
    while ($null -ne $biezacy) {
        if ($biezacy -is [System.Net.WebException]) {
            return $true
        }
        $biezacy = $biezacy.InnerException
    }
    return $false
}


$profileUzytkownikow = Pobierz-ProfileUzytkownikow
$sesje = Pobierz-KluczeWlascicieli -NazwaProcesu 'explorer.exe'
$niezgodny = $false
$wymagaWersji = $false

foreach ($profil in @($profileUzytkownikow)) {
    if ($null -eq $profil) {
        continue
    }
    $katalogi = @(Pobierz-KatalogiDodatku -SciezkaProfilu $profil.Sciezka)
    $liczbaKatalogow = 0
    foreach ($katalog in $katalogi) {
        if ($null -ne $katalog) {
            $liczbaKatalogow = $liczbaKatalogow + 1
        }
    }
    if ($liczbaKatalogow -eq 0) {
        continue
    }
    $kluczKonta = Pobierz-KluczKonta -Sid $profil.Sid
    if ($sesje.ContainsKey($kluczKonta)) {
        $wymagaWersji = $true
    } else {
        $niezgodny = $true
    }
}

if (-not $wymagaWersji -and -not $niezgodny) {
    Write-Output $TekstZgodnosci
    exit 0
}

if ($niezgodny -or -not $wymagaWersji) {
    exit 0
}

$wybrana = $null
try {
    $dodatek = Pobierz-DodatekZMarketplace
    $wybrana = Wybierz-WersjeStabilna -Dodatek $dodatek -Platforma (Pobierz-PlatformeDocelowa)
} catch {
    if (Test-WyjatekSieci $_.Exception) {
        exit 0
    }
    throw
}

if ($null -eq $wybrana) {
    exit 0
}

$oczekiwana = Pobierz-NazweKatalogu -WersjaObiektu $wybrana
foreach ($profil in @($profileUzytkownikow)) {
    if ($null -eq $profil) {
        continue
    }
    $katalogi = @(Pobierz-KatalogiDodatku -SciezkaProfilu $profil.Sciezka)
    $nazwy = @()
    foreach ($katalog in $katalogi) {
        if ($null -ne $katalog) {
            $nazwy += [string]$katalog.Name
        }
    }
    if ($nazwy.Count -eq 0) {
        continue
    }
    if ($nazwy.Count -ne 1 -or $nazwy[0] -ne $oczekiwana) {
        exit 0
    }
}

Write-Output $TekstZgodnosci
exit 0
