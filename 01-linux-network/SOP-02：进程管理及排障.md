

# SOP-02：进程管理及排障

> **覆盖技能点**：进程生命周期管理、资源监控、异常定位与终止、systemd 服务管理、高级排障工具使用。
> **适用版本**：CentOS 7/8、Ubuntu 20.04/22.04
> **最后修订**：2025-07（V2：全量重写版）

---

## 1. 大白话原理：进程是什么

**一句话**：程序是磁盘上的死文件，进程是跑在内存里的活实体。一个程序可以同时跑多个进程（比如开了 3 个终端就是 3 个 bash 进程）。

### 1.1 进程生命周期（五种状态）

```
        fork()
父进程 ──────────→ 子进程(Running/Ready)
                        │
                        │ 等待事件（如等磁盘IO）
                        ▼
                    Sleeping (S)
                        │
                        │ 事件完成
                        ▼
                    Running (R) ──→ 退出 ──→ Zombie (Z)
                                              │
                                              │ 父进程 wait() 回收
                                              ▼
                                          彻底消失
```

| 状态码 | 含义 | `ps` 中显示 | 说明 |
|---|---|---|---|
| R | Running/Runnable | `R` | 正在运行或在运行队列中等待 CPU |
| S | Sleeping（可中断） | `S` | 等待事件（如等网络数据），可被信号唤醒 |
| D | Disk Sleep（不可中断） | `D` | 等待磁盘 IO，**kill -9 也杀不掉**，只能等或重启 |
| Z | Zombie（僵尸） | `Z` | 已退出但父进程没回收，不占 CPU/内存，只占一个 PID 表项 |
| T | Stopped | `T` | 被 `kill -STOP` 或 `Ctrl+Z` 暂停 |

### 1.2 信号机制（kill 的本质）

`kill` 不是"杀"，是**发信号**。进程收到信号后按预设行为响应：

| 信号编号 | 名称 | 默认行为 | 能否被捕获/忽略 | 用途 |
|---|---|---|---|---|
| 1 | SIGHUP | 终止 | ✅ 可捕获 | 常用于"重载配置"（nginx -s reload 本质就是发 SIGHUP） |
| 2 | SIGINT | 终止 | ✅ 可捕获 | 等同于 `Ctrl+C` |
| 9 | SIGKILL | **立即终止** | ❌ 不可捕获 | 终极手段，进程无法拒绝 |
| 15 | SIGTERM | 终止 | ✅ 可捕获 | **默认信号**，允许进程清理资源后退出 |
| 18 | SIGCONT | 继续运行 | — | 恢复被暂停的进程 |
| 19 | SIGSTOP | 暂停 | ❌ 不可捕获 | 冻结进程（不杀，只是暂停） |

> **总结**："kill 默认发 SIGTERM(15)，给进程机会保存数据、关闭连接、释放资源。只有进程无响应时才用 kill -9(SIGKILL)，因为 SIGKILL 不可被捕获，进程无法做任何清理就直接死了，可能留下锁文件或脏数据。"

---

## 2. 实时监控：top / htop / vmstat

### 2.1 top 命令（核心中的核心）

```bash
top                    # 交互式实时视图
top -c                 # 显示完整命令行（含参数），排障时必加 -c
top -bn1               # 非交互模式，输出一次就退出（脚本中用）
```

**top 界面逐行解读：**

```
top - 14:32:01 up 45 days,  3:21,  2 users,  load average: 0.52, 0.38, 0.41
#    当前时间   运行时长   登录用户数        1分钟  5分钟  15分钟 负载

Tasks: 187 total,   1 running, 185 sleeping,   0 stopped,   1 zombie
#      总进程数     运行中     睡眠中        暂停中       僵尸数 ⚠️不为0要处理

%Cpu(s):  2.3 us,  1.1 sy,  0.0 ni, 95.8 id,  0.5 wa,  0.0 hi,  0.3 si
#         用户态   内核态   nice    空闲     IO等待⚠️  硬中断  软中断

MiB Mem :   7821.5 total,   1234.2 free,   4567.8 used,   2019.5 buff/cache
MiB Swap:   2048.0 total,   2048.0 free,      0.0 used.   2891.3 avail Mem
```

**关键指标判断标准：**

