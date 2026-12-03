# Mini Bank Infra Lab

Hyper-V 기반 홈랩에서 소규모 금융 서비스 인프라를 구성하고, 백업 복구 검증·모니터링·장애 대응을 코드로 운영하는 프로젝트.

![Grafana 대시보드](docs/images/dashboard.png)

## 개요

- 노트북 1대(Ryzen 7 3700U, RAM 14GB, HDD)에 웹·DB 서버 2대를 구성하고 이체 트래픽을 상시 발생시킴
- 서버 설치부터 점검, 배포, 백업, 모니터링까지 PowerShell·Ansible로 코드화함
- 백업은 "성공 여부"가 아니라 "특정 시점으로 실제 복구되는지"를 데이터 지문 비교로 자동 검증함
- 장애 훈련을 수행하고 회고 문서와 재발 방지 조치를 남김

## 주요 결과

| 항목 | 결과 |
|---|---|
| 특정 시점 복구 검증 | PASS (데이터 지문 일치, 복구 지점 이후 쓰기 제외 확인) |
| RTO | 222.5초 (유휴) / 355.0초 (이체 진행 중). 파일 복원이 90% 이상을 차지하며 병목은 스토리지 I/O |
| RPO | `archive_timeout=60s` 기준 최대 60초 |
| 백업 | 전체 백업 35.9MB → 4.9MB (zstd), 증분 백업 18초 |
| 보안 기준 적용 | sshd 점검 경고 4건 → 0건 |
| 장애 훈련 탐지 시간 | 기존 감시 체계: 탐지 실패(30분) → 재설계 후 약 2분 |
| 장애 훈련 데이터 손실 | 0건 (`pgbackrest verify`로 WAL 연속성 확인) |

## 아키텍처

```
Windows 11 (Hyper-V)                                   D:\homelab : VM 디스크, ISO
├─ HomelabSwitch (Internal) 10.10.0.0/24 ── WinNAT ── Internet
│
├─ legacy-web  10.10.0.11  Ubuntu 24.04  1GB
│   ├─ nginx (/health, /nginx_status)
│   ├─ bank-loadgen (이체 트래픽 생성)
│   ├─ pgBackRest 저장소 (/srv/pgbackrest)
│   └─ 복구 테스트용 임시 클러스터 (검증 시에만 생성 후 삭제)
│
├─ legacy-db   10.10.0.12  Ubuntu 24.04  1GB
│   ├─ PostgreSQL 16 (bank DB)
│   └─ WAL 아카이브 ──(SFTP, sftp-server 강제 명령 키)──▶ legacy-web
│
└─ WSL2 Ubuntu (networkingMode=mirrored)
    ├─ Ansible 제어 노드
    └─ Docker: VictoriaMetrics, vmalert, Grafana (127.0.0.1)
```

- 모든 VM은 exporter(node, nginx, postgres)와 textfile collector로 지표를 노출함
- Proxmox VE(KVM) 노드로의 전환은 향후 계획에 포함함

## 기술 스택

| 영역 | 사용 기술 |
|---|---|
| 가상화 | Hyper-V (Gen2), WSL2 |
| OS 설치 | Ubuntu Server 24.04 autoinstall, cloud-init NoCloud seed ISO |
| 구성 관리 | Ansible (ansible-core 2.17), PowerShell |
| 서비스 | nginx, PostgreSQL 16, Python (이체 트래픽 생성기) |
| 백업 | pgBackRest 2.50 (SFTP 저장소, WAL 연속 아카이브), systemd timer |
| 모니터링 | node_exporter, nginx exporter, postgres_exporter, VictoriaMetrics, vmalert, Grafana |

## 구성 요소

