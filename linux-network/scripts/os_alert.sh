#!/bin/bash

# ==========================================
# 操作系统基础资源告警探针
# 部署路径: linux-network/scripts/os_alert.sh
# ==========================================

# 1. 定义报警阈值 (百分比)
DISK_WARNING=80
MEM_WARNING=80

echo "========== $(date +'%Y-%m-%d %H:%M:%S') 系统巡检开始 =========="

# ------------------------------------------
# 模块 A：磁盘根目录巡检
# ------------------------------------------
# 步骤 1 & 2：取值与清洗 (抓取根目录 df 输出，跳过表头，提取第 5 列，切掉 % 号)
DISK_USED=$(df -h / | awk 'NR==2 {print $5}' | cut -d'%' -f1)

# 步骤 3：逻辑判断 (纯数字比大小)
if [ "$DISK_USED" -ge "$DISK_WARNING" ]; then
    echo "[🚨 告警] 根目录磁盘使用率已达 ${DISK_USED}%！(阈值: ${DISK_WARNING}%)"
else
    echo "[✅ 正常] 根目录磁盘使用率: ${DISK_USED}%"
fi

# ------------------------------------------
# 模块 B：内存使用率巡检
# ------------------------------------------
# 步骤 1 & 2：取值与清洗 (抓取 free -m 输出，利用 awk 直接计算 used/total 的百分比并取整)
MEM_USED=$(free -m | awk 'NR==2 {printf "%.0f", $3/$2*100}')

# 步骤 3：逻辑判断 (纯数字比大小)
if [ "$MEM_USED" -ge "$MEM_WARNING" ]; then
    echo "[🚨 告警] 内存使用率已达 ${MEM_USED}%！(阈值: ${MEM_WARNING}%)"
else
    echo "[✅ 正常] 内存使用率: ${MEM_USED}%"
fi

# ------------------------------------------
# 模块 C：核心守护进程巡检 (Nginx 探活)
# ------------------------------------------
# 步骤 1 & 2：取值与清洗 (直接获取 active 或 inactive)
NGINX_STATUS=$(systemctl is-active nginx)

# 步骤 3：逻辑判断 (字符串精准匹配)
if [ "$NGINX_STATUS" == "active" ]; then
    echo "[✅ 正常] Nginx 服务运行中"
else
    echo "[🚨 告警] Nginx 服务已宕机！当前状态: ${NGINX_STATUS}"
fi

echo "========== 系统巡检结束 =========="