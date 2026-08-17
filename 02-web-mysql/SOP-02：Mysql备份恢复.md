
# SOP-03：MySQL 备份恢复与 Binlog 实战

> **覆盖技能点**：mysqldump 全量备份/恢复、备份完整性校验、binlog 增量恢复（PITR）、备份自动化与监控、误删数据施救。
> **适用版本**：MySQL 5.7 / 8.0
> **适用系统**：CentOS 7/8、Ubuntu 20.04/22.04、Docker 容器
> **关联文档**：SOP-01（连接巡检）、密码管理专栏、scripts/mysql_backup.sh
> **最后修订**：2025-07（V1：首版）

---

## 1. 大白话原理：备份的三种类型

| 类型 | 工具 | 原理 | 恢复速度 | 数据丢失量 | 适用场景 |
|---|---|---|---|---|---|
| 逻辑备份 | mysqldump | 导出 SQL 语句文本 | 慢（逐条执行 SQL） | 取决于备份频率 | **中小库（<50G），初级运维主战场** |
| 物理备份 | xtrabackup | 直接拷贝数据文件 | 快 | 少 | 大库（>100G），中高级才要求 |
| 增量备份 | binlog | 记录所有变更操作 | 中 | 可做到秒级 | 配合全量备份做 PITR |

**核心公式（背下来）：**

```
任意时间点恢复 = 最近一次全量备份 + 全量之后的 binlog 增量重放
```

> **面试话术**："小库我用 mysqldump 做每天全量 + binlog 做增量，能恢复到任意误操作之前的时间点。大库才需要 xtrabackup，初级场景 mysqldump 足够，关键是把备份校验和恢复演练做扎实——备份不验证等于没备份。"

---

## 2. mysqldump 参数详解（知其然更知其所以然）

### 2.1 核心参数表

| 参数 | 作用 | 是否必加 |
|---|---|---|
| `--single-transaction` | InnoDB 一致性快照备份，**不锁表**，业务无感知 | ✅ 必加 |
| `--routines` | 备份存储过程和函数 | ✅ 建议加 |
| `--triggers` | 备份触发器（默认开启，显式写更稳） | ✅ 建议加 |
| `--events` | 备份定时事件 | 按需 |
| `--master-data=2` | 在备份文件头记录 binlog 文件名和位置（注释形式），**PITR 的关键** | ✅ 做增量必加 |
| `--flush-logs` | 备份时滚动一个新 binlog，便于划分增量边界 | 建议加 |
| `--databases db1 db2` | 备份多个库（文件中含 CREATE DATABASE 语句） | 多库时加 |
| `--all-databases` | 备份所有库 | 全量迁移时加 |
| `-d` / `--no-data` | 只备份表结构 | 迁移空环境 |
| `-t` / `--no-create-info` | 只备份数据 | 特殊场景 |
| `--set-gtid-purged=OFF` | 主从架构备份时关闭 GTID 写入 | 主从场景加 |

### 2.2 锁机制说明（面试高频）

```
不加 --single-transaction：
  mysqldump 默认对每张表加读锁（LOCK TABLES）→ 备份期间业务写入被阻塞 → 生产事故！

加 --single-transaction：
  利用 InnoDB 的 MVCC 快照读 → 不加锁 → 业务读写不受影响
  ⚠️ 仅对 InnoDB 引擎有效！MyISAM 表仍会锁
```

### 2.3 备份账号最小权限（安全规范）

不要直接用 root 跑备份脚本，创建专用备份账号：

```sql
-- 创建备份专用账号
CREATE USER 'backup_user'@'localhost' IDENTIFIED BY 'Backup_Pass_2026';

-- 最小权限：只需要读 + 锁表 + 查看复制状态
GRANT SELECT, SHOW VIEW, EVENT, TRIGGER, LOCK TABLES, RELOAD,
      PROCESS, REPLICATION CLIENT ON *.* TO 'backup_user'@'localhost';

FLUSH PRIVILEGES;
```

---

## 3. 全量备份标准操作

### 3.1 生产级单库备份

```bash
# 标准全量备份（不锁表 + 记录 binlog 位点 + 含存储过程/触发器）
mysqldump -ubackup_user -p \
  --single-transaction \
  --routines --triggers --events \
  --master-data=2 --flush-logs \
  caleb_db | gzip > /data/backup/mysql/caleb_db_$(date +%Y%m%d_%H%M%S).sql.gz
# ↑ gzip 压缩：SQL 文本压缩率通常 5~10 倍，省磁盘
# ↑ --master-data=2 会在文件头写入：-- CHANGE MASTER TO MASTER_LOG_FILE='binlog.000003', MASTER_LOG_POS=154
```

### 3.2 验证备份位点（PITR 前置检查）

