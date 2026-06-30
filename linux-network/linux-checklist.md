# Linux 服务器初始化 SOP (Standard Operating Procedure)

## 1. 目的
规范新交付 Linux 服务器的系统环境，确保满足基础的安全审计要求与统一的运维基线。

## 2. 适用范围
Ubuntu 20.04 / 22.04 LTS 环境。

## 3. 操作流程
### 3.1 账号与权限加固
1. 创建普通运维用户：`useradd -m -s /bin/bash opsuser`
2. 授予 sudo 权限：`usermod -aG sudo opsuser`
3. 禁止 root 远程登录：
   - 编辑 `/etc/ssh/sshd_config`
   - 设置 `PermitRootLogin no`
   - 重启服务：`systemctl restart sshd`

### 3.2 基础系统配置
1. 修改主机名：`hostnamectl set-hostname <规范名称>`
2. 设置时区并同步时间：
   - `timedatectl set-timezone Asia/Shanghai`
   - 验证：`timedatectl status`

### 3.3 基础排障工具链安装
执行命令安装基础组件：
`apt update && apt install -y vim curl wget net-tools lsof htop tree git unzip zip`

## 4. 验收标准
- [ ] 能使用 opsuser 成功 SSH 登录。
- [ ] root 用户直接 SSH 登录被拒绝。
- [ ] date 命令输出的时间与北京时间分秒不差。