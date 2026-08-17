

# SOP-06：基础网络与服务连通性排障

> **覆盖技能点**：OSI/TCP-IP 分层排障思维、DNS 解析、路由追踪、端口连通性、防火墙/安全组、抓包分析基础。
> **适用版本**：CentOS 7/8、Ubuntu 20.04/22.04
> **最后修订**：2025-07（V2：全量重写版）

---

## 1. 大白话原理：分层排障思维

网络问题最怕"乱试"。记住一个原则：**从下往上排查，先确认底层通不通，再看上层协议**。

```
应用层    → HTTP/HTTPS/DNS 协议是否正确？（curl/dig）
传输层    → TCP/UDP 端口是否可达？（ss/telnet/nc）
网络层    → IP 是否可达？路由是否正确？（ping/traceroute/ip route）
数据链路层 → 网卡是否 UP？MAC 是否正常？（ip link/ethtool）
物理层    → 网线/光纤/云盘虚拟网卡是否正常？（云平台控制台）
```

> **总结**："网络排障我遵循自底向上的分层思路：先看网卡和链路状态，再 ping 确认三层可达，然后 ss/nc 测端口，最后 curl/dig 查应用层协议。每一层排除了才往上一层走，避免在应用层浪费时间而实际是路由或防火墙的问题。"

---

## 2. 第一层：网卡与链路状态

### 2.1 查看网卡状态

```bash
ip link show                # 查看所有网卡的链路状态
# 输出示例：
# 2: eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 ...
#                              ↑↑        ↑↑
#                           管理状态   链路状态
# UP = 网卡已启用（管理层面）
# LOWER_UP = 物理链路已连接（网线插了/虚拟网卡绑定了）

ip addr show                # 查看 IP 地址、子网掩码、MAC
# 关注：inet 192.168.1.100/24 ← IP 和掩码是否正确

ip -s link show eth0        # 查看网卡统计信息（丢包、错误计数）
# RX errors / TX errors / dropped ≠ 0 → 链路层有问题
```

### 2.2 常见问题

| 现象 | 原因 | 修复 |
|---|---|---|
| `state DOWN` | 网卡被禁用 | `sudo ip link set eth0 up` |
| 无 `LOWER_UP` | 网线未插/虚拟网卡未绑定 | 检查物理连接或云平台控制台 |
| 无 IP 地址 | DHCP 失败/静态配置丢失 | `dhclient eth0` 或手动配置 |
| RX/TX errors 持续增长 | 网卡故障/MTU 不匹配/驱动问题 | `ethtool eth0` 查速率双工，换网线/换驱动 |

### 2.3 ethtool（网卡底层诊断）

```bash
sudo ethtool eth0           # 查看网卡速率、双工、自动协商
# Speed: 1000Mb/s   Duplex: Full   Auto-negotiation: on ← 正常
# Speed: Unknown!   ← 链路未建立

sudo ethtool -S eth0        # 查看详细计数器（丢包、CRC 错误等）
sudo ethtool -t eth0        # 网卡自检（部分网卡支持）
```

---

## 3. 第二层：IP 连通性与路由

### 3.1 ping（ICMP 三层可达性）

```bash
ping -c 4 192.168.1.1       # -c 4 发 4 个包就停（默认无限）
ping -c 4 -W 2 10.0.0.1     # -W 2 超时 2 秒（默认很长）
ping -c 4 -s 1472 -M do 10.0.0.1   # 测试 MTU（1472+28=1500）
# -s 1472 = ICMP payload 大小  -M do = 禁止分片
# 如果报错 "Frag needed" → 路径 MTU < 1500

ping6 -c 4 fe80::1%eth0     # IPv6 ping（需指定接口）
```

**ping 结果解读：**

| 现象 | 含义 | 下一步 |
|---|---|---|
| 正常回复，延迟稳定 | 三层可达 | 继续往上层排查 |
| `Request timeout` / 100% loss | 不可达或被防火墙丢弃 ICMP | traceroute + 检查防火墙 |
| 部分丢包 | 链路不稳定/拥塞/限速 | mtr 持续观察 |
| 延迟忽高忽低 | 网络抖动/QoS 限速 | mtr + 联系运营商/云平台 |
| `Destination Host Unreachable` | 本地路由表中无到达目标的路由 | `ip route get 目标IP` 查路由 |

> ⚠️ **ping 不通 ≠ 服务不通**：很多服务器/云安全组禁了 ICMP。ping 通也不代表端口通。ping 只是初步判断。

### 3.2 traceroute / mtr（路径追踪）

