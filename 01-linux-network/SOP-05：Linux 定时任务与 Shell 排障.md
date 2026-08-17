
# SOP-05：Linux 定时任务与 Shell 排障

> **覆盖技能点**：crontab 配置与调试、systemd timer（生产替代方案）、Shell 脚本常见故障排查、日志分析基础。
> **适用版本**：CentOS 7/8、Ubuntu 20.04/22.04
> **最后修订**：2025-07（V2：全量重写版）

---

## 1. 大白话原理：定时任务的两种实现

| 维度 | crontab | systemd timer |
|---|---|---|
| 本质 | 独立守护进程 cron 每分钟扫描一次任务表 | systemd 原生定时器，由 systemd 统一管理 |
| 精度 | 最小粒度 1 分钟 | 支持秒级、随机延迟、单调时钟 |
| 日志 | `/var/log/cron` 或 syslog，格式不统一 | `journalctl` 统一管理，结构化 |
| 依赖管理 | 无（任务失败不会重试） | 可配置 `OnFailure=`、`Restart=` |
| 开机自启 | 依赖 cron 服务本身 | 随 systemd 自动管理 |
| 生产推荐度 | ⚠️ 简单场景可用 | ✅ 复杂/关键任务首选 |

> **总结**："简单的一次性备份用 crontab 够了，但生产环境的关键定时任务我会优先用 systemd timer——日志统一、支持失败重试、能精确到秒、和整个服务体系联动。"

---

## 2. crontab 完整指南

### 2.1 时间格式（六字段）

```
┌───────────── 分钟 (0-59)
│ ┌───────────── 小时 (0-23)
│ │ ┌───────────── 日 (1-31)
│ │ │ ┌───────────── 月 (1-12)
│ │ │ │ ┌───────────── 星期 (0-7, 0和7都是周日)
│ │ │ │ │ ┌───────────── 命令
│ │ │ │ │ │
* * * * * command
```

**常用特殊符号：**

| 符号 | 含义 | 示例 |
|---|---|---|
| `*` | 任意值 | `* * * * *` = 每分钟 |
| `,` | 枚举 | `1,15 * * * *` = 每月1号和15号 |
| `-` | 范围 | `1-5 * * * *` = 周一到周五 |
| `/` | 步长 | `*/10 * * * *` = 每10分钟 |

**高频表达式速查：**

```bash
*/5 * * * *      # 每 5 分钟
0 * * * *        # 每小时整点
0 2 * * *        # 每天凌晨 2:00
0 2 * * 0        # 每周日凌晨 2:00
0 2 1 * *        # 每月 1 号凌晨 2:00
30 2 * * 1-5     # 工作日凌晨 2:30
0 */2 * * *      # 每 2 小时
@reboot          # 开机时执行一次（非标准，部分系统支持）
@hourly          # 等同于 0 * * * *
@daily           # 等同于 0 0 * * *
```

### 2.2 管理命令

```bash
crontab -e              # 编辑当前用户的 crontab（自动语法检查）
crontab -l              # 查看当前用户的定时任务
crontab -r              # 删除当前用户的所有定时任务（⚠️ 危险！）
crontab -u appuser -e   # 编辑指定用户的 crontab（需 root）
crontab -u appuser -l   # 查看指定用户的定时任务

# 直接写入文件导入（适合自动化部署）
echo "0 2 * * * /opt/scripts/backup.sh >> /var/log/backup.log 2>&1" | crontab -
```

### 2.3 生产级 crontab 模板

```bash
# ===== 环境变量（crontab 默认 PATH 极简，必须显式声明）=====
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MAILTO=ops@example.com          # 任务有输出时发邮件通知（可选）

# ===== 数据库备份（每天凌晨 2:00）=====
0 2 * * * /opt/scripts/db_backup.sh >> /var/log/db_backup.log 2>&1
# ↑ >> 追加日志  2>&1 = stderr 也写入同一文件

# ===== 日志清理（每周日凌晨 3:00）=====
0 3 * * 0 find /var/log/app -name "*.log" -mtime +30 -delete >> /var/log/cleanup.log 2>&1

# ===== 健康检查（每 5 分钟）=====
*/5 * * * * curl -sf http://localhost:8080/health > /dev/null 2>&1 || echo "$(date) health check failed" >> /var/log/health.log
# ↑ -sf = silent + fail on error  || = 前面失败才执行后面
```

