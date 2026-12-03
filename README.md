# Mini Bank Infra Lab

**상용 하이퍼바이저(Hyper-V)에서 오픈소스 프라이빗 클라우드(Proxmox VE / KVM)로 전환하면서, 백업 복구를 자동으로 검증하고 점검·패치·모니터링을 코드로 운영하는 홈랩**

노트북 한 대(Ryzen 7 3700U, RAM 14GB)에서 금융권 인프라 운영의 핵심 루프를 재현해요.

> 점검 → 패치 → 백업 → **복구 검증** → 모니터링 → 장애 회고 → 재발 방지 자동화

![Grafana 대시보드](docs/images/dashboard.png)

---

## 목표와 범위

| 운영 과제 | 이 랩에서 하는 것 | 증거물 |
|---|---|---|
| Linux, x86, 가상화 운영 | Hyper-V VM 2대 + Proxmox VE 노드 구축 | `hyperv/`, 설치 기록 |
| 가상화 전환 | Hyper-V VM을 Proxmox(KVM)로 이전 (`qemu-img`로 vhdx를 qcow2로 변환) | 전환 체크리스트, 전후 검증 결과 |
| 데이터 보호와 복구 테스트 | PostgreSQL PITR 백업 + **임시 VM에 매일 자동 복구하고 데이터 일치 검증** | 복구 리포트, RTO/RPO 측정값 |
| 반복 업무 자동화 | Ansible 점검, 롤링 패치, 백업 결과 검증 | `ansible/playbooks/`, 생성된 리포트 |
| 모니터링과 알림 품질 | Prometheus → VictoriaMetrics → Grafana, 백업 성공/실패 메트릭 | 대시보드, 알림 튜닝 기록 |
| 장애 대응과 RCA | 장애를 직접 일으키고 탐지 → 분석 → 재발 방지 | `docs/postmortems/` |
| AI 활용과 검증 | 장애 로그를 LLM으로 분석하고 **답이 맞았는지 검증한 기록** | 회고 문서 부록 |

## 아키텍처

```
 Windows 11 host (Hyper-V)                          D:\homelab  (VM 디스크, ISO, 백업)
 ├─ vEthernet (HomelabSwitch) 10.10.0.1 ── NAT ── Internet
 │
 ├─ [Hyper-V = 기존 상용 하이퍼바이저 역할]
 │    ├─ legacy-web   10.10.0.11   Ubuntu 24.04, nginx          1GB
 │    └─ legacy-db    10.10.0.12   Ubuntu 24.04, PostgreSQL 16  1GB
 │
 ├─ [Proxmox VE = 오픈소스 프라이빗 클라우드 역할]  (중첩 가상화)
 │    └─ pve          10.10.0.20   https://10.10.0.20:8006       5GB
 │         ├─ 이전된 web/db guest   10.10.0.31~
 │         └─ restore-test (임시)   10.10.0.50   ← 매일 복구 검증용으로 만들고 지움
 │
 └─ WSL2 Ubuntu (networkingMode=mirrored)
      ├─ Ansible 제어 노드
      └─ 모니터링 스택 (Prometheus, VictoriaMetrics, Grafana, Loki)
```

**메모리 예산:** VM 7GB + 모니터링 약 1GB. 실습 중에는 브라우저 탭을 최소화해요.
**OpenSearch는 메모리 때문에 Loki로 대체했어요.** 같은 구조를 OpenSearch로 바꾸는 방법은 설계 문서에 정리할 예정이에요.

## 디렉터리

