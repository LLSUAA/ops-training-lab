
# SOP-07：Nginx 故障定位

> **覆盖技能点**：Nginx 启动失败、5xx/4xx 错误码排查、性能瓶颈定位、上游超时、SSL/TLS 故障、日志分析方法论。
> **适用版本**：Nginx 1.18+，CentOS 7/8，Ubuntu 20.04/22.04
> **最后修订**：2025-07（V2：全量重写版）

---

## 1. 大白话原理：Nginx 请求处理流程

排障前先理解 Nginx 怎么处理一个请求，才能精准定位问题出在哪一环：

```
客户端请求
    │
    ▼
① 监听 socket 接收连接（accept）
    │
    ▼
② SSL 握手（如果 HTTPS）← SSL 错误出在这里
    │
    ▼
③ 解析 HTTP 请求头 ← 400 Bad Request 出在这里
    │
    ▼
④ server_name 匹配虚拟主机 ← 命中了错误的 server 块
    │
    ▼
⑤ location 匹配 URL ← 404 Not Found 出在这里
    │
    ├── 静态文件 → 读磁盘返回 ← 403 Forbidden / 404 出在这里
    │
    └── 动态请求 → proxy_pass/fastcgi_pass → 上游服务
                                              │
                                    ⑥ 连接上游 ← 502 Bad Gateway 出在这里
                                              │
                                    ⑦ 等待响应 ← 504 Gateway Timeout 出在这里
                                              │
                                    ⑧ 返回客户端 ← 500 Internal Server Error
```

> **核心原则**：先看 error.log 定方向，再看 access.log 定细节，最后结合上游日志和抓包定根因。

---

## 2. 排障前置准备

### 2.1 确认关键文件位置

```bash
# 主配置文件
nginx -t                      # 语法检查 + 自动告诉你配置文件路径
# 输出示例：nginx: the configuration file /etc/nginx/nginx.conf syntax is ok

# 日志文件（通常在配置中定义）
grep -E "access_log|error_log" /etc/nginx/nginx.conf -r
# 默认位置：
#   CentOS: /var/log/nginx/access.log + error.log
#   Ubuntu: /var/log/nginx/access.log + error.log

# 站点配置
ls /etc/nginx/conf.d/         # CentOS
ls /etc/nginx/sites-enabled/  # Ubuntu
```

### 2.2 日志格式确认

```bash
# 查看当前日志格式定义
grep -A 5 "log_format" /etc/nginx/nginx.conf -r

# 生产推荐日志格式（包含上游信息和耗时）
log_format main '$remote_addr - $remote_user [$time_local] "$request" '
                '$status $body_bytes_sent "$http_referer" '
                '"$http_user_agent" "$http_x_forwarded_for" '
                'upstream=$upstream_addr '          # ← 上游地址
                'upstream_status=$upstream_status '  # ← 上游返回码
                'request_time=$request_time '        # ← 总耗时
                'upstream_response_time=$upstream_response_time'; # ← 上游耗时
```

> **铁律**：生产环境的 access_log 必须包含 `upstream_addr`、`upstream_status`、`request_time`、`upstream_response_time` 四个字段，否则排障时无法区分是 Nginx 的问题还是上游的问题。

---

## 3. Nginx 启动/重载失败

### 3.1 标准排查流程

```bash
# 第一步：语法检查
sudo nginx -t
# 常见报错及修复：
# "unknown directive" → 指令拼写错误 / 模块未加载
# "unexpected }" → 括号不匹配
# "open() failed (13: Permission denied)" → 配置文件或日志目录权限不足
# "bind() failed (98: Address already in use)" → 端口被占用

# 第二步：查看详细错误
sudo journalctl -u nginx -xe --no-pager -n 50
sudo tail -50 /var/log/nginx/error.log

# 第三步：检查端口占用
sudo ss -tlnp | grep :80
sudo ss -tlnp | grep :443

# 第四步：检查文件权限
ls -la /etc/nginx/nginx.conf
ls -la /var/log/nginx/
namei -l /var/log/nginx/error.log   # 逐层检查目录权限

# 第五步：检查 SELinux（CentOS）
sudo sestatus                       # Enabled = 开启
sudo ausearch -m avc --recent       # 查 SELinux 拒绝记录
sudo setsebool -P httpd_can_network_connect 1   # 允许 Nginx 连上游
```

