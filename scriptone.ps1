#Requires -RunAsAdministrator
param(
    [string]$DomainName = 'aa9127.com',
    [string]$NetBIOSName = 'AA9127'
)
$ErrorActionPreference = 'Stop'
if ((Get-CimInstance Win32_ComputerSystem).DomainRole -ge 4) {
    throw 'This server is already a domain controller. Check its domain before continuing.'
}
Get-NetIPConfiguration | Format-List InterfaceAlias,IPv4Address,IPv4DefaultGateway
Write-Host "Server: $env:COMPUTERNAME   New domain: $DomainName   Short name: $NetBIOSName"
if ((Read-Host 'Verify final hostname, static IPv4 and gateway. Type YES to promote') -ne 'YES') { return }
$result = Install-WindowsFeature AD-Domain-Services,DNS,DHCP -IncludeManagementTools
if (-not $result.Success) { throw 'Role installation failed.' }
$password = Read-Host 'Enter Directory Services Restore Mode password' -AsSecureString
Install-ADDSForest -DomainName $DomainName -DomainNetbiosName $NetBIOSName -SafeModeAdministratorPassword $password -InstallDNS -Force
