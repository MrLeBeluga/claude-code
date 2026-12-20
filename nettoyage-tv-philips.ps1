# Nettoyage TV Philips (Android TV / Google TV) via ADB - desactivation reversible
# Usage :  powershell -ExecutionPolicy Bypass -File .\nettoyage-tv-philips.ps1 -IP 192.168.1.50
#          (optionnel) -Extra "paquet1","paquet2"  pour ajouter des paquets "douteux" choisis
param(
    [Parameter(Mandatory = $true)][string]$IP,
    [string[]]$Extra = @()
)
$ErrorActionPreference = "Stop"
$Cible = "$($IP):5555"
$Dossier = Split-Path -Parent $MyInvocation.MyCommand.Path
$Stamp = Get-Date -Format "yyyy-MM-dd_HH-mm"

# ---------- 1. Trouver adb.exe ----------
$adb = (Get-Command adb.exe -ErrorAction SilentlyContinue).Source
if (-not $adb) {
    $candidats = @(
        "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
        "C:\platform-tools\adb.exe",
        "C:\Android\platform-tools\adb.exe",
        "$env:USERPROFILE\platform-tools\adb.exe",
        "$env:USERPROFILE\Downloads\platform-tools\adb.exe",
        "$env:USERPROFILE\Desktop\platform-tools\adb.exe",
        "C:\Program Files\platform-tools\adb.exe",
        "C:\Program Files (x86)\platform-tools\adb.exe"
    )
    $adb = $candidats | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $adb) {
    Write-Host "Recherche de adb.exe sur C:\ (peut prendre une minute)..."
    $adb = Get-ChildItem C:\ -Filter adb.exe -Recurse -ErrorAction SilentlyContinue |
           Select-Object -First 1 -ExpandProperty FullName
}
if (-not $adb) { Write-Host "adb.exe INTROUVABLE. Installe platform-tools ou passe son dossier dans le PATH." -ForegroundColor Red; exit 1 }
Write-Host "adb trouve : $adb" -ForegroundColor Green

# ---------- 2. Connexion ----------
& $adb connect $Cible
Write-Host ">>> Valide la demande de debogage sur la TV (coche 'Toujours autoriser'), puis attends..." -ForegroundColor Yellow
$ok = $false
for ($i = 0; $i -lt 30; $i++) {
    $etat = (& $adb devices) -match [regex]::Escape($Cible)
    if ($etat -match "\bdevice$") { $ok = $true; break }
    Start-Sleep -Seconds 2
    if ($etat -match "offline|unauthorized") { continue }
    & $adb connect $Cible | Out-Null
}
if (-not $ok) { Write-Host "TV non autorisee / injoignable sur $Cible." -ForegroundColor Red; exit 1 }
Write-Host "Connecte a $Cible" -ForegroundColor Green

# ---------- 3. Liste des paquets ----------
$paquets = (& $adb -s $Cible shell pm list packages) -replace '^package:', '' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object
$paquets | Set-Content "$Dossier\tv-paquets-$Stamp.txt" -Encoding UTF8