### 2.4 crontab 经典坑与对策

| # | 坑 | 现象 | 对策 |
|---|---|---|---|
| 1 | **PATH 不完整** | 命令找不到（`command not found`） | 在 crontab 顶部声明 `PATH=` 或用绝对路径 |
| 2 | **没有重定向输出** | 邮件轰炸 / 日志丢失 | 永远加 `>> logfile 2>&1` |
| 3 | **% 被当作换行符** | 含 `%` 的命令截断报错 | 转义为 `\%` |
| 4 | **脚本没有执行权限** | Permission denied | `chmod +x script.sh` |
| 5 | **相对路径** | 文件找不到 | crontab 的工作目录是 `$HOME`，一律用绝对路径 |
| 6 | **cron 服务没启动** | 任务完全不执行 | `systemctl status crond`(CentOS) / `cron`(Ubuntu) |
| 7 | **时区不对** | 执行时间和预期差几小时 | `timedatectl set-timezone Asia/Shanghai` + 重启 cron |

### 2.5 调试 crontab 任务不执行

```bash
# 第一步：确认 cron 服务在运行
systemctl status crond          # CentOS
systemctl status cron           # Ubuntu

# 第二步：看 cron 日志
tail -f /var/log/cron           # CentOS/RHEL
grep CRON /var/log/syslog       # Ubuntu/Debian
journalctl -u cron -f           # systemd 管理的 cron

# 第三步：手动测试命令（模拟 cron 的最小环境）
env -i /bin/bash --noprofile --norc -c '/opt/scripts/backup.sh'
# env -i = 清空所有环境变量，模拟 cron 的极简环境
# 如果这里报错，说明脚本依赖了交互式 shell 的环境变量

# 第四步：检查 crontab 语法
crontab -l | while read line; do echo "$line"; done
# 肉眼检查格式是否正确

# 第五步：确认文件权限
ls -la /opt/scripts/backup.sh   # 必须有 x 权限
ls -la /var/log/db_backup.log   # 日志文件所在目录必须有写权限
```

---

## 3. systemd timer（生产推荐方案）

### 3.1 为什么比 crontab 好

- **日志统一**：`journalctl -u xxx.timer` 一站式查看
- **失败重试**：配合 service 的 `Restart=on-failure`
- **精确控制**：支持秒级、随机延迟（避免多机同时执行）、单调时钟（不受 NTP 跳变影响）
- **依赖管理**：可声明 `After=`、`Requires=`
- **资源限制**：可在 service 中设 `MemoryMax=`、`CPUQuota=`

### 3.2 创建步骤（以每日备份为例）

**第一步：创建 service 文件（定义"做什么"）**

```ini
# /etc/systemd/system/db-backup.service
[Unit]
Description=Daily Database Backup
After=mysql.service                # 确保 MySQL 已启动

[Service]
Type=oneshot                       # 一次性任务（不是常驻服务）
User=appuser                       # 以普通用户运行
ExecStart=/opt/scripts/db_backup.sh
StandardOutput=append:/var/log/db_backup.log    # 日志追加写入
StandardError=append:/var/log/db_backup.log
Restart=on-failure                 # 失败时自动重试
RestartSec=60                      # 重试间隔 60 秒
TimeoutStartSec=3600               # 超时 1 小时（备份可能很慢）
```

**第二步：创建 timer 文件（定义"什么时候做"）**

