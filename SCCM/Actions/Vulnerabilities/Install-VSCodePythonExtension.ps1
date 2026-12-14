<#
Skrypt dla Windows PowerShell 5.1 (klient SCCM).
Program instalacji uruchamiany jako SYSTEM, bez parametrów obowiązkowych.
Nie korzysta z innego pliku, bo ConfigMgr wkleja treść skryptu.
Stałe identyfikatora dodatku, adres Marketplace, flagi i katalog Users muszą być takie same w skrypcie wykrywania.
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
Katalog dziennika na komputerze docelowym.
#>

$KatalogStanu = Join-Path $env:ProgramData 'VSCodePythonExtension'


<#
Profile spoza tego katalogu na dysku systemowym są pomijane.
#>

$KatalogUzytkownikow = Join-Path $env:SystemDrive 'Users'


$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$KodWyjscia = 0
$SciezkaPaczki = $null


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
Sesja i blokada: właściciel procesu porównywany z kontem SID profilu.
Sesja interaktywna to explorer.exe. Działający Code.exe oznacza zablokowany profil.
Skrypt nie kończy procesu Code.exe.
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


function Pobierz-AdresVsix {
    param($WersjaObiektu)
    if ($null -eq $WersjaObiektu.files) {
        return $null
    }
    foreach ($plik in @($WersjaObiektu.files)) {
        if ($null -eq $plik) {
            continue
        }
        if ($plik.assetType -eq 'Microsoft.VisualStudio.Services.VSIXPackage') {
            return [string]$plik.source
        }
    }
    return $null
}


function Pobierz-PlatformeMetadanych {
    param($WersjaObiektu)
    if (Test-PaczkaUniwersalna $WersjaObiektu) {
        return 'undefined'
    }
    return [string]$WersjaObiektu.targetPlatform
}


function Test-MaPrzedpremiere {
    param($Dodatek)
    foreach ($wersja in @($Dodatek.versions)) {
        if ($null -eq $wersja) {
            continue
        }
        if (Test-WersjaPrzedpremierowa $wersja) {
            return $true
        }
    }
    return $false
}


function Pobierz-PlikVsix {
    param([string]$Adres)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    if (-not (Test-Path -LiteralPath $KatalogStanu)) {
        New-Item -ItemType Directory -Path $KatalogStanu | Out-Null
    }
    $cel = Join-Path $KatalogStanu 'paczka.vsix'
    if (Test-Path -LiteralPath $cel) {
        Remove-Item -LiteralPath $cel -Force
    }
    Invoke-WebRequest -Uri $Adres -OutFile $cel -UseBasicParsing -TimeoutSec 120
    return $cel
}


<#
Katalog docelowy powstaje przez New-Item, więc ACL dziedziczą po profilu użytkownika.
Nie kopiujemy plików z katalogu tymczasowego, bo razem z nimi poszłyby obce ACL.
#>

