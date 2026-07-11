# LNMP 架构部署与联调 SOP

# LNMP 架构部署与底层联调 SOP

## 1. 目的
规范 Nginx、PHP-FPM 与 MySQL 的协同部署流程，确保动静态请求能够被正确路由和解析。

## 2. 核心架构链路 
- **静态请求 (.html, .jpg)**：Nginx 直接从本地磁盘读取并返回，性能极高。
- **动态请求 (.php)**：Nginx 通过 `fastcgi_pass` 将请求交给 `php-fpm`（PHP进程管理器）。PHP 脚本通过 `php-mysql` 扩展连接 MySQL 数据库查取数据，最终渲染为 HTML 返回给用户。

## 3. Ubuntu 部署执行动作
1. **核心组件安装**：`apt install -y nginx php-fpm php-mysql mysql-server`
2. **创建站点目录**：`mkdir -p /var/www/test`

3. **配置 Nginx 动静路由**：
   - 修改 `/etc/nginx/sites-available/default`。
   - 设定项目根目录 `root /var/www/html;`。
   - 开启 PHP 引擎通信桥梁：
     ```nginx
     location ~ \.php$ {
         include snippets/fastcgi-php.conf;
         fastcgi_pass unix:/run/php/php8.1-fpm.sock; 
     }
     ```
4. **语法检查与重载**：执行 `nginx -t` 确认语法无误，随后 `systemctl reload nginx` 平滑生效。

## 4. 验收标准
- `nginx -t` 提示 `syntax is ok` 和 `test is successful`。
- 本地执行 `curl -I http://127.0.0.1/index.php` 应返回 `HTTP/1.1 200 OK`，而非 404（找不到文件）或 502（管道通信失败）。