```bash
# traceroute：逐跳探测路径
traceroute -n 10.0.0.1      # -n 不反解域名（快）
traceroute -T -p 80 10.0.0.1   # -T 用 TCP SYN 探测（绕过 ICMP 封锁）
traceroute -U -p 53 10.0.0.1   # -U 用 UDP 探测

# mtr：traceroute + ping 的结合体（推荐！）
mtr -n --report-cycles 10 10.0.0.1
# -n 不反解  --report-cycles 10 跑 10 轮后输出报告
# 交互式模式直接 mtr 10.0.0.1，实时看每跳的丢包率和延迟
```

**mtr 输出解读：**

```
HOST              LOSS%  SNT   LAST   AVG  BEST  WRST STDEV
1. gateway         0.0%   10    0.3   0.3   0.2   0.5   0.1
2. isp-router      0.0%   10    1.2   1.3   1.1   1.8   0.2
3. ???            90.0%   10    0.0   0.0   0.0   0.0   0.0  ← 该节点禁 ICMP，不代表真丢包
4. target          0.0%   10   15.2  15.5  14.8  17.1   0.7
```

> **关键判断**：只有当**后续所有跳**都丢包时，当前跳才是真故障点。单跳丢包但后面正常 = 该节点限流/禁 ICMP，不是问题。

### 3.3 路由表检查

```bash
ip route show               # 查看完整路由表
ip route get 10.0.0.1       # 查去往某 IP 走哪条路由、哪个网卡、哪个网关
# 输出示例：10.0.0.1 via 192.168.1.1 dev eth0 src 192.168.1.100

ip rule list                # 查看策略路由规则（多网卡/多出口场景）
ip route show table main    # 查看主路由表
ip route show table 100     # 查看自定义路由表
```

**常见路由问题：**

| 现象 | 原因 | 修复 |
|---|---|---|
| `ip route get` 返回 `unreachable` | 无匹配路由 | 添加路由或检查网关 |
| 走了错误的网卡 | 路由优先级不对 | `ip route add ... metric 100` 调整优先级 |
| 默认网关缺失 | DHCP 失败/手动配错 | `ip route add default via 网关 dev eth0` |
| 双网卡回程不对称 | 去程走 eth0，回程走 eth1 | 配置策略路由或对称路由 |

---

## 4. 第三层：端口连通性（TCP/UDP）

### 4.1 ss（首选工具）

```bash
# 查看本机监听端口
sudo ss -tlnp               # TCP 监听 + 数字端口 + 进程名
sudo ss -ulnp               # UDP 监听
sudo ss -tlnp | grep :80    # 查特定端口

# 查看已建立的连接
sudo ss -tnp                # TCP 已建立连接
sudo ss -tnp | grep :3306   # 谁在连 MySQL

# 连接状态统计
ss -s                       # 汇总统计（ESTAB/CLOSE-WAIT/TIME-WAIT 数量）
```

**ss 状态速查：**

| 状态 | 含义 | 异常判断 |
|---|---|---|
| LISTEN | 正在监听 | 正常 |
| ESTAB | 已建立连接 | 正常 |
| TIME-WAIT | 主动关闭方等待 2MSL | 大量堆积 = 短连接过多，可调内核参数 |
| CLOSE-WAIT | 被动关闭方未调用 close() | 大量堆积 = **应用代码 bug**（没关连接） |
| SYN-RECV | 收到 SYN 未回 ACK | 大量堆积 = SYN Flood 攻击或 backlog 太小 |
| FIN-WAIT-2 | 主动关闭方发了 FIN 对方未回 FIN | 大量堆积 = 对端异常 |

### 4.2 测试远程端口连通性

```bash
# 方法一：nc（推荐，轻量）
nc -zv -w 3 10.0.0.1 80     # -z 扫描模式  -v 详细  -w 3 超时 3 秒
# 成功：Connection to 10.0.0.1 80 port [tcp/http] succeeded!
# 失败：Connection timed out / Connection refused

# 方法二：telnet（老系统没有 nc 时用）
telnet 10.0.0.1 80          # 成功后按 Ctrl+] 再 quit 退出

# 方法三：curl（仅 HTTP/HTTPS）
curl -v --connect-timeout 3 telnet://10.0.0.1:80

# 方法四：bash 内置（无需安装任何工具）
timeout 3 bash -c 'echo > /dev/tcp/10.0.0.1/80' && echo "OPEN" || echo "CLOSED"
```

**端口不通的三种情况及对策：**

