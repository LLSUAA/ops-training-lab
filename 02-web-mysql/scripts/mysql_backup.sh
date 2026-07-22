#!/bin/bash

# ==========================================
# MySQL 数据库逻辑定时冷备脚本
# 部署路径: web-mysql-docker/scripts/mysql_backup.sh
# ==========================================

# 1. 核心变量定义
DB_USER="root"
DB_PASS="${DB_PASS:-}"       # 填入你实操中重置的密码
DB_NAME="resume_test"       # 填入你实操中创建的业务库名
BACKUP_DIR="/data/backup/mysql"
DATE=$(date +'%Y%m%d_%H%M%S')
RETENTION_DAYS=7

echo "========== ${DATE} 数据库备份开始 =========="

# 2. 准备备份落地目录
# 避坑：必须加 -p 参数，如果目录不存在则自动创建，否则下面的 mysqldump 会直接报错
mkdir -p "$BACKUP_DIR"
command -v mysqldump >/dev/null 2>&1 || { echo "mysqldump 未安装"; exit 1; }
# 3. 执行 mysqldump 逻辑备份
BACKUP_FILE="${BACKUP_DIR}/${DB_NAME}_${DATE}.sql"
# 2>/dev/null 用于屏蔽密码写在命令行产生的标准警告提示
mysqldump -u"${DB_USER}" -p"${DB_PASS}" "${DB_NAME}" > "${BACKUP_FILE}" 2>> "${BACKUP_FILE}.err"

# 4. 执行状态校验 (极其重要的闭环思维)
if [ $? -eq 0 ]; then
    echo "[✅ 成功] 数据库 ${DB_NAME} 备份完成: ${BACKUP_FILE}"
else
    echo "[🚨 失败] 数据库 ${DB_NAME} 备份异常，请立刻检查！"
    # 如果在真实的生产环境，这里会调用企微或钉钉机器人的 API 发送告警
    exit 1
fi

# 5. 清理陈旧备份 (防磁盘撑爆策略)
# 寻找备份目录下，名字以 .sql 结尾，且修改时间在 7 天前的文件，并静默删除
find "$BACKUP_DIR" -type f -name "*.sql" -mtime +$RETENTION_DAYS -delete
if [ $? -eq 0 ]; then
    echo "[✅ 成功] 已自动清理 ${RETENTION_DAYS} 天前的过期备份文件。"
fi

echo "========== 数据库备份结束 =========="