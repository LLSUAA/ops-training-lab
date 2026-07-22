## SOP-08：Docker Compose 编排（YAML 编写、服务容灾、端口映射、Volume 持久化）

> 覆盖技能点：熟练掌握 Docker Compose 编排语法，能独立编写 YAML 文件实现服务容灾、端口映射与数据卷持久化(Volume)。

### 一、Docker Compose 核心概念

Compose 解决的核心问题：**把多个容器的启动参数、网络、数据卷写在一个 YAML 文件里，一条命令批量管理**。

```
docker run ... --restart always -v ... -p ...  →  YAML 声明式配置
docker run ... --link ... 网络互通             →  Compose 自动创建网络
```

### 二、YAML 文件核心语法与缩进规则

Compose 文件是 YAML 格式，两个铁律：

| 规则 | 说明 |
|------|------|
| **缩进必须用空格，禁止 Tab** | 层级关系靠缩进（2 或 4 空格），一旦混入 Tab 直接报错 |
| **Key: 后面必须有空格** | `image: nginx:latest` ✅；`image:nginx:latest` ❌ |

**顶层元素**（必懂）：

```yaml
version: '3.8'        # Compose 文件格式版本

services:             # 定义所有容器服务
  web:                # 服务名
    image: nginx
  db:
    image: mysql

networks:             # 自定义网络（可选，不定义则使用默认网络）
  app-net:

volumes:              # 声明数据卷（可选，用于持久化）
  db-data:
```

### 三、实战案例一：单服务 Nginx（端口映射 + Volume 持久化 + 容灾）

#### 需求
部署一个 Nginx，宿主机 8080 映射到容器 80，网页文件持久化到宿主机目录，服务异常退出自动重启。

#### 目录结构
```
/home/caleb/apps/nginx-demo/
├── docker-compose.yml
├── html/
│   └── index.html
```

#### docker-compose.yml
```yaml
version: '3.8'

services:
  nginx:
    image: nginx:1.25-alpine           # 固定版本，避免 latest 漂移
    container_name: nginx-demo         # 固定容器名，便于管理
    restart: always                    # 核心：服务容灾，任何原因退出都自动重启
    ports:
      - "8080:80"                      # 宿主机端口:容器端口
    volumes:
      - ./html:/usr/share/nginx/html   # 数据卷持久化：宿主机目录:容器目录
      - ./logs:/var/log/nginx          # 日志也持久化出来
    environment:
      - TZ=Asia/Shanghai               # 时区设置
```

#### 关键配置解析

| 配置项 | 含义 | 简历对应点 |
|--------|------|-----------|
| `restart: always` | Docker 启动时自动启动，容器异常退出时无限重试 | **服务容灾** |
| `ports: - "8080:80"` | 外部访问 8080 转发到容器 80 | **端口映射** |
| `volumes: - ./html:/usr/share/nginx/html` | 宿主机 `./html` 目录挂载到容器 Web 目录 | **数据卷持久化** |

#### 启动与验证
```bash
cd /home/caleb/apps/nginx-demo

# 启动（-d 后台运行）
docker compose up -d

# 查看状态
docker compose ps

# 查看日志
docker compose logs -f

# 测试
curl http://localhost:8080

# 停止
docker compose down
```

### 四、实战案例二：LNMP 多服务编排（Nginx + PHP-FPM + MySQL）

#### 需求
三个容器组成 LNMP 环境，Nginx 转发动态请求到 PHP-FPM，PHP 连接 MySQL，所有数据持久化。

#### 目录结构
```
/home/caleb/apps/lnmp/
├── docker-compose.yml
├── nginx/
│   └── default.conf
├── html/
│   └── index.php
├── mysql-data/        # MySQL 数据持久化目录
└── logs/
```

#### docker-compose.yml
```yaml
version: '3.8'

services:
  # ========== Nginx ==========
  nginx:
    image: nginx:1.25-alpine
    container_name: lnmp-nginx
    restart: always
    ports:
      - "80:80"
    volumes:
      - ./html:/usr/share/nginx/html      # 静态 & PHP 文件
      - ./nginx/default.conf:/etc/nginx/conf.d/default.conf   # 配置文件挂载
      - ./logs/nginx:/var/log/nginx
    depends_on:
      - php                               # 启动顺序：php 先启动
    networks:
      - app-network

  # ========== PHP-FPM ==========
  php:
    image: php:8.1-fpm-alpine
    container_name: lnmp-php
    restart: always
    volumes:
      - ./html:/usr/share/nginx/html      # 与 Nginx 共享代码目录
    networks:
      - app-network

  # ========== MySQL ==========
  mysql:
    image: mysql:8.0
    container_name: lnmp-mysql
    restart: always
    environment:
      MYSQL_ROOT_PASSWORD: root123456
      MYSQL_DATABASE: app_db
      MYSQL_USER: app_user
      MYSQL_PASSWORD: app_pass
    ports:
      - "3306:3306"
    volumes:
      - ./mysql-data:/var/lib/mysql       # 数据库文件持久化
      - ./mysql-init:/docker-entrypoint-initdb.d  # 初始化 SQL 脚本
    networks:
      - app-network

# ========== 自定义网络 ==========
networks:
  app-network:
    driver: bridge
```