| 现象 | 含义 | 排查方向 |
|---|---|---|
| `Connection refused` | 目标 IP 可达，但端口没人在监听 | 服务没启动 / 监听了 127.0.0.1 而非 0.0.0.0 |
| `Connection timed out` | 包被丢弃了（防火墙/安全组/路由黑洞） | 检查 iptables/nftables/云安全组 |
| 长时间 hang 住无响应 | 中间设备静默丢包 | traceroute/mtr 定位丢包节点 |

### 4.3 检查服务监听地址

```bash
sudo ss -tlnp | grep nginx
# LISTEN 0 511  127.0.0.1:80   ← 只监听本地，外部访问不了！
# LISTEN 0 511  0.0.0.0:80     ← 监听所有网卡，外部可访问 ✅
# LISTEN 0 511  *:80           ← 同上（IPv4+IPv6）
```

> **高频坑**：服务启动了、端口也在监听，但外部访问不了 → 大概率是监听了 `127.0.0.1` 而非 `0.0.0.0`。改配置文件中的 `listen` 或 `bind` 地址。

---

## 5. 第四层：防火墙与安全组

### 5.1 iptables / nftables（主机防火墙）

```bash
# ===== iptables =====
sudo iptables -L -n -v --line-numbers   # 列出所有规则（含命中计数）
# -n 不反解  -v 显示包/字节计数  --line-numbers 显示行号

sudo iptables -L INPUT -n -v            # 只看 INPUT 链
sudo iptables -S                          # 以命令格式输出（方便复制还原）

# 临时放行端口
sudo iptables -I INPUT 1 -p tcp --dport 8080 -j ACCEPT
# -I INPUT 1 = 插入到 INPUT 链第 1 条（优先匹配）

# 删除规则
sudo iptables -D INPUT 3                # 删除 INPUT 链第 3 条

# 清空所有规则（⚠️ 危险！SSH 可能被断）
sudo iptables -F && sudo iptables -X

# ===== nftables（新版替代）=====
sudo nft list ruleset                     # 列出所有规则
sudo nft list chain inet filter input     # 只看 input 链
```

### 5.2 firewalld（CentOS/RHEL 默认）

```bash
sudo firewall-cmd --state                 # 是否运行中
sudo firewall-cmd --list-all              # 列出所有区域、服务、端口
sudo firewall-cmd --add-port=8080/tcp --permanent   # 永久放行
sudo firewall-cmd --add-service=http --permanent    # 放行预定义服务
sudo firewall-cmd --reload                # 重载使 permanent 生效
sudo firewall-cmd --remove-port=8080/tcp --permanent  # 移除
```

### 5.3 ufw（Ubuntu 默认）

```bash
sudo ufw status verbose                   # 查看详细状态
sudo ufw allow 8080/tcp                   # 放行端口
sudo ufw allow from 10.0.0.0/8 to any port 3306   # 限定源 IP
sudo ufw deny 22                          # 拒绝 SSH
sudo ufw reload                           # 重载
sudo ufw disable                          # 关闭防火墙（⚠️ 慎用）
```

### 5.4 云安全组（最容易忽略的一层）

> **铁律**：云上排障，**先查安全组再查主机防火墙**。安全组在虚拟化层拦截，主机 iptables 根本看不到被安全组挡掉的包。

排查清单：
- [ ] 入方向是否放行了目标端口
- [ ] 源 IP 范围是否正确（0.0.0.0/0 vs 特定 CIDR）
- [ ] 出方向是否限制了回包（少见但有）
- [ ] 是否绑定了正确的安全组（实例可能换了安全组忘了改）

### 5.5 防火墙排障流程图

```
端口不通
  │
  ├── ss -tlnp 确认服务在监听？
  │     └── 否 → 启动服务 / 修改监听地址
  │
  ├── 云安全组放行了？
  │     └── 否 → 云平台控制台添加入方向规则
  │
  ├── 主机防火墙放行了？
  │     ├── iptables -L -n | grep 端口
  │     ├── firewall-cmd --list-all
  │     └── ufw status
  │
  ├── SELinux/AppArmor 拦截了？
  │     └── sestatus / aa-status
  │
  └── 以上都正常 → tcpdump 抓包确认包到底到哪一层被丢了
```

---

## 6. 第五层：DNS 解析

### 6.1 dig（首选 DNS 诊断工具）

