# Nginx 故障排查 SOP

## 1 Nginx 四大核心报错定性 

### 1.1 HTTP 502 Bad Gateway (烂网关)
- **底层逻辑**：Nginx 自己活着，但它反向代理的后端服务（如 PHP-FPM, Tomcat, Node.js）宕机了，或者连接被拒绝。
- **排查路径**：
  1. 查 Nginx 错误日志：`tail -f /var/log/nginx/error.log`，寻找 `connect() failed`。
  2. 查后端服务状态：`systemctl status php-fpm` 或 `ss -lntup | grep 8080`。

### 1.2 HTTP 504 Gateway Timeout (网关超时)
- **底层逻辑**：后端服务活着，但处理得太慢了（比如数据库慢查询卡死了），Nginx 等得不耐烦了，主动切断连接。
- **排查路径**：重点排查数据库负载、代码死循环，或适当调大 Nginx 的 `proxy_read_timeout`。

### 1.3 HTTP 403 Forbidden (无权限)
- **底层逻辑**：请求找对了地方，但 Nginx 认为你没资格看。
- **排查路径**：
  1. 检查站点目录所属用户是否为 `www-data` (`chown -R www-data:www-data /var/www/`)。
  2. 检查目录权限是否缺少了执行权限（最低要求 755）。
  3. 站点根目录下根本没有 `index.php` 或 `index.html`，且 Nginx 关闭了目录浏览。

### 1.4 HTTP 404 Not Found (找不到)
- **底层逻辑**：请求的路径不存在，或者 Nginx 的 `root` 目录配错了。
- **排查路径**：检查 Nginx 配置文件中的 `root` 路径，并核对硬盘里到底有没有这个文件。