| 指标 | 正常范围 | 异常判断 |
|---|---|---|
| load average（1分钟） | < CPU 核心数 | 持续超过核心数 = CPU 瓶颈 |
| %wa（IO wait） | < 5% | > 20% = 磁盘 IO 瓶颈 |
| zombie | 0 | > 0 需排查父进程 |
| 单进程 %CPU | < 80% | 持续 100% = 死循环或挖矿 |
| 单进程 %MEM | 视业务 | 持续增长不释放 = 内存泄漏 |

**top 交互快捷键：**

| 按键 | 作用 |
|---|---|
| `P` | 按 CPU 使用率排序 |
| `M` | 按内存使用率排序 |
| `T` | 按累计运行时间排序 |
| `1` | 展开每个 CPU 核心的使用率 |
| `H` | 切换线程视图 |
| `k` | 输入 PID 杀进程 |
| `q` | 退出 |

### 2.2 htop（更友好的交互界面）

```bash
sudo apt install htop -y    # Ubuntu
sudo yum install htop -y    # CentOS

htop                         # 启动
```

优势：支持鼠标点击、颜色区分、F5 树状视图（看父子关系）、F9 直接杀进程。

### 2.3 vmstat（系统整体健康度）

```bash
vmstat 1 5    # 每秒采样一次，共 5 次
```

**关键列：**

| 列 | 含义 | 异常判断 |
|---|---|---|
| r | 等待 CPU 的进程数 | 持续 > CPU 核心数 = CPU 不够用 |
| b | 不可中断睡眠进程数（D 状态） | 持续 > 0 = IO 阻塞 |
| si/so | swap 换入/换出 | 持续 > 0 = 物理内存不足 |
| wa | IO 等待占比 | > 20% = 磁盘瓶颈 |

---

## 3. 进程查看与过滤

### 3.1 ps 命令（最常用）

```bash
ps aux                          # BSD 风格：显示所有进程（含参数、CPU、内存占比）
ps -ef                          # System V 风格：显示所有进程（含 PPID 父进程号）
ps aux --sort=-%cpu             # 按 CPU 降序排列（找最吃 CPU 的进程）
ps aux --sort=-%mem             # 按内存降序排列（找最吃内存的进程）
ps aux | grep nginx             # 过滤 nginx 进程
ps -p 1234 -o pid,ppid,user,%cpu,%mem,cmd   # 查看特定 PID 的详细信息
ps -ef | grep -v grep | grep java           # 排除 grep 自身，只看 java
```

**ps aux 输出列解读：**

```
USER  PID  %CPU  %MEM  VSZ    RSS   TTY  STAT  START  TIME   COMMAND
root  1234  0.0   0.5  225000 40960 ?    Ssl   Jun01  12:30  /usr/sbin/nginx
#     #     #     #     #      #     #    #     #      #      #
#     进程ID CPU%  内存%  虚拟内存 物理内存 终端  状态   启动时间 累计CPU时间 完整命令
```

### 3.2 pgrep / pidof（更简洁的查找）

```bash
pgrep -a nginx        # -a 显示完整命令行，比 ps|grep 更干净
pgrep -u appuser      # 查某用户的所有进程
pgrep -f "python.*app"  # -f 匹配完整命令行（含参数）
pidof nginx           # 只返回 PID 列表（脚本中好用）
```

### 3.3 进程树（看父子关系）

```bash
pstree -p             # 树状显示所有进程及 PID
pstree -p 1234        # 只看某个进程的子树
ps -ef --forest       # 带缩进的树状格式
```

> **排障价值**：僵尸进程的父进程是谁？用 `pstree` 一眼看出层级关系。

---

## 4. 端口与进程关联

**目的**：排障 `Connection refused` 或确认服务是否真的在监听。

```bash
# 查看所有监听端口及对应进程
sudo ss -tlnp
# -t TCP  -l 仅监听  -n 显示数字端口  -p 显示进程名和PID

# 查看特定端口被谁占用
sudo ss -tlnp | grep :80
sudo lsof -i :80          # 更直观，显示进程名、PID、用户

# 查看所有网络连接（含 ESTABLISHED）
sudo ss -tnp | grep :3306   # 看谁在连 MySQL

# 查看某进程打开了哪些端口
sudo lsof -i -a -p 1234     # -a 表示 AND 关系
```

**ss vs netstat：**

| 维度 | ss | netstat |
|---|---|---|
| 速度 | 快（直接读 /proc/net） | 慢（遍历所有 socket） |
| 信息量 | 更丰富（含内存、拥塞窗口） | 基础 |
| 推荐度 | ✅ 首选 | 老系统没有 ss 时才用 |

---

## 5. 终止进程标准流程（分级操作）

### 5.1 标准三步走

