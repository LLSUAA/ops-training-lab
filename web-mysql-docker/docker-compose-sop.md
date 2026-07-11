# Docker Compose 容器编排与排障 SOP

## 1. YAML 语法核心骨架
在编写 `docker-compose.yml` 时，严格遵循以下 6 大核心配置模块（严禁使用 Tab 缩进，必须使用空格对齐）：
```yaml
version: "3.8"
services:
  web-nginx:                 # 1. 服务自定义名称
    image: nginx:1.24        # 2. 镜像来源与版本标签
    container_name: ops-web  # 3. 运行后的真实容器名
    restart: always          # 4. 异常保命策略（宿主机重启跟随拉起）
    ports:
      - "8080:80"            # 5. 端口映射 (宿主机端口 : 容器内端口)
    volumes:
      - ./html:/usr/share/nginx/html  # 6. 数据卷持久化 (宿主机目录 : 容器内目录)
```

## 2. 高频运维生命周期命令
**静默拉起**：docker compose up -d

**优雅销毁容器与网络**：docker compose down

**实时追踪服务日志**：docker compose logs -f <服务名>

**进入容器内部终端**：docker exec -it <容器名> /bin/bash (Alpine 系统使用 /bin/sh)

## 3. 容器异常无法启动排障链路
当容器状态为 Exited 或反复重启时：

**查查现场死因**：第一时间执行 docker logs <容器名> 看标准错误输出。

**查端口冲突**：如果报错 bind: address already in use，通过 ss -lntup 排查宿主机对应端口是否已被其他程序占用。

**查挂载权限**：确认 volumes 映射的宿主机目录是否存在，且容器内的运行用户（如 mysql）是否有权限读写该宿主机目录。

