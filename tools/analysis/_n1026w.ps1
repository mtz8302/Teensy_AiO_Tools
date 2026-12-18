# Ist der Knicklenker-Modus aktiv, und liefert er plausible Werte? (nur Spalten, kein Code)
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
foreach ($f in Get-ChildItem -Path $Root -File -Filter "2026-10-26*" | Sort-Object Name){
  $d = Read-HrLog $f.FullName
  if ($null -eq $d.veh_type){ "{0}: keine veh_type-Spalte" -f $f.Name; continue }
  $vt=@{}; for($i=0;$i -lt $d.n;$i++){ $k=[int]$d.veh_type[$i]; $vt[$k]=1+$vt[$k] }
  $ah=@($d.art_half | Where-Object { -not [double]::IsNaN($_) })
  $al=@($d.ant_lead | Where-Object { -not [double]::IsNaN($_) })
  $nz=@($ah | Where-Object { [math]::Abs($_) -gt 0.01 }).Count
  $aaz=@($ah | ForEach-Object { [math]::Abs($_) } | Sort-Object)
  $aal=@($al | ForEach-Object { [math]::Abs($_) } | Sort-Object)
  "{0,-42} veh_type {1}  |art_half| p50 {2,5:N2} p90 {3,5:N2} max {4,5:N2} ({5} Frames != 0) | |ant_lead| p90 {6,5:N2}" -f `
    $f.Name.Substring(0,[math]::Min(42,$f.Name.Length)),
    (($vt.Keys | Sort-Object | ForEach-Object { "$_($($vt[$_]))" }) -join ','),
    (Pct $aaz 0.5),(Pct $aaz 0.9),$(if($aaz.Count){$aaz[-1]}else{0}),$nz,(Pct $aal 0.9)
}
