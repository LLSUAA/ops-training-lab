# Linux 服务器初始化与基础巡检 SOP

## 1. 目的
规范新交付 Linux 服务器的系统环境，确保满足安全审计要求，并提供日常资源巡检的标准操作基线。

## 2. 账号与权限安全加固
1. **创建运维用户**：`useradd -m -s /bin/bash opsuser`
2. **授予 sudo 权限**：`usermod -aG sudo opsuser`
3. **禁止 root 远程登录**：
   - 编辑 `/etc/ssh/sshd_config`，设置 `PermitRootLogin no`
   - 重载配置：`systemctl restart sshd`

## 3. 基础系统与排障工具配置
1. **主机名与时区规范**：
   - `hostnamectl set-hostname <规范名称>`
   - `timedatectl set-timezone Asia/Shanghai`
2. **排障工具链静默安装**：
   - Ubuntu: `apt update && apt install -y vim curl wget net-tools lsof htop tree git unzip zip`
   - CentOS: `yum install -y vim curl wget net-tools lsof htop tree git unzip zip`

## 4. 日常三大资源巡检 
- **CPU 异常排查**：执行 `top`，按 `P` 键按 CPU 占用排序；按 `1` 键查看多核负载。
- **内存异常排查**：执行 `free -h` 查看可用内存；配合 `top` 按 `M` 键按内存占用排序。
- **磁盘满载排查**：
  1. `df -h` 确认是哪个挂载点满载。
  2. 深入该目录执行 `du -sh *` 层层定位大文件。
  3. `find / -type f -size +500M` 快速揪出超过 500M 的日志或备份包。