## SOP-05：Zabbix 6.0 监控体系（一）—— Server 与 Agent 部署

> 覆盖技能点：熟悉 Zabbix 6.0 体系，能独立部署 Server/Agent 端。

### 一、架构理解（先看懂再动手）

部署前先明确三个组件的关系，否则后面排错会晕：

```
Zabbix Agent（被监控主机）
       │
       │ TCP 10050（主动/被动）
       ▼
Zabbix Server（数据收集与处理核心）
       │
       │ 读写
       ▼
   MySQL/PostgreSQL（配置与历史数据存储）
       
Zabbix Web（前端界面，通常与 Server 同机）
       │
       │ 读写
       ▼
   同一数据库
```

本次 SOP 默认将 **Server + Web + DB** 部署在同一台机器（典型中小规模方案），Agent 单独部署在被监控的 Linux 主机上。

### 二、环境说明与前置准备

本次操作基于 Ubuntu 22.04 LTS，其余系统思路一致。

#### 1. 确认系统版本
```bash
lsb_release -a
# 记录 Ubuntu 版本号，用于选择正确的 Zabbix 官方仓库
```

#### 2. 关闭防火墙（实验环境）或放行端口
```bash
# 实验环境临时关闭
sudo ufw disable

# 生产环境按需放行（Server 需 10051，Web 需 80/443）
sudo ufw allow 80/tcp
sudo ufw allow 10051/tcp
sudo ufw enable
```

#### 3. 确保时钟同步（Zabbix 对时间敏感）
```bash
sudo timedatectl set-timezone Asia/Shanghai
sudo systemctl status systemd-timesyncd
```

### 三、安装 Zabbix 6.0 LTS Server

#### 第 1 步：添加 Zabbix 官方仓库
```bash
# 下载并安装官方仓库包（Ubuntu 22.04 对应）
wget https://repo.zabbix.com/zabbix/6.0/ubuntu/pool/main/z/zabbix-release/zabbix-release_6.0-4+ubuntu22.04_all.deb
sudo dpkg -i zabbix-release_6.0-4+ubuntu22.04_all.deb
sudo apt update
```

> 其他系统请对照官方文档替换 URL，核心思路不变：加仓库 → 更新源。

#### 第 2 步：安装 Zabbix Server、Web 前端及数据库连接
```bash
sudo apt install zabbix-server-mysql zabbix-frontend-php zabbix-apache-conf zabbix-sql-scripts -y
```

包名解析：
- `zabbix-server-mysql`：Server 主程序，带 MySQL 支持
- `zabbix-frontend-php`：Web 前端
- `zabbix-apache-conf`：自动配置 Apache 虚拟主机
- `zabbix-sql-scripts`：提供初始化数据库的 SQL 脚本

#### 第 3 步：安装并初始化 MySQL（Zabbix 历史数据库）
```bash
sudo apt install mysql-server -y
sudo systemctl start mysql
sudo systemctl enable mysql
```

创建 Zabbix 数据库与用户：
```sql
sudo mysql -u root
```

```sql
CREATE DATABASE zabbix CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;
CREATE USER 'zabbix'@'localhost' IDENTIFIED BY 'YourStrongPassword123';
GRANT ALL PRIVILEGES ON zabbix.* TO 'zabbix'@'localhost';
FLUSH PRIVILEGES;
EXIT;
```

#### 第 4 步：导入 Zabbix 初始表结构
```bash
# 导入顺序：先 schema 后 images 再 data
sudo zcat /usr/share/zabbix-sql-scripts/mysql/server.sql.gz | mysql -u zabbix -p zabbix
# 输入刚刚设置的 zabbix 用户密码
```

#### 第 5 步：配置 Zabbix Server 连接数据库
编辑主配置文件：
```bash
sudo vim /etc/zabbix/zabbix_server.conf
```

找到并修改以下行：
```ini
DBHost=localhost
DBName=zabbix
DBUser=zabbix
DBPassword=YourStrongPassword123
```

#### 第 6 步：启动 Zabbix Server 与前端 Web
```bash
sudo systemctl start zabbix-server zabbix-agent2 apache2
sudo systemctl enable zabbix-server zabbix-agent2 apache2
```

### 四、Web 前端初始化（浏览器操作）

访问 `http://服务器IP/zabbix`，按提示完成：

1. **Welcome**：点击 Next
2. **Check of pre-requisites**：所有项必须 OK（如有 PHP 参数告警，按提示修改 `/etc/php/*/apache2/php.ini`，再重启 Apache）
3. **Configure DB connection**：数据库主机 `localhost`，用户名密码同上
4. **Zabbix server name**：填入服务器主机名或自定义名称
5. **Pre-installation summary**：确认信息，完成安装
6. **Login**：默认账号 `Admin`，密码 `zabbix`（大写 A）

> 登录后立即修改默认密码：Administration → Users → Admin → Change password

### 五、部署 Zabbix Agent（被监控 Linux 主机）

#### 第 1 步：在被监控主机上安装 Agent
```bash
# 同样先加官方仓库
wget https://repo.zabbix.com/zabbix/6.0/ubuntu/pool/main/z/zabbix-release/zabbix-release_6.0-4+ubuntu22.04_all.deb
sudo dpkg -i zabbix-release_6.0-4+ubuntu22.04_all.deb
sudo apt update

# 只装 Agent
sudo apt install zabbix-agent -y
```

#### 第 2 步：配置 Agent 指向 Server
```bash
sudo vim /etc/zabbix/zabbix_agentd.conf
```

修改关键参数：
```ini
Server=你的Zabbix_Server_IP        # 允许 Server 来拉数据（被动模式）
ServerActive=你的Zabbix_Server_IP  # 允许主动向 Server 推送数据
Hostname=web-hz-138               # 必须与前端创建主机时的 Host name 完全一致
```

#### 第 3 步：启动 Agent 并放行端口
```bash
sudo systemctl restart zabbix-agent
sudo systemctl enable zabbix-agent


# 先放行 SSH（避免被锁死），再放行 10050，最后启用防火墙
sudo ufw allow OpenSSH
sudo ufw allow from 你的Server_IP to any port 10050 proto tcp
sudo ufw enable
```

#### 第 4 步：在 Server 端验证 Agent 连通性
```bash
# 在 Zabbix Server 机器上执行
sudo apt install zabbix-get -y
zabbix_get -s 被监控主机IP -p 10050 -k agent.version
# 成功输出 6.0.x 即表示 Agent 可连通
```

---

### 六、验证全链路是否打通

| 检查项 | 命令/位置 | 预期结果 |
|--------|----------|----------|
| Server 运行状态 | `sudo systemctl status zabbix-server` | active (running) |
| Agent 运行状态 | `sudo systemctl status zabbix-agent` | active (running) |
| Web 前端可访问 | 浏览器访问 `/zabbix` | 登录页正常 |
| Agent 与 Server 通信 | `zabbix_get -s Agent_IP -k agent.version` | 返回版本号 |

---