### 1. 랩 구성 (`hyperv/`, `autoinstall/`)
- 사전 점검(Hyper-V 활성화, 메모리, 디스크, NAT 충돌) 실패 시 즉시 중단함
- 내부 스위치와 NAT, Gen2 VM을 스크립트로 생성함. 재실행해도 기존 리소스는 변경하지 않음
- Ubuntu 설치는 seed ISO로 무인 진행함. seed ISO는 root 권한 없이 Python(pycdlib)으로 생성함
- 설치 중에는 RAM 2GB, 설치 후 1GB로 자동 조정함 (1GB에서 설치 프로그램 OOM 발생 이력)

### 2. 구성 관리 (`ansible/`)
- `bootstrap.yml`: sudo 설정, SSH 비밀번호 로그인 차단
- `health_check.yml`: 디스크·메모리·부하·서비스·실패 유닛·보안 패치·sshd 설정·시간 동기화·의존 경로(DB → 백업 저장소)를 점검하고 OK/WARN/CRIT으로 판정함. Markdown/JSON 리포트를 생성하며 CRIT 존재 시 비정상 종료함
- `deploy_legacy.yml`: nginx, PostgreSQL, 샘플 DB(계좌 1,000개, 거래 50,000건) 배포. 재실행 시 변경 0건 확인
- `loadgen.yml`: 초당 이체 1건과 웹 요청 3건을 발생시킴. 이체는 출금·입금·원장 기록을 하나의 트랜잭션으로 처리하며, 잔액 합계 불변 조건을 확인함

### 3. 백업과 복구 검증 (`backup_setup.yml`, `restore_verify.yml`)
- DB 서버에서 저장소 서버로 SFTP 전송만 가능한 키를 사용함 (`restrict,command="sftp-server"`)
- WAL을 연속 아카이브하고, 평일 증분·일요일 전체 백업을 systemd timer로 실행함 (`Persistent=true`)
- 복구 검증 절차
  1. 쓰기를 잠시 차단한 상태에서 데이터 지문(계좌 수, 거래 수, 잔액 합계, 거래 체크섬)을 기록하고 복구 지점을 생성함
  2. 복구 지점 이후에도 쓰기를 계속 발생시킴
  3. 저장소 서버에 임시 클러스터를 만들어 복구 지점까지 복원하고 지문을 비교함
  4. 지문 일치와 복구 지점 이후 쓰기 제외를 모두 만족해야 PASS로 판정함
- 단계별 소요 시간(파일 복원, WAL 재생, 검증)을 측정해 리포트와 지표로 남김

### 4. 모니터링과 알림 (`monitoring/`)
- VictoriaMetrics가 exporter를 직접 수집함 (Prometheus 호환 수집 설정과 PromQL 사용)
- 백업 상태, WAL 아카이브 상태, `pg_wal` 크기, 복구 검증 결과를 커스텀 지표로 수집함
- 알림 규칙 11개를 운영하며, 각 규칙에 장애 영향 설명을 포함함
- Watchdog 알림으로 알림 엔진 자체의 동작 여부를 대시보드에서 확인함
- 대시보드는 JSON으로 관리하며, 장애 구간(critical 알림 발생 구간)을 모든 그래프에 표시함

### 5. 장애 훈련 (`ansible/scenarios/`, `docs/postmortems/`)
- 시나리오: 방화벽 변경으로 DB 서버 → 백업 저장소 SSH 차단 (서비스 정상, WAL 아카이브만 중단)
- 기존 감시 체계로는 탐지하지 못했음
  - 백업 지표 수집 스크립트가 장애 경로(저장소 조회)에 의존해 함께 중단됨
  - 노트북 절전 이후 vmalert가 15.5시간 전 시점을 평가하고 있었음
- 감시 경로 분리, 수집 주기 단축, 신규 알림 3종, Watchdog, 점검 항목 추가 후 약 2분 내 탐지함
- 상세: [회고 문서](docs/postmortems/2026-12-03-wal-archive-blocked.md)

![장애 구간](docs/images/incident-2026-12-03.png)

## 디렉터리 구조

