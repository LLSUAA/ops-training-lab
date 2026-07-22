#!/bin/bash

# =================================================================
# 脚本名称: setup_docker.sh
# 适用系统: Ubuntu 22.04
# 功能: 替换阿里云源、安装必备工具、配置 Docker 镜像环境
# =================================================================

# 确保脚本以 root 权限运行
if [ "$EUID" -ne 0 ]; then 
  echo "请使用 sudo 运行此脚本"
  exit 1
fi

TARGET_USER="caleb_144"
#自行修改用户名

echo "--- 1. 备份并替换 APT 源 (阿里云) ---"
cp /etc/apt/sources.list /etc/apt/sources.list.bak
sed -i 's/http:\/\/.*archive.ubuntu.com/http:\/\/mirrors.aliyun.com/g' /etc/apt/sources.list
sed -i 's/http:\/\/.*security.ubuntu.com/http:\/\/mirrors.aliyun.com/g' /etc/apt/sources.list

echo "--- 2. 更新系统索引并安装基础工具 ---"
apt-get update
apt-get install -y git vim curl net-tools ca-certificates gnupg lsb-release tree

echo "--- 3. 配置 Docker APT 源 (阿里云) ---"
mkdir -p /etc/apt/keyrings
# 如果存在旧密钥则删除，确保重新获取
rm -f /etc/apt/keyrings/docker.gpg
curl -fsSL https://mirrors.aliyun.com/docker-ce/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://mirrors.aliyun.com/docker-ce/linux/ubuntu $(lsb_release -cs) stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null

echo "--- 4. 安装 Docker 核心组件 ---"
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin

echo "--- 5. 启动 Docker 服务 ---"
systemctl start docker
systemctl enable docker

echo "--- 6. 用户权限配置 ---"
# 检查用户是否存在
if id "$TARGET_USER" &>/dev/null; then
    usermod -aG docker $TARGET_USER
    echo "用户 $TARGET_USER 已加入 docker 组"
else
    echo "警告: 用户 $TARGET_USER 不存在，跳过组分配"
fi

echo "--- 7. 配置 Docker 镜像加速器 ---"
mkdir -p /etc/docker
cat <<EOF > /etc/docker/daemon.json
{
  "registry-mirrors": [
    "https://docker.m.daocloud.io",
    "https://docker.nju.edu.cn",
    "https://dockerproxy.com"
  ]
}
EOF

echo "--- 8. 重载配置并重启 Docker ---"
systemctl daemon-reload
systemctl restart docker

echo "--- 9. 验证安装结果 ---"
docker --version
docker compose version

echo "========================================================="
echo "配置完成！"
echo "注意：用户权限变更需重新登录或运行 'newgrp docker' 生效。"
echo "========================================================="