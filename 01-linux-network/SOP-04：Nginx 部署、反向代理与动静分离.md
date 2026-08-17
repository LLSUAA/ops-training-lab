

# SOP-04：Nginx 部署、反向代理、动静分离与负载均衡

> **覆盖技能点**：熟悉 LNMP 架构运行逻辑，能独立部署 Nginx 并配置反向代理、动静分离与负载均衡。
> **适用版本**：Nginx 1.18+，Ubuntu 20.04/22.04，CentOS 7/8
> **最后修订**：2025-07（V2：补全负载均衡 + 全量注释版）

---

## 1. Nginx 基础配置结构（先搞懂再动手）

Nginx 配置文件采用**块状嵌套结构**，从外到内四层：

```nginx
# ===== 全局块（main）：影响所有 server =====
user nginx;                    # 工作进程运行的用户
worker_processes auto;         # 工作进程数，auto = CPU 核数
error_log /var/log/nginx/error.log warn;   # 错误日志路径及级别
pid /run/nginx.pid;            # 主进程 PID 文件

# ===== events 块：连接相关 =====
events {
    worker_connections 1024;   # 每个 worker 最大并发连接数
    use epoll;                 # Linux 高性能事件模型（自动选择即可）
}

# ===== http 块：所有 HTTP 服务的总入口 =====
http {
    include /etc/nginx/mime.types;       # MIME 类型映射
    default_type application/octet-stream;
    sendfile on;                         # 零拷贝传输，提升静态文件性能
    keepalive_timeout 65;                # 长连接超时秒数

    # --- upstream 块：定义后端服务器组（负载均衡用）---
    # upstream backend { ... }

    # --- server 块：一个虚拟主机 ---
    server {
        listen 80;                       # 监听端口
        server_name example.com;         # 域名

        # --- location 块：URL 匹配规则 ---
        location / {
            root /var/www/html;          # 网站根目录
            index index.html;            # 默认首页
        }
    }
}
```

**记忆口诀**：`main → events → http → server → location`，从大到小五层嵌套。

**配置文件位置：**

| 系统 | 主配置文件 | 站点配置目录 |
|---|---|---|
| Ubuntu/Debian | `/etc/nginx/nginx.conf` | `/etc/nginx/sites-available/` → 软链到 `sites-enabled/` |
| CentOS/RHEL | `/etc/nginx/nginx.conf` | `/etc/nginx/conf.d/*.conf` |

---

## 2. 部署 Nginx

### 2.1 安装

```bash
# Ubuntu
sudo apt update && sudo apt install nginx -y

# CentOS
sudo yum install epel-release -y       # Nginx 在 EPEL 源中
sudo yum install nginx -y
```

### 2.2 管理服务

```bash
sudo systemctl start nginx       # 启动
sudo systemctl enable nginx      # 开机自启
sudo systemctl status nginx      # 查看状态（active = 正常）
sudo systemctl reload nginx      # 平滑重载（不断开现有连接）
sudo systemctl restart nginx     # 硬重启（会断开连接，生产慎用）
```

### 2.3 防火墙放行

```bash
# Ubuntu (ufw)
sudo ufw allow 'Nginx Full'      # 同时放行 80 + 443

# CentOS (firewalld)
sudo firewall-cmd --add-service=http --permanent   # 放行 80
sudo firewall-cmd --add-service=https --permanent  # 放行 443
sudo firewall-cmd --reload                         # 重载防火墙规则
```

### 2.4 验证

```bash
curl -I http://127.0.0.1         # 返回 HTTP/1.1 200 OK 即成功
# 或浏览器访问 http://服务器IP，看到 Nginx 欢迎页
```

---

## 3. 反向代理配置

**目的**：用户访问 `example.com`，Nginx 将请求转发给后端应用（如 Java/Node/Python），用户无感知。

### 3.1 配置文件

```nginx
# 文件路径：/etc/nginx/conf.d/example.com.conf（CentOS）
#           /etc/nginx/sites-available/example.com（Ubuntu）

server {
    listen 80;                          # 监听 80 端口
    server_name example.com;            # 匹配的域名

    location / {
        # 核心：将请求转发到后端
        proxy_pass http://127.0.0.1:8080;

        # 传递真实客户端信息给后端（不传的话后端只能看到 Nginx 的 IP）
        proxy_set_header Host $host;
        # ↑ 把原始域名传给后端，后端靠它区分多站点

        proxy_set_header X-Real-IP $remote_addr;
        # ↑ 客户端真实 IP

        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        # ↑ 经过的所有代理 IP 链（排查问题时用）

        proxy_set_header X-Forwarded-Proto $scheme;
        # ↑ 告诉后端原始请求是 http 还是 https

        # 超时设置（后端响应慢时不会一直等）
        proxy_connect_timeout 10s;      # 连接后端超时
        proxy_read_timeout 30s;         # 等待后端响应超时
        proxy_send_timeout 30s;         # 向后端发送数据超时
    }
}
```

### 3.2 启用并重载

