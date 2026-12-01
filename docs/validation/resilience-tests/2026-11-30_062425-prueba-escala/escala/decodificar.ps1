param([string]$Comun, [string]$Pcap, [string]$Csv)
. $Comun
$d = Lecturas-De-Pcap $Pcap 8080
$d.lecturas | Export-Csv -LiteralPath $Csv -NoTypeInformation -Encoding UTF8
"lecturas $($d.lecturas.Count), problemas $($d.problemas.Count), tramas $($d.tramas), tshark: $($d.tshark)"