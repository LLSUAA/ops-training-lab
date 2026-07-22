# SOP：MySQL 密码管理与重置运维专栏 

> **适用版本**：MySQL 5.7.6+ / 8.0+
> **适用系统**：Linux（Systemd / SysVinit）及 Docker / K8s 容器环境
> **SOP 编号**：DBA-OS-001
> **最后修订**：2026-07-11

## 方案分类总览

| 方案编号 | 适用场景 | 风险等级 | 推荐指数 |
| :--- | :--- | :--- | :--- |
| **方案一** | 已知当前密码，日常密码轮换或业务账号管理 | 极低 | ★★★★★ |
| **方案二** | 忘记密码，系统使用 Systemd（CentOS 7+ / Ubuntu 16+） | 低 | ★★★★★ |
| **方案三** | 忘记密码，系统使用传统 SysVinit（CentOS 6 / 旧版 Debian） | 中 | ★★★ |
| **方案四** | 忘记密码，MySQL 部署于 Docker / K8s 容器中 | 低 | ★★★★ |


## 前置准备（所有方案通用，操作前必读）

在执行任何密码操作前，请按顺序完成以下环境侦测，杜绝“凭经验猜测”。

### 1. 确认 MySQL 版本及运行状态

```bash
# 查看 MySQL 版本
mysql --version

# 查看服务运行状态（如服务未启动，下述 systemctl 命令会报错，属正常现象）
sudo systemctl status mysql   # 或 mysqld
```

### 2. 确认 Linux 服务管理类型（决定选用方案二还是三）

```bash
# 查看 1 号进程（PID 1）的启动类型
ps -p 1 -o comm=
```

- 输出 `systemd` → 现代系统，**必须优先采用方案二**。
- 输出 `init` → 传统系统，**只能采用方案三**。

### 3. 【新增】确认 MySQL 守护进程的真实二进制路径（方案二专用）

在使用 Systemd 覆写时，**严禁硬编码** `/usr/sbin/mysqld`。请通过以下命令提取系统真实路径：

```bash
# 方法一：通过 systemd 自带命令提取（最准确）
systemctl cat mysql | grep -E '^ExecStart=' | head -1 | cut -d '=' -f 2 | awk '{print $1}'

# 若上述命令无返回，使用方法二：查找二进制文件
which mysqld
# 或
whereis mysqld
```

**记录下该绝对路径**（例如：`/usr/libexec/mysqld` 或 `/usr/local/mysql/bin/mysqld`），后续方案二的覆写文件中将使用该路径。

### 4. 确认 root 账号的 Host 值（避免改错账户）

若当前仍能通过其他渠道（如 sudo）无密码登录，或待会进入救援模式后，务必先执行此查询。**绝大多数密码重置失败，都是因为把 `'root'@'localhost'` 写成了 `'root'@'%'`。**

```sql
SELECT User, Host FROM mysql.user WHERE User='root';
```

记录下实际的 Host（如 `localhost`、`%`、`127.0.0.1`），后续所有 SQL 语句中需严格替换。


## 方案一：常规运维（已知密码的日常修改）

**适用场景**：拥有 root 当前密码，进行密码轮换或新业务账号创建。

**操作步骤**：

#### 第 1 步：正常登录 MySQL

```bash
mysql -u root -p
# 输入当前已知密码
```

#### 第 2 步：执行密码修改（统一标准语法）

**MySQL 8.0+（推荐显式指定插件以兼容老旧客户端）** ：

```sql
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '你的新密码';
```

**MySQL 5.7.6+ 及 8.0+（使用默认认证插件）** ：

```sql
ALTER USER 'root'@'localhost' IDENTIFIED BY '你的新密码';
```

> **避坑说明**：MySQL 8.0 默认使用 `caching_sha2_password`，若 PHP 7.1 以下或 Navicat 12 以下版本连接失败，请务必使用带 `mysql_native_password` 的第一条语句。

