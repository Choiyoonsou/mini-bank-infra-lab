#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Creates the lab VMs defined in config.ps1 (Gen2, static memory, disks on D:).
  Existing VMs with the same name are skipped, never modified or deleted.

.EXAMPLE
  .\02-create-vms.ps1 -UbuntuIso D:\homelab\iso\ubuntu-24.04-live-server-amd64.iso `
                      -ProxmoxIso D:\homelab\iso\proxmox-ve.iso -Start
#>
param(
    [Parameter(Mandatory = $true)][string]$UbuntuIso,
    [Parameter(Mandatory = $true)][string]$ProxmoxIso,
    [switch]$Start
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\config.ps1"

foreach ($iso in $UbuntuIso, $ProxmoxIso) {
    if (-not (Test-Path $iso)) { throw "ISO not found: $iso" }
}
if (-not (Get-VMSwitch -Name $Lab.SwitchName -ErrorAction SilentlyContinue)) {
    throw "Switch $($Lab.SwitchName) not found. Run .\01-network.ps1 first."
}

$vmRoot  = Join-Path $Lab.Root 'vms'
$vhdRoot = Join-Path $Lab.Root 'vhds'

foreach ($vm in $LabVMs) {
    $name = $vm.Name
    if (Get-VM -Name $name -ErrorAction SilentlyContinue) {
        Write-Host "[skip] $name already exists" -ForegroundColor Yellow
        continue
    }

    $vhdPath = Join-Path $vhdRoot "$name.vhdx"
    if (Test-Path $vhdPath) { throw "Disk already exists but VM does not: $vhdPath (remove it or rename)" }

    # Installers need more RAM than the running system; 03-post-install.ps1 lowers it again.
    $memGB = if ($vm.InstallMemoryGB) { $vm.InstallMemoryGB } else { $vm.MemoryGB }
    New-VM -Name $name -Generation 2 `
        -MemoryStartupBytes ([int64]$memGB * 1GB) `
        -NewVHDPath $vhdPath -NewVHDSizeBytes ([int64]$vm.DiskGB * 1GB) `
        -Path $vmRoot -SwitchName $Lab.SwitchName | Out-Null

    Set-VMMemory    -VMName $name -DynamicMemoryEnabled $false
    Set-VMProcessor -VMName $name -Count $vm.CPU

    if ($vm.NestedVirt) {
        # Proxmox runs KVM guests inside this VM.
        Set-VMProcessor -VMName $name -ExposeVirtualizationExtensions $true
        # Proxmox bridges (vmbr0) send frames with the guests' MACs.
        Get-VMNetworkAdapter -VMName $name | Set-VMNetworkAdapter -MacAddressSpoofing On
    }

    if ($vm.SecureBootTemplate) {
        Set-VMFirmware -VMName $name -EnableSecureBoot On -SecureBootTemplate $vm.SecureBootTemplate
    } else {
        Set-VMFirmware -VMName $name -EnableSecureBoot Off
    }

    $iso = if ($vm.Iso -eq 'Ubuntu') { $UbuntuIso } else { $ProxmoxIso }
    $dvd = Add-VMDvdDrive -VMName $name -Path $iso -Passthru
    Set-VMFirmware -VMName $name -FirstBootDevice $dvd

    # Optional cloud-init seed (autoinstall/make_seed.py) -> unattended Ubuntu install
    $seed = Join-Path $Lab.Root "iso\seed-$name.iso"
    if (Test-Path $seed) {
        Add-VMDvdDrive -VMName $name -Path $seed
        Write-Host "  + autoinstall seed $seed"
    }

    # ShutDown instead of Save: Save writes a RAM-sized file to disk on host shutdown.
    Set-VM -Name $name -AutomaticCheckpointsEnabled $false `
        -AutomaticStartAction Nothing -AutomaticStopAction ShutDown `
        -Notes ("{0} | ip={1}" -f $vm.Role, $vm.Ip)

    Write-Host ("[created] {0,-11} {1} GB RAM, {2} vCPU, {3} GB disk, ip {4}" -f $name, $vm.MemoryGB, $vm.CPU, $vm.DiskGB, $vm.Ip) -ForegroundColor Green

    if ($Start) { Start-VM -Name $name }
}

Write-Host ''
Write-Host 'Open Hyper-V Manager (or vmconnect localhost <name>) to run each installer.' -ForegroundColor Green
Write-Host 'Use the static IPs above, gateway 10.10.0.1, DNS 1.1.1.1. See README step 2.'
