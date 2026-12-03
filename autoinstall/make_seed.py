#!/usr/bin/env python3
"""Build a cloud-init NoCloud seed ISO (volume label CIDATA) for an Ubuntu Server autoinstall.

Attach the ISO as a second DVD next to the Ubuntu live-server ISO. The installer finds it,
asks "Continue with autoinstall?" once (type: yes), installs, and powers the VM off.

Runs without root (pure-Python ISO writer):
    pip3 install --user pycdlib
    python3 autoinstall/make_seed.py --hostname legacy-web --ip 10.10.0.11 \
        --out /mnt/d/homelab/iso/seed-legacy-web.iso
"""
import argparse
import crypt  # stdlib up to Python 3.12; WSL Ubuntu 22.04 ships 3.10
import io
import pathlib
import warnings

import pycdlib

warnings.filterwarnings("ignore", category=DeprecationWarning)

USER_DATA = """#cloud-config
autoinstall:
  version: 1
  refresh-installer:
    update: false
  locale: en_US.UTF-8
  keyboard:
    layout: us
  timezone: Asia/Seoul
  identity:
    hostname: {hostname}
    username: ops
    realname: ops
    password: "{password_hash}"
  ssh:
    install-server: true
    allow-pw: true            # bootstrap.yml turns this off after key login is proven
    authorized-keys:
      - "{pubkey}"
  network:
    version: 2
    ethernets:
      eth0:
        dhcp4: false
        addresses: [{ip}/{prefix}]
        routes:
          - to: default
            via: {gateway}
        nameservers:
          addresses: [1.1.1.1, 8.8.8.8]
  apt:
    geoip: false
    fallback: offline-install   # mirror unreachable -> install from the ISO instead of failing
  storage:
    layout:
      name: direct
  updates: security
  shutdown: poweroff
"""


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--hostname", required=True)
    p.add_argument("--ip", required=True)
    p.add_argument("--prefix", default="24")
    p.add_argument("--gateway", default="10.10.0.1")
    p.add_argument("--pubkey-file", default=str(pathlib.Path.home() / ".ssh/id_ed25519.pub"))
    p.add_argument("--password-file", default=str(pathlib.Path.home() / ".homelab/ops_password"))
    p.add_argument("--out", required=True)
    a = p.parse_args()

    pubkey = pathlib.Path(a.pubkey_file).read_text().strip()
    password = pathlib.Path(a.password_file).read_text().strip()
    user_data = USER_DATA.format(
        hostname=a.hostname, ip=a.ip, prefix=a.prefix, gateway=a.gateway, pubkey=pubkey,
        password_hash=crypt.crypt(password, crypt.mksalt(crypt.METHOD_SHA512)),
    ).encode()
    meta_data = f"instance-id: {a.hostname}-autoinstall\nlocal-hostname: {a.hostname}\n".encode()

    iso = pycdlib.PyCdlib()
    iso.new(interchange_level=3, joliet=3, rock_ridge="1.09", vol_ident="CIDATA")
    for iso_name, real_name, data in (("USERDATA.;1", "user-data", user_data),
                                      ("METADATA.;1", "meta-data", meta_data)):
        iso.add_fp(io.BytesIO(data), len(data), "/" + iso_name,
                   rr_name=real_name, joliet_path="/" + real_name)
    out = pathlib.Path(a.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    iso.write(str(out))
    iso.close()
    print(f"wrote {out} ({a.hostname} {a.ip}/{a.prefix} gw {a.gateway})")


if __name__ == "__main__":
    main()