### 3.2 高频启动失败原因速查

| 报错 | 原因 | 修复 |
|---|---|---|
| `Address already in use` | 端口被其他进程占用 | `ss -tlnp \| grep :80` 找到并处理 |
| `Permission denied` | 配置文件/日志/静态目录权限不足 | `chown/chmod` + 检查 SELinux |
| `unknown directive "proxy_pass"` | http_proxy_module 未编译 | `nginx -V` 确认模块，重新编译或装官方包 |
| `host not found in upstream` | upstream 中的域名解析失败 | 启动时 DNS 解析失败 → 用变量绕过或加 resolver |
| `open() "/etc/nginx/conf.d/default.conf" failed` | 文件不存在或被删 | 恢复文件或注释掉 include |
| `worker_connections are not enough` | 并发超限 | 调大 `worker_connections` + `ulimit -n` |

### 3.3 upstream 域名解析失败的特殊处理

```nginx
# ❌ 错误写法：启动时解析，DNS 挂了 Nginx 就起不来
upstream backend {
    server api.example.com:8080;
}

# ✅ 正确写法：运行时解析，启动不依赖 DNS
server {
    resolver 10.0.0.2 valid=30s;    # 指定 DNS + 缓存 30 秒
    set $backend "http://api.example.com:8080";
    location / {
        proxy_pass $backend;         # 变量形式，运行时解析
    }
}
```

---

## 4. HTTP 错误码排查手册

### 4.1 4xx 客户端错误

#### 400 Bad Request

```bash
# 含义：请求格式错误，Nginx 无法解析
# 常见原因：
# - 请求头过大（超过 large_client_header_buffers）
# - URL 含非法字符
# - HTTP 协议版本不匹配

# 排查
tail -20 /var/log/nginx/error.log | grep "400"
# "client sent too large header" → 调大缓冲区
# "invalid request line" → 客户端发了非 HTTP 数据

# 修复
large_client_header_buffers 4 16k;   # 默认 4 8k
client_header_buffer_size 4k;
```

#### 403 Forbidden

```bash
# 含义：Nginx 拒绝了访问
# 排查优先级：
# 1. 文件/目录权限
ls -la /var/www/html/index.html
namei -l /var/www/html/index.html    # 每一层目录都需要 x 权限

# 2. SELinux
sudo ausearch -m avc --recent | grep nginx

# 3. Nginx 配置中的 deny/allow
grep -rn "deny\|allow" /etc/nginx/

# 4. autoindex off 且无 index 文件
# 访问目录但没有 index.html 且没开 autoindex → 403

# 5. WAF/ModSecurity 拦截
grep -i "modsecurity\|waf" /var/log/nginx/error.log
```

#### 404 Not Found

```bash
# 含义：URL 对应的文件不存在或 location 没匹配到
# 排查：
# 1. 确认文件真的存在
ls -la /var/www/html/requested/path

# 2. 确认 root/alias 路径正确
# root: 拼接 URI → /var/www/html + /images/logo.png = /var/www/html/images/logo.png
# alias: 替换 URI → alias /data/static/ → /images/logo.png = /data/static/logo.png

# 3. 确认 try_files 规则
try_files $uri $uri/ /index.php?$query_string;
# 如果所有 fallback 都不存在 → 404

# 4. 确认 location 匹配顺序
# = 精确匹配 > ^~ 前缀匹配 > ~ 正则匹配 > 普通前缀匹配
```

#### 413 Request Entity Too Large

```bash
# 含义：上传文件超过限制
# 修复
client_max_body_size 100m;           # 默认 1m，按需调大
# 注意：如果前面还有 WAF/CDN，也要同步调大
```

### 4.2 5xx 服务端错误

#### 500 Internal Server Error