```bash
# 查看备份文件头部的 binlog 位点记录（前 30 行内）
zcat caleb_db_20260715_020000.sql.gz | head -30 | grep "CHANGE MASTER"
# 输出示例：-- CHANGE MASTER TO MASTER_LOG_FILE='binlog.000003', MASTER_LOG_POS=154;
# ↑ 这个位点 = 全量备份结束的位置 = 增量恢复的起点
```

### 3.3 全库备份与结构备份

```bash
# 全库备份（搬迁/大升级前必备）
mysqldump -ubackup_user -p --single-transaction --routines --triggers \
  --all-databases | gzip > /data/backup/mysql/all_$(date +%Y%m%d).sql.gz

# 只备份表结构（迁移空环境）
mysqldump -ubackup_user -p -d caleb_db > caleb_db_structure.sql

# 只备份数据（已有结构的库补数据）
mysqldump -ubackup_user -p -t caleb_db > caleb_db_data.sql
```

---

## 4. 恢复操作标准流程

### 4.1 恢复前铁律（先读三遍再动手）

```
1. 恢复 = 覆盖，先确认目标库当前数据是否还有价值，必要时先备份"现在的状态"
2. 大库恢复耗时久，评估业务窗口
3. 恢复前关闭 binlog（可选）：SET SQL_LOG_BIN=0; 避免恢复操作污染 binlog
4. 恢复后必须验货（行数对比 + 抽样查询）
```

### 4.2 标准恢复三步走

```bash
# 第一步：建空壳库（如果备份文件不含 CREATE DATABASE）
mysql -uroot -p -e "CREATE DATABASE IF NOT EXISTS caleb_db CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;"

# 第二步：导入备份（gzip 压缩版）
zcat /data/backup/mysql/caleb_db_20260715_020000.sql.gz | mysql -uroot -p caleb_db

# 非压缩版
mysql -uroot -p caleb_db < /data/backup/mysql/caleb_db_20260715.sql

# 第三步：验货
mysql -uroot -p -e "USE caleb_db; SHOW TABLES; SELECT COUNT(*) FROM user_log;"
```

### 4.3 加速大文件恢复（了解即可）

```bash
# 恢复慢的三大优化参数（在 mysql 会话内临时设置）
mysql -uroot -p caleb_db
SET autocommit=0;          # 关闭自动提交，批量提交
SET unique_checks=0;       # 关闭唯一性检查（恢复完记得改回 1）
SET foreign_key_checks=0;  # 关闭外键检查（导入顺序不受限）
source /tmp/backup.sql;    # 导入
SET autocommit=1; SET unique_checks=1; SET foreign_key_checks=1;
```

---

## 5. Binlog 增量恢复（PITR，面试加分核心）

### 5.1 确认 binlog 已开启

```bash
mysql -uroot -p -e "SHOW VARIABLES LIKE 'log_bin%'; SHOW VARIABLES LIKE 'binlog_format';"
# log_bin = ON 才可用
# binlog_format 建议 ROW（8.0 默认），记录每行变更，最安全
```

```ini
# 若未开启，在 /etc/my.cnf [mysqld] 段添加后重启：
[mysqld]
server-id = 1
log-bin = /var/lib/mysql/binlog
binlog_format = ROW
expire_logs_days = 7        # 5.7：binlog 保留 7 天
binlog_expire_logs_seconds = 604800   # 8.0：同上（7天=604800秒）
```

### 5.2 查看与管理 binlog

```sql
-- 列出所有 binlog 文件
SHOW BINARY LOGS;

-- 查看当前正在写的 binlog
SHOW MASTER STATUS;

-- 手动滚动一个新 binlog（备份脚本中 --flush-logs 就是干这个）
FLUSH BINARY LOGS;

-- 手动清理 7 天前的 binlog
PURGE BINARY LOGS BEFORE DATE_SUB(NOW(), INTERVAL 7 DAY);
```

### 5.3 mysqlbinlog 解析工具

```bash
# 基本解析（ROW 格式必须加 --base64-output=DECODE-ROWS -v 才能看到 SQL）
mysqlbinlog --base64-output=DECODE-ROWS -v /var/lib/mysql/binlog.000003 | less

# 按时间范围过滤
mysqlbinlog --base64-output=DECODE-ROWS -v \
  --start-datetime="2026-07-15 10:00:00" \
  --stop-datetime="2026-07-15 10:30:00" \
  /var/lib/mysql/binlog.000003

# 按位点过滤
mysqlbinlog --start-position=154 --stop-position=8848 /var/lib/mysql/binlog.000003
```

### 5.4 场景实战：误删表后恢复到误操作前一刻

**事故剧本**：凌晨 2:00 全量备份，上午 10:24 有人执行了 `DROP TABLE user_log;`，要求恢复到 10:24 之前。

