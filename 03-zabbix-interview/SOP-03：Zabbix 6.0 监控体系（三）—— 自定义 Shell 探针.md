## SOP-07：Zabbix 6.0 监控体系（三）—— 自定义 Shell 探针

> 覆盖技能点：能结合 Shell 脚本部署自定义探针。

### 一、为什么需要自定义探针？

Zabbix 模板自带的监控项覆盖了 CPU、内存、磁盘、网络等通用指标，但以下场景必须自己写探针：

| 场景 | 举例 |
|------|------|
| 业务指标监控 | 某接口每分钟调用次数、消息队列积压量 |
| 应用健康检查 | 解析 Nginx 日志统计 5xx 数量、检测进程假死（端口在但无响应） |
| 环境依赖检查 | SSL 证书剩余天数、数据库主从延迟秒数 |
| 自定义阈值逻辑 | 磁盘使用率超过 80% 且增速过快时的复合判断 |

### 二、自定义探针的实现原理

```
用户编写 Shell/Python/Perl 脚本
        │
        ▼
Zabbix Agent 通过 UserParameter 调用脚本
        │
        ▼
脚本输出 一个数字 / 字符串 到 stdout
        │
        ▼
Zabbix Server 将返回值存入数据库
        │
        ▼
触发器对此值做判断 → 报警
```

核心要求只有一个：**脚本必须向标准输出（stdout）打印一个结果值**（数字或字符串），不要有多余输出。

### 三、实战案例一：监控 SSL 证书剩余天数

#### 第 1 步：编写 Shell 探针脚本

在 **被监控主机** 上创建脚本：

```bash
sudo mkdir -p /etc/zabbix/scripts
sudo vim /etc/zabbix/scripts/ssl_check.sh
```

脚本内容：

```bash
#!/bin/bash
# 功能：获取指定域名的 SSL 证书剩余天数
# 用法：ssl_check.sh example.com 443

DOMAIN=${1:-"example.com"}
PORT=${2:-443}

# 获取证书过期时间
END_DATE=$(echo | openssl s_client -servername "$DOMAIN" -connect "$DOMAIN:$PORT" 2>/dev/null | \
           openssl x509 -noout -enddate 2>/dev/null | \
           cut -d'=' -f2)

if [ -z "$END_DATE" ]; then
    echo "0"    # 获取失败返回 0
    exit 0
fi

# 将过期时间转换为时间戳并计算剩余天数
END_TIMESTAMP=$(date -d "$END_DATE" +%s 2>/dev/null || date -j -f "%b %d %H:%M:%S %Y %Z" "$END_DATE" +%s 2>/dev/null)
NOW_TIMESTAMP=$(date +%s)

if [ -z "$END_TIMESTAMP" ] || [ "$END_TIMESTAMP" -le "$NOW_TIMESTAMP" ]; then
    echo "0"
else
    DAYS_LEFT=$(( ($END_TIMESTAMP - $NOW_TIMESTAMP) / 86400 ))
    echo "$DAYS_LEFT"
fi
```

```bash
sudo chmod +x /etc/zabbix/scripts/ssl_check.sh
```

#### 第 2 步：手动测试脚本

```bash
# 测试百度证书
/etc/zabbix/scripts/ssl_check.sh www.baidu.com 443
# 应输出剩余天数，如 180
```

#### 第 3 步：将脚本注册为 Zabbix Agent 的 UserParameter

编辑 Agent 配置文件：

```bash
sudo vim /etc/zabbix/zabbix_agentd.conf
```

在文件末尾添加：

```ini
# 语法：UserParameter=key,command
UserParameter=custom.ssl.days[*],/etc/zabbix/scripts/ssl_check.sh $1 $2
```

- `custom.ssl.days[*]`：自定义的 Key 名称，`[*]` 表示接受参数
- `$1` 和 `$2`：传递域名和端口

```bash
sudo systemctl restart zabbix-agent
```

#### 第 4 步：在 Server 端验证

```bash
zabbix_get -s 被监控主机IP -p 10050 -k custom.ssl.days[www.baidu.com,443]
# 应返回天数数字
```

#### 第 5 步：在 Zabbix 前端创建监控项与触发器

**创建监控项**：

**Configuration** → **Hosts** → 点击主机 → **Items** → **Create item**

| 字段 | 值 |
|------|-----|
| Name | `百度 SSL 证书剩余天数` |
| Type | `Zabbix agent` |
| Key | `custom.ssl.days[www.baidu.com,443]` |
| Type of information | `Numeric (unsigned)` |
| Units | `days` |
| Update interval | `1h` |

**创建触发器**：

| 字段 | 值 |
|------|-----|
| Name | `SSL 证书将在 30 天内过期` |
| Severity | `Warning` |
| Expression | `last(/主机名/custom.ssl.days[www.baidu.com,443]) < 30` |

### 四、实战案例二：监控 Nginx 5xx 错误数增量

#### 第 1 步：编写探针脚本

```bash
sudo vim /etc/zabbix/scripts/nginx_5xx_count.sh
```

