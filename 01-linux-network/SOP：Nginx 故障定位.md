## SOP：Nginx 故障定位（502/404/403）

> 覆盖技能点：具备 Nginx 故障定位能力，能通过 error.log 快速排查 502 Bad Gateway、404/403 等状态码异常。

### 1. 日志位置
- **错误日志**：`/var/log/nginx/error.log` （路径可在 nginx.conf 中自定义）
- **访问日志**：`/var/log/nginx/access.log`

排查时，重点关注 `tail -f /var/log/nginx/error.log` 实时输出。

### 2. 502 Bad Gateway

**含义**：Nginx 作为代理或 FastCGI 客户端，从上游服务器收到无效响应。

#### 常见原因及排查步骤

| 原因 | 检查方法 | 解决 |
|------|----------|------|
| 后端服务没启动或挂了 | `sudo systemctl status php8.1-fpm` 或 `ss -tlnp \| grep 8080` | 启动服务，检查监听端口 |
| 后端监听在错误的地址/端口 | `grep proxy_pass /etc/nginx/sites-enabled/*` | 确保代理地址与后端实际监听一致 |
| PHP-FPM 进程耗尽 | `sudo tail -f /var/log/php*-fpm.log` 看到 `server reached pm.max_children` | 调整 `/etc/php/*/fpm/pool.d/www.conf` 中的 `pm.max_children`，重启 php-fpm |
| 防火墙或 SELinux 阻断 | `sudo setenforce 0` 临时测试，或 `sudo audit2why` | 添加规则或关闭 SELinux |
| 上游响应超时 | error.log 出现 `upstream timed out (110: Connection timed out)` | 增大 `proxy_read_timeout` 或 `fastcgi_read_timeout` |

**典型日志行**：
```
upstream prematurely closed connection while reading response header from upstream
```
代表后端进程崩溃或返回了不符合协议的响应。

### 3. HTTP 504 Gateway Timeout (网关超时)
- **底层逻辑**：后端服务活着，但处理得太慢了（比如数据库慢查询卡死了），Nginx 等得不耐烦了，主动切断连接。
- **排查路径**：重点排查数据库负载、代码死循环，或适当调大 Nginx 的 `proxy_read_timeout`。


### 4. 404 Not Found

**含义**：请求的资源在服务器上不存在。

#### 排查思路

- **确认文件是否真的存在**：
  ```bash
  ls -l /var/www/example.com/path/to/file
  ```
- **确认 root 指令路径是否正确**：检查对应 `server` 块的 `root` 设置。
- **检查 try_files 逻辑**：是否因为内部重写导致找不到资源。查看 access.log 中的实际请求 URI。
- **检查 location 匹配顺序**：是否某个 location 吞掉了请求。用 `nginx -T` 查看完整合并后的配置。
- **权限问题**：Nginx 运行用户（通常 `www-data`）对文件需有读取权限。测试：
  ```bash
  sudo -u www-data stat /var/www/example.com/index.html
  ```
- **动态请求 404**：如果是 PHP 等框架，可能是 `PATH_INFO` 或重写规则问题。检查 `try_files` 和 `fastcgi_param` 设置。

### 5. 403 Forbidden

**含义**：服务器理解请求，但拒绝执行。通常与权限或目录索引相关。

#### 排查步骤

- **检查目录索引**：当请求 `/path/` 且目录下没有 `index` 文件，且 `autoindex off` 时返回 403。添加 `index index.html;` 或允许目录浏览。
- **检查文件/目录权限**：
  ```bash
  namei -l /var/www/example.com/index.html
  ```
  确保 Nginx 运行用户对每一级目录都有 `x` (执行) 权限，对文件有 `r` (读) 权限。
- **检查 SELinux 上下文**（CentOS）：
  ```bash
  ls -Z /var/www/example.com
  ```
  若类型不是 `httpd_sys_content_t`，执行：
  ```bash
  sudo chcon -R -t httpd_sys_content_t /var/www/example.com
  ```
- **Nginx 配置禁止访问**：
  - 是否误配 `deny all;`
  - 是否命中了 `location ~ /\. { deny all; }` 导致隐藏文件被拒
- **缺少 index 文件**：简单地在 location 中添加 `index index.html;`。

**典型 error.log 信息**：
```
directory index of "/var/www/example.com/" is forbidden
```
或权限问题产生的 `Permission denied`。

### 6. 快速诊断命令组合
```bash
# 实时查看错误日志，重点关注最近告警
sudo tail -f /var/log/nginx/error.log

# 统计当前返回码分布（从 access.log）
sudo awk '{print $9}' /var/log/nginx/access.log | sort | uniq -c | sort -rn

# 测试 Nginx 配置语法
sudo nginx -t

# 查看 Nginx 编译参数及完整配置
nginx -V && nginx -T 2>&1 | grep -E "server_name|root|proxy_pass"
```

