#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory
$domain = (Get-ADDomain).DNSRoot
$serverName = "$env:COMPUTERNAME.$domain"
$config = @(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.IPv4Address })
if ($config.Count -ne 1 -or @($config[0].IPv4Address).Count -ne 1) {
    throw 'Expected one LAN adapter with a single IPv4 address and default gateway.'
}
$address = $config[0].IPv4Address
$server = [ipaddress]$address.IPAddress
$gateway = [ipaddress]$config[0].IPv4DefaultGateway.NextHop
$prefix = $address.PrefixLength
function Get-NetworkBytes([ipaddress]$ip, [byte[]]$mask) {
    $bytes = $ip.GetAddressBytes()
    for ($i = 0; $i -lt 4; $i++) { $bytes[$i] = $bytes[$i] -band $mask[$i] }
    return $bytes
}
[byte[]]$mask = foreach ($i in 0..3) {
    $bits = [Math]::Min(8, [Math]::Max(0, $prefix - 8 * $i))
    256 - [Math]::Pow(2, 8 - $bits)
}
$maskText = $mask -join '.'
$scope = (Get-NetworkBytes $server $mask) -join '.'
Write-Host "Domain $domain | Server $server | Router $gateway | Network $scope/$prefix"
$start = [ipaddress](Read-Host 'First DHCP pool address')
$end = [ipaddress](Read-Host 'Last DHCP pool address')
foreach ($ip in @($start,$end)) {
    if ($ip.AddressFamily -ne 'InterNetwork' -or ((Get-NetworkBytes $ip $mask) -join '.') -ne $scope) {
        throw 'Both endpoints must be IPv4 addresses on the server LAN.'
    }
}
# Addresses assigned statically must be outside the pool or covered by exclusions.
$existing = Get-DhcpServerv4Scope | Where-Object { $_.ScopeId.ToString() -eq $scope }
if ($existing -and ($existing.StartRange.ToString() -ne $start.ToString() -or $existing.EndRange.ToString() -ne $end.ToString())) {
    throw 'An existing scope has different endpoints. Check it before continuing.'
}
if (-not $existing) {
    Add-DhcpServerv4Scope -Name 'LAN' -StartRange $start -EndRange $end -SubnetMask $maskText -State Inactive
}
Write-Host 'Exclude all static addresses inside the pool, including the router and server if applicable.'
while ($first = Read-Host 'First excluded address (Enter when finished)') {
    $last = Read-Host 'Last excluded address (Enter for one address)'
    if (-not $last) { $last = $first }
    $match = Get-DhcpServerv4ExclusionRange -ScopeId $scope | Where-Object {
        $_.StartRange.ToString() -eq $first -and $_.EndRange.ToString() -eq $last
    }
    if (-not $match) { Add-DhcpServerv4ExclusionRange -ScopeId $scope -StartRange $first -EndRange $last }
}
Set-DhcpServerv4OptionValue -ScopeId $scope -Router $gateway -DnsServer $server -DnsDomain $domain
if (-not (Get-DhcpServerInDC | Where-Object { $_.DnsName -eq $serverName -and $_.IPAddress.ToString() -eq $server.ToString() })) {
    Add-DhcpServerInDC -DnsName $serverName -IPAddress $server
}
$forwarder = Read-Host 'Upstream DNS forwarder (Lab 2 uses 8.8.8.8, Enter to keep current)'
if ($forwarder) { Set-DnsServerForwarder -IPAddress ([ipaddress]$forwarder) }
Set-DhcpServerv4Scope -ScopeId $scope -State Active
Restart-Service DHCPServer
$user = Read-Host 'Domain sign-in username (practice example DUser)'
if (-not (Get-ADUser -Filter { SamAccountName -eq $user })) {
    $password = Read-Host "Password for $user" -AsSecureString
    New-ADUser -Name $user -SamAccountName $user -UserPrincipalName "$user@$domain" -AccountPassword $password -Enabled $true
}
Get-DhcpServerInDC
Get-DhcpServerv4Scope
Get-DhcpServerv4OptionValue -ScopeId $scope
Get-ADUser -Identity $user | Select-Object SamAccountName,Enabled