```bash
#!/bin/bash
# 功能：统计最近 1 分钟内 Nginx 返回 5xx 状态码的数量
# 依赖：Nginx 访问日志需配置为每行包含状态码

LOG_FILE="/var/log/nginx/access.log"
TMP_FILE="/tmp/zabbix_nginx_5xx_last_pos"

# 获取上次读取位置
if [ -f "$TMP_FILE" ]; then
    LAST_POS=$(cat "$TMP_FILE")
else
    LAST_POS=0
fi

# 当前文件大小
CURRENT_SIZE=$(stat -c%s "$LOG_FILE" 2>/dev/null || echo 0)

# 处理日志轮转：如果文件变小，说明已被轮转，从头读
if [ "$CURRENT_SIZE" -lt "$LAST_POS" ]; then
    LAST_POS=0
fi

# 截取新增部分并统计 5xx 数量
if [ "$CURRENT_SIZE" -gt "$LAST_POS" ]; then
    COUNT=$(dd if="$LOG_FILE" bs=1 skip="$LAST_POS" 2>/dev/null | grep -cE '" 5[0-9]{2} ')
else
    COUNT=0
fi

# 保存当前位置并输出结果
echo "$CURRENT_SIZE" > "$TMP_FILE"
echo "$COUNT"
```

```bash
sudo chmod +x /etc/zabbix/scripts/nginx_5xx_count.sh
```

#### 第 2 步：注册到 Agent

```bash
sudo vim /etc/zabbix/zabbix_agentd.conf
```

添加：

```ini
UserParameter=custom.nginx.5xx,/etc/zabbix/scripts/nginx_5xx_count.sh
```

```bash
sudo systemctl restart zabbix-agent
```

#### 第 3 步：Server 端验证

```bash
zabbix_get -s 被监控主机IP -k custom.nginx.5xx
```

#### 第 4 步：前端配置监控项与触发器

**监控项**：

| 字段 | 值 |
|------|-----|
| Name | `Nginx 5xx 错误数（最近1分钟）` |
| Type | `Zabbix agent` |
| Key | `custom.nginx.5xx` |
| Type of information | `Numeric (unsigned)` |
| Update interval | `1m` |

**触发器**：

| 字段 | 值 |
|------|-----|
| Name | `Nginx 每分钟 5xx 错误超过 10 个` |
| Severity | `Warning` |
| Expression | `last(/主机名/custom.nginx.5xx) > 10` |

### 五、自定义探针调错 SOP

当 `zabbix_get` 返回空或不正确时，按以下顺序排查：

#### 1. 检查脚本能否独立运行

```bash
# 手动以 zabbix 用户身份执行（模拟 Agent 运行环境）
sudo -u zabbix /etc/zabbix/scripts/ssl_check.sh www.baidu.com 443
```

- 返回数值正常 → 脚本没问题，继续排查下一步
- 返回空或报错 → 脚本权限、路径、依赖（如 `openssl`）有问题
- 常见报错：`Permission denied` → `chmod +x` 或检查目录 `x` 权限

#### 2. 检查 Agent 配置是否正确加载

```bash
# 查看 Agent 是否识别了自定义 Key
zabbix_agentd -p | grep custom
```

- 如果没出现你的 Key，检查 `zabbix_agentd.conf` 中 `UserParameter` 行是否被注释
- 检查配置文件中 `Include` 目录是否包含了你的配置
- 重启 Agent 后重试

#### 3. 检查 SELinux（CentOS/RHEL 常见坑）

```bash
# 查看审计日志
sudo audit2allow -a | grep zabbix

# 临时测试：关闭 SELinux
sudo setenforce 0
# 重试 zabbix_get，如果通了说明是 SELinux 问题

# 永久解决：设置脚本上下文
sudo chcon -t zabbix_script_exec_t /etc/zabbix/scripts/ssl_check.sh
# 或者将脚本放入 Zabbix 已授权的路径
```

#### 4. 检查 `zabbix_agentd.log`

```bash
sudo tail -f /var/log/zabbix/zabbix_agentd.log
```

常见日志行：

```
item "custom.ssl.days[www.baidu.com,443]" not allowed: check "AllowKey=system.run[*]" parameter
```

说明 Agent 端限制了自定义 Key，需在配置中确认没有被 `DenyKey` 拦截。

#### 5. 检查超时配置

脚本执行时间超过 Agent 的 `Timeout` 值会被截断（默认 3 秒）。

```bash
sudo vim /etc/zabbix/zabbix_agentd.conf
# 增加超时时间
Timeout=10
sudo systemctl restart zabbix-agent
```

---

### 六、最佳实践总结

| 实践 | 说明 |
|------|------|
| 脚本统一目录 | 所有探针放 `/etc/zabbix/scripts/`，权限 755，属主 zabbix |
| Key 命名规范 | `custom.类别.指标名[*]`，如 `custom.ssl.days[*]` |
| 返回值单一 | stdout 只输出一个值，调试信息用 `logger` 写 syslog |
| 先手动后注册 | 每个脚本先在 shell 下跑通，再注册到 Agent |
| 用 `zabbix_get` 验证 | 在 Server 端远程调用验证，确保端到端可用 |
| 时间间隔合理 | SSL 证书每小时一次，服务状态每分钟一次，避免过于频繁 |
| 脚本幂等 | 同一个 Key 多次调用返回结果应一致，避免副作用 |

---