#### 第 3 步：刷新权限并退出

```sql
FLUSH PRIVILEGES;
EXIT;
```

#### 第 4 步：验证新密码

```bash
mysql -u root -p
# 输入新密码，成功进入即表示完成
```


## 方案二：Systemd 覆写法（极限救援·工业标准）

**适用场景**：忘记 root 密码，系统为 Systemd 管理（CentOS 7+ / Ubuntu 16+ / Debian 8+）。

**核心优势**：零侵入配置文件，操作结束删除覆写目录即可彻底消除后门，无“忘删配置行”风险。

**操作步骤**：

#### 第 1 步：停止 MySQL 服务

```bash
sudo systemctl stop mysql
# 若服务名为 mysqld
sudo systemctl stop mysqld

# 确认进程已完全退出
ps aux | grep -v grep | grep mysqld
```

#### 第 2 步：获取真实的 MySQL 启动路径（关键修正步骤）

请务必执行此步，不要照抄路径：

```bash
MYSQLD_PATH=$(systemctl cat mysql 2>/dev/null | grep -E '^ExecStart=' | head -1 | cut -d '=' -f 2 | awk '{print $1}')
# 如果变量为空（某些系统 cat 可能被屏蔽），则使用 which 备用
if [ -z "$MYSQLD_PATH" ]; then
  MYSQLD_PATH=$(which mysqld)
fi
echo "检测到的 MySQL 路径为: $MYSQLD_PATH"
# 确认路径存在且非空，再继续下一步
```

#### 第 3 步：创建 Systemd 覆写目录

```bash
sudo mkdir -p /etc/systemd/system/mysql.service.d
# 或（服务名为 mysqld 时）
sudo mkdir -p /etc/systemd/system/mysqld.service.d
```

#### 第 4 步：注入越权启动参数（使用动态获取的路径）

将上一步获取的 `${MYSQLD_PATH}` 填入下方：

```bash
# 假设获取到的路径是 /usr/sbin/mysqld，请按实际替换
sudo tee /etc/systemd/system/mysql.service.d/override.conf << 'EOF'
[Service]
ExecStart=
ExecStart=/usr/sbin/mysqld --skip-grant-tables --skip-networking
EOF
```

> **参数说明**：`--skip-networking` 用于救援期间禁止远程访问，防止意外暴露。

#### 第 5 步：重载并启动

```bash
sudo systemctl daemon-reload
sudo systemctl start mysql   # 或 mysqld
```

#### 第 6 步：免密登录并重置密码（严格按顺序）

```bash
mysql -u root
```

进入命令行后，**必须按 1 → 2 → 3 顺序执行**：

```sql
-- 1. 唤醒权限表（若不执行此步，ALTER USER 将报错 ERROR 1290）
FLUSH PRIVILEGES;

-- 2. 重置密码（替换 'root'@'localhost' 为步骤 2.4 中查到的 Host）
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '你的新密码';

-- 3. 刷新并退出
FLUSH PRIVILEGES;
EXIT;
```

#### 第 7 步：彻底清除覆写痕迹并恢复正常

```bash
# 停止服务
sudo systemctl stop mysql

# 删除整个覆写目录（彻底消除后门）
sudo rm -rf /etc/systemd/system/mysql.service.d
# 或
sudo rm -rf /etc/systemd/system/mysqld.service.d

# 重载 Systemd
sudo systemctl daemon-reload

# 正常启动服务
sudo systemctl start mysql

# 验证新密码
mysql -u root -p
```


## 方案三：配置文件修改法（极限救援·传统备选）

**适用场景**：系统为传统 SysVinit（CentOS 6 / Ubuntu 14.04 及更早），或方案二因特殊原因无法实施。

**操作步骤**：

#### 第 1 步：停止服务

```bash
sudo service mysqld stop
# 或
sudo /etc/init.d/mysqld stop
```

#### 第 2 步：编辑主配置文件