```
.
├── hyperv/                 Hyper-V 랩 구성 (관리자 PowerShell)
│   ├── config.ps1          경로, 네트워크, VM 사양
│   ├── setup-lab.ps1       사전 점검 → 네트워크 → VM 생성 → 시작
│   ├── 03-post-install.ps1 설치 후 ISO 제거, 메모리 조정
│   └── retry-install.ps1   설치 실패 VM 재설치
├── autoinstall/
│   └── make_seed.py        cloud-init seed ISO 생성
├── ansible/
│   ├── inventory/          호스트, 그룹별 임계치·필수 서비스·의존 경로
│   ├── playbooks/          bootstrap, health_check, deploy_legacy, backup_setup,
│   │                       restore_verify, monitoring_agents, loadgen
│   ├── scenarios/          장애 주입·복구 플레이북, 타임라인 기록 스크립트
│   ├── templates/          설정 파일, 스크립트, 리포트 템플릿
│   └── vars/backup.yml     백업·복구 공통 설정
├── monitoring/
│   ├── docker-compose.yml  VictoriaMetrics, vmalert, Grafana
│   ├── scrape.yml          수집 대상
│   ├── alerts.yml          알림 규칙
│   ├── grafana/            데이터소스, 대시보드
│   └── screenshot.ps1      대시보드 전체 화면 캡처 (헤드리스 Edge)
└── docs/
    ├── postmortems/        장애 회고
    └── images/
```

## 실행 방법

### 요구 사항
- Windows 11 Pro (Hyper-V 활성화), 관리자 PowerShell
- WSL2 Ubuntu, Docker, ansible-core, Python 패키지 pycdlib
- Ubuntu Server 24.04 live-server ISO

### 순서

```bash
# 1. seed ISO 생성 (WSL)
python3 autoinstall/make_seed.py --hostname legacy-web --ip 10.10.0.11 --out /mnt/d/homelab/iso/seed-legacy-web.iso
python3 autoinstall/make_seed.py --hostname legacy-db  --ip 10.10.0.12 --out /mnt/d/homelab/iso/seed-legacy-db.iso
```

```powershell
# 2. 랩 생성 (관리자 PowerShell). 설치 완료 후 VM이 자동 종료됨
.\hyperv\setup-lab.ps1
.\hyperv\03-post-install.ps1 -Name legacy-web, legacy-db
```

```bash
# 3. 구성 (WSL, %USERPROFILE%\.wslconfig 에 networkingMode=mirrored 필요)
source ansible/env.sh
ansible-playbook playbooks/bootstrap.yml -K
ansible-playbook playbooks/deploy_legacy.yml
ansible-playbook playbooks/backup_setup.yml
ansible-playbook playbooks/monitoring_agents.yml
ansible-playbook playbooks/loadgen.yml
../monitoring/up.sh                              # http://127.0.0.1:3000

# 4. 검증
ansible-playbook playbooks/health_check.yml      # → ansible/reports/health-*.md
ansible-playbook playbooks/restore_verify.yml    # → ansible/reports/restore-*.md

# 5. 장애 훈련
ansible-playbook scenarios/wal_archive_blocked.yml -e drill=inject
ansible-playbook scenarios/wal_archive_blocked.yml -e drill=recover
```

비밀 정보(DB 비밀번호, Grafana 관리자 비밀번호, SSH 키)는 저장소에 포함하지 않으며, 제어 노드의 `~/.homelab`에 생성됨.

## 트러블슈팅 기록

