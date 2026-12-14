#Requires -Version 5.1

<# Wersja wtyczki ms-python.python, która ma zostać. Starszy folder jest usuwany. Uzupełnij przed wdrożeniem pakietu SCCM, na przykład 2025.6.1. #>

$WersjaAktualna = '2026.14.0'


$ErrorActionPreference = 'Stop'


function Get-SkladnikiWersji {
    param(
        [string]$Tekst
    )

    if ([string]::IsNullOrWhiteSpace($Tekst)) {
        return $null
    }

    $tekst = $Tekst.Trim()
    if ($tekst -notmatch '^\d+\.\d+(?:\.\d+){0,2}$') {
        return $null
    }

    $skladniki = @()
    foreach ($czesc in $tekst.Split('.')) {
        $liczba = 0
        if (-not [int]::TryParse($czesc, [ref]$liczba)) {
            return $null
        }

        $skladniki += $liczba
    }

    return ,$skladniki
}


function Compare-SkladnikiWersji {
    param(
        [int[]]$WersjaFolderu,
        [int[]]$WersjaDocelowa
    )

    $ile = $WersjaFolderu.Count
    if ($WersjaDocelowa.Count -gt $ile) {
        $ile = $WersjaDocelowa.Count
    }

    for ($i = 0; $i -lt $ile; $i++) {
        $lewy = 0
        if ($i -lt $WersjaFolderu.Count) {
            $lewy = $WersjaFolderu[$i]
        }

        $prawy = 0
        if ($i -lt $WersjaDocelowa.Count) {
            $prawy = $WersjaDocelowa[$i]
        }

        if ($lewy -lt $prawy) {
            return -1
        }

        if ($lewy -gt $prawy) {
            return 1
        }
    }

    return 0
}


function Get-WersjaZNazwyFolderuWtyczki {
    param(
        [string]$NazwaFolderu
    )

    if ($NazwaFolderu -match '^ms-python\.python-(\d+\.\d+(?:\.\d+){0,2})(?:-.+)?$') {
        return $Matches[1]
    }

    return $null
}


function Get-ProfileUzytkownikow {
    param(
        [string]$KatalogUzytkownikow
    )

    $nazwyPomijane = @(
        'Public',
        'Default',
        'Default User',
        'All Users',
        'WDAGUtilityAccount',
        'defaultuser0'
    )


    <# Pomiń profil systemowy i punkt ponownej analizy, żeby nie usuwać plików przez dowiązanie. #>

    foreach ($katalog in @(Get-ChildItem -LiteralPath $KatalogUzytkownikow -Directory -ErrorAction Stop)) {
        if ($nazwyPomijane -contains $katalog.Name) {
            continue
        }

        if ((($katalog.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            continue
        }

        $katalog
    }
}


function Remove-StareFolderyWtyczkiMsPython {
    param(
        [string]$Wersja,
        [string]$KatalogUzytkownikow
    )

    $script:KodZakonczenia = 2
    $skladnikiAktualne = Get-SkladnikiWersji -Tekst $Wersja
    if ($null -eq $skladnikiAktualne) {
        Write-Error -Message 'Wersja w skrypcie jest pusta albo niepoprawna. Nic nie usunięto.' -ErrorAction Continue
        return
    }


    $usuniete = 0
    $zostawione = 0
    $pominiete = 0
    $bledy = 0

    foreach ($profil in @(Get-ProfileUzytkownikow -KatalogUzytkownikow $KatalogUzytkownikow)) {
        $katalogVscode = Join-Path -Path $profil.FullName -ChildPath '.vscode'
        $katalogRozszerzen = Join-Path -Path $katalogVscode -ChildPath 'extensions'
        if (-not (Test-Path -LiteralPath $katalogRozszerzen -PathType Container)) {
            continue
        }

        try {
            $foldery = @(Get-ChildItem -LiteralPath $katalogRozszerzen -Directory -ErrorAction Stop)
        }
        catch {
            $bledy++
            Write-Output ("Profil {0}: nie udało się odczytać katalogu rozszerzeń. {1}" -f $profil.Name, $_.Exception.Message)
            continue
        }

        foreach ($folder in $foldery) {
            if ($folder.Name -notlike 'ms-python.python-*') {
                continue
            }

            $wersjaTekst = Get-WersjaZNazwyFolderuWtyczki -NazwaFolderu $folder.Name
            $skladnikiFolderu = $null
            if ($wersjaTekst) {
                $skladnikiFolderu = Get-SkladnikiWersji -Tekst $wersjaTekst
            }

            if ($null -eq $skladnikiFolderu) {
                <# Katalog bez czytelnego numeru zostaje. #>

                $pominiete++
                Write-Output ("Profil {0}: pominięto {1} (nieczytelny numer wersji)." -f $profil.Name, $folder.Name)
                continue
            }


            $porownanie = Compare-SkladnikiWersji -WersjaFolderu $skladnikiFolderu -WersjaDocelowa $skladnikiAktualne
            if ($porownanie -lt 0) {
                try {
                    Remove-Item -LiteralPath $folder.FullName -Recurse -Force -ErrorAction Stop
                    $usuniete++
                    Write-Output ("Profil {0}: usunięto {1}." -f $profil.Name, $folder.Name)
                }
                catch {
                    $bledy++
                    Write-Output ("Profil {0}: nie usunięto {1}. {2}" -f $profil.Name, $folder.Name, $_.Exception.Message)
                }

                continue
            }

            $zostawione++
            if ($porownanie -eq 0) {
                Write-Output ("Profil {0}: zostawiono {1} (wersja aktualna)." -f $profil.Name, $folder.Name)
            }
            else {
                Write-Output ("Profil {0}: zostawiono {1} (wersja nowsza)." -f $profil.Name, $folder.Name)
            }
        }
    }


    Write-Output ("Podsumowanie: usunięto {0}, zostawiono {1}, pominięto {2}, błędy {3}." -f $usuniete, $zostawione, $pominiete, $bledy)
    if ($bledy -gt 0) {
        $script:KodZakonczenia = 1
        return
    }

    $script:KodZakonczenia = 0
}


if ($MyInvocation.InvocationName -ne '.') {
    <# Bez tokenu administratora nie usuwaj niczego. Konto SYSTEM i podwyższony administrator przechodzą. #>

    $tozsamosc = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $uprawnienia = New-Object -TypeName System.Security.Principal.WindowsPrincipal -ArgumentList $tozsamosc
    if (-not $uprawnienia.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Error -Message 'Brak uprawnień administratora. Nic nie usunięto.' -ErrorAction Continue
        exit 3
    }


    $katalogUzytkownikow = Join-Path -Path $env:SystemDrive -ChildPath 'Users'
    Remove-StareFolderyWtyczkiMsPython -Wersja $WersjaAktualna -KatalogUzytkownikow $katalogUzytkownikow
    exit $KodZakonczenia
}