```bash
# 第一步：找到误操作的精确位点
mysqlbinlog --base64-output=DECODE-ROWS -v /var/lib/mysql/binlog.000003 \
  | grep -B 5 -i "DROP TABLE"
# 输出中能看到：# at 8848  ← DROP 语句的起始位点
#              #260715 10:24:33 ... DROP TABLE `user_log`

# 第二步：先恢复凌晨的全量备份
zcat /data/backup/mysql/caleb_db_20260715_020000.sql.gz | mysql -uroot -p caleb_db

# 第三步：重放全量位点 → 误操作位点之间的增量
mysqlbinlog --start-position=154 --stop-position=8848 \
  /var/lib/mysql/binlog.000003 | mysql -uroot -p caleb_db
# ↑ 154 = 全量备份文件头记录的位点（CHANGE MASTER 那行）
# ↑ 8848 = DROP 语句的起始位点（不含 DROP 本身）

# 第四步：验货
mysql -uroot -p -e "USE caleb_db; SELECT COUNT(*) FROM user_log;"
```

> **关键逻辑**：全量备份把头"定格"在 2:00，binlog 把 2:00→10:24 的变更"录像"重放，且在 DROP 之前按下暂停。这就是 PITR。

### 5.5 场景实战：只恢复单张误删的表

```bash
# 思路：把 binlog 解析成 SQL，过滤出目标表的操作，人工审查后执行
mysqlbinlog --base64-output=DECODE-ROWS -v \
  --start-datetime="2026-07-15 02:00:00" \
  --stop-datetime="2026-07-15 10:24:00" \
  /var/lib/mysql/binlog.000003 > /tmp/binlog_parsed.sql

# 过滤出 user_log 相关的 INSERT 语句审查
grep -A 3 "user_log" /tmp/binlog_parsed.sql | less

# 审查无误后，在测试库验证，再导入生产
mysql -uroot -p test_db < /tmp/filtered.sql
```

---


## 6. 备份有效性验证（恢复演练）

> **铁律：从未恢复验证过的备份 = 不存在的备份。** 每月至少做一次恢复演练。

```bash
# 演练流程：在测试实例恢复，绝不碰生产
# 第一步：起一个临时 MySQL 容器作为演练环境
docker run -d --name mysql-drill -e MYSQL_ROOT_PASSWORD=test123 -p 3307:3306 mysql:8.0

# 第二步：把最新备份恢复进去
zcat /data/backup/mysql/caleb_db_latest.sql.gz \
  | docker exec -i mysql-drill mysql -uroot -ptest123

# 第三步：自动化验货（行数对比）
# 生产库行数
PROD=$(mysql -uroot -p -N -e "SELECT COUNT(*) FROM caleb_db.user_log;")
# 演练库行数
DRILL=$(mysql -h127.0.0.1 -P3307 -uroot -ptest123 -N -e "SELECT COUNT(*) FROM caleb_db.user_log;")
echo "生产: $PROD / 演练: $DRILL"
# 允许少量差异（备份后新增的数据），差异过大则告警

# 第四步：销毁演练环境
docker rm -f mysql-drill
```

---

## 7. 高频故障排查（Troubleshooting）

| # | 报错/现象 | 原因 | 解决 |
|---|---|---|---|
| 1 | `mysqldump: Got error: 1045: Access denied` | 账号密码错/权限不足 | 检查备份账号权限（第 2.3 节） |
| 2 | `mysqldump: Error: Binlogging on server not active` | 用了 `--master-data` 但 binlog 未开启 | 开启 binlog 或去掉该参数 |
| 3 | 备份期间业务变慢/锁表 | 没加 `--single-transaction` | 必加该参数 |
| 4 | 恢复时报 `ERROR 1227: Access denied; you need SUPER privilege` | 备份文件含 DEFINER 语句（存储过程/视图的属主） | 恢复前 `sed 's/DEFINER=[^*]*\*/\*/g' backup.sql` 去掉 DEFINER |
| 5 | 恢复后中文乱码 | 字符集不一致 | 导入时加 `--default-character-set=utf8mb4` |
| 6 | `ERROR 1062: Duplicate entry` 恢复中断 | 目标库已有部分数据 | 先清空目标库再恢复，或确认是重复恢复 |
| 7 | 备份文件 0 字节 | 密码错/库名错，重定向仍创建空文件 | 脚本中校验大小 + `PIPESTATUS` 检查（见 6.1） |
| 8 | `mysqlbinlog` 解析出来全是乱码 | ROW 格式未加解码参数 | 加 `--base64-output=DECODE-ROWS -v` |
| 9 | 磁盘被备份撑爆 | 无保留策略 | `find -mtime +7 -delete` + 监控磁盘 |
| 10 | 恢复耗时极长 | 逐条 autocommit | 恢复会话内 `SET autocommit=0` 等三参数 |

