# ops-training-lab

运维 SOP（标准作业程序）知识库，覆盖 Linux 系统初始化、网络排障、Web/MySQL/Docker 服务部署、监控体系与面试核心考点。

---

## 目录结构

```
ops-training-lab/
├── linux-network/                  # Linux 系统与网络运维
│   ├── linux-checklist.md          # 服务器初始化 & 日常资源巡检 SOP
│   ├── cron-checklist.md           # Crontab 定时任务与 Shell 排障 SOP
│   ├── network-troubleshooting.md  # 网络连通性排障 SOP（含两大经典报错定性与区别）
│   └── scripts/
│       └── os_alert.sh             # 系统资源告警探针（磁盘/内存/Nginx 巡检脚本）
│
├── web-mysql-docker/               # Web 服务、数据库与容器运维
│   ├── lnmp-deploy-sop.md          # LNMP（Nginx + PHP-FPM + MySQL）架构部署与联调 SOP
│   ├── nginx-troubleshooting.md    # Nginx 四大核心 HTTP 报错（502/504/403/404）定性排查 SOP
│   ├── mysql-ops-rescue.md         # MySQL 密码管理与重置救援 SOP（Systemd / SysVinit / Docker / K8s 四种方案）
│   ├── docker-compose-sop.md       # Docker Compose 容器编排、生命周期命令与排障 SOP
│   └── scripts/
│       └── mysql_backup.sh         # MySQL 逻辑定时备份脚本（含过期清理与闭环校验）
│
├── zabbix-interview/               # Zabbix 监控体系
│   └── zabbix-interview-qa.md      # Zabbix 核心概念、主动/被动模式、Agent 排障、自定义监控面试问答
│
└── README.md                       # 本文件
```

---

## 模块说明

### 1. `linux-network/` — Linux 系统与网络运维

| 文件 | 内容概要 | 适用场景 |
|:---|:---|:---|
| [linux-checklist.md](linux-network/linux-checklist.md) | 账号安全加固（禁 root 远程登录、sudo 授权）、基础排障工具链安装、CPU/内存/磁盘三大资源巡检命令 | 新服务器交付初始化、日常巡检 |
| [cron-checklist.md](linux-network/cron-checklist.md) | Shell 脚本开发规范（绝对路径、重定向、权限）、Crontab 不执行的 5 步排查法 | 定时任务部署与故障定位 |
| [network-troubleshooting.md](linux-network/network-troubleshooting.md) | 7 步网络排障链路（IP → DNS → Ping → 端口 → 监听 → 防火墙 → 日志）、`Connection Refused` vs `Connection Timeout` 底层定性与区别 | 业务网络不通时的结构化排查 |
| [os_alert.sh](linux-network/scripts/os_alert.sh) | 磁盘使用率、内存使用率、Nginx 进程探活三合一巡检脚本 | 接入 Crontab 实现自动化资源告警 |

### 2. `web-mysql-docker/` — Web 服务、数据库与容器运维

| 文件 | 内容概要 | 适用场景 |
|:---|:---|:---|
| [lnmp-deploy-sop.md](web-mysql-docker/lnmp-deploy-sop.md) | Nginx + PHP-FPM + MySQL 协同部署全流程，动静路由配置，验收标准 | 从零搭建 LNMP 环境 |
| [nginx-troubleshooting.md](web-mysql-docker/nginx-troubleshooting.md) | 502 / 504 / 403 / 404 四大 HTTP 状态码的底层逻辑与排查路径 | Nginx 故障快速定位 |
| [mysql-ops-rescue.md](web-mysql-docker/mysql-ops-rescue.md) | 四种场景的 MySQL root 密码重置方案（已知密码 / Systemd 覆写 / SysVinit 配置文件 / Docker 容器），含高频 Troubleshooting 附录 | MySQL 密码丢失或轮换 |
| [docker-compose-sop.md](web-mysql-docker/docker-compose-sop.md) | YAML 核心骨架、生命周期命令、容器无法启动的三步排障链路 | Docker Compose 日常运维 |
| [mysql_backup.sh](web-mysql-docker/scripts/mysql_backup.sh) | mysqldump 逻辑备份脚本，含自动创建目录、执行状态校验、过期备份清理 | 接入 Crontab 定时备份 |

### 3. `zabbix-interview/` — Zabbix 监控体系

| 文件 | 内容概要 | 适用场景 |
|:---|:---|:---|
| [zabbix-interview-qa.md](zabbix-interview/zabbix-interview-qa.md) | Item/Trigger/Action/Template 概念翻译，主动/被动模式对比，Agent 不可达 4 步排查法，UserParameter 自定义监控开发流程 | Zabbix 面试准备与监控体系搭建 |

---

## 使用方式

1. **按场景查找**：根据当前运维任务（如"服务器初始化"、"MySQL 密码重置"、"网络不通排查"）在对应模块目录下查找 SOP 文档。
2. **脚本直接部署**：`scripts/` 目录下的 Shell 脚本均可直接复制到生产环境，修改变量后接入 Crontab 运行。
3. **面试准备**：[zabbix-interview/](zabbix-interview/) 目录覆盖 Zabbix 高频面试题的结构化答题思路。

---

## 设计理念

- **SOP 即代码**：每个文档均可直接作为操作手册执行，命令均为可复制粘贴的完整指令。
- **结构化排障**：所有故障排查类文档均遵循"底层 → 应用层"的排查顺序，拒绝盲目重启。
- **闭环思维**：关键操作均包含验证步骤（如改密后登录验证、备份后的状态校验）。

---
