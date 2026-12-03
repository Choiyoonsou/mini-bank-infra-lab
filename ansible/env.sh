# Usage (inside WSL):  source ansible/env.sh
#
# Ansible ignores ansible.cfg in world-writable directories, and everything under /mnt/c
# is world-writable in WSL by default. Pointing ANSIBLE_CONFIG at the file explicitly fixes that.
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ANSIBLE_CONFIG="${_here}/ansible.cfg"
cd "${_here}" || return
echo "ANSIBLE_CONFIG=${ANSIBLE_CONFIG}"
unset _here
