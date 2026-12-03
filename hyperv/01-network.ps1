#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Creates an isolated lab network: Hyper-V internal switch + host gateway IP + WinNAT.
  Idempotent: safe to run again.

  10.10.0.0/24
    10.10.0.1    Windows host (gateway; also WSL when networkingMode=mirrored)
    10.10.0.11   legacy-web
    10.10.0.12   legacy-db
    10.10.0.20   pve (Proxmox VE web UI: https://10.10.0.20:8006)
    10.10.0.31+  guests inside Proxmox
    10.10.0.50   temporary restore-test VM
#>
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\config.ps1"

# 1. Internal switch
if (-not (Get-VMSwitch -Name $Lab.SwitchName -ErrorAction SilentlyContinue)) {
    New-VMSwitch -Name $Lab.SwitchName -SwitchType Internal | Out-Null
    Write-Host "Created switch $($Lab.SwitchName)"
} else {
    Write-Host "Switch $($Lab.SwitchName) already exists"
}

# 2. Gateway IP on the host vNIC
$ifAlias = "vEthernet ($($Lab.SwitchName))"
$hasIp = Get-NetIPAddress -InterfaceAlias $ifAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -eq $Lab.GatewayIP }
if (-not $hasIp) {
    New-NetIPAddress -InterfaceAlias $ifAlias -IPAddress $Lab.GatewayIP -PrefixLength $Lab.PrefixLength | Out-Null
    Write-Host "Assigned $($Lab.GatewayIP)/$($Lab.PrefixLength) to $ifAlias"
} else {
    Write-Host "$ifAlias already has $($Lab.GatewayIP)"
}

# 3. NAT so VMs can reach the internet (apt, ISO mirrors)
$nat = Get-NetNat -Name $Lab.NatName -ErrorAction SilentlyContinue
if (-not $nat) {
    $other = Get-NetNat -ErrorAction SilentlyContinue
    if ($other) {
        throw ("Another NetNat exists ({0}). Remove it or reuse its prefix; Windows allows only one." -f (($other | ForEach-Object { $_.Name }) -join ', '))
    }
    New-NetNat -Name $Lab.NatName -InternalIPInterfaceAddressPrefix $Lab.NatPrefix | Out-Null
    Write-Host "Created NAT $($Lab.NatName) for $($Lab.NatPrefix)"
} else {
    Write-Host "NAT $($Lab.NatName) already exists"
}

Write-Host ''
Write-Host 'Network ready. Next: .\02-create-vms.ps1 -UbuntuIso <path> -ProxmoxIso <path>' -ForegroundColor Green