```bash
# 含义：Nginx 自身处理出错（不是上游的问题）
# 常见原因：
# - FastCGI/PHP-FPM 返回错误
# - rewrite 死循环
# - 模块内部错误

# 排查
tail -50 /var/log/nginx/error.log | grep "500"
# "rewrite or internal redirection cycle" → rewrite 死循环
# "FastCGI sent in stderr" → PHP 报错，看 PHP 日志
```

#### 502 Bad Gateway（最高频！）

```bash
# 含义：Nginx 作为代理，上游返回了无效响应或连接失败
# 这是 Nginx 排障中出现频率最高的错误码

# 排查决策树：
# 1. 上游服务是否在运行？
systemctl status php-fpm / java-app / node-app
ss -tlnp | grep :8080               # 确认端口在监听

# 2. upstream 地址是否正确？
grep -A 5 "upstream\|proxy_pass\|fastcgi_pass" /etc/nginx/conf.d/*.conf
# 常见错误：端口写错、socket 路径不对、域名解析失败

# 3. 上游是否超时崩溃？
journalctl -u php-fpm --since "5 min ago"
# OOM / segfault / max_children reached → 上游资源不足

# 4. Nginx 与上游的连接方式是否匹配？
# fastcgi_pass unix:/run/php/php8.1-fpm.sock;  ← socket
# fastcgi_pass 127.0.0.1:9000;                  ← TCP
# 两者不能混用！

# 5. 权限问题（socket 模式）
ls -la /run/php/php8.1-fpm.sock
# socket 文件的 owner/group 必须让 nginx worker 可读

# 6. upstream 响应头格式错误
# 上游返回了非 HTTP 协议的数据（如纯文本错误信息）
```

#### 503 Service Temporarily Unavailable

```bash
# 含义：上游过载或维护中
# 常见原因：
# - upstream 所有后端都 marked as down
# - limit_req/limit_conn 触发了限流
# - upstream 返回了 503

# 排查
grep "503" /var/log/nginx/access.log | head
# 看 upstream_status 是不是也是 503 → 上游自己返回的
# 看 upstream_addr 是不是 "-" → Nginx 自己限流了

# 限流相关
grep -rn "limit_req\|limit_conn" /etc/nginx/
```

#### 504 Gateway Timeout

```bash
# 含义：Nginx 等上游响应超时了
# 排查：
# 1. 确认是哪个超时参数触发的
grep -rn "proxy_read_timeout\|proxy_connect_timeout\|fastcgi_read_timeout" /etc/nginx/
# 默认 proxy_read_timeout = 60s

# 2. 上游真的慢吗？
# 看 access.log 中的 upstream_response_time
# 如果接近超时值 → 上游确实慢 → 优化上游或调大超时
# 如果远小于超时值但仍 504 → 可能是中间网络设备超时

# 3. 临时调大超时（应急）
proxy_connect_timeout 10s;
proxy_read_timeout 120s;
proxy_send_timeout 120s;
```

### 4.3 错误码速查决策表

| 错误码 | 一句话定位 | 第一个要看的日志 |
|---|---|---|
| 400 | 请求格式有问题 | error.log 搜 "invalid\|too large" |
| 403 | 权限不够或被拒绝 | error.log + `namei -l` + SELinux |
| 404 | 文件或 location 不存在 | access.log 看请求的 URI + 检查 root/try_files |
| 413 | 上传文件太大 | error.log 搜 "too large" |
| 500 | Nginx 自身或 FastCGI 出错 | error.log 搜 "FastCGI\|cycle\|internal" |
| 502 | 上游连不上或返回无效 | error.log + 上游服务状态 + socket/端口检查 |
| 503 | 上游过载或被限流 | access.log 看 upstream_status + limit_req 配置 |
| 504 | 上游响应太慢 | access.log 看 upstream_response_time + 上游日志 |

---

## 5. 性能瓶颈定位

### 5.1 Nginx 自身指标

