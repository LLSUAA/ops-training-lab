## SOP-04：Nginx 部署、反向代理、动静分离

> 覆盖技能点：熟悉 LNMP 架构运行逻辑，能独立部署 Nginx 并配置反向代理与动静分离。

### 一、部署 Nginx（Ubuntu/CentOS 通用思路）

#### 1. 安装
```bash
# Ubuntu
sudo apt update && sudo apt install nginx -y

# CentOS
sudo yum install epel-release -y
sudo yum install nginx -y
```

#### 2. 管理服务
```bash
sudo systemctl start nginx
sudo systemctl enable nginx
sudo systemctl status nginx
```

#### 3. 防火墙放行（如开启）
```bash
sudo ufw allow 'Nginx Full'    # Ubuntu ufw
sudo firewall-cmd --add-service=http --permanent && sudo firewall-cmd --reload  # CentOS
```

验证：浏览器访问 `http://服务器IP`，出现 Nginx 欢迎页即部署成功。

### 二、反向代理基础配置

**目标**：将来自 `example.com` 的请求转发到后端应用服务器 `127.0.0.1:8080`。

#### 1. 创建站点配置
```bash
sudo vim /etc/nginx/sites-available/example.com   # Ubuntu 路径
# CentOS 在 /etc/nginx/conf.d/example.com.conf
```

```nginx
server {
    listen 80;
    server_name example.com;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

#### 2. 启用站点并重载
```bash
# Ubuntu
sudo ln -s /etc/nginx/sites-available/example.com /etc/nginx/sites-enabled/
sudo nginx -t
sudo systemctl reload nginx

# CentOS 直接放在 conf.d/ 即生效，同样需 nginx -t
```

### 三、动静分离配置

**典型场景**：动态请求（如 PHP）转发给 `php-fpm`，静态资源（图片、CSS、JS）由 Nginx 直接响应。

#### 1. 基础目录结构
```
/var/www/example.com/
├── static/          # 静态文件
│   ├── css/
│   ├── js/
│   └── images/
└── index.php        # 动态入口
```

#### 2. Nginx 配置示例
```nginx
server {
    listen 80;
    server_name example.com;
    root /var/www/example.com;
    index index.php index.html;

    # 静态资源直接处理，设置缓存
    location ~* \.(jpg|jpeg|gif|png|css|js|ico|xml)$ {
        access_log off;
        expires 30d;
    }

    # 动态请求转发给 PHP-FPM
    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/var/run/php/php8.1-fpm.sock;   # 根据版本调整
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        include fastcgi_params;
    }

    # 禁止访问隐藏文件
    location ~ /\. {
        deny all;
    }
}
```

**验证**：启动后端 PHP-FPM，访问动态 URL 返回正常；访问 `/static/logo.png` 直接由 Nginx 返回，不经过 PHP。

---


## 四、LNMP 架构部署与底层联调 SOP

### 1. 目的
规范 Nginx、PHP-FPM 与 MySQL 的协同部署流程，确保动静态请求能够被正确路由和解析。

### 2. 核心架构链路 
- **静态请求 (.html, .jpg)**：Nginx 直接从本地磁盘读取并返回，性能极高。
- **动态请求 (.php)**：Nginx 通过 `fastcgi_pass` 将请求交给 `php-fpm`（PHP进程管理器）。PHP 脚本通过 `php-mysql` 扩展连接 MySQL 数据库查取数据，最终渲染为 HTML 返回给用户。

### 3. Ubuntu 部署执行动作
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

### 4. 验收标准
- `nginx -t` 提示 `syntax is ok` 和 `test is successful`。
- 本地执行 `curl -I http://127.0.0.1/index.php` 应返回 `HTTP/1.1 200 OK`，而非 404（找不到文件）或 502（管道通信失败）。