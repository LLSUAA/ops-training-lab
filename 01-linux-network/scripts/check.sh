#!/bin/bash

echo "========== 基础运维服务器巡检报表 =========="
echo "巡检时间: $(date +"%Y-%m-%d %H:%M:%S")"
echo "--------------------------------------------"

# 1. 获取内存使用情况 (利用 free 和 awk 提取第二行的总数和已用)
MEM_TOTAL=$(free -m | awk 'NR==2{print $2}')
MEM_USED=$(free -m | awk 'NR==2{print $3}')
echo "【内存】总计: ${MEM_TOTAL}MB, 已使用: ${MEM_USED}MB"

# 2. 获取根目录磁盘使用率 (利用 df 和 awk 提取根目录的百分比)
DISK_USAGE=$(df -h / | awk 'NR==2{print $5}')
echo "【磁盘】根目录使用率: ${DISK_USAGE}"

# 3. 检查 Web 服务存活状态 (利用昨天学过的 ss 端口探测)
# wc -l 用来统计有几行输出，大于 0 说明端口活着
WEB_PORT=80
PORT_STATUS=$(sudo ss -tunlp | grep -w $WEB_PORT | wc -l)

if [ "$PORT_STATUS" -gt 0 ]; then
    echo "【服务】Web服务 (端口$WEB_PORT) 状态: 运行中 [正常]"
else
    echo "【服务】Web服务 (端口$WEB_PORT) 状态: 宕机 [告警]"
fi
echo "============================================"