| 문제 | 원인 | 조치 | 교훈 |
|---|---|---|---|
| 장애 훈련 중 30분간 알림 0건 | 지표 스크립트가 장애 경로에 의존함. 절전 후 vmalert가 과거 시점을 평가함 | 로컬 지표 우선 기록, 1분 주기, Watchdog, 신규 알림 추가 | 감시는 감시 대상과 다른 경로로 수행해야 함. 알림이 없다는 것이 정상을 의미하지는 않음 |
| 6분짜리 원격 명령 이후 Ansible 무한 대기 | WSL ↔ Hyper-V 구간에서 유휴 TCP 연결이 끊김. 원격 작업은 이미 성공한 상태였음 | SSH `ServerAliveInterval=30` 적용 | 원격 작업이 멈춘 것처럼 보이면 원격 측 실제 상태부터 확인함 |
| 쓰기가 계속되는 상태에서 복구 지점과 데이터 지문이 어긋날 위험 | 기존 검증은 쓰기가 없다는 전제에 의존함 | 트랜잭션 내 `LOCK ... IN EXCLUSIVE MODE` 후 지문 기록과 복구 지점 생성. `lock_timeout` 지정 | 검증 방법 자체도 동시성 조건에서 정확해야 함 |
| 복구 테스트 클러스터 기동 실패 (`insufficient parameter settings`) | 복구 측 `max_connections`(20)가 원본(100)보다 작음 | 해당 파라미터 축소 금지, 주석으로 명시 | 복구 환경은 원본과 같거나 큰 파라미터가 필요함 |
| RTO의 90% 이상이 파일 복원 | 파일 1,275개를 HDD 위 VHDX에 동기화하며 지연 누적 | 단계별 시간 측정으로 병목 분리 | 개선 전에 어느 단계가 시간을 차지하는지 먼저 측정함 |
| postgres_exporter `pg_up 0` (`empty dsn`) | 첫 실행 실패로 재시작 handler 미실행, 재실행 시 변경 없음으로 재예약 안 됨 | 서비스 재시작, `force_handlers = True` | 설정 파일 반영과 프로세스 반영은 별개로 확인해야 함 |
| Windows에서 Grafana 접속 불가 | WSL mirrored 모드에서 Docker 포트 매핑 미전달, `localhost`가 `::1`로 해석됨 | `network_mode: host`, `127.0.0.1` 바인딩 | 일반 프로세스와 컨테이너를 대조해 원인 계층을 분리함 |
| Ubuntu 설치 중 오류 발생 | RAM 1GB에서 설치 프로그램 OOM (available 54MB, OOM 14건) | 설치 중에만 2GB 할당, 미러 연결 실패 시 오프라인 설치 | 운영 시 자원과 설치·변경 시 최대 자원은 다름 |
| 랩 생성 스크립트 실패 | WSL용 가상화 플랫폼을 Hyper-V 활성화로 오판함. 사전 점검 실패 후에도 진행됨 | 필수/권고 점검 분리, 필수 실패 시 중단 | 간접 지표가 아니라 실제 기능 상태를 확인함 |
| 상태 확인 직후 VM 설정 변경 실패 | 확인과 변경 사이에 VM이 재시작됨. Hyper-V 정상 종료 요청에 게스트 무응답 | 게스트 내부에서 종료 후 상태 재확인 | 상태 확인과 변경은 원자적이지 않으므로 변경 직전에 재확인함 |
| 점검에서 읽기 전용 마운트가 디스크 100%로 판정됨 | 읽기 전용 이미지 마운트는 항상 여유 공간 0 | 읽기 전용 마운트를 용량 평가에서 제외 | 임계치보다 평가 대상 선정이 오탐에 더 큰 영향을 줌 |

## 향후 계획

- [ ] 롤링 패치 플레이북 (스냅샷 → 패치 → 헬스체크 → 실패 시 롤백)
- [ ] 부하 단계별 처리량·지연 측정으로 용량 한계와 병목 식별
- [ ] Proxmox VE(KVM) 노드 구성 및 Hyper-V VM 전환 (vhdx → qcow2), 전환 전후 검증
- [ ] 방화벽 변경을 Ansible로만 수행하고 변경 전후 연결 점검 자동화
- [ ] 알림 전송 채널 연동
