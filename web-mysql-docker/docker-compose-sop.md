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