# ---------- 4. Classement ----------
# INUTILES : pubs, recommandations, jeux, promo (liste volontairement prudente)
$inutilesConnus = @(
    "com.google.android.tvrecommendations",
    "com.google.android.leanbacklauncher.recommendations",
    "com.google.android.play.games",
    "com.google.android.videos",
    "com.google.android.music",
    "com.google.android.tvtutorials",
    "com.google.android.apps.mediashell.promo"
)
# A GARDER : systeme, launcher, reseau, HDMI/CEC, image/son, Play Store, YouTube, mises a jour
$garderMotifs = @(
    '^android$', '^com\.android\.', '^org\.droidtv\.', '^com\.philips\.', '^com\.tpvision\.', '^com\.mediatek\.',
    '^com\.google\.android\.gms', '^com\.google\.android\.gsf', '^com\.google\.android\.vending$',
    '^com\.google\.android\.youtube\.tv$', '^com\.google\.android\.tvlauncher', '^com\.google\.android\.apps\.tv\.launcherx',
    '^com\.google\.android\.leanbacklauncher$', '^com\.google\.android\.tv$', '^com\.google\.android\.tv\.remote',
    '^com\.google\.android\.katniss', '^com\.google\.android\.webview', '^com\.google\.android\.configupdater',
    '^com\.google\.android\.tungsten', '^com\.google\.android\.setupwraith', '^com\.google\.android\.tvsetup',
    '^com\.google\.android\.packageinstaller', '^com\.google\.android\.permissioncontroller',
    '^com\.google\.android\.ext\.', '^com\.google\.android\.networkstack', '^com\.google\.android\.modulemetadata',
    '^com\.google\.android\.tv\.frameworkpackagestubs', '^com\.google\.android\.backdrop', '^com\.google\.android\.apps\.tv\.'
)

$inutiles = @(); $garder = @(); $douteux = @()
foreach ($p in $paquets) {
    if ($inutilesConnus -contains $p) { $inutiles += $p; continue }
    if ($garderMotifs | Where-Object { $p -match $_ }) { $garder += $p; continue }
    $douteux += $p   # applis tierces (Netflix, Prime, jeux, Kids...) et inconnus -> a toi de decider
}
foreach ($e in $Extra) { if ($paquets -contains $e -and $inutiles -notcontains $e) { $inutiles += $e } }

Write-Host "`n===== A GARDER ($($garder.Count)) =====" -ForegroundColor Green
$garder | ForEach-Object { "  $_" }
Write-Host "`n===== DOUTEUX ($($douteux.Count)) - NON touches =====" -ForegroundColor Yellow
$douteux | ForEach-Object { "  $_" }
Write-Host "`n===== INUTILES ($($inutiles.Count)) - seront desactives =====" -ForegroundColor Red
$inutiles | ForEach-Object { "  $_" }

if ($inutiles.Count -eq 0) { Write-Host "Rien a desactiver."; exit 0 }

# ---------- 5. Accord puis desactivation une par une ----------
$rep = Read-Host "`nTape OUI pour desactiver les $($inutiles.Count) paquets INUTILES ci-dessus"
if ($rep -ne "OUI") { Write-Host "Annule. Rien n'a ete modifie."; exit 0 }

$desactives = @(); $echecs = @()
foreach ($p in $inutiles) {
    $out = & $adb -s $Cible shell pm disable-user --user 0 $p 2>&1
    if ("$out" -match "disabled") { $desactives += $p; Write-Host "OK     $p" -ForegroundColor Green }
    else { $echecs += "$p  ->  $out"; Write-Host "ECHEC  $p : $out" -ForegroundColor Red }
}

# ---------- 6. Journal ----------
$journal = "$Dossier\tv-desactives-$Stamp.txt"
$lignes = @(
    "Nettoyage TV Philips - $(Get-Date -Format 'dd/MM/yyyy HH:mm')",
    "IP de la TV : $IP   (cible ADB : $Cible)",
    "adb utilise : $adb",
    "",
    "=== Paquets desactives ($($desactives.Count)) ===",
    $desactives,
    "",
    "=== Echecs ($($echecs.Count)) ===",
    $echecs,
    "",
    "=== Pour TOUT reactiver (PowerShell) ===",
    "& `"$adb`" connect $Cible",
    ('"' + ($desactives -join '","') + '" | ForEach-Object { & "' + $adb + '" -s ' + $Cible + ' shell pm enable $_ }'),
    "",
    "=== Ou un par un ===",
    ($desactives | ForEach-Object { "adb -s $Cible shell pm enable $_" })
)
$lignes | Set-Content $journal -Encoding UTF8
Write-Host "`nJournal enregistre : $journal" -ForegroundColor Cyan