```bash
# 开启 stub_status 监控模块
location /nginx_status {
    stub_status;
    allow 10.0.0.0/8;           # 限制访问来源
    deny all;
}

# 访问 /nginx_status 输出：
Active connections: 1234        # 当前活跃连接数
server accepts handled requests
 987654 987654 2345678          # 总接受/处理/请求数
Reading: 5 Writing: 23 Waiting: 1206
# Reading = 正在读请求头  Writing = 正在写响应  Waiting = keep-alive 空闲连接
```

**关键指标判断：**

| 指标 | 异常判断 | 对策 |
|---|---|---|
| Active connections 接近 worker_connections | 连接池耗尽 | 调大 worker_connections + 优化 keepalive |
| Writing 持续很高 | 响应写不出去（客户端慢/带宽满） | 检查带宽 + 开启 gzip + 缓冲 |
| Waiting 占比极低 | keep-alive 没生效 | 检查 keepalive_timeout + 客户端行为 |
| accepts ≠ handled | 有连接被丢弃 | 调大 worker_connections + ulimit -n |

### 5.2 系统级瓶颈

```bash
# CPU
top -c                        # Nginx worker 是否跑满
# 如果单核 100% 其他核空闲 → worker_processes 太少或 CPU 亲和性没设

# 内存
free -h && ps aux --sort=-%mem | grep nginx
# Nginx 本身内存占用很小，如果很大可能有内存泄漏模块

# 磁盘 IO
iostat -xz 1 5                # %util > 80% = 磁盘瓶颈
# 静态文件服务场景尤其关注

# 文件描述符
cat /proc/$(pgrep -o nginx)/limits | grep "Max open files"
ss -s | grep "Total:"         # 当前连接数 vs 最大 fd
# 连接数接近 fd 上限 → 调大 ulimit + worker_rlimit_nofile

# 网络带宽
iftop -i eth0                 # 实时带宽监控
nload eth0                    # 更直观的带宽曲线
```

### 5.3 慢请求定位

```bash
# 在 access_log 中找慢请求（假设 request_time > 5s）
awk '$NF > 5 {print}' /var/log/nginx/access.log | sort -t= -k4 -rn | head -20
# （具体字段位置取决于你的 log_format）

# 或者用 goaccess 可视化分析
goaccess /var/log/nginx/access.log --log-format=COMBINED -o report.html
# 生成 HTML 报告，含 Top URL、Top IP、响应时间分布等
```

---

## 6. SSL/TLS 故障排查

### 6.1 证书验证

```bash
# 在线检测（最全面）
curl -vI https://example.com 2>&1 | grep -E "SSL|subject|issuer|expire|verify"

# 查看证书详情
openssl s_client -connect example.com:443 -servername example.com </dev/null 2>/dev/null | openssl x509 -noout -dates -subject -issuer
# -servername = SNI（多域名证书必须加）

# 检查证书链完整性
openssl verify -CAfile /etc/ssl/certs/ca-certificates.crt cert.pem

# 检查证书是否过期
openssl x509 -in cert.pem -noout -enddate
```

### 6.2 常见 SSL 错误

| 错误 | 原因 | 修复 |
|---|---|---|
| `SSL certificate problem: self signed` | 自签证书/中间证书缺失 | 补全证书链：`cat cert.pem chain.pem > fullchain.pem` |
| `certificate has expired` | 证书过期 | 续签 + reload |
| `handshake failure` | 协议/密码套件不匹配 | 调整 `ssl_protocols` + `ssl_ciphers` |
| `no shared cipher` | 客户端和服务端无共同密码套件 | 放宽 `ssl_ciphers` 或升级客户端 |
| `ERR_SSL_VERSION_OR_CIPHER_MISMATCH` | TLS 版本过低 | 至少启用 TLS 1.2：`ssl_protocols TLSv1.2 TLSv1.3;` |
| HSTS 相关问题 | Strict-Transport-Security 头配置不当 | 测试期用短时间 `max-age=300`，确认无误再改长 |

### 6.3 SSL 性能优化