```bash
dig example.com                    # A 记录查询
dig example.com +short             # 只显示 IP（简洁）
dig example.com @8.8.8.8           # 指定 DNS 服务器
dig example.com +trace             # 从根域开始逐级追踪解析过程
dig -x 1.2.3.4                    # 反向解析（IP → 域名）
dig example.com MX                 # 邮件记录
dig example.com CNAME              # 别名记录
dig example.com +noall +answer +authority +additional   # 完整应答段
```

**dig 输出关键字段：**

```
;; ANSWER SECTION:
example.com.    300    IN    A    93.184.216.34
#              ↑ TTL(秒)       ↑ 记录类型  ↑ 解析结果

;; Query time: 15 msec        ← 查询耗时
;; SERVER: 127.0.0.53#53      ← 使用的 DNS 服务器
;; MSG SIZE  rcvd: 56         ← 应答大小
```

### 6.2 nslookup（备选）

```bash
nslookup example.com               # 默认 DNS
nslookup example.com 8.8.8.8       # 指定 DNS
nslookup -type=MX example.com      # 查 MX 记录
```

### 6.3 DNS 常见问题

| 现象 | 原因 | 排查 |
|---|---|---|
| 解析慢 | DNS 服务器响应慢/超时重试 | `dig @多个DNS` 对比耗时 |
| 解析结果不对 | 缓存污染/TTL 未过期 | `dig +trace` 追踪权威源 |
| 解析失败 | DNS 服务器不可达/域名不存在 | `dig @8.8.8.8` 排除本地 DNS 问题 |
| 内网域名解析不到 | 未配置内网 DNS/hosts | 检查 `/etc/resolv.conf` + `/etc/hosts` |
| 容器内解析异常 | Docker DNS 配置问题 | `docker inspect` 查 DNS 设置 |

### 6.4 本地 DNS 缓存

```bash
# systemd-resolved（Ubuntu 18.04+）
resolvectl statistics              # 查看缓存命中率
resolvectl flush-caches            # 清空缓存

# nscd（CentOS）
sudo systemctl restart nscd        # 重启即清缓存

# 绕过本地缓存直接查权威
dig @ns1.example.com example.com   # 直查权威 NS
```

---

## 7. 第六层：抓包分析（终极手段）

### 7.1 tcpdump 基础

```bash
# 抓指定端口的流量
sudo tcpdump -i eth0 port 80 -nn -vv -c 100
# -i eth0 指定网卡  -nn 不反解域名和端口  -vv 详细信息  -c 100 抓 100 个包就停

# 抓指定 IP 的流量
sudo tcpdump -i eth0 host 10.0.0.1 -nn

# 抓 SYN 包（排查连接建立问题）
sudo tcpdump -i eth0 'tcp[tcpflags] & tcp-syn != 0' -nn

# 抓 DNS 查询
sudo tcpdump -i eth0 port 53 -nn -vv

# 保存到文件（用 Wireshark 打开分析）
sudo tcpdump -i eth0 port 80 -w /tmp/capture.pcap -c 1000

# 读取 pcap 文件
tcpdump -r /tmp/capture.pcap -nn
```

### 7.2 抓包排障经典场景

| 场景 | 抓包命令 | 看什么 |
|---|---|---|
| 客户端连不上服务端 | 在服务端抓 `port 目标端口` | 有没有收到 SYN？收到了有没有回 SYN-ACK？ |
| 服务端说没收到请求 | 在客户端抓 `host 服务端IP` | SYN 发出去了没有？有没有收到 RST？ |
| DNS 解析慢 | 抓 `port 53` | query 和 response 的时间差 |
| 连接被重置 | 抓 `port 目标端口` | 有没有 RST 包？谁发的？ |
| 数据传输中断 | 抓 `port 目标端口` | 有没有重传/FIN/RST？ |

### 7.3 Wireshark 过滤表达式速查

```
tcp.port == 80                  # 指定端口
ip.addr == 10.0.0.1             # 指定 IP
tcp.flags.syn == 1              # SYN 包
tcp.flags.rst == 1              # RST 包
tcp.analysis.retransmission     # 重传包
dns.qry.name contains "example" # DNS 查询包含关键词
http.request.method == "POST"   # HTTP POST 请求
frame.time_delta > 1            # 帧间隔 > 1 秒（找延迟点）
```

---

## 8. 服务连通性排障 10 步法

```
1.  ip link show              → 网卡是否 UP + LOWER_UP
2.  ip addr show              → IP 地址是否正确
3.  ping 网关                  → 本地网络是否通
4.  ping 目标 IP               → 三层是否可达
5.  traceroute/mtr 目标 IP     → 路径是否有丢包/高延迟
6.  ss -tlnp | grep 端口       → 服务是否在监听 + 监听地址
7.  nc -zv 目标IP 端口          → 端口是否可达
8.  检查云安全组               → 入方向是否放行
9.  检查主机防火墙             → iptables/firewalld/ufw
10. tcpdump 抓包               → 包到底在哪一层被丢了
```