---

## 9. 验收标准

- [ ] 能说出 `--single-transaction` 和 `--master-data=2` 的作用
- [ ] 能独立完成单库/全库备份并压缩归档
- [ ] 能完成"全量 + binlog"的 PITR 恢复演练
- [ ] 备份脚本具备：失败告警、完整性校验、保留策略、防并发
- [ ] 能配置 crontab 或 systemd timer 实现每日自动备份
- [ ] 每月执行一次恢复演练并记录结果
- [ ] 能排查备份/恢复过程中的常见报错

---

## 10. 思维流程

> "MySQL 备份的方案是**每天凌晨 mysqldump 全量 + binlog 增量**，能做到任意时间点恢复。
>
> 备份命令我固定加四个参数：`--single-transaction` 保证 InnoDB 不锁表业务无感知；`--master-data=2` 在备份文件头记录 binlog 位点，这是做增量恢复的锚点；`--routines --triggers` 保证存储过程和触发器不丢；最后管道接 gzip 压缩，文本 SQL 压缩率很高。
>
> 脚本层面我有闭环思维：用 `PIPESTATUS[0]` 检查 mysqldump 真实退出码而不是 gzip 的；备份后做 gzip -t 完整性校验和文件大小校验；find 清理 7 天前备份防磁盘撑爆；失败时触发告警。备份账号用最小权限的 backup_user，不用 root。
>
> 恢复分两种：全量恢复就是 zcat 管道进 mysql；误删数据做 PITR——先恢复全量，再用 mysqlbinlog 按位点重放到误操作前一刻。我坚持一个原则：**备份不验证等于没备份**，所以每月在临时容器里做一次恢复演练，对比行数确认备份可用。"

---

## 10. 避坑清单

| # | 坑 | 后果 | 对策 |
|---|---|---|---|
| 1 | 不加 `--single-transaction` | 备份锁表，业务写入卡死 | 永远加上 |
| 2 | 密码明文写在脚本/crontab | 安全审计不过 | 环境变量 + `chmod 600` 的 env 文件 |
| 3 | 用 `$?` 判断管道备份结果 | 拿到的是 gzip 的退出码，mysqldump 失败被掩盖 | 用 `${PIPESTATUS[0]}` |
| 4 | 备份不校验不演练 | 真出事时才发现备份是坏的 | gzip -t + 大小校验 + 月度演练 |
| 5 | 没记录 binlog 位点 | 无法做增量恢复 | `--master-data=2` |
| 6 | 恢复前不备份现状 | 恢复覆盖后现有数据彻底丢失 | 先快照当前状态再恢复 |
| 7 | binlog 保留期太短 | 增量链断裂 | 保留 ≥ 全量备份周期（建议 7 天+） |
| 8 | 备份和业务同磁盘 | 磁盘坏了备份一起没 | 备份目录挂独立磁盘/异地/对象存储 |
| 9 | 恢复含 DEFINER 的备份报权限错 | 恢复中断 | sed 去掉 DEFINER 或用同权限账号 |
| 10 | 只备数据不备结构/存储过程 | 恢复后缺对象 | `--routines --triggers` |

---

## 附：命令速查对照表

| 场景 | 命令 |
|---|---|
| 标准全量备份 | `mysqldump -u用户 -p --single-transaction --routines --triggers --master-data=2 库名 \| gzip > f.sql.gz` |
| 全库备份 | 上述 + `--all-databases` |
| 只备结构 | `mysqldump -d 库名 > f.sql` |
| 查看备份位点 | `zcat f.sql.gz \| head -30 \| grep "CHANGE MASTER"` |
| 恢复 | `zcat f.sql.gz \| mysql -u用户 -p 库名` |
| 查看 binlog 列表 | `SHOW BINARY LOGS;` |
| 当前 binlog 位点 | `SHOW MASTER STATUS;` |
| 解析 binlog | `mysqlbinlog --base64-output=DECODE-ROWS -v binlog.00000X` |
| 按时间过滤 binlog | 上述 + `--start-datetime --stop-datetime` |
| 增量重放 | `mysqlbinlog --start-position=A --stop-position=B binlog \| mysql -u用户 -p 库名` |
| 清理过期 binlog | `PURGE BINARY LOGS BEFORE DATE_SUB(NOW(), INTERVAL 7 DAY);` |
| 清理过期备份 | `find 目录 -name "*.sql.gz" -mtime +7 -delete` |
| 备份账号授权 | `GRANT SELECT, LOCK TABLES, REPLICATION CLIENT ... ON *.* TO 'backup_user'@'localhost'` |

---