```nginx
ssl_session_cache shared:SSL:10m;      # 共享会话缓存，减少重复握手
ssl_session_timeout 1d;                # 缓存 1 天
ssl_session_tickets off;               # 安全考虑关闭 tickets
ssl_stapling on;                       # OCSP Stapling，减少客户端验证延迟
ssl_stapling_verify on;
resolver 10.0.0.2 valid=30s;           # OCSP 解析用的 DNS
```

---

## 7. 日志分析方法论

### 7.1 error.log 分级

```nginx
error_log /var/log/nginx/error.log warn;
# 级别从低到高：debug info notice warn error crit alert emerg
# 生产建议 warn 或 error，排查时临时调到 debug
```

### 7.2 access.log 高频分析命令

```bash
# Top 10 访问 IP
awk '{print $1}' access.log | sort | uniq -c | sort -rn | head

# Top 10 请求 URL
awk '{print $7}' access.log | sort | uniq -c | sort -rn | head

# 各状态码分布
awk '{print $9}' access.log | sort | uniq -c | sort -rn

# 平均响应时间（假设 request_time 是最后一个字段）
awk '{sum+=$NF; count++} END {print sum/count}' access.log

# P99 响应时间
awk '{print $NF}' access.log | sort -n | awk 'NR==int(NR*0.99){print}'

# 每分钟请求数趋势
awk '{print substr($4,2,17)}' access.log | uniq -c

# 找出所有 5xx 请求及其上游信息
awk '$9 >= 500' access.log | head -20

# 找出 upstream_response_time > 5s 的请求
awk -F'upstream_response_time=' '{split($2,a," "); if(a[1]>5) print}' access.log
```

### 7.3 日志轮转注意事项

```bash
# /etc/logrotate.d/nginx
/var/log/nginx/*.log {
    daily
    rotate 30
    compress
    delaycompress
    missingok
    notifempty
    sharedscripts                    # ← 重要！只执行一次 postrotate
    postrotate
        [ -s /var/run/nginx.pid ] && kill -USR1 $(cat /var/run/nginx.pid)
        # -s 通常比 -f 更稳妥
        # [ -f FILE ]：只判断文件是否存在（常规文件且非目录/符号链接指向的常规文件）。只要文件在，哪怕里面是空的（0 字节）也返回真。
        # [ -s FILE ]：判断文件是否存在且大小大于 0 字节（非空）
        # USR1 信号让 Nginx 重新打开日志文件（不中断服务）
    endscript
}
```

> ⚠️ **不要用 copytruncate**：Nginx 支持 USR1 信号重开日志，copytruncate 会丢日志。

---

## 8. Nginx 排障决策流程图

```
用户反馈异常
    │
    ├── 完全无法访问
    │     ├── systemctl status nginx → 服务是否在运行
    │     ├── nginx -t → 配置是否正确
    │     ├── ss -tlnp | grep :80/:443 → 端口是否在监听
    │     └── 防火墙/安全组 → 端口是否放行
    │
    ├── 返回错误码
    │     ├── 4xx → 看 error.log + 检查权限/路径/请求格式
    │     ├── 502 → 检查上游服务 + socket/端口 + 权限
    │     ├── 504 → 看 upstream_response_time + 调超时或优化上游
    │     └── 500 → 看 error.log + 上游日志
    │
    ├── 访问慢
    │     ├── access.log 看 request_time vs upstream_response_time
    │     │     ├── upstream 慢 → 优化上游
    │     │     └── Nginx 自身慢 → 检查 CPU/IO/带宽/fd
    │     └── SSL 慢 → 检查 OCSP Stapling + 会话缓存
    │
    └── 间歇性异常
          ├── mtr 看网络抖动
          ├── 上游健康检查是否配置
          ├── error.log 搜 "upstream prematurely closed"
          └── tcpdump 抓包看是否有 RST/重传
```

---

## 9. 验收标准

- [ ] 能快速定位 Nginx 启动失败的原因
- [ ] 能根据错误码准确判断问题出在 Nginx 还是上游
- [ ] 能通过 access.log 分析慢请求和异常模式
- [ ] 能排查 SSL/TLS 证书和握手问题
- [ ] 能识别 Nginx 自身的性能瓶颈（CPU/IO/fd/带宽）
- [ ] 能正确使用 tcpdump 抓取 Nginx 相关流量

