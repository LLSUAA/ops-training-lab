没问题，下面是替换用的完整 V2 版文档。改动集中在三处：**新增 2.6 小节**、**验收清单补充 Docker 项**、**版本信息更新**，其余原文一字未动。

---

# SOP-01：Linux 服务器安全初始化与基线加固

> **适用版本**：Ubuntu 20.04 / 22.04 LTS
> **最后修订**：2026-08-13（V2：新增 Docker 环境用户适配与权限治理）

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

### 2.6 Docker 环境用户适配与权限治理（V2 新增）
**目的：让运维用户免 sudo 管理容器；保证数据卷文件属主不紊乱；杜绝过度特权引入。**

**前置确认**：Docker Engine 已安装且服务在运行：
```bash
systemctl is-active docker    # 输出 active 方可继续；未安装请先部署 Docker Engine
```

**2.6.1 授予 Docker 操作权限（解决 permission denied）**
Docker 守护进程监听 `/var/run/docker.sock`，默认仅 root 与 docker 组可读写。

1. 将 opsuser 加入 docker 组（**必须带 `-a`，否则会丢失 sudo 组**）：
   ```bash
   sudo usermod -aG docker opsuser
   ```
2. 使组变更立即生效（无需退出重登）：
   ```bash
   sudo su - opsuser
   newgrp docker
   ```
3. 验证：
   ```bash
   groups        # 输出应同时包含 sudo 和 docker
   docker ps     # 直接列出容器，无权限报错
   ```

**2.6.2 数据卷权限治理（解决“容器生成的文件宿主机删不掉”）**
经典坑：容器默认以 root 运行，写入挂载卷的日志/数据属主为 root，宿主机 opsuser 无法修改删除。对策三选一：

- **方法 A（推荐，compose 声明式）**：先用 `id opsuser` 查宿主机 UID/GID（Ubuntu 首个普通用户通常为 1000），在 `docker-compose.yml` 中声明：
  ```yaml
  services:
    web:
      user: "1000:1000"    # 容器以与宿主机用户一致的 UID/GID 运行
      volumes:
        - ./data:/app/data
  ```
- **方法 B（自建镜像）**：Dockerfile 内建专用用户并切换：
  ```dockerfile
  RUN groupadd -g 1000 appgroup && useradd -u 1000 -g appgroup -m appuser
  USER appuser
  ```
  （alpine 系镜像改用：`addgroup -g 1000 appgroup && adduser -D -u 1000 -G appgroup appuser`）
  
- **方法 C（存量补救）**：已产生 root 属主文件时，收回属主：
  ```bash
  sudo chown -R opsuser:opsuser ./data
  ```

验证：容器写入新文件后，宿主机执行 `ls -ln ./data`，属主列应为数字 UID（如 1000），**而不是 0（root）**。

**2.6.3 容器特权管控（杜绝过度授权）**
1. 生产 compose 文件**禁止**写 `privileged: true`（除非底层系统调试）。
2. 容器内排障需临时 root 时，用临时提权进入（alpine 镜像无 bash，用 `/bin/sh`）：
   ```bash
   docker exec -u root -it <容器名或ID> /bin/bash
   ```

**安全说明（必读）**：docker 组成员可通过挂载宿主机文件系统提权，**等效于宿主机 root**。因此仅可信运维人员加入 docker 组，开发/业务账号一律不加；有更高安全要求时评估 Rootless Docker。

---



### 2.7 精细化 sudo 权限配置（最小权限）
**目的：不让用户拥有全部 sudo 权限，只授予特定命令免密执行（如重启 nginx）。**

> 场景：开发/业务人员只需重启某个服务，不该给他完整 root 能力。

1. **绝对不要手动 vim /etc/sudoers**——语法错误会导致全员无法 sudo。
   必须用 `visudo`，它编辑临时文件并在保存时自动检查语法。
2. 推荐写入独立文件（不污染主配置，撤销方便）：
   ```bash
   sudo visudo -f /etc/sudoers.d/opsuser-nginx
   ```
3. 在打开的编辑器中写入一行（替换为你的实际用户名和命令路径）：
   ```text
   opsuser ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart nginx
   ```
   > 命令路径必须是绝对路径，先用 `which systemctl` 确认。
4. 保存退出（nano: Ctrl+O 回车, Ctrl+X）。visudo 若报语法错误会拒绝保存，原文件不受影响。
5. 验证该用户被授予的权限：
   ```bash
   sudo -l -U opsuser
   ```
   输出应包含 `(ALL) NOPASSWD: /usr/bin/systemctl restart nginx`。
6. 实测：切换到 opsuser，执行 `systemctl restart nginx` 应无需密码；
   执行其他 sudo 命令仍要求密码（证明最小权限生效）。

**坑位记录：**
- 普通用户直接 `cat /etc/sudoers` 显示空/Permission denied 是正常的，
  该文件权限 0440，必须 sudo 才能读——这不是文件坏了。
- `visudo` 界面顶部显示 `/etc/sudoers.tmp` 是正常的，它是草稿文件，
  保存后自动写回目标文件。
```

同时把**验收清单**补一项：
```
- [ ] `sudo -l -U opsuser` 能看到精确到单条命令的 NOPASSWD 授权。
```

---

### 划分优先级

基础运维岗权限深度：

| 必会（高频） | 了解即可（加分） |
|---|---|
| `useradd` / `usermod -aG` 为什么带 `-a` | `/etc/sudoers.d` vs 主文件的区别 |
| `visudo` 为什么不能手写 sudoers | docker 组 ≈ root 的安全含义 |
| SSH 密钥部署 + 700/600 权限 | Rootless Docker（知道名词就行） |
| `chmod`/`chown` 基本用法 | recovery mode 恢复 sudo（极冷门） |



## 3. 验收标准（交付检查清单）

完成上述所有步骤后，**必须新开一个终端窗口**进行以下验收，确认安全策略已生效：

- [ ] 使用 `opsuser` + 私钥可以 **免密登录**。
- [ ] 使用 `opsuser` + 密码登录被 **拒绝**（提示 `Permission denied (publickey)`）。
- [ ] 使用 `root` + 密码登录被 **严格拒绝**。
- [ ] 执行 `date`，显示时间与北京时间 **分秒不差**。
- [ ] 执行 `hostname`，显示为刚才设置的 **规范名称**。
- [ ] `groups opsuser` 输出 **同时包含 sudo 与 docker**。
- [ ] `opsuser` 直接执行 `docker ps` **无需 sudo、无权限报错**。
- [ ] 容器向挂载卷写入新文件后，宿主机 `ls -ln` 查看属主 UID 与宿主机用户一致，**非 0**。

## 4. 日常三大资源巡检 
- **CPU 异常排查**：执行 `top`，按 `P` 键按 CPU 占用排序；按 `1` 键查看多核负载。
- **内存异常排查**：执行 `free -h` 查看可用内存；配合 `top` 按 `M` 键按内存占用排序。
- **磁盘满载排查**：
  1. `df -h` 确认是哪个挂载点满载。
  2. 深入该目录执行 `du -sh *` 层层定位大文件。
  3. `find / -type f -size +500M` 快速揪出超过 500M 的日志或备份包。

---

### 附
- “加入 docker 组本质是授予 `/var/run/docker.sock` 的读写权，安全上等效 root，所以只给可信运维加。”
- “容器写卷属主混乱的根因是容器内 root（UID 0）与宿主机用户 UID 不一致，用 compose 的 `user: "1000:1000"` 保持 UID 对齐。”
- “`usermod` 忘写 `-a` 会覆盖用户原有附加组，把这个作为基线检查项写进 SOP。”

