#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Checks that this PC can run the lab and creates the folder layout under D:\homelab.
  Read-only except for creating empty folders.
#>
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\config.ps1"

$problems = 0
function Write-Check([string]$Name, [bool]$Ok, [string]$Detail, [switch]$Soft) {
    # -Soft: report as WARN and keep going (e.g. RAM can be freed later by closing apps)
    $tag   = if ($Ok) { '[ OK ]' } elseif ($Soft) { '[WARN]' } else { '[FAIL]' }
    $color = if ($Ok) { 'Green' }  elseif ($Soft) { 'Yellow' } else { 'Red' }
    Write-Host ("{0} {1,-28} {2}" -f $tag, $Name, $Detail) -ForegroundColor $color
    if (-not $Ok -and -not $Soft) { $script:problems++ }
}

# 1. Hyper-V
$hv = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All
Write-Check 'Hyper-V feature' ($hv.State -eq 'Enabled') $hv.State
Write-Check 'Hyper-V PowerShell module' ([bool](Get-Module -ListAvailable -Name Hyper-V)) ''

# 2. CPU virtualization
$cpu = Get-CimInstance Win32_Processor
Write-Check 'CPU virtualization' ([bool]$cpu.VirtualizationFirmwareEnabled -or (Get-CimInstance Win32_ComputerSystem).HypervisorPresent) $cpu.Name

# 3. Memory
$os = Get-CimInstance Win32_OperatingSystem
$freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
$needGB = ($LabVMs | ForEach-Object { $_.MemoryGB } | Measure-Object -Sum).Sum
Write-Check 'Free RAM for all VMs' ($freeGB -ge $needGB) ("free {0} GB / need {1} GB (close browsers before starting VMs)" -f $freeGB, $needGB) -Soft

# 4. Disk
$drive = (Split-Path -Qualifier $Lab.Root)
$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'"
$freeDiskGB = [math]::Round($disk.FreeSpace / 1GB)
$needDiskGB = ($LabVMs | ForEach-Object { $_.DiskGB } | Measure-Object -Sum).Sum + 10   # + ISOs
Write-Check "Free space on $drive" ($freeDiskGB -ge $needDiskGB) ("free {0} GB / max {1} GB if disks fill up" -f $freeDiskGB, $needDiskGB)

# 5. NAT conflicts (Windows supports only one NetNat in most setups)
$otherNat = Get-NetNat -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $Lab.NatName }
Write-Check 'No conflicting NetNat' (-not $otherNat) (($otherNat | ForEach-Object { "$($_.Name)=$($_.InternalIPInterfaceAddressPrefix)" }) -join ', ')

# 6. Folder layout
foreach ($sub in 'vms', 'vhds', 'iso', 'backups') {
    $p = Join-Path $Lab.Root $sub
    if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p | Out-Null }
}
Write-Check 'Lab folders' $true ("{0}\{{vms,vhds,iso,backups}}" -f $Lab.Root)

Write-Host ''
if ($problems -eq 0) {
    Write-Host 'Preflight passed. Next: .\01-network.ps1' -ForegroundColor Green
} else {
    # Throw so callers (setup-lab.ps1) stop instead of failing later with confusing errors.
    # Hyper-V disabled? Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All, then reboot.
    throw "$problems preflight check(s) failed. Fix them before continuing."
}