---

## 9. 验收标准

- [ ] 能用 `ip link`/`ip addr` 确认网卡和 IP 状态
- [ ] 能用 `ping`/`mtr` 判断三层可达性和路径质量
- [ ] 能用 `ss -tlnp` 确认服务监听状态和地址
- [ ] 能用 `nc`/`telnet` 测试远程端口连通性
- [ ] 能区分 `Connection refused` 和 `Connection timed out` 的含义
- [ ] 能检查并修改 iptables/firewalld/ufw/云安全组规则
- [ ] 能用 `dig` 诊断 DNS 解析问题
- [ ] 能用 `tcpdump` 抓包并用 Wireshark 分析

---

## 10. 思维流程

> "网络排障我遵循自底向上的分层思路：
>
> 先看 `ip link` 确认网卡 UP 且 LOWER_UP，再 `ping` 网关和目标 IP 确认三层可达。如果 ping 不通就用 `mtr` 看是哪一跳丢包。
>
> 三层通了就看四层：`ss -tlnp` 确认服务在监听且地址是 0.0.0.0 而非 127.0.0.1，然后用 `nc -zv` 测端口。refused 说明服务没起或监听地址错了，timed out 说明被防火墙挡了。
>
> 防火墙我按顺序查：云安全组 → iptables/firewalld → SELinux。云上排障一定先查安全组，因为安全组在虚拟化层拦截，主机防火墙看不到。
>
> DNS 问题用 `dig +trace` 从根域追踪，对比不同 DNS 服务器的响应时间。
>
> 以上都正常就用 tcpdump 抓包，在服务端抓看有没有收到 SYN，在客户端抓看有没有收到 SYN-ACK，定位到底是哪一端、哪一层出了问题。"

---

## 11. 避坑清单

| # | 坑 | 后果 | 对策 |
|---|---|---|---|
| 1 | ping 不通就认为服务挂了 | 误判（ICMP 可能被禁） | ping 只是参考，必须测端口 |
| 2 | 只查主机防火墙忘了云安全组 | 排了半天白排 | 云上排障第一步查安全组 |
| 3 | 服务监听了 127.0.0.1 | 外部永远连不上 | 改为 0.0.0.0 或具体内网 IP |
| 4 | iptables 规则顺序错误 | 前面的 DROP 覆盖了后面的 ACCEPT | `-I` 插入到正确位置或用行号管理 |
| 5 | 改了防火墙没保存/reload | 重启后失效 | firewalld 加 `--permanent` + `--reload` |
| 6 | DNS 解析用了缓存导致误判 | 以为 DNS 正常其实是旧缓存 | `dig @权威NS` 或清本地缓存 |
| 7 | tcpdump 在生产抓包不加 `-c` | 磁盘写满 | 永远加 `-c` 限制包数或 `-G` 限制时间 |
| 8 | CLOSE-WAIT 大量堆积以为是网络问题 | 实际是应用代码没关连接 | 查应用日志和代码，不是调内核参数 |
| 9 | 双网卡环境路由不对称 | 去程通回程不通 | `ip route get` 双向验证 + 策略路由 |
| 10 | MTU 不匹配导致大包不通小包通 | 诡异的部分请求失败 | `ping -s 1472 -M do` 测试路径 MTU |

---

## 附：命令速查对照表

| 场景 | 命令 |
|---|---|
| 网卡状态 | `ip link show` |
| IP 地址 | `ip addr show` |
| 网卡详情 | `ethtool eth0` |
| 三层可达 | `ping -c 4 目标IP` |
| 路径追踪 | `mtr -n 目标IP` |
| 路由查询 | `ip route get 目标IP` |
| 本机监听端口 | `ss -tlnp` |
| 连接状态统计 | `ss -s` |
| 远程端口测试 | `nc -zv -w 3 IP 端口` |
| iptables 规则 | `iptables -L -n -v --line-numbers` |
| firewalld 规则 | `firewall-cmd --list-all` |
| ufw 状态 | `ufw status verbose` |
| DNS 查询 | `dig example.com @8.8.8.8` |
| DNS 追踪 | `dig example.com +trace` |
| 抓包 | `tcpdump -i eth0 port 80 -nn -c 100` |
| 保存抓包 | `tcpdump -i eth0 -w file.pcap` |

---