```bash
sudo vim /etc/my.cnf
# 若文件不存在，尝试
sudo vim /etc/mysql/mysql.conf.d/mysqld.cnf
```

在 `[mysqld]` 标签段下方添加两行：

```ini
[mysqld]
skip-grant-tables
skip-networking
```

保存退出。

#### 第 3 步：启动并重置密码

```bash
sudo service mysqld start
mysql -u root
```

进入命令行后，执行标准改密流程：

```sql
FLUSH PRIVILEGES;
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '你的新密码';
FLUSH PRIVILEGES;
EXIT;
```

#### 第 4 步：恢复配置并重启（关键闭环）

```bash
sudo service mysqld stop

# 重新编辑配置文件，务必删除或注释掉添加的两行
sudo vim /etc/my.cnf
# 删除 skip-grant-tables 和 skip-networking

# 正常启动
sudo service mysqld start
mysql -u root -p
```

> **⚠️ 安全红线**：此方案最大风险是**忘记删除配置行**，导致数据库永久裸奔。操作完成后请 `cat /etc/my.cnf | grep skip` 二次确认。


## 方案四：容器环境救援法（Docker / K8s）

**适用场景**：MySQL 运行于 Docker 或 Kubernetes 容器中，忘记 root 密码。

**核心修正**：**严格禁止**手动挂载宿主机 `_data` 目录，必须使用 `--volumes-from` 继承原容器卷，避免权限错乱。

**操作步骤**：

#### 第 1 步：停止原容器（保留容器对象）

```bash
# 查看运行中的 MySQL 容器名
docker ps

# 停止容器（注意：不要加 -v 删除卷）
docker stop mysql-container
# 假设原容器名为 mysql-container
```

#### 第 2 步：启动临时救援容器（继承数据卷）

```bash
docker run -d \
  --name mysql-reset \
  --volumes-from mysql-container \
  mysql:8.0 \
  --skip-grant-tables
```

> **原理解释**：`--volumes-from mysql-container` 会完整继承原容器的所有挂载卷，且继承相同的 uid/gid 权限映射，彻底规避 `Permission Denied` 错误。

#### 第 3 步：进入临时容器执行改密

```bash
docker exec -it mysql-reset mysql -u root
```

SQL 操作：

```sql
FLUSH PRIVILEGES;
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '你的新密码';
FLUSH PRIVILEGES;
EXIT;
```

#### 第 4 步：销毁临时容器并重启原容器

```bash
docker stop mysql-reset
docker rm mysql-reset

# 重启生产容器
docker start mysql-container

# 验证新密码
docker exec -it mysql-container mysql -u root -p
```

#### 第 5 步（Kubernetes 环境特例）

若容器由 K8s StatefulSet 管理，切勿使用 `docker` 命令。应通过 `kubectl` 修改 StatefulSet 的 `command` 字段临时加入 `--skip-grant-tables`，待 Pod 重建完成并改密后，再次回滚 `command` 配置并重启 Pod。


## 附录：生产环境高频故障排查（Troubleshooting）

### 1. 报错 `ERROR 1290 (HY000): The MySQL server is running with the --skip-grant-tables option`

**原因**：在救援模式下未执行 `FLUSH PRIVILEGES;` 就直接尝试修改密码。

**解决**：严格按顺序执行，**先 `FLUSH PRIVILEGES;`，再执行 `ALTER USER`**。

### 2. 重置后用新密码登录，报错 `Access denied for user 'root'@'localhost'`

**原因**：认证插件不匹配（客户端不支持 `caching_sha2_password`）。

**解决**：改密时必须显式指定旧版插件：
```sql
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '密码';
```

### 3. Systemd 方案执行 `systemctl start mysql` 报 `203/EXEC`

**原因**：覆写文件中的 `ExecStart=` 路径写错了（硬编码陷阱）。

