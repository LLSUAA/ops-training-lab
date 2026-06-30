# MySQL 密码管理与极限救援 SOP

## 1. 常规改密基线 (MySQL 8.0+)
登录后必须指定兼容性认证插件并刷新权限表：
`ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '密码';`
`FLUSH PRIVILEGES;`

## 2. 密码丢失的极限救援路径

### 路径一：Systemd 跨平台通用方案 (首选)
1. 停止服务：`systemctl stop mysql`
2. 创建覆写目录：`mkdir -p /etc/systemd/system/mysql.service.d`
3. 注入免密启动链：`echo -e "[Service]\nExecStart=\nExecStart=/usr/sbin/mysqld --skip-grant-tables --skip-networking" > /etc/systemd/system/mysql.service.d/override.conf`
4. 重新加载并启动：`systemctl daemon-reload && systemctl start mysql`
5. 免密登录 (`mysql -uroot`) 并执行常规改密 SQL。
6. **收尾清理 (关键)**：`rm -rf /etc/systemd/system/mysql.service.d` -> `systemctl daemon-reload` -> `systemctl restart mysql`

### 路径二：Debian/Ubuntu 专属抢救方案 (备选)
1. 提权查看后门凭据：`cat /etc/mysql/debian.cnf`
2. 提取 `user` (debian-sys-maint) 和 `password`。
3. 登录并重置 root 密码：`mysql -u debian-sys-maint -p交互输入密码` -> 执行常规改密 SQL。





# 跨平台 MySQL 8.0+ 忘记密码极限救援 SOP

## 1. 目的
规范在没有旧密码、没有系统特定后门凭据的情况下，跨平台（Ubuntu/CentOS）重置 MySQL 8.0 最高管理员 root 密码的通用标准作业程序。

## 2. 操作流程
1. **下线服务**：`systemctl stop mysql`
2. **植入免密/断网组合拳**：
   - 编辑全局配置文件（`/etc/my.cnf` 或 `/etc/mysql/mysql.conf.d/mysqld.cnf`）
   - 在 `[mysqld]` 标签下追加：
     ```ini
     skip-grant-tables
     skip-networking
     ```
3. **安全态启动**：`systemctl start mysql`
4. **越权修复 (指法三步走)**：
   - 登录：`mysql -u root`
   - 执行 SQL：
     ```sql
     FLUSH PRIVILEGES; -- 必须优先激活权限内存
     ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '新密码';
     FLUSH PRIVILEGES;
     ```
5. **合规闭环**：清除配置文件中追加的两行内容，随后重启服务：`systemctl restart mysql`

## 3. 验收标准
- [ ] 无法通过纯 `mysql -u root` 免密进库（提示拒绝访问）。
- [ ] 使用 `mysql -u root -p新密码` 能够完美看到 `Welcome to the MySQL monitor` 欢迎页。