```
hyperv/                 Hyper-V 랩 구성 (관리자 PowerShell)
  config.ps1            경로, IP, VM 사양 (한 곳에서만 수정)
  00-preflight.ps1      사전 점검 + D:\homelab 폴더 생성
  01-network.ps1        내부 스위치 + NAT (10.10.0.0/24)
  02-create-vms.ps1     VM 생성 (Gen2, 고정 메모리, 디스크는 D:)
  03-post-install.ps1   OS 설치 후 ISO 제거, 디스크 부팅
ansible/
  ansible.cfg, env.sh
  inventory/            hosts.yml, group_vars (임계치, 필수 서비스, 보안 기준)
  playbooks/
    bootstrap.yml       sudo NOPASSWD + SSH 키 로그인만 허용
    health_check.yml    일일 점검 → reports/health-*.md, *.json
    deploy_legacy.yml   nginx (/health, /nginx_status), PostgreSQL 16 + bank 샘플 DB
    backup_setup.yml    pgBackRest (SFTP 저장소), WAL 아카이브, 첫 전체 백업
    restore_verify.yml  특정 시점 복구 → 데이터 지문 비교 → reports/restore-*.md, RTO/RPO
    monitoring_agents.yml  exporter 설치, 백업 지표(5분), 정기 백업 systemd 타이머
    loadgen.yml         이체 트래픽 생성기 (bank-loadgen 서비스)
  vars/backup.yml       백업·복구 공통 설정 (보존 개수, archive_timeout 등)
  scenarios/            장애 훈련 (주입/복구 플레이북, 타임라인 기록 스크립트)
docs/postmortems/       장애 회고 문서
monitoring/
  up.sh                 VictoriaMetrics + vmalert + Grafana 시작 (WSL Docker)
  alerts.yml            알림 규칙 (영향 설명 포함)
  screenshot.ps1        대시보드 전체 화면 PNG 저장 (헤드리스 Edge)
  scrape.yml            수집 대상
  grafana/              데이터소스, 대시보드 (코드로 관리)
autoinstall/
  make_seed.py          Ubuntu 무인 설치용 cloud-init seed ISO 생성 (root 권한 불필요)
  templates/
  reports/              점검 결과 (git 제외)
docs/                   런북, 장애 회고, 설계 결정 기록
```

---

## 구축 순서

### Step 0. ISO 다운로드 (`D:\homelab\iso\`)
- Ubuntu Server **24.04 LTS** (live-server amd64): https://ubuntu.com/download/server
  - 26.04가 아니라 24.04를 쓰는 이유: WSL의 Python 3.10에서 설치되는 ansible-core 2.17은 관리 대상 Python 3.12까지 지원해요.
- Proxmox VE ISO: https://www.proxmox.com/en/downloads

### Step 1. Hyper-V 랩 생성 (관리자 PowerShell)
```powershell
cd <프로젝트 경로>\hyperv
Set-ExecutionPolicy -Scope Process Bypass
.\00-preflight.ps1
.\01-network.ps1
.\02-create-vms.ps1 -UbuntuIso D:\homelab\iso\<ubuntu>.iso -ProxmoxIso D:\homelab\iso\<proxmox>.iso
```

### Step 2. OS 설치 (Hyper-V 관리자에서 각 VM에 연결)
| VM | 설치 시 설정 |
|---|---|
| legacy-web / legacy-db | 네트워크 IPv4 **Manual**: subnet `10.10.0.0/24`, address `.11` / `.12`, gateway `10.10.0.1`, DNS `1.1.1.1`. 사용자 `ops`. **Install OpenSSH server 체크** |
| pve | Management IP `10.10.0.20/24`, gateway `10.10.0.1`, DNS `1.1.1.1`, hostname `pve.lab.local` |

설치가 끝나면 게스트를 끄고 다음을 실행해요: `.\03-post-install.ps1 -Name legacy-web, legacy-db, pve`

### Step 3. WSL에서 VM에 접근하고 Ansible 준비
1. `%USERPROFILE%\.wslconfig` 파일에 아래 내용을 넣고 PowerShell에서 `wsl --shutdown`을 실행해요. WSL이 호스트 네트워크를 공유해서 10.10.0.0/24에 바로 닿아요.
   ```ini
   [wsl2]
   networkingMode=mirrored
   ```
2. WSL Ubuntu에서:
   ```bash
   pip3 install --user ansible-core          # 이미 설치됨: ansible-core 2.17
   export PATH="$HOME/.local/bin:$PATH"
   ssh-keygen -t ed25519                     # 키는 WSL 홈(~/.ssh)에 둬요. /mnt/c는 권한 문제로 ssh가 거부해요
   ssh-copy-id ops@10.10.0.11
   ssh-copy-id ops@10.10.0.12
   ssh-copy-id root@10.10.0.20
   cd /mnt/c/Users/<user>/Desktop/infrastructure_operation_engineer_project
   source ansible/env.sh                     # /mnt/c는 world-writable이라 ansible.cfg를 명시해야 해요
   ansible all -m ping
   ```