```bash
# Ubuntu：创建软链接启用站点
sudo ln -s /etc/nginx/sites-available/example.com /etc/nginx/sites-enabled/

# 语法检查（必须做！）
sudo nginx -t
# 输出 "syntax is ok" + "test is successful" 才能继续

# 平滑重载
sudo systemctl reload nginx
```

### 3.3 验证

```bash
curl -I http://example.com
# 应返回后端应用的响应头，而非 Nginx 默认页
```

---

## 4. 动静分离配置

**目的**：静态资源（图片/CSS/JS）由 Nginx 直接返回（快），动态请求（PHP/Java）转发给后端处理。

### 4.1 目录结构

```
/var/www/example.com/
├── static/              # 静态资源目录
│   ├── css/
│   ├── js/
│   └── images/
├── index.php            # 动态入口
└── index.html           # 静态首页（可选）
```

### 4.2 配置模板（Nginx + PHP-FPM）

```nginx
server {
    listen 80;
    server_name example.com;
    root /var/www/example.com;           # 网站根目录
    index index.php index.html;          # 默认首页优先级

    # ========== 静态资源：Nginx 直接处理 ==========
    location ~* \.(jpg|jpeg|gif|png|css|js|ico|svg|woff|woff2)$ {
        expires 30d;                     # 浏览器缓存 30 天
        access_log off;                  # 静态资源不记访问日志（减少 IO）
        add_header Cache-Control "public, no-transform";
        # ↑ 告诉 CDN/浏览器可以缓存
    }

    # ========== 动态请求：转发给 PHP-FPM ==========
    location / {
        # 先尝试找文件 → 找目录 → 都没有则交给 index.php 处理
        try_files $uri $uri/ /index.php?$query_string;
        # ↑ 这是 Laravel/ThinkPHP 等框架的标准写法（URL 重写）
    }

    location ~ \.php$ {
        # 安全检查：防止不存在的 PHP 文件被解析
        try_files $uri =404;

        include snippets/fastcgi-php.conf;   # FastCGI 通用参数
        fastcgi_pass unix:/run/php/php8.1-fpm.sock;
        # ↑ PHP-FPM 的 Unix Socket 路径（比 TCP 快，无网络开销）
        # 如果用 TCP：fastcgi_pass 127.0.0.1:9000;

        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        # ↑ 告诉 PHP-FPM 脚本的绝对路径
        include fastcgi_params;
    }

    # ========== 安全：禁止访问隐藏文件（.git/.env 等）==========
    location ~ /\. {
        deny all;                        # 直接拒绝
        access_log off;
        log_not_found off;
    }
}
```

### 4.3 验证

```bash
# 动态请求正常
curl -I http://example.com/index.php
# 应返回 200 OK

# 静态资源直接由 Nginx 返回（不经过 PHP）
curl -I http://example.com/static/logo.png
# 应返回 200 OK，且响应头含 Cache-Control

# 隐藏文件被拦截
curl -I http://example.com/.env
# 应返回 403 Forbidden
```

---

## 5. 负载均衡配置（高并发场景）

**目的**：多台后端服务器分担流量，单台挂了自动摘除，业务不中断。

### 5.1 基础轮询模板

```nginx
# ===== 定义后端服务器组 =====
upstream backend_pool {
    # 默认策略：轮询（Round Robin），依次分发请求
    server 192.168.1.10:8080 weight=3;   # weight=3 权重高，分到更多请求
    server 192.168.1.11:8080 weight=1;
    server 192.168.1.12:8080 weight=1;

    # 健康检查：连续失败 2 次后 30 秒内不再转发给它
    # （默认 max_fails=1, fail_timeout=10s，生产建议调大）
}

server {
    listen 80;
    server_name example.com;

    location / {
        proxy_pass http://backend_pool;    # 指向 upstream 名称
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;

        # 故障转移：某台后端报错时自动切到下一台
        proxy_next_upstream error timeout http_502 http_503 http_504;
        proxy_next_upstream_tries 3;       # 最多重试 3 次
    }
}
```

### 5.2 常用负载均衡策略

```nginx
upstream backend_pool {
    # 策略一：轮询（默认，不写就是）
    # server 192.168.1.10:8080;

    # 策略二：加权轮询（性能不同的机器用）
    # server 192.168.1.10:8080 weight=5;
    # server 192.168.1.11:8080 weight=1;

    # 策略三：IP 哈希（同一客户端固定打到同一台，解决 Session 问题）
    # ip_hash;

    # 策略四：最少连接（把新请求给当前连接数最少的机器）
    # least_conn;

    # 策略五：一致性哈希（按 URL/Key 分发，适合缓存场景）
    # hash $request_uri consistent;
}
```

| 策略 | 适用场景 | 一句话 |
|---|---|---|
| 轮询 | 后端性能一致 | 默认策略，依次分发 |
| 加权轮询 | 后端性能不一致 | 性能强的多分流量 |
| ip_hash | 有 Session 且无集中存储 | 同一 IP 固定后端 |
| least_conn | 长连接/请求耗时差异大 | 谁闲给谁 |

### 5.3 备用节点（高可用）

