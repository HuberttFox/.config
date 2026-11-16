#requires -Version 5.1
# Windows bootstrap managed block. Keep user customizations outside markers.
if (Get-Command starship -ErrorAction SilentlyContinue) {
    Invoke-Expression (& starship init powershell)
}
if (Get-Command zoxide -ErrorAction SilentlyContinue) {
    Invoke-Expression (& { (zoxide init powershell | Out-String) })
}
# Cosmetic PSReadLine settings must never stop the profile from loading. The
# guarded block covers two real cases: older PSReadLine builds lack
# -PredictionSource (a hard binding error -ErrorAction cannot suppress), and any
# host without virtual terminal support rejects the suggestion feature.
try {
    Set-PSReadLineOption -EditMode Windows -ErrorAction Stop
    if ((Get-Command Set-PSReadLineOption).Parameters.ContainsKey('PredictionSource')) {
        Set-PSReadLineOption -PredictionSource History -ErrorAction Stop
    }
} catch {
}