```ini
# /etc/systemd/system/db-backup.timer
[Unit]
Description=Run DB Backup Daily at 2AM

[Timer]
OnCalendar=*-*-* 02:00:00         # 每天凌晨 2:00（支持秒级精度）
RandomizedDelaySec=300            # 随机延迟 0~300 秒（多机部署时错峰）
Persistent=true                   # 错过后补执行（如关机期间错过的任务）
AccuracySec=1s                    # 精度 1 秒（默认 1 分钟）

[Install]
WantedBy=timers.target            # 注册到 timers 目标
```

**第三步：启用并验证**

```bash
sudo systemctl daemon-reload              # 重载配置
sudo systemctl enable --now db-backup.timer   # 启用并立即启动 timer

# 验证 timer 状态
systemctl list-timers --all               # 列出所有 timer 及下次触发时间
systemctl status db-backup.timer          # 查看 timer 详情

# 手动触发一次（测试用）
sudo systemctl start db-backup.service

# 查看执行日志
journalctl -u db-backup.service -xe       # 看 service 日志
journalctl -u db-backup.timer             # 看 timer 触发记录
```

### 3.3 OnCalendar 表达式速查

```ini
# 基本格式：YYYY-MM-DD HH:MM:SS（省略部分表示通配）
OnCalendar=*-*-* 02:00:00        # 每天 02:00
OnCalendar=Mon *-*-* 09:00:00    # 每周一 09:00
OnCalendar=*-*-01 03:00:00       # 每月 1 号 03:00
OnCalendar=*-*-* *:00/15:00      # 每 15 分钟
OnCalendar=*-*-* 02,14:00:00     # 每天 02:00 和 14:00

# 单调时钟（不受系统时间修改影响）
OnBootSec=5min                   # 开机后 5 分钟
OnUnitActiveSec=1h               # 上次执行后 1 小时（固定间隔）
```

### 3.4 crontab → systemd timer 迁移对照

| crontab | systemd timer |
|---|---|
| `0 2 * * * cmd` | `OnCalendar=*-*-* 02:00:00` |
| `*/5 * * * * cmd` | `OnUnitActiveSec=5min` + `OnBootSec=5min` |
| `@reboot cmd` | `OnBootSec=30s` |
| `0 2 * * 1-5 cmd` | `OnCalendar=Mon..Fri *-*-* 02:00:00` |
| 无重试机制 | `Restart=on-failure` + `RestartSec=60` |
| 无日志管理 | `StandardOutput=append:` + `journalctl` |

---

## 4. Shell 脚本排障

### 4.1 调试三板斧

```bash
# 方法一：set -x（最常用，打印每条命令及其展开结果）
bash -x script.sh               # 不改脚本，外部开启调试
# 或在脚本内部：
set -x                          # 开启调试
some_command
set +x                          # 关闭调试

# 方法二：set -euo pipefail（防御性编程三件套）
set -e                          # 任何命令返回非 0 立即退出（别继续错下去）
set -u                          # 引用未定义变量时报错退出（而非静默替换为空）
set -o pipefail                 # 管道中任一命令失败则整个管道返回失败
# ⚠️ 这三行建议放在每个生产脚本的第二行（第一行是 shebang）

# 方法三：trap 捕获信号和错误
trap 'echo "ERROR on line $LINENO: $BASH_COMMAND exited with $?"' ERR
# ↑ 任何命令失败时打印行号、命令内容、退出码
trap 'rm -f /tmp/lockfile' EXIT
# ↑ 脚本退出时（无论正常还是异常）清理临时文件
```

### 4.2 生产级脚本模板