**解决**：按照方案二第 2 步，重新用 `systemctl cat` 或 `which` 获取真实路径，修正 `override.conf` 后，执行 `systemctl daemon-reload` 并重试。

### 4. 密码复杂度策略（validate_password）导致改密失败

**现象**：报错 `ERROR 1819 (HY000): Your password does not satisfy the current policy requirements`。

**解决**：临时降低策略等级，或设置符合复杂度的高强度密码（大小写+数字+特殊字符，长度≥12）。临时调整命令（改密后建议恢复）：
```sql
SET GLOBAL validate_password.policy = 0;   -- MySQL 8.0
SET GLOBAL validate_password_policy = 0;   -- MySQL 5.7
```

---



## 附录
#### Systemd 覆写法（简化版保存）

**适用场景**：忘记 root 密码，系统为 Systemd 管理（CentOS 7+ / Ubuntu 16+ / Debian 8+）。

**核心优势**：零侵入配置文件，操作结束删除覆写目录即可彻底消除后门，无“忘删配置行”风险。

**操作步骤**：
#### 第 1 步：停止 MySQL 服务
```bash

sudo systemctl stop mysql
# 若服务名为 mysqld
sudo systemctl stop mysqld
# 确认进程已完全退出
ps aux | grep -v grep | grep mysqld

```

#### 第 2 步：获取真实的 MySQL 启动路径（关键修正步骤）

请务必执行此步，不要照抄路径：

```bash
MYSQLD_PATH=$(systemctl cat mysql 2>/dev/null | grep -E '^ExecStart=' | head -1 | cut -d '=' -f 2 | awk '{print $1}')
# 如果变量为空（某些系统 cat 可能被屏蔽），则使用 which 备用

if [ -z "$MYSQLD_PATH" ]; then

  MYSQLD_PATH=$(which mysqld)

fi

echo "检测到的 MySQL 路径为: $MYSQLD_PATH"

# 确认路径存在且非空，再继续下一步

```

#### 第 3 步：创建 Systemd 覆写目录

```bash
sudo mkdir -p /etc/systemd/system/mysql.service.d
# 或（服务名为 mysqld 时）
sudo mkdir -p /etc/systemd/system/mysqld.service.d
```

#### 第 4 步：注入越权启动参数（使用动态获取的路径）

将上一步获取的 `${MYSQLD_PATH}` 填入下方：
```bash
# 假设获取到的路径是 /usr/sbin/mysqld，请按实际替换
sudo tee /etc/systemd/system/mysql.service.d/override.conf << 'EOF'

[Service]

ExecStart=

ExecStart=/usr/sbin/mysqld --skip-grant-tables --skip-networking

EOF

```

> **参数说明**：`--skip-networking` 用于救援期间禁止远程访问，防止意外暴露。

#### 第 5 步：重载并启动
```bash
sudo systemctl daemon-reload
sudo systemctl start mysql   # 或 mysqld
```

#### 第 6 步：免密登录并重置密码（严格按顺序）

```bash

mysql -u root

```

进入命令行后，**必须按 1 → 2 → 3 顺序执行**：

```sql
-- 1. 唤醒权限表（若不执行此步，ALTER USER 将报错 ERROR 1290）
FLUSH PRIVILEGES;
-- 2. 重置密码（替换 'root'@'localhost' 为步骤 2.4 中查到的 Host）
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '你的新密码';
-- 3. 刷新并退出
FLUSH PRIVILEGES;
EXIT;

```

#### 第 7 步：彻底清除覆写痕迹并恢复正常 

```bash

# 停止服务
sudo systemctl stop mysql 
# 删除整个覆写目录（彻底消除后门）
sudo rm -rf /etc/systemd/system/mysql.service.d
# 或
sudo rm -rf /etc/systemd/system/mysqld.service.d 
# 重载 Systemd
sudo systemctl daemon-reload
# 正常启动服务
sudo systemctl start mysql
# 验证新密码
mysql -u root -p

```