```bash
# 第一步：温柔终止（给进程清理的机会）
kill 1234                    # 默认 SIGTERM(15)
# 或
sudo systemctl stop nginx    # systemd 管理的服务优先用这个

# 第二步：等 5 秒，确认是否真的退了
sleep 5 && ps -p 1234       # 如果没输出说明已退出

# 第三步：强制终止（进程无响应时的终极手段）
kill -9 1234                 # SIGKILL，内核直接回收，进程无法拒绝
```

### 5.2 按名称终止

```bash
pkill -15 nginx              # 向所有 nginx 进程发 SIGTERM
pkill -9 -f "python app.py"  # 按完整命令行匹配，强制杀
killall -9 java              # 杀掉所有名为 java 的进程（⚠️ 慎用）
```

### 5.3 批量终止（脚本场景）

```bash
# 找到所有匹配进程并逐个发信号（比 xargs kill -9 更安全）
pgrep -f "worker.py" | xargs -I {} kill -15 {}

# 如果确认要强制杀
pgrep -f "worker.py" | xargs -I {} kill -9 {}
```

### 5.4 暂停与恢复（不杀，只是冻结）

```bash
kill -STOP 1234    # 暂停进程（CPU 占用归零，但内存保留）
kill -CONT 1234    # 恢复运行
# 场景：生产环境临时冻结某个异常进程，保留现场供排查
```

### 5.5 ⚠️ 绝对不能 kill -9 的情况

| 场景 | 原因 | 正确做法 |
|---|---|---|
| MySQL/PostgreSQL | 数据文件可能损坏，重启需 crash recovery | 先 `systemctl stop`，等它自己 flush |
| 正在写大文件的进程 | 文件写一半，变成损坏文件 | 等写完或 SIGTERM 让它自己收尾 |
| D 状态进程 | kill -9 也杀不掉（不可中断睡眠） | 只能等 IO 完成或重启机器 |

---

## 6. systemd 服务管理（生产标准）

### 6.1 常用命令

```bash
sudo systemctl start nginx        # 启动
sudo systemctl stop nginx         # 停止
sudo systemctl restart nginx      # 重启（先 stop 再 start，会断连接）
sudo systemctl reload nginx       # 平滑重载（不断连接，优先用这个）
sudo systemctl status nginx       # 查看状态（含最近几行日志）
sudo systemctl enable nginx       # 开机自启
sudo systemctl disable nginx      # 取消开机自启
sudo systemctl is-enabled nginx   # 查询是否开机自启
sudo systemctl list-units --type=service --state=running  # 列出所有运行中的服务
```

### 6.2 查看服务日志（排障核心）

```bash
journalctl -u nginx -xe           # -u 指定服务  -x 显示帮助  -e 跳到最新
journalctl -u nginx --since "10 min ago"   # 最近 10 分钟的日志
journalctl -u nginx -f            # 实时跟踪（类似 tail -f）
journalctl -u nginx --no-pager -n 50       # 只看最后 50 行，不分页
```

### 6.3 服务起不来的排查流程

```bash
# 1. 看状态
sudo systemctl status nginx
# 关注：Active: failed / activating / deactivating

# 2. 看日志
journalctl -u nginx -xe
# 常见报错：端口被占、配置文件语法错误、权限不足、依赖服务未启动

# 3. 检查配置
sudo nginx -t                     # Nginx
sudo sshd -t                      # SSHD
sudo mysqld --validate-config     # MySQL 8.0+

# 4. 检查端口冲突
sudo ss -tlnp | grep :80         # 看 80 端口被谁占了

# 5. 检查依赖
sudo systemctl status mysql       # 比如 PHP 依赖 MySQL
```

### 6.4 自定义 systemd 服务文件（加分项）

```ini
# /etc/systemd/system/myapp.service
[Unit]
Description=My Application          # 服务描述
After=network.target mysql.service  # 在网络和 MySQL 之后启动
Wants=mysql.service                 # 弱依赖（MySQL 挂了不阻止本服务启动）

[Service]
Type=simple                         # 服务类型（simple/forking/notify）
User=appuser                        # 以哪个用户运行（不要用 root！）
Group=appuser
WorkingDirectory=/opt/myapp         # 工作目录
ExecStart=/opt/myapp/bin/start      # 启动命令
ExecReload=/bin/kill -HUP $MAINPID  # reload 时发 SIGHUP
Restart=on-failure                  # 异常退出时自动重启
RestartSec=5                        # 重启间隔 5 秒
LimitNOFILE=65535                   # 最大打开文件数（高并发必调）

[Install]
WantedBy=multi-user.target          # 多用户模式下自启
```