```bash
#!/bin/bash
# ============================================================
# 脚本名称：db_backup.sh
# 描述：MySQL 全量备份 + 压缩 + 保留最近 7 天
# 作者：ops-team
# 版本：1.2
# 最后修改：2025-07-15
# ============================================================

set -euo pipefail                # 防御性编程三件套
trap 'echo "[ERROR] Line $LINENO: $BASH_COMMAND (exit $?)" >&2' ERR

# ===== 配置区 =====
BACKUP_DIR="/data/backup/mysql"
RETENTION_DAYS=7
DB_NAME="production"
LOG_FILE="/var/log/db_backup.log"
LOCK_FILE="/tmp/db_backup.lock"

# ===== 函数定义 =====
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

cleanup() {
    rm -f "$LOCK_FILE"
    log "Lock file removed, backup process finished."
}
trap cleanup EXIT                # 退出时自动清理锁文件

# ===== 主逻辑 =====
# 防重复执行
if [ -f "$LOCK_FILE" ]; then
    log "Another backup is running (lock file exists). Exiting."
    exit 1
fi
touch "$LOCK_FILE"

log "Starting backup of database: $DB_NAME"
mkdir -p "$BACKUP_DIR"

BACKUP_FILE="${BACKUP_DIR}/${DB_NAME}_$(date +%Y%m%d_%H%M%S).sql.gz"
mysqldump --single-transaction --routines "$DB_NAME" | gzip > "$BACKUP_FILE"
# ↑ --single-transaction = InnoDB 一致性快照，不锁表
# ↑ --routines = 包含存储过程和函数

log "Backup completed: $BACKUP_FILE ($(du -h "$BACKUP_FILE" | cut -f1))"

# 清理过期备份
DELETED_COUNT=$(find "$BACKUP_DIR" -name "*.sql.gz" -mtime +${RETENTION_DAYS} -delete -print | wc -l)
log "Cleaned up $DELETED_COUNT old backup(s) older than $RETENTION_DAYS days."

log "All done."
```

### 4.3 常见 Shell 故障速查

| 现象 | 原因 | 排查 / 修复 |
|---|---|---|
| `command not found` | PATH 不含命令所在目录 | 用绝对路径或在脚本开头声明 `PATH=` |
| `Permission denied` | 脚本无执行权限 / 文件无读写权限 | `chmod +x script.sh` / `ls -la` 检查 |
| `No such file or directory` | 相对路径 / 变量为空拼接出错误路径 | 用绝对路径 + `set -u` 提前暴露空变量 |
| `syntax error near unexpected token` | 括号/引号未闭合 / Windows 换行符 | `bash -n script.sh` 语法检查 + `dos2unix` 转换 |
| 变量值为空但不报错 | 未设 `set -u`，空变量被静默替换 | 加 `set -u` + 使用 `${VAR:?error msg}` |
| 管道前半段失败了但脚本继续跑 | 未设 `pipefail` | 加 `set -o pipefail` |
| `integer expression expected` | 变量含非数字字符却做了算术运算 | `echo "$VAR"` 检查实际值 + 加输入校验 |
| 脚本在交互终端正常，cron 里失败 | 环境差异（PATH、TTY、locale） | `env -i bash --noprofile --norc -c './script.sh'` 模拟 |
| `Argument list too long` | 通配符展开后参数过多 | 改用 `find ... -exec` 或 `xargs` |
| 中文乱码 | locale 不一致 | 脚本开头加 `export LANG=en_US.UTF-8` |

### 4.4 Shell 脚本静态检查工具

```bash
# shellcheck（强烈推荐，CI 中集成）
sudo apt install shellcheck -y          # Ubuntu
sudo yum install ShellCheck -y          # CentOS (EPEL)

shellcheck script.sh                    # 检查单个文件
shellcheck -S warning script.sh         # 只显示 warning 及以上
shellcheck -e SC2086 script.sh          # 忽略特定规则

# 在线版：https://www.shellcheck.net/
```

**shellcheck 能抓出的典型问题：**

| 规则 | 问题 | 修复 |
|---|---|---|
| SC2086 | 变量未加引号，含空格时拆分 | `"$VAR"` 而非 `$VAR` |
| SC2046 | 命令替换未加引号 | `"$(cmd)"` 而非 `$(cmd)` |
| SC2068 | 数组展开未加引号 | `"${arr[@]}"` 而非 `${arr[@]}` |
| SC2155 | export 和赋值在同一行 | 分开写：`VAR=val` + `export VAR` |
| SC2034 | 变量定义了但未使用 | 删除或加 `# shellcheck disable=SC2034` |