### Step 4. 점검 전후 비교 (첫 번째 운영 기록)
```bash
ansible-playbook playbooks/health_check.yml -K   # 1) 기준선: sshd 설정 WARN, 서비스 없음 CRIT이 나와야 정상
ansible-playbook playbooks/bootstrap.yml -K      # 2) sudo, SSH 하드닝
ansible-playbook playbooks/health_check.yml      # 3) 다시 점검: 보안 WARN이 사라졌는지 확인
```
결과는 `ansible/reports/health-<시각>.md`(사람용)와 `.json`(메트릭과 자동화용)으로 남아요. CRIT이나 접속 불가 호스트가 있으면 종료 코드가 0이 아니어서 cron이나 CI에서 바로 쓸 수 있어요.

---

## 로드맵 (집중채용 마감 2026-12-14)

- [x] Hyper-V 랩 스크립트, 점검 플레이북 (WSL에서 동작 검증 완료)
- [x] **12/2** Ubuntu 무인 설치(autoinstall seed), bootstrap, 기준선 점검 → 보안 WARN 4건 → 0건
- [x] **12/2** legacy 서비스 배포 (`deploy_legacy.yml`): nginx, PostgreSQL 16, 은행 샘플 DB (계좌 1,000개, 거래 50,000건, `integrity_summary` 체크섬 뷰). 재실행 시 변경 0건(멱등성) 확인, 점검 CRIT → OK
- [x] **12/2** pgBackRest 백업 (`backup_setup.yml`): DB → 저장소 서버 SFTP, 키는 `sftp-server` 강제 명령으로 제한. WAL 연속 아카이브(`archive_timeout=60s`), 전체 백업 35.9MB → 4.9MB(zstd)
- [x] **12/2** **특정 시점 복구 자동 검증** (`restore_verify.yml`): 실시간 쓰기 중 복구 지점 생성 → 별도 서버에 임시 클러스터로 복구 → 데이터 지문 일치, 복구 지점 이후 쓰기 300건 미포함 확인. **PASS, RTO 222.5초** (파일 복원 213.9초 + WAL 재생 8.5초)
- [x] **12/2** 모니터링 (`monitoring_agents.yml`, `monitoring/`): node/nginx/postgres exporter, 백업·WAL 아카이브·복구 검증 결과를 지표로 내보냄 → VictoriaMetrics → **Grafana 대시보드** (`http://127.0.0.1:3000`). 정기 백업 일정 추가(평일 증분, 일요일 전체, 노트북이 꺼져 있었으면 켜질 때 실행)
- [x] **12/2** 트래픽 생성기 (`loadgen.yml`): 초당 이체 1건(출금, 입금, 원장 2줄을 한 트랜잭션으로) + 웹 요청 3건. systemd 샌드박스와 메모리 64MB 제한. **이체 148건 후에도 잔액 합계 불변** 확인
- [x] **12/2** 알림 규칙 (vmalert, `monitoring/alerts.yml`) + 대시보드 "발생 중인 알림" 표
- [x] **12/3** **장애 훈련: 방화벽 변경으로 WAL 아카이브 중단** → [회고 문서](docs/postmortems/2026-12-03-wal-archive-blocked.md). 기존 감시 체계로는 **탐지 실패**(지표 수집이 장애 경로에 의존 + 절전 후 알림 엔진이 15.5시간 과거를 평가). 재설계 후 **MTTD 약 2분**. 개선 조치 8건 적용(Watchdog, 저장소 연결 알림, `pg_wal` 알림, 점검 항목 등)
- [ ] Proxmox VE 설치 (GUI 설치 필요)
- [ ] **12/5–8** PostgreSQL 백업 (pg_basebackup + WAL 아카이브) → **복구 자동 검증** (임시 VM, 행 수와 체크섬 비교) → RTO/RPO 측정
- [ ] **12/9–10** Prometheus, VictoriaMetrics, Grafana, 백업 성공/실패 메트릭, 알림 규칙
- [ ] **12/11** 장애 시나리오 1건 (예: WAL 아카이브 디스크 가득 참) → 회고 문서
- [ ] **12/12–13** README에 수치와 배운 점 정리 → **지원**
- [ ] 이후: legacy VM을 Proxmox로 전환, 롤링 패치 플레이북, Loki, AI 로그 분석과 검증, OpenStack(Kolla-Ansible) 확장 설계

## 운영 기록

문제를 만날 때마다 한 줄씩 남겨요. 면접에서 가장 많이 쓰이는 자료가 여기서 나와요.

