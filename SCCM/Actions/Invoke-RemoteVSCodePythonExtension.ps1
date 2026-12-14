<#
Skrypt dla Windows PowerShell 5.1.
Administrator uruchamia go na swojej stacji, nie jako program SCCM.
Dla każdego komputera kopiuje skrypt instalacji przez udział administracyjny i uruchamia go przez WinRM.
Kod wyjścia 0 tylko wtedy, gdy każdy komputer zakończył się kodem 0.
#>

<#
Plik tekstowy: jedna nazwa komputera w wierszu. Puste wiersze są pomijane.
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$SciezkaListy,
    [System.Management.Automation.PSCredential]$Credential
)


<#
Skrypt instalacji musi leżeć obok tego pliku. Zdalnie kopiowany jest właśnie ten plik.
Poświadczenia: bieżące konto (Kerberos) albo parametr -Credential, także do udziału C$.
#>

$SciezkaInstalacji = Join-Path $PSScriptRoot 'Install-VSCodePythonExtension.ps1'
$NazwaSkryptuZdalnego = 'Install-VSCodePythonExtension.ps1'


$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $SciezkaInstalacji)) {
    Write-Output 'Błąd: brak pliku Install-VSCodePythonExtension.ps1 obok tego skryptu.'
    exit 1
}

if (-not (Test-Path -LiteralPath $SciezkaListy)) {
    Write-Output 'Błąd: nie ma pliku listy komputerów.'
    exit 1
}

$udane = 0
$bledy = 0
$liczba = 0
$wiersze = @(Get-Content -LiteralPath $SciezkaListy)


<#
Bypass, bo kopiowany skrypt nie jest podpisany. Tu zmień, jeśli zasady wykonania mają zostać domyślne.
Na komputerze docelowym instalacja startuje osobny powershell.exe, żeby wrócił jego kod wyjścia.
#>

foreach ($wiersz in $wiersze) {
    if ([string]::IsNullOrWhiteSpace($wiersz)) {
        continue
    }
    $komputer = $wiersz.Trim().TrimStart([char]0xFEFF)
    if ([string]::IsNullOrWhiteSpace($komputer)) {
        continue
    }
    $liczba = $liczba + 1
    $dyskPodlaczony = $false
    try {
        $uzywaPoswiadczen = $PSBoundParameters.ContainsKey('Credential') -and $null -ne $Credential
        if (Get-PSDrive -Name 'VscPyExt' -ErrorAction SilentlyContinue) {
            Remove-PSDrive -Name 'VscPyExt' -Force -ErrorAction SilentlyContinue
        }
        if ($uzywaPoswiadczen) {
            New-PSDrive -Name 'VscPyExt' -PSProvider FileSystem -Root ('\\' + $komputer + '\C$') -Credential $Credential | Out-Null
            $dyskPodlaczony = $true
            $katalogZdalny = 'VscPyExt:\ProgramData\VSCodePythonExtension'
        } else {
            $katalogZdalny = '\\' + $komputer + '\C$\ProgramData\VSCodePythonExtension'
        }
        if (-not (Test-Path -LiteralPath $katalogZdalny)) {
            New-Item -ItemType Directory -Path $katalogZdalny | Out-Null
        }
        Copy-Item -LiteralPath $SciezkaInstalacji -Destination (Join-Path $katalogZdalny $NazwaSkryptuZdalnego) -Force
        $wywolanie = @{
            ComputerName = $komputer
            ScriptBlock  = {
                & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File 'C:\ProgramData\VSCodePythonExtension\Install-VSCodePythonExtension.ps1'
                $LASTEXITCODE
            }
            ErrorAction  = 'Stop'
        }
        if ($uzywaPoswiadczen) {
            $wywolanie.Credential = $Credential
        }
        $zwrot = @(Invoke-Command @wywolanie)
        if ($zwrot.Count -eq 0 -or $null -eq $zwrot[$zwrot.Count - 1]) {
            throw 'Brak kodu wyjścia skryptu instalacji.'
        }
        $kod = [int]$zwrot[$zwrot.Count - 1]
        if ($kod -eq 0) {
            Write-Output ($komputer + ': udało się')
            $udane = $udane + 1
        } else {
            Write-Output ($komputer + ': błąd (kod ' + $kod + ')')
            $bledy = $bledy + 1
        }
    } catch {
        $komunikat = $_.Exception.Message -replace '[\r\n]+', ' '
        Write-Output ($komputer + ': błąd (' + $komunikat + ')')
        $bledy = $bledy + 1
    } finally {
        if ($dyskPodlaczony) {
            Remove-PSDrive -Name 'VscPyExt' -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($liczba -eq 0) {
    Write-Output 'Podsumowanie: brak komputerów na liście.'
    exit 0
}

Write-Output ('Podsumowanie: udało się ' + $udane + ', błąd ' + $bledy)
if ($bledy -gt 0) {
    exit 1
}

exit 0