---

## 5. 日志分析基础

### 5.1 核心文本处理命令

```bash
# grep：过滤
grep "ERROR" /var/log/app.log                  # 基础过滤
grep -i "error\|fail" /var/log/app.log         # -i 忽略大小写，\| 多关键词
grep -n "ERROR" /var/log/app.log               # -n 显示行号
grep -C 3 "ERROR" /var/log/app.log             # -C 3 显示前后 3 行上下文
grep -v "DEBUG" /var/log/app.log               # -v 反向过滤（排除）
grep -r "OutOfMemory" /var/log/                # -r 递归搜索目录

# awk：列提取与统计
awk '{print $1, $4}' access.log                # 打印第 1 和第 4 列
awk '$9 >= 500 {print $0}' access.log          # HTTP 状态码 >= 500 的行
awk '{count[$1]++} END {for(ip in count) print ip, count[ip]}' access.log | sort -k2 -nr | head
# ↑ 统计每个 IP 的请求数，按次数降序取 Top 10

# sed：替换与提取
sed 's/old/new/g' file                         # 全局替换
sed -n '10,20p' file                           # 只打印第 10-20 行
sed -i.bak 's/password=.*/password=***/g' conf # 原地替换并备份

# sort + uniq：去重统计
sort access.log | uniq -c | sort -rn | head   # 统计每行出现次数 Top 10
cut -d' ' -f1 access.log | sort | uniq -c | sort -rn | head
# ↑ 提取第一列（IP），统计访问频次 Top 10

# tail / head：实时跟踪
tail -f /var/log/app.log                       # 实时跟踪最新日志
tail -n 100 /var/log/app.log                   # 最后 100 行
head -n 50 /var/log/app.log                    # 前 50 行
```

### 5.2 日志轮转（logrotate）

```bash
# /etc/logrotate.d/myapp
/var/log/myapp/*.log {
    daily                   # 每天轮转
    rotate 30               # 保留 30 份
    compress                # 压缩旧日志
    delaycompress           # 延迟一天压缩（方便查看昨天的明文日志）
    missingok               # 日志文件不存在不报错
    notifempty              # 空文件不轮转
    copytruncate            # 复制后清空原文件（应用无需重启）
    # ↑ 注意：copytruncate 可能丢少量日志；更好的方式是让应用支持 SIGHUP 重开日志
    create 0640 appuser appgroup   # 新文件的权限和属主
    postrotate              # 轮转后执行的命令
        systemctl reload myapp     # 通知应用重开日志文件
    endscript
}

# 手动测试（不实际轮转，只看会做什么）
sudo logrotate -d /etc/logrotate.d/myapp

# 强制执行一次
sudo logrotate -f /etc/logrotate.d/myapp
```

### 5.3 journalctl 高级用法

```bash
journalctl -u nginx --since "2025-07-15 02:00:00" --until "2025-07-15 03:00:00"
# ↑ 指定时间范围

journalctl -u nginx -p err                  # 只看 error 及以上级别
# 级别：emerg alert crit err warning notice info debug

journalctl -u nginx --no-pager -n 50        # 最后 50 行，不分页
journalctl -u nginx -f                      # 实时跟踪
journalctl -u nginx -o json-pretty          # JSON 格式输出（方便程序解析）
journalctl --disk-usage                     # 查看 journal 占用磁盘空间
sudo journalctl --vacuum-size=100M          # 限制 journal 最大 100MB
```

---

## 6. 验收标准

- [ ] 能正确编写 crontab 表达式并用 `crontab -e` 部署
- [ ] 能为 crontab 任务配置完整的日志重定向和环境变量
- [ ] 能创建 systemd timer + service 替代 crontab
- [ ] 能在脚本中使用 `set -euo pipefail` + `trap` 做防御性编程
- [ ] 能用 `bash -x` 和 `shellcheck` 调试脚本
- [ ] 能用 `grep`/`awk`/`sort`/`uniq` 组合分析日志
- [ ] 能配置 logrotate 防止日志撑爆磁盘
- [ ] 能用 `journalctl` 按时间、级别、服务过滤日志