function Rozpakuj-ExtensionZVsix {
    param([string]$SciezkaVsix, [string]$KatalogDocelowy)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archiwum = [System.IO.Compression.ZipFile]::OpenRead($SciezkaVsix)
    try {
        foreach ($wpis in $archiwum.Entries) {
            $nazwa = ([string]$wpis.FullName -replace '\\', '/')
            if (-not $nazwa.StartsWith('extension/', [System.StringComparison]::OrdinalIgnoreCase)) {
                continue
            }
            $wzgledna = $nazwa.Substring(10)
            if ([string]::IsNullOrEmpty($wzgledna) -or $wzgledna.Contains('..')) {
                continue
            }
            if ($nazwa.EndsWith('/')) {
                $katalogWpis = Join-Path $KatalogDocelowy ($wzgledna.TrimEnd('/') -replace '/', '\')
                if (-not (Test-Path -LiteralPath $katalogWpis)) {
                    New-Item -ItemType Directory -Path $katalogWpis | Out-Null
                }
                continue
            }
            $cel = Join-Path $KatalogDocelowy ($wzgledna -replace '/', '\')
            $rodzic = Split-Path -Parent $cel
            if (-not (Test-Path -LiteralPath $rodzic)) {
                New-Item -ItemType Directory -Path $rodzic -Force | Out-Null
            }
            $zrodlo = $wpis.Open()
            try {
                $celPlik = [System.IO.File]::Create($cel)
                try {
                    $zrodlo.CopyTo($celPlik)
                } finally {
                    $celPlik.Dispose()
                }
            } finally {
                $zrodlo.Dispose()
            }
        }
    } finally {
        $archiwum.Dispose()
    }
}


<#
extensions.json leży w tym samym katalogu co dodatki.
Usuwamy tylko wpisy tego dodatku. Przy instalacji dopisujemy jeden nowy.
Pusty albo uszkodzony plik nie jest nadpisywany: profil kończy się błędem.
ConvertTo-Json w Windows PowerShell 5.1 potrzebuje -Depth co najmniej 20.
location to forma, którą VS Code zapisuje: $mid równe 1, scheme file, ścieżka z ukośnikiem na początku.
relativeLocation to nazwa katalogu dodatku. UUID i wydawca pochodzą z odpowiedzi Marketplace.
#>

function Odczytaj-ExtensionsJson {
    param([string]$SciezkaPliku)
    $wynik = New-Object PSObject
    if (-not (Test-Path -LiteralPath $SciezkaPliku)) {
        $wynik | Add-Member -NotePropertyName 'BrakPliku' -NotePropertyValue $true
        $wynik | Add-Member -NotePropertyName 'Lista' -NotePropertyValue @()
        return $wynik
    }
    $tresc = [System.IO.File]::ReadAllText($SciezkaPliku)
    if ([string]::IsNullOrWhiteSpace($tresc)) {
        throw 'Plik extensions.json jest pusty.'
    }
    $przyciete = $tresc.Trim()
    if (-not $przyciete.StartsWith('[')) {
        throw 'Plik extensions.json jest uszkodzony.'
    }
    try {
        $dane = $przyciete | ConvertFrom-Json
    } catch {
        throw 'Plik extensions.json jest uszkodzony.'
    }
    if ($null -eq $dane) {
        $lista = @()
    } else {
        $lista = @($dane)
    }
    $wynik | Add-Member -NotePropertyName 'BrakPliku' -NotePropertyValue $false
    $wynik | Add-Member -NotePropertyName 'Lista' -NotePropertyValue $lista
    return $wynik
}


function Test-WpisTegoDodatku {
    param($Wpis)
    if ($null -eq $Wpis -or $null -eq $Wpis.identifier) {
        return $false
    }
    $identyfikator = [string]$Wpis.identifier.id
    if ([string]::IsNullOrWhiteSpace($identyfikator)) {
        return $false
    }
    return $identyfikator.Equals($IdentyfikatorDodatku, [System.StringComparison]::OrdinalIgnoreCase)
}


function Zapisz-ExtensionsJson {
    param([string]$SciezkaPliku, $Lista)
    $elementy = @()
    foreach ($wpis in @($Lista)) {
        if ($null -ne $wpis) {
            $elementy += $wpis
        }
    }
    if ($elementy.Count -eq 0) {
        $json = '[]'
    } elseif ($elementy.Count -eq 1) {
        $json = '[' + (ConvertTo-Json -InputObject $elementy[0] -Depth 20) + ']'
    } else {
        $json = ConvertTo-Json -InputObject $elementy -Depth 20
    }
    $katalog = Split-Path -Parent $SciezkaPliku
    if (-not (Test-Path -LiteralPath $katalog)) {
        New-Item -ItemType Directory -Path $katalog | Out-Null
    }
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($SciezkaPliku, $json + [Environment]::NewLine, $utf8)
}


function Nowy-WpisDodatku {
    param(
        [string]$WersjaTekst,
        [string]$NazwaKatalogu,
        [string]$SciezkaKatalogu,
        [string]$IdentyfikatorUuid,
        [string]$IdentyfikatorWydawcy,
        [string]$NazwaWydawcy,
        [string]$PlatformaMetadanych,
        [bool]$MaPrzedpremiere
    )
    $sciezkaUri = '/' + (([System.IO.Path]::GetFullPath($SciezkaKatalogu)) -replace '\\', '/')
    $epoch = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
    $znacznik = [long]([DateTime]::UtcNow.Subtract($epoch).TotalMilliseconds)
    $identyfikator = @{
        id   = $IdentyfikatorDodatku
        uuid = $IdentyfikatorUuid
    }
    $lokacja = @{
        '$mid' = 1
        path   = $sciezkaUri
        scheme = 'file'
    }
    $metadane = @{
        installedTimestamp   = $znacznik
        pinned               = $false
        source               = 'gallery'
        id                   = $IdentyfikatorUuid
        publisherId          = $IdentyfikatorWydawcy
        publisherDisplayName = $NazwaWydawcy
        targetPlatform       = $PlatformaMetadanych
        updated              = $false
        isPreReleaseVersion  = $false
        hasPreReleaseVersion = $MaPrzedpremiere
    }
    return @{
        identifier       = $identyfikator
        version          = $WersjaTekst
        location         = $lokacja
        relativeLocation = $NazwaKatalogu
        metadata         = $metadane
    }
}


function Usun-KatalogiInnychWersji {
    param([string]$SciezkaProfilu, [string]$NazwaKatalogu)
    $katalogi = Pobierz-KatalogiDodatku -SciezkaProfilu $SciezkaProfilu
    foreach ($katalog in @($katalogi)) {
        if ($null -eq $katalog) {
            continue
        }
        if ($katalog.Name -ne $NazwaKatalogu) {
            Remove-Item -LiteralPath $katalog.FullName -Recurse -Force
        }
    }
}


function Usun-DodatekZProfilu {
    param([string]$SciezkaProfilu)
    $plikJson = Join-Path (Join-Path $SciezkaProfilu '.vscode\extensions') 'extensions.json'
    $odczyt = Odczytaj-ExtensionsJson -SciezkaPliku $plikJson
    if (-not $odczyt.BrakPliku) {
        $zostale = @()
        $usunietoWpis = $false
        foreach ($wpis in @($odczyt.Lista)) {
            if (Test-WpisTegoDodatku $wpis) {
                $usunietoWpis = $true
            } else {
                $zostale += $wpis
            }
        }
        if ($usunietoWpis) {
            Zapisz-ExtensionsJson -SciezkaPliku $plikJson -Lista $zostale
        }
    }
    Usun-KatalogiInnychWersji -SciezkaProfilu $SciezkaProfilu -NazwaKatalogu ''
}


function Test-JsonAktualny {
    param($Lista, [string]$WersjaTekst, [string]$NazwaKatalogu)
    $trafione = @()
    foreach ($wpis in @($Lista)) {
        if (Test-WpisTegoDodatku $wpis) {
            $trafione += $wpis
        }
    }
    if ($trafione.Count -ne 1) {
        return $false
    }
    $jedyny = $trafione[0]
    if ([string]$jedyny.version -ne $WersjaTekst) {
        return $false
    }
    if ([string]$jedyny.relativeLocation -ne $NazwaKatalogu) {
        return $false
    }
    return $true
}


function Zastosuj-AktualizacjeWProfilu {
    param(
        $Profil,
        $WersjaObiektu,
        [string]$NazwaKatalogu,
        [string]$SciezkaVsix,
        [string]$IdentyfikatorUuid,
        [string]$IdentyfikatorWydawcy,
        [string]$NazwaWydawcy,
        [bool]$MaPrzedpremiere
    )
    $katalogRozszerzen = Join-Path $Profil.Sciezka '.vscode\extensions'
    $plikJson = Join-Path $katalogRozszerzen 'extensions.json'
    $katalogDocelowy = Join-Path $katalogRozszerzen $NazwaKatalogu
    $manifest = Join-Path $katalogDocelowy 'package.json'
    $odczyt = Odczytaj-ExtensionsJson -SciezkaPliku $plikJson
    $jsonAktualny = (-not $odczyt.BrakPliku) -and (Test-JsonAktualny -Lista $odczyt.Lista -WersjaTekst ([string]$WersjaObiektu.version) -NazwaKatalogu $NazwaKatalogu)
    $katalogi = @(Pobierz-KatalogiDodatku -SciezkaProfilu $Profil.Sciezka)
    $inne = $false
    foreach ($katalog in $katalogi) {
        if ($null -eq $katalog) {
            continue
        }
        if ($katalog.Name -ne $NazwaKatalogu) {
            $inne = $true
        }
    }
    $manifestOk = Test-Path -LiteralPath $manifest
    if ($manifestOk -and -not $inne -and $jsonAktualny) {
        return 'juz-aktualny'
    }
    if (-not $manifestOk) {
        if ([string]::IsNullOrWhiteSpace($SciezkaVsix)) {
            throw 'Brak paczki VSIX.'
        }
        if (Test-Path -LiteralPath $katalogDocelowy) {
            Remove-Item -LiteralPath $katalogDocelowy -Recurse -Force
        }
        New-Item -ItemType Directory -Path $katalogDocelowy | Out-Null
        try {
            Rozpakuj-ExtensionZVsix -SciezkaVsix $SciezkaVsix -KatalogDocelowy $katalogDocelowy
            if (-not (Test-Path -LiteralPath $manifest)) {
                throw 'W paczce VSIX nie ma katalogu extension.'
            }
        } catch {
            if (Test-Path -LiteralPath $katalogDocelowy) {
                Remove-Item -LiteralPath $katalogDocelowy -Recurse -Force -ErrorAction SilentlyContinue
            }
            throw
        }
    }
    if (-not $jsonAktualny) {
        $zostale = @()
        foreach ($wpis in @($odczyt.Lista)) {
            if (-not (Test-WpisTegoDodatku $wpis)) {
                $zostale += $wpis
            }
        }
        $zostale += Nowy-WpisDodatku -WersjaTekst ([string]$WersjaObiektu.version) -NazwaKatalogu $NazwaKatalogu -SciezkaKatalogu $katalogDocelowy -IdentyfikatorUuid $IdentyfikatorUuid -IdentyfikatorWydawcy $IdentyfikatorWydawcy -NazwaWydawcy $NazwaWydawcy -PlatformaMetadanych (Pobierz-PlatformeMetadanych $WersjaObiektu) -MaPrzedpremiere $MaPrzedpremiere
        Zapisz-ExtensionsJson -SciezkaPliku $plikJson -Lista $zostale
    }
    if ($inne) {
        Usun-KatalogiInnychWersji -SciezkaProfilu $Profil.Sciezka -NazwaKatalogu $NazwaKatalogu
    }
    return 'zaktualizowano'
}


function Dopisz-Dziennik {
    param([string]$Profil, [string]$Akcja, [string]$Szczegol)
    if (-not (Test-Path -LiteralPath $KatalogStanu)) {
        New-Item -ItemType Directory -Path $KatalogStanu | Out-Null
    }
    $linia = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $Profil + '  ' + $Akcja
    if (-not [string]::IsNullOrWhiteSpace($Szczegol)) {
        $linia = $linia + '  ' + (($Szczegol -replace '[\r\n]+', ' '))
    }
    $sciezka = Join-Path $KatalogStanu 'dziennik.log'
    $kodowanie = New-Object System.Text.UTF8Encoding $false
    if (-not (Test-Path -LiteralPath $sciezka)) {
        $kodowanie = New-Object System.Text.UTF8Encoding $true
    }
    [System.IO.File]::AppendAllText($sciezka, $linia + [Environment]::NewLine, $kodowanie)
}


try {
    $profileUzytkownikow = Pobierz-ProfileUzytkownikow
    $sesje = Pobierz-KluczeWlascicieli -NazwaProcesu 'explorer.exe'
    $blokady = Pobierz-KluczeWlascicieli -NazwaProcesu 'Code.exe'
    $doAktualizacji = @()
    foreach ($profil in @($profileUzytkownikow)) {
        if ($null -eq $profil) {
            continue
        }
        try {
            $katalogi = @(Pobierz-KatalogiDodatku -SciezkaProfilu $profil.Sciezka)
            if ($katalogi.Count -eq 0) {
                continue
            }
            $kluczKonta = Pobierz-KluczKonta -Sid $profil.Sid
            if ($blokady.ContainsKey($kluczKonta)) {
                Dopisz-Dziennik -Profil $profil.Sciezka -Akcja 'pominieto-code' -Szczegol 'Działa Code.exe, profil pominięty.'
                $KodWyjscia = 1
                continue
            }
            if (-not $sesje.ContainsKey($kluczKonta)) {
                Usun-DodatekZProfilu -SciezkaProfilu $profil.Sciezka
                Dopisz-Dziennik -Profil $profil.Sciezka -Akcja 'usunieto' -Szczegol 'Brak sesji explorer.exe.'
                continue
            }
            $doAktualizacji += $profil
        } catch {
            Dopisz-Dziennik -Profil $profil.Sciezka -Akcja 'blad' -Szczegol $_.Exception.Message
            $KodWyjscia = 1
        }
    }
    if (@($doAktualizacji).Count -gt 0) {
        $dodatek = Pobierz-DodatekZMarketplace
        $platforma = Pobierz-PlatformeDocelowa
        $wybrana = Wybierz-WersjeStabilna -Dodatek $dodatek -Platforma $platforma
        if ($null -eq $wybrana) {
            throw ('Brak stabilnej paczki dla platformy ' + $platforma + '.')
        }
        $nazwaKatalogu = Pobierz-NazweKatalogu -WersjaObiektu $wybrana
        $adresVsix = Pobierz-AdresVsix -WersjaObiektu $wybrana
        $trzebaPaczki = $false
        foreach ($profil in @($doAktualizacji)) {
            $manifest = Join-Path (Join-Path (Join-Path $profil.Sciezka '.vscode\extensions') $nazwaKatalogu) 'package.json'
            if (-not (Test-Path -LiteralPath $manifest)) {
                $trzebaPaczki = $true
            }
        }
        if ($trzebaPaczki) {
            if ([string]::IsNullOrWhiteSpace($adresVsix)) {
                throw 'Brak adresu paczki VSIX.'
            }
            $SciezkaPaczki = Pobierz-PlikVsix -Adres $adresVsix
        }
        $uuid = [string]$dodatek.extensionId
        $wydawcaId = [string]$dodatek.publisher.publisherId
        $wydawcaNazwa = [string]$dodatek.publisher.displayName
        if ([string]::IsNullOrWhiteSpace($uuid)) {
            throw 'Odpowiedź Marketplace nie zawiera extensionId.'
        }
        $maPrzedpremiere = Test-MaPrzedpremiere -Dodatek $dodatek
        foreach ($profil in @($doAktualizacji)) {
            try {
                $akcja = Zastosuj-AktualizacjeWProfilu -Profil $profil -WersjaObiektu $wybrana -NazwaKatalogu $nazwaKatalogu -SciezkaVsix $SciezkaPaczki -IdentyfikatorUuid $uuid -IdentyfikatorWydawcy $wydawcaId -NazwaWydawcy $wydawcaNazwa -MaPrzedpremiere $maPrzedpremiere
                Dopisz-Dziennik -Profil $profil.Sciezka -Akcja $akcja -Szczegol $nazwaKatalogu
            } catch {
                Dopisz-Dziennik -Profil $profil.Sciezka -Akcja 'blad' -Szczegol $_.Exception.Message
                $KodWyjscia = 1
            }
        }
    }
} catch {
    try {
        Dopisz-Dziennik -Profil '-' -Akcja 'blad' -Szczegol $_.Exception.Message
    } catch {
    }
    $KodWyjscia = 1
} finally {
    if (-not [string]::IsNullOrWhiteSpace($SciezkaPaczki) -and (Test-Path -LiteralPath $SciezkaPaczki)) {
        Remove-Item -LiteralPath $SciezkaPaczki -Force -ErrorAction SilentlyContinue
    }
}


exit $KodWyjscia
