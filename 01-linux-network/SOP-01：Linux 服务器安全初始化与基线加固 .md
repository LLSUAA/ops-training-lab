# SOP-01：Linux 服务器安全初始化与基线加固 

> **适用版本**：Ubuntu 20.04 / 22.04 LTS
> **最后修订**：2026-07-19

---

## 1. 前置准备（客户端操作）
**在开始操作服务器之前，请先让需要登录服务器的用户（包括你自己）在自己的个人电脑上完成这一步：**

1. 打开终端（CMD / PowerShell / Git Bash），执行：
   ```bash
   ssh-keygen -t rsa -b 4096
   ```
2. 一路回车，生成密钥对。
3. 将 `~/.ssh/id_rsa.pub`（公钥文件）中的内容复制出来，发给服务器管理员。

---

## 2. 操作流程（服务器端）

### 2.1 账号与权限隔离
**目的：创建日常运维账号，杜绝直接使用 Root。**

1. 创建普通运维用户并设置密码：
   ```bash
   sudo useradd -m -s /bin/bash opsuser
   sudo passwd opsuser
   ```
2. 授予该用户 sudo 提权能力（**必须带 `-a` 参数**）：
   ```bash
   sudo usermod -aG sudo opsuser
   ```

---

### 2.2 部署 SSH 密钥（身份锁）
**目的：实现免密登录，彻底取代密码认证。**

1. **切换到目标用户环境**（防止家目录路径 `~` 指错）：
   ```bash
   sudo su - opsuser
   ```
2. 创建 `.ssh` 目录并赋权：
   ```bash
   mkdir ~/.ssh
   chmod 700 ~/.ssh
   ```
3. 创建授权文件，将前置准备中收到的公钥内容粘贴进去：
   ```bash
   touch ~/.ssh/authorized_keys
   vim ~/.ssh/authorized_keys
   # （按 i 粘贴，按 Esc 输入 :wq 保存）
   ```
4. 赋予文件极严苛权限（**权限赋错会导致密钥失效**）：
   ```bash
   chmod 600 ~/.ssh/authorized_keys
   ```
5. 退出回到 sudo 用户环境：
   ```bash
   exit
   ```

---

### 2.3 加固 SSH 服务端配置
**目的：关闭 Root 远程登录，关闭密码登录，仅允许密钥登录。**

1. 修改配置文件（使用健壮正则，同时覆盖注释和未注释行）：
   ```bash
   sudo sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/g' /etc/ssh/sshd_config
   sudo sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/g' /etc/ssh/sshd_config
   ```
2. 检查配置文件语法是否正确（防止写错导致服务起不来）：
   ```bash
   sudo sshd -t
   ```
3. 平滑重载服务（**严禁使用 restart**，防止当前连接被意外切断）：
   ```bash
   sudo systemctl reload sshd
   ```

---

### 2.4 基础环境标准化
**目的：统一主机标识，确保日志时间戳精准，便于多机管理。**

1. 修改主机名为规范名称（如 `web-sz-138`）：
   ```bash
   sudo hostnamectl set-hostname <规范名称>
   ```
2. **同步修改 hosts 文件**，防止 `sudo` 卡死或本机解析失败：
   ```bash
   sudo sed -i "s/127.0.1.1.*/127.0.1.1 <规范名称>/g" /etc/hosts
   ```
3. 刷新终端，使新主机名立即生效：
   ```bash
   bash
   ```
4. 配置时区为上海，并开启自动时间同步：
   ```bash
   sudo timedatectl set-timezone Asia/Shanghai
   sudo systemctl enable --now systemd-timesyncd
   ```

---

### 2.5 基础排障工具链安装
**目的：预装常用排障命令，防止遇到故障时才发现缺工具。**

```bash
sudo apt update && sudo apt install -y vim curl wget net-tools lsof htop tree git unzip zip dnsutils netcat-openbsd telnet
```


---

## 3. 验收标准（交付检查清单）

完成上述所有步骤后，**必须新开一个终端窗口**进行以下验收，确认安全策略已生效：

- [ ] 使用 `opsuser` + 私钥可以 **免密登录**。
- [ ] 使用 `opsuser` + 密码登录被 **拒绝**（提示 `Permission denied (publickey)`）。
- [ ] 使用 `root` + 密码登录被 **严格拒绝**。
- [ ] 执行 `date`，显示时间与北京时间 **分秒不差**。
- [ ] 执行 `hostname`，显示为刚才设置的 **规范名称**。

## 4. 日常三大资源巡检 
- **CPU 异常排查**：执行 `top`，按 `P` 键按 CPU 占用排序；按 `1` 键查看多核负载。
- **内存异常排查**：执行 `free -h` 查看可用内存；配合 `top` 按 `M` 键按内存占用排序。
- **磁盘满载排查**：
  1. `df -h` 确认是哪个挂载点满载。
  2. 深入该目录执行 `du -sh *` 层层定位大文件。
  3. `find / -type f -size +500M` 快速揪出超过 500M 的日志或备份包。