---

## 7. 思维流程

> "定时任务我分两个层次：
>
> **简单场景用 crontab**，但一定做好三件事：声明完整 PATH、输出重定向到日志文件、用绝对路径。调试时用 `env -i bash --noprofile --norc` 模拟 cron 的最小环境复现问题。
>
> **生产关键任务用 systemd timer**，好处是日志走 journalctl 统一管理、支持失败自动重试、可以精确到秒、多机部署时加 RandomizedDelaySec 错峰执行。timer 和 service 分离的设计也更符合单一职责。
>
> Shell 脚本我遵循防御性编程原则：开头必加 `set -euo pipefail`，用 `trap` 捕获错误和退出信号做清理，变量一律加引号防止空格拆分。上线前跑一遍 shellcheck 做静态检查。
>
> 日志分析我的套路是：`grep` 过滤关键词 → `awk` 提取关键字段 → `sort | uniq -c | sort -rn` 做频次统计 → `tail -f` 实时跟踪。日志轮转用 logrotate，关键服务配 `copytruncate` 或 `postrotate` 通知应用重开文件句柄。"

---

## 8. 避坑清单

| # | 坑 | 后果 | 对策 |
|---|---|---|---|
| 1 | crontab 不声明 PATH | 命令找不到 | 顶部声明或用绝对路径 |
| 2 | crontab 输出不重定向 | 邮件轰炸 / 日志丢失 | `>> logfile 2>&1` |
| 3 | 脚本没用 `set -e` | 某步失败后继续执行后续步骤，造成数据损坏 | 第二行加 `set -euo pipefail` |
| 4 | 变量未加引号 | 含空格时被拆分成多个参数 | 永远 `"$VAR"` |
| 5 | Windows 编辑的脚本 | `\r` 导致各种诡异语法错误 | `dos2unix script.sh` |
| 6 | systemd timer 改了文件没 `daemon-reload` | 新配置不生效 | 改完必执行 |
| 7 | logrotate 用 `copytruncate` 对不支持的应用 | 丢日志 | 优先用 `postrotate` + SIGHUP 方式 |
| 8 | journal 日志无限增长撑爆 /var/log | 系统异常 | 配置 `SystemMaxUse=` 或定期 vacuum |
| 9 | crontab 中含 `%` 未转义 | 命令被截断 | 写成 `\%` |
| 10 | 多台机器同一时间执行相同定时任务 | 瞬时负载尖峰 / 资源争抢 | systemd timer 加 `RandomizedDelaySec` |

---

## 附：命令速查对照表

| 场景 | 命令 |
|---|---|
| 编辑 crontab | `crontab -e` |
| 查看 crontab | `crontab -l` |
| 查看 cron 日志 | `tail -f /var/log/cron` / `grep CRON /var/log/syslog` |
| 模拟 cron 环境测试 | `env -i bash --noprofile --norc -c 'cmd'` |
| 列出所有 systemd timer | `systemctl list-timers --all` |
| 手动触发 timer 任务 | `systemctl start xxx.service` |
| Shell 语法检查 | `bash -n script.sh` |
| Shell 调试模式 | `bash -x script.sh` |
| Shell 静态检查 | `shellcheck script.sh` |
| 日志关键词过滤 | `grep -C 3 "ERROR" logfile` |
| 日志频次统计 | `awk '{print $1}' log \| sort \| uniq -c \| sort -rn \| head` |
| 实时跟踪日志 | `tail -f logfile` / `journalctl -u svc -f` |
| 按时间查 journal | `journalctl -u svc --since "YYYY-MM-DD HH:MM:SS"` |
| 测试 logrotate | `logrotate -d /etc/logrotate.d/xxx` |
| 清理 journal 空间 | `journalctl --vacuum-size=100M` |

---

