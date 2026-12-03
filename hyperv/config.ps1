# Shared lab settings. Dot-source this file from the other scripts.
# Keep this file ASCII-only: Windows PowerShell 5.1 reads BOM-less files as ANSI.

$Lab = @{
    Root         = 'D:\homelab'       # VM configs, VHDX disks, ISOs, backups all live here (C: is nearly full)
    SwitchName   = 'HomelabSwitch'    # Hyper-V internal switch
    NatName      = 'HomelabNAT'
    NatPrefix    = '10.10.0.0/24'
    GatewayIP    = '10.10.0.1'        # Windows host side of the switch = default gateway for VMs
    PrefixLength = 24
}

# Memory budget: host has ~14 GB. 1 + 1 + 5 = 7 GB for VMs when running.
# Static memory everywhere: nested virtualization (pve) requires it, and it keeps numbers predictable.
# InstallMemoryGB: the Ubuntu 24.04 live installer OOMs at 1 GB (seen 2026-12-02: apt-get update
# killed, available 54 MB), so VMs are created with InstallMemoryGB and 03-post-install.ps1
# drops them back to MemoryGB.
$LabVMs = @(
    @{
        Name               = 'legacy-web'
        Role               = 'legacy web server (nginx) on the "commercial hypervisor" (Hyper-V)'
        MemoryGB           = 1
        InstallMemoryGB    = 2
        CPU                = 2
        DiskGB             = 20
        Ip                 = '10.10.0.11'
        Iso                = 'Ubuntu'
        NestedVirt         = $false
        SecureBootTemplate = 'MicrosoftUEFICertificateAuthority'   # required for Linux on Gen2
    },
    @{
        Name               = 'legacy-db'
        Role               = 'legacy database (PostgreSQL) on Hyper-V'
        MemoryGB           = 1
        InstallMemoryGB    = 2
        CPU                = 2
        DiskGB             = 20
        Ip                 = '10.10.0.12'
        Iso                = 'Ubuntu'
        NestedVirt         = $false
        SecureBootTemplate = 'MicrosoftUEFICertificateAuthority'
    },
    @{
        Name               = 'pve'
        Role               = 'Proxmox VE (KVM) = open-source private cloud target'
        MemoryGB           = 5
        CPU                = 4
        DiskGB             = 80
        Ip                 = '10.10.0.20'
        Iso                = 'Proxmox'
        NestedVirt         = $true
        SecureBootTemplate = $null                                 # Secure Boot off for the Proxmox installer
    }
)