```bash
sudo systemctl daemon-reload        # 改了 service 文件必须执行
sudo systemctl start myapp
sudo systemctl enable myapp
```

---

## 7. 后台进程与守护化

### 7.1 临时后台（开发调试用）

```bash
command &                    # 放到后台运行，但终端关闭进程也会死
Ctrl+Z                       # 暂停当前前台进程
bg                           # 让暂停的进程在后台继续运行
fg                           # 拉回前台
jobs                         # 查看当前终端的后台任务
```

### 7.2 脱离终端（nohup / screen / tmux）

```bash
# nohup：终端关闭后进程继续运行
nohup python app.py > /var/log/app.log 2>&1 &
# nohup = no hang up（不挂断）
# > 标准输出重定向  2>&1 = 标准错误也重定向到同一文件  & = 后台

# tmux（推荐，可断开重连）
tmux new -s mywork           # 创建会话
# 在里面运行命令...
# Ctrl+B 然后按 D = 断开会话（进程继续跑）
tmux attach -t mywork        # 重新连接
```

### 7.3 生产标准：systemd

> 临时跑用 `nohup`，长期服务**必须用 systemd**。原因：自动重启、开机自启、日志统一管理、资源限制。

---

## 8. 进程资源限制

### 8.1 ulimit（单用户/单进程限制）

```bash
ulimit -a                    # 查看当前所有资源限制
ulimit -n                    # 查看最大打开文件数（高并发必关注）
ulimit -n 65535              # 临时调大（当前 shell 生效）

# 永久修改：/etc/security/limits.conf
echo "* soft nofile 65535" >> /etc/security/limits.conf
echo "* hard nofile 65535" >> /etc/security/limits.conf
# soft = 软限制（可被进程自己调大）
# hard = 硬限制（不可超过）
```

> **高频**："Nginx 报 `too many open files` 怎么办？" → 调大 `worker_rlimit_nofile` + 系统 `ulimit -n` + systemd 的 `LimitNOFILE`。

### 8.2 cgroups（容器底层原理）

```bash
# Docker 本质就是用 cgroups 限制容器的 CPU/内存
docker run --cpus="1.5" --memory="512m" nginx
# 限制该容器最多用 1.5 核 CPU、512MB 内存

# 查看容器的 cgroup 限制
docker inspect <容器名> | grep -i -A5 "HostConfig"
```

---

## 9. 进程异常排查（高频）

### 9.1 CPU 飙升至 100%

```bash
# 第一步：锁定进程
top -c                       # 按 P 排序，找到 %CPU 最高的进程，记下 PID

# 第二步：锁定线程（Java 场景）
top -Hp <PID>                # -H 显示线程级别，找到最吃 CPU 的线程 PID

# 第三步：转 16 进制（Java 堆栈用 16 进制标识线程）
printf "%x\n" <线程PID>      # 比如线程 PID 是 12345 → 输出 3039

# 第四步：导出堆栈
jstack <进程PID> | grep -A 20 "nid=0x3039"
# 定位到具体哪行代码在死循环/死锁

# 非 Java 场景：用 strace 看系统调用
strace -p <PID> -c           # -c 统计各系统调用占比
strace -p <PID> -f -tt      # -f 跟踪子线程  -tt 带时间戳
```

### 9.2 内存持续增长（内存泄漏）

```bash
# 第一步：观察趋势
watch -n 2 'ps -p <PID> -o pid,rss,vsz,cmd'
# RSS 持续增长不回落 = 疑似泄漏

# 第二步：看内存分布
pmap -x <PID> | tail -1      # 查看进程内存映射摘要
pmap -x <PID> | sort -k3 -n -r | head   # 按大小排序，找异常大的段

# 第三步：对比历史
smem -p -P <进程名>          # 更直观的内存对比（需安装）

# 第四步：终极手段
valgrind --tool=massif ./app  # 内存分析（性能会大幅下降，测试环境用）
```

### 9.3 僵尸进程（Zombie / defunct）

