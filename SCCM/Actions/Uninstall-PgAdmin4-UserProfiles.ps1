#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Odinstalowuje pgAdmin 4 zainstalowany w profilach użytkowników.

.DESCRIPTION
    Przeszukuje katalogi C:\Users\<użytkownik>\AppData\Local\Programs\pgAdmin 4\
    i uruchamia unins000.exe /VERYSILENT /NORESTART.
    Instalacje w Program Files i Program Files (x86) nie są ruszane.

.NOTES
    Uruchom w podniesionej sesji PowerShell (jako administrator).
#>

$usersRoot = Join-Path $env:SystemDrive 'Users'
$relativeInstallPath = 'AppData\Local\Programs\pgAdmin 4'
$uninstallerName = 'unins000.exe'
$uninstallerArgs = '/VERYSILENT /NORESTART'
$skippedProfiles = @('All Users', 'Default', 'Default User', 'Public')

$found = 0
$succeeded = 0
$failed = 0

$userProfiles = Get-ChildItem -LiteralPath $usersRoot -Directory -Force |
    Where-Object { $skippedProfiles -notcontains $_.Name }

foreach ($userProfile in $userProfiles) {
    $installDir = Join-Path $userProfile.FullName $relativeInstallPath
    $uninstaller = Join-Path $installDir $uninstallerName

    if (-not (Test-Path -LiteralPath $uninstaller)) {
        continue
    }

    $found++
    Write-Host "Znaleziono pgAdmin 4 w profilu '$($userProfile.Name)': $uninstaller"

    try {
        $process = Start-Process -FilePath $uninstaller `
            -ArgumentList $uninstallerArgs `
            -WorkingDirectory $installDir `
            -Wait -PassThru

        if ($process.ExitCode -eq 0) {
            Write-Host "Deinstalacja zakończona dla profilu '$($userProfile.Name)'."
            $succeeded++
        }
        else {
            Write-Warning "Deinstalator zwrócił kod $($process.ExitCode) dla profilu '$($userProfile.Name)'."
            $failed++
        }
    }
    catch {
        Write-Warning "Błąd deinstalacji w profilu '$($userProfile.Name)': $($_.Exception.Message)"
        $failed++
    }
}

if ($found -eq 0) {
    Write-Host 'Nie znaleziono instalacji pgAdmin 4 w profilach użytkowników.'
}
else {
    Write-Host "Podsumowanie: znaleziono $found, odinstalowano $succeeded, błędy $failed."
}