| 날짜 | 상황 | 원인 | 조치 | 배운 점 / 다음에 바꾼 것 |
|---|---|---|---|---|
| 2026-12-03 | **장애 훈련** (WAL 아카이브 차단). 30분간 알림 0건 | 지표 스크립트가 장애 경로(저장소 조회)에 의존해 함께 멈춤 + vmalert가 절전 후 15.5시간 전을 평가 | 로컬 지표 우선 기록, 1분 주기, Watchdog, 새 알림 3종, 점검 항목 추가 → 재탐지 약 2분. 상세: [회고](docs/postmortems/2026-12-03-wal-archive-blocked.md) | 감시는 감시 대상과 **다른 경로**로. "알림 없음"은 "정상"이 아니라 "모름"일 수 있음 |
| 2026-12-02~03 | 출력 없는 긴 명령(6분 복원) 뒤 Ansible이 결과를 못 받고 무한 대기 | WSL ↔ Hyper-V 구간에서 유휴 TCP 연결이 조용히 끊김. VM에서는 명령이 이미 끝난 상태 | SSH `ServerAliveInterval=30` | 원격 작업이 "멈췄다"면 **원격 측 실제 상태부터 확인**. 이번에는 작업은 성공했고 연결만 끊겨 있었음 |
| 2026-12-02 | 트래픽 생성기 도입 전 설계 검토: 복구 검증의 "지문 기록"과 "복구 지점 생성" 사이에 다른 쓰기가 끼어들 수 있음 | 기존 방식은 쓰기가 없다는 전제(작업 일시 정지)에 의존 | 한 트랜잭션 안에서 `LOCK ... IN EXCLUSIVE MODE`(읽기 허용, 쓰기 차단) → 지문 → 복구 지점 → 커밋. `lock_timeout 10s`로 무한 대기 방지 | 검증 방법 자체가 **동시성 조건에서도 정확한지** 검토해야 함. 실서비스에서 멈출 수 없는 쓰기를 전제로 설계 |
| 2026-12-02 | postgres_exporter가 `pg_up 0`, 로그는 `empty dsn`. 설정 파일은 올바름 | 첫 실행이 뒤 단계에서 실패해 재시작 handler가 실행되지 않음. 재실행 때는 파일이 이미 바뀌어 있어 재시작이 다시 예약되지 않음 | 서비스 재시작 후 `pg_up 1` 확인. `ansible.cfg`에 `force_handlers = True` | "설정 파일이 맞다"와 "프로세스가 그 설정으로 돌고 있다"는 다른 문제. **반영 여부를 런타임에서 확인** |
| 2026-12-02 | Grafana가 WSL 안에서는 200인데 Windows 브라우저에서는 접속 불가 | ① WSL mirrored 모드에서 Docker 포트 매핑(docker-proxy)은 Windows로 전달되지 않음(같은 위치의 python 서버는 접속됨) ② Windows가 `localhost`를 `::1`로 먼저 해석 | 컨테이너를 `network_mode: host` + `127.0.0.1` 바인딩으로 변경, 접속 주소를 `127.0.0.1`로 통일 | 대조 실험(같은 조건에서 일반 프로세스 vs 컨테이너)으로 **원인 계층을 분리** |
| 2026-12-02 | 백업 지표 스크립트 배포 실패 | Python f-string의 `{{{ }}}`를 Ansible 템플릿 엔진(Jinja)이 해석 | 템플릿 변수 두 줄만 남기고 나머지를 `{% raw %}`로 감쌈 | 템플릿 안에 다른 언어 코드를 넣을 때는 이스케이프 경계를 명확히 |
| 2026-12-02 | 첫 복구 검증 PASS. RTO 222.5초 중 파일 복원이 213.9초(96%), WAL 재생은 8.5초 | 백업도 4분 걸림(36MB). 파일 1,275개를 파일마다 디스크 동기화하는데 VM 디스크가 **HDD 위의 VHDX**라 지연이 쌓임 | 병목을 수치로 분리해 기록. 개선 후보: SSD 저장소, 병렬 처리(`process-max`), 큰 DB에서는 증분 복원(`--delta`) | RTO를 줄이려면 **어느 단계가 시간을 먹는지부터 측정**해야 함. 여기서는 WAL이 아니라 스토리지 I/O |
| 2026-12-02 | 복구 테스트 클러스터가 기동 직후 `recovery aborted because of insufficient parameter settings` | 메모리를 아끼려 `max_connections=20`으로 낮췄는데, 원본(100)보다 작으면 PostgreSQL이 복구를 거부함 | 복구 측 설정에서 제거하고 주석으로 금지 항목 명시 (`max_connections`, `max_worker_processes`, `max_wal_senders` 등) | 복구 환경은 원본과 **같거나 더 큰** 파라미터가 필요함. DR 환경을 작게 잡을 때 주의 |
| 2026-12-02 | 수정한 복구 스크립트가 반영되지 않아 같은 오류 반복 | `--limit web`으로 일부만 실행 → 앞 플레이에서 수집하는 DB 서버 공개키가 없어 중간에 중단 | 전체 플레이북 재실행(멱등이라 변경분만 반영) 후 배포된 파일 내용을 직접 확인 | 배포 후 **실제 반영 여부를 확인**하는 단계가 필요. 호스트 간 의존이 있는 플레이북은 부분 실행에 주의 |
| 2026-12-02 | 서비스 배포 후 점검 결과 CRIT 2건 → OK | nginx, PostgreSQL 미배포 | `deploy_legacy.yml` 배포. nginx는 `nginx -t` 통과 시에만 reload, DB 접근은 `pg_hba`로 랩 대역과 app 계정만 허용. 기준 데이터 지문 기록: `1000 / 50000 / 486307386.08 / a22c4683…` | 복구 검증의 기준은 "DB가 켜졌다"가 아니라 **원본과 같은 데이터 지문**이어야 함 → 백업 단계에서 이 뷰로 비교 |
| 2026-12-02 | 설치 후 정리 중 `Set-VMMemory` 실패("실행 중인 VM"), 이어서 `Stop-VM`이 응답 없음 | ① 콘솔 창에서 VM이 다시 시작돼 상태 확인과 변경 사이에 경쟁 조건 발생 ② Hyper-V 정상 종료 요청에 게스트가 응답하지 않음 | 게스트 내부에서 Ansible로 `systemctl poweroff` → `Off` 확인 후 변경 → 재시작. 1GB 적용을 Ansible로 확인(memtotal 895MB) | 상태 확인과 변경은 **원자적이지 않음**. 변경 직전에 상태를 다시 확인하고, 종료 경로는 두 가지 이상 준비 |
| 2026-12-02 | 기준선 점검: 두 VM 모두 sshd 보안 WARN 2건씩 (`passwordauthentication=yes`, `permitrootlogin=without-password`) | 설치 기본값 | `bootstrap.yml`로 `sshd_config.d/00-hardening.conf` 적용 (검증 후 반영, 키 로그인 확인 후 비밀번호 로그인 차단) | 재점검에서 보안 WARN 4건 → 0건. 남은 CRIT은 서비스 미배포(nginx, PostgreSQL)로 다음 단계에서 해소 예정 |
| 2026-12-02 | 점검 리포트에 읽기 전용 마운트가 "디스크 100%" CRIT으로 잡힘 | 읽기 전용 이미지 마운트는 항상 여유 공간이 0으로 보임 | 마운트 옵션에 `ro`가 있으면 용량 평가에서 제외 | 임계치보다 **평가 대상 선정**이 알림 노이즈에 더 큰 영향을 줌 |
| 2026-12-02 | Ubuntu 무인 설치가 두 VM 모두 "An error occurred"로 중단 | 설치 로그에서 `apt-get update` 실패 확인. `free -m` 결과 available 54MB, dmesg OOM 14건. **설치 프로그램은 1GB RAM으로는 부족**함 | 설치 중에만 2GB(`InstallMemoryGB`), 설치 후 `03-post-install.ps1`에서 1GB로 복귀. apt 미러에 연결하지 못하면 ISO만으로 설치(`fallback: offline-install`). VM을 지우지 않고 `retry-install.ps1`로 재시도. 호스트 메모리 확보를 위해 WSL 종료(3.1GB 회수) | 운영 중 필요한 자원과 **설치·변경 작업 중 최대 자원 사용량은 다름**. 로그 → 자원 지표 순서로 근거를 확보한 뒤 조치 |
| 2026-12-02 | `setup-lab.ps1`이 `Get-VMSwitch`를 찾지 못해 실패 | `HypervisorPresent=True`를 Hyper-V 활성화로 오판함. 실제로는 WSL2용 Virtual Machine Platform이었고 Hyper-V 기능은 꺼져 있었음. 사전 점검이 실패해도 스크립트가 계속 진행됨 | 사전 점검을 필수(FAIL → 중단)와 권고(WARN → 계속)로 나누고, 필수 항목이 실패하면 throw | **간접 지표로 판단하지 말고 실제 기능 상태를 직접 확인**하고, 실패는 가장 이른 단계에서 멈춰야 함 |
| | | | | |