---

## 10. 思维流程

> "Nginx 排障我的方法论是**一看日志、二分责任、三定根因**：
>
> **一看日志**：先 `nginx -t` 确认配置无误，再看 error.log 定方向，access.log 定细节。生产日志必须带 upstream_addr、upstream_status、request_time、upstream_response_time 四个字段，否则无法区分 Nginx 和上游的责任。
>
> **二分责任**：通过 access.log 中的 upstream_response_time 和 request_time 对比——如果 upstream_response_time 接近 request_time，问题在上游；如果 upstream_response_time 很短但 request_time 很长，问题在 Nginx 自身或网络。502 大概率是上游连不上或返回了非法响应，504 是上游太慢，500 是 Nginx 自身或 FastCGI 出错。
>
> **三定根因**：502 我会依次检查上游服务状态、socket/端口连通性、文件权限、SELinux。性能问题看 stub_status 的 Active connections 和 Writing 数，系统层面用 top/iostat/ss -s 定位 CPU/IO/fd 瓶颈。SSL 问题用 openssl s_client 验证证书链和协议兼容性。
>
> 终极手段是 tcpdump 抓包，在服务端看有没有收到请求、有没有回响应，精确定位是哪一端断了。"

---

## 11. 避坑清单

| # | 坑 | 后果 | 对策 |
|---|---|---|---|
| 1 | access_log 不含 upstream 信息 | 无法区分 Nginx 和上游的责任 | log_format 必加四个 upstream 字段 |
| 2 | 502 就调大超时 | 掩盖了上游真正的问题 | 先查上游为什么连不上/崩溃 |
| 3 | upstream 用域名但没加 resolver | Nginx 启动时 DNS 失败就起不来 | 用变量形式 + resolver 指令 |
| 4 | fastcgi_pass 的 socket 路径写错 | 502 | `ls /run/php/` 确认实际文件名 |
| 5 | logrotate 用 copytruncate | 丢日志 | 用 USR1 信号重开日志 |
| 6 | error_log 级别设为 debug 忘记改回 | 磁盘写满 | 排查完立即改回 warn/error |
| 7 | ssl_certificate 没包含中间证书 | 部分客户端报证书不可信 | `cat cert.pem chain.pem > fullchain.pem` |
| 8 | worker_connections 调大了但 ulimit 没调 | 仍然报 too many open files | 同步调 `worker_rlimit_nofile` + 系统 ulimit |
| 9 | 只看了 Nginx 日志没看上游日志 | 漏掉上游 OOM/crash 等根因 | 502/504 必看上游 journalctl |
| 10 | 生产 tcpdump 不加过滤和限制 | 磁盘爆满/影响性能 | 加 `port`/`host` 过滤 + `-c` 限包数 |

---

## 附：命令速查对照表

| 场景 | 命令 |
|---|---|
| 配置语法检查 | `nginx -t` |
| 平滑重载 | `systemctl reload nginx` |
| 查看 error.log | `tail -f /var/log/nginx/error.log` |
| 搜索特定错误 | `grep "502\|upstream" /var/log/nginx/error.log` |
| 分析 access.log | `awk '{print $9}' access.log \| sort \| uniq -c \| sort -rn` |
| 查看 Nginx 状态 | `curl http://127.0.0.1/nginx_status` |
| 检查上游连通性 | `nc -zv 127.0.0.1 8080` |
| 检查 socket 文件 | `ls -la /run/php/php*-fpm.sock` |
| SSL 证书验证 | `openssl s_client -connect host:443 -servername host` |
| 查看已编译模块 | `nginx -V` |
| SELinux 拒绝记录 | `ausearch -m avc --recent` |
| 抓 Nginx 流量 | `tcpdump -i eth0 port 80 or port 443 -nn -c 100` |
| 日志轮转测试 | `logrotate -d /etc/logrotate.d/nginx` |

---

