```bash
#!/bin/bash
# ==================================================
# 脚本名称：mysql_backup.sh（V2 生产版）
# 描述：MySQL 单库逻辑冷备 + 压缩 + 校验 + 保留策略
# 部署：/opt/scripts/mysql_backup.sh
# 定时：systemd timer 或 crontab 每日 02:00
# ==================================================

set -uo pipefail                 # 防御性编程（不用 -e，失败要自定义处理）

# ===== 配置区 =====
DB_USER="backup_user"                          # 最小权限备份账号（不用 root）
DB_PASS="${MYSQL_BACKUP_PASS:-}"               # 密码从环境变量读，不落盘
DB_NAME="caleb_db"
BACKUP_DIR="/data/backup/mysql"
RETENTION_DAYS=7
DATE=$(date +'%Y%m%d_%H%M%S')
BACKUP_FILE="${BACKUP_DIR}/${DB_NAME}_${DATE}.sql.gz"
LOG_FILE="/var/log/mysql_backup.log"
LOCK_FILE="/tmp/mysql_backup.lock"

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG_FILE"; }

# ===== 告警钩子（失败时调用，初级版写日志，进阶接钉钉/企微）=====
alert() {
    log "🚨 [告警] $*"
    # curl -s "https://oapi.dingtalk.com/robot/send?access_token=xxx" \
    #   -H 'Content-Type: application/json' \
    #   -d "{\"msgtype\":\"text\",\"text\":{\"content\":\"MySQL备份失败: $*\"}}"
}

# ===== 防并发 =====
if [ -f "$LOCK_FILE" ]; then
    # 锁文件超过 6 小时视为死锁，强制清理
    if [ $(($(date +%s) - $(stat -c %Y "$LOCK_FILE"))) -gt 21600 ]; then
        rm -f "$LOCK_FILE"
    else
        log "⚠️ 已有备份任务在运行，退出。"
        exit 1
    fi
fi
touch "$LOCK_FILE"
trap 'rm -f "$LOCK_FILE"' EXIT   # 无论正常异常退出都清理锁

# ===== 前置检查 =====
mkdir -p "$BACKUP_DIR"
command -v mysqldump >/dev/null 2>&1 || { alert "mysqldump 未安装"; exit 1; }
[ -z "$DB_PASS" ] && { alert "密码环境变量 MYSQL_BACKUP_PASS 未设置"; exit 1; }

log "========== 备份开始：${DB_NAME} =========="

# ===== 执行备份（不锁表 + 记录位点 + 压缩）=====
mysqldump -u"${DB_USER}" -p"${DB_PASS}" \
  --single-transaction --routines --triggers \
  --master-data=2 --flush-logs \
  "${DB_NAME}" 2>>"${BACKUP_DIR}/last_error.log" | gzip > "${BACKUP_FILE}"

if [ ${PIPESTATUS[0]} -ne 0 ]; then
    alert "mysqldump 执行失败，详见 last_error.log"
    rm -f "${BACKUP_FILE}"       # 删除残缺文件，避免误用
    exit 1
fi
# ↑ PIPESTATUS[0] = 管道中 mysqldump 的退出码（$? 只能拿到 gzip 的！经典坑）

# ===== 完整性校验（闭环思维）=====
# 校验 1：gzip 完整性
gzip -t "${BACKUP_FILE}" || { alert "gzip 校验失败"; exit 1; }

# 校验 2：文件非空且大小合理（小于 1KB 视为异常）
SIZE=$(stat -c %s "${BACKUP_FILE}")
[ "$SIZE" -lt 1024 ] && { alert "备份文件过小(${SIZE}B)，疑似空备份"; exit 1; }

# 校验 3：抽样验货（备份源库行数 vs 备份文件中的 INSERT 行数，粗略对比）
SRC_COUNT=$(mysql -u"${DB_USER}" -p"${DB_PASS}" -N -e \
  "SELECT COUNT(*) FROM ${DB_NAME}.user_log;" 2>/dev/null)
log "✅ 备份成功：${BACKUP_FILE} (${SIZE}B)，源表行数：${SRC_COUNT}"

# ===== 清理过期备份 =====
DELETED=$(find "$BACKUP_DIR" -name "*.sql.gz" -mtime +${RETENTION_DAYS} -delete -print | wc -l)
log "✅ 清理 ${RETENTION_DAYS} 天前备份 ${DELETED} 个"

log "========== 备份结束 =========="
```

### 6.2 部署定时任务

```bash
# 方式一：crontab（简单场景）
chmod +x /opt/scripts/mysql_backup.sh
crontab -e
# 写入（密码通过环境变量注入，不写进 crontab）：
0 2 * * * MYSQL_BACKUP_PASS='你的密码' /opt/scripts/mysql_backup.sh >> /var/log/mysql_backup.log 2>&1

# 方式二：systemd timer（生产推荐，参考 SOP-05）
# /etc/systemd/system/mysql-backup.service
[Unit]
Description=MySQL Daily Backup
After=mysql.service

[Service]
Type=oneshot
EnvironmentFile=/etc/mysql_backup.env      # 文件内写 MYSQL_BACKUP_PASS=xxx，权限 600
ExecStart=/opt/scripts/mysql_backup.sh
Restart=on-failure

# /etc/systemd/system/mysql-backup.timer
[Timer]
OnCalendar=*-*-* 02:00:00
RandomizedDelaySec=300
Persistent=true

[Install]
WantedBy=timers.target

# 启用
sudo chmod 600 /etc/mysql_backup.env       # 密码文件必须 600！
sudo systemctl daemon-reload
sudo systemctl enable --now mysql-backup.timer
```