```bash
# 第一步：确认僵尸进程
ps aux | grep -w Z           # 或 top 头部看 zombie 数

# 第二步：找父进程
ps -o ppid= -p <僵尸PID>     # 输出父进程 PID
# 或
ps -ef | grep defunct        # 直接看 PPID 列

# 第三步：处理
kill -15 <父进程PID>          # 先温柔通知父进程回收
# 如果父进程不响应：
kill -9 <父进程PID>           # 杀掉父进程，僵尸会被 init/systemd 接管并回收

# ⚠️ 如果父进程是 systemd(PID=1)，僵尸无法被杀，只能重启系统
# 但少量僵尸无害，只是占一个 PID 表项
```

### 9.4 OOM（Out of Memory，内存耗尽被内核杀掉）

```bash
# 第一步：确认是否发生过 OOM
dmesg | grep -i "oom\|out of memory\|killed process"
# 或
journalctl -k | grep -i oom

# 第二步：看谁被杀了
# 输出示例：Out of memory: Killed process 12345 (java) total-vm:8388608kB

# 第三步：看 OOM 评分（谁最可能被杀）
cat /proc/<PID>/oom_score     # 分数越高越容易被杀
cat /proc/<PID>/oom_score_adj # 可手动调整（-1000 到 1000）

# 第四步：预防
# 方法一：给关键进程设保护
echo -1000 > /proc/<PID>/oom_score_adj    # 设为 -1000 永不被 OOM 杀

# 方法二：加 swap（临时缓解）
# 方法三：加内存 / 优化应用 / 限制进程内存（cgroups）
```

### 9.5 文件被删除但磁盘空间未释放

```bash
# 现象：df 显示磁盘满，但 du 加起来远小于 df 的已用空间
# 原因：文件被 rm 了，但进程仍持有文件描述符，内核不释放磁盘块

# 第一步：找出这类文件
sudo lsof | grep deleted
# 输出示例：nginx  1234  root  5w  REG  8,1  2147483648  131234 /var/log/access.log (deleted)

# 第二步：释放空间
sudo systemctl restart nginx   # 重启进程，文件描述符关闭，空间立即释放
# 或者不重启：
> /proc/1234/fd/5             # 清空该文件描述符对应的内容（立即释放空间）

# 第三步：预防
# 配置 logrotate 时用 copytruncate 模式，避免 rename 后进程仍写旧文件
```

---

## 10. 高级排障工具

### 10.1 strace（系统调用跟踪）

```bash
strace -p <PID>              # 附加到运行中的进程，实时看系统调用
strace -p <PID> -e trace=network   # 只看网络相关调用
strace -p <PID> -e trace=file      # 只看文件操作
strace -p <PID> -c             # 统计模式：各系统调用次数和耗时
strace -f -p <PID>           # -f 跟踪子进程/子线程

# 经典场景：进程卡住不动，strace 一看发现卡在 read() 等某个 socket
# → 说明在等网络数据 → 去查对端服务
```

### 10.2 lsof（列出打开的文件）

```bash
lsof -p <PID>               # 某进程打开了哪些文件
lsof -i :3306               # 谁在用 3306 端口
lsof -u appuser             # 某用户打开的所有文件
lsof +D /var/log/           # 谁在访问这个目录下的文件
lsof | grep deleted          # 已删除但未释放的文件（经典！）
lsof -n | awk '{print $2}' | sort | uniq -c | sort -nr | head
# ↑ 统计哪个进程打开的文件最多（排查 fd 泄漏）
```

### 10.3 /proc 文件系统（进程的内核视图）

```bash
ls /proc/<PID>/              # 进程的所有内核信息
cat /proc/<PID>/status       # 进程状态、内存、线程数
cat /proc/<PID>/fd | wc -l   # 当前打开的文件描述符数量
cat /proc/<PID>/limits       # 该进程的资源限制
cat /proc/<PID>/cmdline      # 完整启动命令（含参数）
cat /proc/<PID>/environ      # 环境变量
ls -la /proc/<PID>/cwd       # 工作目录
ls -la /proc/<PID>/exe       # 可执行文件路径
```

---

## 11. 服务异常排查 8 步法

```
1. systemctl status 服务名       → 看状态（active/failed/activating）
2. journalctl -u 服务名 -xe      → 看系统日志
3. 查看服务自身日志              → /var/log/xxx/error.log
4. 检查配置文件语法              → nginx -t / sshd -t / mysqld --validate-config
5. 检查端口是否被占用            → ss -tlnp | grep :端口
6. 检查权限是否正确              → ls -la 相关目录和文件
7. 检查磁盘是否满               → df -h（磁盘满会导致各种诡异报错）
8. 检查依赖服务是否正常          → 如 PHP 依赖 MySQL，MySQL 依赖磁盘
```

---

## 12. 验收标准