```nginx
upstream backend_pool {
    server 192.168.1.10:8080;
    server 192.168.1.11:8080;
    server 192.168.1.99:8080 backup;     # backup：主节点全挂时才启用
}
```

### 5.4 验证

```bash
# 多次请求，观察响应头中的后端标识（可让后端返回 Hostname）
for i in $(seq 1 10); do curl -s http://example.com | grep hostname; done
# 应看到请求被分发到不同后端
```

---

## 6. LNMP 架构联调（完整部署流程）

### 6.1 架构链路

```
用户请求
  │
  ▼
Nginx（80/443）
  ├── 静态文件（.html/.jpg/.css）→ 直接返回（磁盘读取，极快）
  └── 动态请求（.php）→ FastCGI → PHP-FPM → MySQL → 渲染 HTML → 返回
```

### 6.2 一键安装（Ubuntu）

```bash
sudo apt update
sudo apt install -y nginx php-fpm php-mysql mysql-server

# 启动所有服务
sudo systemctl enable --now nginx php8.1-fpm mysql
```

### 6.3 联调验证

```bash
# 1. Nginx 语法检查
sudo nginx -t

# 2. PHP-FPM 是否监听
ls /run/php/php*-fpm.sock          # 应看到 socket 文件存在

# 3. 创建测试页面
echo "<?php phpinfo(); ?>" | sudo tee /var/www/html/info.php

# 4. 请求验证
curl -I http://127.0.0.1/info.php
# 应返回 200 OK（而非 404 或 502）
```

---

## 7. 常用排错命令速查

| 现象 | 排查命令 | 原因 |
|---|---|---|
| 502 Bad Gateway | `sudo systemctl status php8.1-fpm` | PHP-FPM 没启动或 socket 路径不对 |
| 403 Forbidden | `ls -la /var/www/` + `namei -l /path` | 文件权限不足或目录缺 `x` 权限 |
| 404 Not Found | 检查 `root` 路径 + `try_files` 规则 | 文件不在指定目录 |
| 配置改了没生效 | `sudo nginx -t && sudo systemctl reload nginx` | 忘了 reload 或语法错误 |
| 端口被占 | `sudo ss -tlnp \| grep :80` | 其他进程占了 80 端口 |
| 上游超时 | 检查 `proxy_read_timeout` + 后端日志 | 后端处理太慢 |

**万能排错三板斧：**

```bash
sudo nginx -t                          # 1. 语法对不对
sudo tail -f /var/log/nginx/error.log  # 2. 看错误日志
sudo tail -f /var/log/nginx/access.log # 3. 看访问日志（请求到底来了没）
```

---

## 8. 验收标准

- [ ] `nginx -t` 输出 `syntax is ok` + `test is successful`
- [ ] `curl -I http://127.0.0.1` 返回 200
- [ ] 反向代理：`curl http://example.com` 返回后端应用内容
- [ ] 动静分离：静态文件直接返回（响应头含 `Cache-Control`），动态请求返回 200
- [ ] 负载均衡：多次请求分发到不同后端
- [ ] 隐藏文件访问返回 403

---

## 9. 思维流程

> "Nginx 日常主要做三件事：
>
> **第一，反向代理**——用 `proxy_pass` 把请求转发给后端，配合 `proxy_set_header` 传递真实 IP，设置超时防止后端拖垮 Nginx。
>
> **第二，动静分离**——静态资源用 `location` 正则匹配后直接由 Nginx 返回并设 `expires` 缓存，动态请求通过 `try_files` 重写交给 PHP-FPM 或 upstream 处理。这样 Nginx 只做它最擅长的高并发静态服务，后端专注业务逻辑。
>
> **第三，负载均衡**——用 `upstream` 定义后端池，根据场景选策略：性能一致用轮询，有 Session 用 ip_hash，长连接用 least_conn。配合 `proxy_next_upstream` 做故障自动转移，`backup` 节点兜底。
>
> 排错我遵循三步：先 `nginx -t` 查语法，再看 `error.log` 定位具体错误，最后 `ss -tlnp` 确认端口和进程状态。502 大概率是 PHP-FPM 挂了或 socket 路径不对，403 是权限问题。"

---

## 10. 避坑清单

| # | 坑 | 后果 | 对策 |
|---|---|---|---|
| 1 | 改了配置没 `nginx -t` 就 reload | 配置错误导致 Nginx 挂掉 | **永远先 `nginx -t` 再 reload** |
| 2 | `proxy_pass` 末尾有无 `/` 的区别 | URL 路径拼接错误 | `proxy_pass http://backend/;`（带 `/`）会去掉 location 匹配的前缀 |
| 3 | PHP-FPM socket 路径写错 | 502 Bad Gateway | `ls /run/php/` 确认实际文件名 |
| 4 | 目录缺 `x` 权限 | 403 Forbidden | 目录需要 `755`，文件 `644` |
| 5 | upstream 名称和 proxy_pass 不一致 | 502 | 两边必须完全一致（区分大小写） |
| 6 | `ip_hash` 和 `backup` 不能同时用 | 配置报错 | 二选一 |

---
