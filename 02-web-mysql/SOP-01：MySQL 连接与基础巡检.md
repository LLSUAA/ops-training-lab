# SOP-01：MySQL 连接与基础巡检

# 一、 数据库登录及巡检

## 1. 本地/远程登录

Bash

```
# 本地登录（回车后输入密码）
mysql -u root -p

# 远程登录特定服务器（实施部署时常用）
mysql -u root -p'密码' -h 192.168.88.138 -P 3306
```

## 2. 状态与版本巡检（检查数据库健康度）

登录 MySQL 后，直接执行：

SQL

```
-- 1. 查看数据库版本及当前登录用户
SELECT VERSION(), USER();

-- 2. 查看当前所有的数据库列表
SHOW DATABASES;

-- 3. 查看数据库当前活跃的连接（排查是否有大查询卡死，核心！）
SHOW PROCESSLIST;

-- 4. 查看数据库的运行状态（包括 uptime、线程数等）
SHOW STATUS LIKE 'Uptime';
SHOW STATUS LIKE 'Threads_connected';
```

# 二、 库表操作与数据应急模板

## 1. 经典三步走：建库、建表、灌数据

SQL

```
-- 1. 创建数据库（指定安全编码，防止中文乱码）
CREATE DATABASE IF NOT EXISTS caleb_db CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;

-- 2. 切入数据库
USE caleb_db;

-- 3. 创建标准测试表
CREATE TABLE IF NOT EXISTS user_log (
    id INT AUTO_INCREMENT PRIMARY KEY,
    username VARCHAR(50) NOT NULL,
    login_ip VARCHAR(20) DEFAULT '0.0.0.0',
    create_time TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- 4. 批量插入测试数据
INSERT INTO user_log (username, login_ip) VALUES 
('caleb', '192.168.88.1'),
('admin', '127.0.0.1');
```

## 2. 安全查询与应急修改

SQL

```
-- 5. 运维查询铁律：必须带 LIMIT，严禁无脑 SELECT * FROM 大表
SELECT * FROM user_log ORDER BY create_time DESC LIMIT 10;
-- 6. 应急修改数据（千万别漏掉 WHERE 条件！）
UPDATE user_log SET login_ip = '192.168.88.144' WHERE username = 'caleb';
-- 7. 应急删除单条数据
DELETE FROM user_log WHERE id = 2;
```

# 三、 用户管理与权限加固模板（高频）

传统项目实施时，**坚决不允许业务直接使用 root 账号连接数据库**。你必须为开发或第三方软件创建独立账号并授权。

SQL
```
-- 1. 创建新用户（允许指定网段远程登录，如 192.168.88.%）
CREATE USER 'chronomatrix_app'@'%' IDENTIFIED BY 'App_Password_2026';

-- 2. 核心授权（只给某个特定库的读写权限，封死其他库）
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE ON caleb_db.* TO 'chronomatrix_app'@'%';

-- 3. 查看某个用户的现有权限
SHOW GRANTS FOR 'chronomatrix_app'@'%';

-- 4. 修改用户密码（MySQL 8.0 规范语法）
ALTER USER 'chronomatrix_app'@'%' IDENTIFIED BY 'New_Password_999';

-- 5. 撤销权限
REVOKE DELETE ON caleb_db.* FROM 'chronomatrix_app'@'%';

-- 6. 刷新权限（让修改立刻生效，保命动作）
FLUSH PRIVILEGES;

-- 7. 物理删除用户
DROP USER 'chronomatrix_app'@'%';
```

# 四、 极速备份与灾难恢复（mysqldump 终极冷备模板）

> **注意：** 以下命令**必须在 Linux 系统的 Bash 终端执行**，不要在 `mysql>` 提示符里敲。

## 1. 生产级单库备份（带时间戳）

Bash

```
# 自动生成类似 caleb_db_20260610.sql 的备份文件
mysqldump -u root -p caleb_db > /tmp/caleb_db_$(date +%Y%m%d).sql
```

## 2. 全量备份（全机房服务器搬迁、大升级前必备）

Bash

```
# --all-databases 表示备份这台机器上的所有数据库
mysqldump -u root -p --all-databases > /tmp/mysql_all_backup.sql
```

## 3. 高级备份选项（只备份表结构，不备份数据）

Bash

```
# 适合迁移空环境时使用
mysqldump -u root -p -d caleb_db > /tmp/caleb_db_structure.sql
```

## 4. 极限施救恢复模板（三步停火 SOP）

Bash

```
# 第一步：物理登录建立干净的空壳库
mysql -u root -p -e "CREATE DATABASE IF NOT EXISTS caleb_db CHARACTER SET utf8mb4;"

# 第二步：使用重定向符号 < 将备份数据倒灌回去
mysql -u root -p caleb_db < /tmp/caleb_db_20260610.sql

# 第三步：单行命令直接入库验货
mysql -u root -p -e "USE caleb_db; SHOW TABLES; SELECT * FROM user_log LIMIT 5;"
```