- [ ] 能用 `top` 快速定位 CPU/内存异常进程
- [ ] 能用 `ps`/`pgrep` 精确过滤目标进程
- [ ] 能用 `ss`/`lsof` 确认端口与进程的对应关系
- [ ] 能按 SIGTERM → 等待 → SIGKILL 的标准流程终止进程
- [ ] 能用 `journalctl` 排查服务启动失败原因
- [ ] 能处理僵尸进程、OOM、deleted 文件未释放等经典场景
- [ ] 能编写自定义 systemd service 文件

---

## 13. 思维流程

> "进程管理分**监控、定位、处置**三步：
>
> **监控**：日常用 `top -c` 看整体负载和 load average，load 持续超过 CPU 核心数就说明有瓶颈。关注 %wa 判断 IO 问题，关注 zombie 数判断是否有进程回收异常。
>
> **定位**：锁定异常进程后，用 `top -Hp` 下钻到线程级别，Java 场景转 16 进制配合 `jstack` 看堆栈；非 Java 用 `strace -p` 跟踪系统调用看卡在哪里。内存问题用 `pmap` 看分布，OOM 用 `dmesg | grep oom` 确认。
>
> **处置**：终止进程遵循分级原则——先 `kill -15`(SIGTERM) 给进程清理机会，等 5 秒不退再 `kill -9`(SIGKILL) 强杀。但数据库类进程绝不直接 kill -9，必须走 `systemctl stop` 让它自己 flush。生产服务全部用 systemd 管理，配置 `Restart=on-failure` 实现异常自动拉起。
>
> 经典坑我也遇到过：`df` 显示磁盘满但 `du` 对不上，用 `lsof | grep deleted` 找到被删除但句柄未释放的文件，重启对应进程立即释放空间。"

---

## 14. 避坑清单

| # | 坑 | 后果 | 对策 |
|---|---|---|---|
| 1 | 对数据库进程直接 `kill -9` | 数据文件损坏，重启需 crash recovery | 永远先 `systemctl stop`，等它自己退出 |
| 2 | `kill -9` 杀 D 状态进程 | 杀不掉（不可中断睡眠） | 只能等 IO 完成或重启机器 |
| 3 | `pkill` 模式写太宽泛 | 误杀无关进程（如 `pkill python` 杀掉了所有 Python） | 用 `pkill -f` 精确匹配完整命令行 |
| 4 | 改了 systemd service 文件没 `daemon-reload` | 新配置不生效 | `systemctl daemon-reload` 是必须步骤 |
| 5 | `ulimit -n` 只在当前 shell 生效 | 换个终端或重启就失效 | 写入 `/etc/security/limits.conf` 永久生效 |
| 6 | `nohup` 跑的服务没人管 | 挂了不会自动拉起 | 生产必须用 systemd + `Restart=on-failure` |
| 7 | 僵尸进程直接 kill 僵尸本身 | 无效（僵尸已经死了，kill 的是空壳） | 要杀它的**父进程** |
| 8 | `> /proc/PID/fd/N` 清空文件时写错 fd 号 | 可能清空错误的文件 | 先用 `ls -la /proc/PID/fd/` 确认对应关系 |

---

## 附：命令速查对照表

| 场景 | 命令 |
|---|---|
| 看整体负载 | `top` / `uptime` |
| 找最吃 CPU 的进程 | `top -c` 按 P / `ps aux --sort=-%cpu \| head` |
| 找最吃内存的进程 | `ps aux --sort=-%mem \| head` |
| 看某进程详情 | `ps -p PID -o pid,ppid,user,%cpu,%mem,cmd` |
| 看进程树 | `pstree -p` |
| 看端口占用 | `ss -tlnp \| grep :端口` / `lsof -i :端口` |
| 温柔杀进程 | `kill PID`（SIGTERM） |
| 强制杀进程 | `kill -9 PID`（SIGKILL） |
| 按名杀进程 | `pkill -15 进程名` |
| 看服务日志 | `journalctl -u 服务名 -xe` |
| 实时跟踪日志 | `journalctl -u 服务名 -f` |
| 查 OOM | `dmesg \| grep -i oom` |
| 查 deleted 文件 | `lsof \| grep deleted` |
| 跟踪系统调用 | `strace -p PID` |
| 看进程打开的文件 | `lsof -p PID` |
| 看进程资源限制 | `cat /proc/PID/limits` |
| 暂停/恢复进程 | `kill -STOP PID` / `kill -CONT PID` |

---