#### nginx/default.conf（反向代理到 PHP-FPM）
```nginx
server {
    listen 80;
    server_name localhost;
    root /usr/share/nginx/html;
    index index.php index.html;

    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }

    location ~ \.php$ {
        fastcgi_pass php:9000;        # 服务名:端口，Compose 内部 DNS 解析
        fastcgi_index index.php;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        include fastcgi_params;
    }
}
```

#### html/index.php（测试探针）
```php
<?php
phpinfo();
?>
```

#### 关键点解析

| 机制 | 实现方式 | 说明 |
|------|----------|------|
| 多服务通信 | 服务名 `php` 当 DNS 用 | Compose 自动创建网络，容器内用服务名即可互相访问 |
| 代码共享 | `php` 和 `nginx` 挂载同一个 `./html` | PHP 执行文件和 Nginx 静态文件同源 |
| 数据库持久化 | `./mysql-data:/var/lib/mysql` | 即使容器销毁，数据库文件保留在宿主机 |
| 容灾 | `restart: always` 所有三个服务都配 | 任意一个挂了自动拉起来 |
| 启动顺序 | `depends_on: - php` | Nginx 等 PHP 启动后再启动 |

### 五、实战案例三：高级容灾策略（健康检查 + 多副本）

#### 场景
Web 服务需要零停机滚动更新，且自动踢掉不健康的实例。

```yaml
version: '3.8'

services:
  web:
    image: my-app:latest
    restart: always
    deploy:
      replicas: 2                        # 双副本容灾
      update_config:
        parallelism: 1                    # 每次更新 1 个实例
        order: start-first                # 新实例先启动，旧实例再停
      restart_policy:
        condition: on-failure
        max_attempts: 3
    healthcheck:                          # 健康检查
      test: ["CMD", "curl", "-f", "http://localhost/health"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 40s
    ports:
      - "8080:80"
    volumes:
      - app-data:/var/www/data

volumes:
  app-data:
```

> 注意：`deploy` 和 `healthcheck` 在 `docker compose up` 时部分参数生效，完整 swarm 模式下全部生效。

### 六、Docker Compose 常用命令速查

```bash
# 后台启动所有服务
docker compose up -d

# 启动并强制重新构建镜像（如果 Dockerfile 有变更）
docker compose up -d --build

# 查看所有服务状态
docker compose ps

# 查看日志（-f 实时跟踪）
docker compose logs -f nginx

# 进入某个服务容器
docker compose exec nginx sh

# 停止所有服务
docker compose stop

# 停止并删除容器、网络（数据卷默认保留）
docker compose down

# 停止并同时删除数据卷（危险）
docker compose down -v

# 重启单个服务（不中断其他服务）
docker compose restart nginx

# 查看各服务资源占用
docker compose stats
```

### 七、排错 SOP

| 现象 | 检查步骤 |
|------|----------|
| YAML 报错 `mapping values are not allowed` | 检查冒号后是否有空格，缩进是否混入 Tab |
| 容器启动后立即退出 | `docker compose logs 服务名` 查看，通常是命令或配置错误 |
| 端口冲突 | `ss -tlnp | grep 端口` 检查宿主机端口占用，改 `ports` 映射 |
| 服务间无法通信 | 检查是否用服务名而非 IP，`docker compose exec nginx ping php` 测试 |
| 数据卷权限问题 | MySQL 数据目录属主必须为容器内 uid（通常是 999），宿主机先 `chown -R 999:999 ./mysql-data` |
| depends_on 无效 | `depends_on` 只控制启动顺序，不等待服务就绪，需在应用层加重试逻辑 |

### 八、最佳实践总结

| 实践 | 说明 |
|------|------|
| 固定镜像版本 | `nginx:1.25-alpine` 而非 `nginx:latest`，防止意外升级导致不兼容 |
| 敏感信息用 env 文件 | `env_file: .env` 存放密码，`.env` 加入 `.gitignore` |
| 数据卷用相对路径 | `./mysql-data` 方便迁移，不依赖绝对路径 |
| 网络显式声明 | 多服务明确指定 `networks:`，避免误用默认网络 |
| 日志限制 | 添加 `logging: driver: "json-file" options: max-size: "10m"` 防止写满磁盘 |
| 生产环境限制资源 | `deploy.resources.limits.memory: 512M` 防止单容器耗尽宿主机内存 |

---
