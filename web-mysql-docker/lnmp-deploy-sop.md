# LNMP 架构部署与联调 SOP

## 1. 目的
规范 Nginx、PHP-FPM 与 MySQL 的协同部署流程，确保动静态请求能够被正确路由和解析。

## 2. 核心架构链路 (面试必考)
- **静态请求** (如 `.html`, `.jpg`)：Nginx 直接从本地磁盘读取并返回，性能极高。
- **动态请求** (如 `.php`)：Nginx 看不懂 PHP，通过 `fastcgi_pass` 将请求交给底层的 `php-fpm` 进程。`php-fpm` 运行 PHP 代码，如果需要查数据，再由 PHP 的 `php-mysql` 扩展去连接 MySQL 数据库，最后将生成的 HTML 页面层层返回给用户。

## 3. 部署执行动作
1. **安装环境**：`apt install -y nginx php-fpm php-mysql mysql-server`
2. **创建站点目录**：`mkdir -p /var/www/test`
3. **配置 Nginx 代理**：修改 `/etc/nginx/sites-available/default`，配置 `root` 路径，并开启 `location ~ \.php$` 模块，正确指向 `php-fpm.sock` 管道文件。
4. **语法检查与重载**：执行 `nginx -t` 确认语法无误，随后 `systemctl reload nginx` 平滑生效。

## 4. 验收标准
- `nginx -t` 提示 `syntax is ok` 和 `test is successful`。
- 本地执行 `curl -I http://127.0.0.1/index.php` 应返回 `HTTP/1.1 200 OK`，而非 404（找不到文件）或 502（管道通信失败）。