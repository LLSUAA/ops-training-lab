## SOP-06：Zabbix 6.0 监控体系（二）—— 主机接入与触发器报警

> 覆盖技能点：掌握 Linux 主机接入流程，能配置 CPU、磁盘、服务存活等触发器报警。

### 一、Linux 主机接入流程（Web 前端操作）

Agent 已经在前一步装好并指向 Server，现在把它正式“纳管”到监控体系。

#### 第 1 步：创建主机

1. 登录 Zabbix Web 前端
2. 左侧菜单：**Configuration** → **Hosts** → 右上角 **Create host**

#### 第 2 步：填写主机基本信息

| 字段 | 填写内容 | 说明 |
|------|---------|------|
| Host name | `web-hz-138` | **必须与 Agent 配置文件中的 `Hostname` 完全一致** |
| Visible name | `web-hz-138 Web服务器` | 便于识别的中文/英文描述 |
| Templates | 输入 `Linux by Zabbix agent` 后选择 | 系统自带模板，包含 CPU/内存/磁盘/网卡等基础监控项 |
| Host groups | 选择或新建 `Linux servers` | 分组管理，方便后续批量操作 |
| Interfaces → Agent | IP 地址填入被监控主机 IP，端口 `10050` | Agent 监听地址 |

#### 第 3 步：保存并验证

保存后，稍等 1-2 分钟，观察 **Availability** 列：

- 绿色 **ZBX** 图标：Agent 连通正常，数据正在采集
- 红色 **ZBX** 图标：不通，需回查 Agent 日志

#### 第 4 步：快速查看采集数据

**Monitoring** → **Hosts** → 点击主机名 → **Latest data**

- 能看到 `CPU utilization`、`Memory usage` 等实时数据，说明接入成功
- 如果某项显示 `No data`，说明监控项未启用或 Agent 端不支持

### 二、触发器报警机制原理（必读）

Zabbix 的报警链路：

```
监控项 (Item) → 触发器 (Trigger) → 动作 (Action) → 报警媒介 (Media) → 通知到人
```

- **Item**：采集什么数据（如 CPU 使用率每分钟一次）
- **Trigger**：判断条件（如 CPU > 90% 持续 5 分钟触发 Problem）
- **Action**：触发后做什么（发邮件/短信/执行脚本）
- **Media**：通过什么渠道发（邮箱/企业微信/钉钉）

模板自带了一批触发器，但我们需要 **按实际场景调优阈值**，否则报警要么漏要么泛滥。

### 三、核心触发器配置与阈值调优

#### 1. CPU 使用率过高报警

**进入触发器配置**：
**Configuration** → **Hosts** → 点击主机名 → **Triggers** → 找到 `Processor load is too high`

**默认表达式**（通常较宽松）：
```
avg(system.cpu.load[all,avg1],5m) / last(system.cpu.num) > 5
```

**调优建议**：对于 Web 服务器，重点关注 CPU 持续高位而非瞬时峰值。修改为：
```
avg(system.cpu.util[,user],5m) > 90
```
含义：CPU 用户态利用率 5 分钟平均值超过 90%。

**常用 CPU 触发器表达式速查**：

| 场景 | 表达式 | 说明 |
|------|--------|------|
| 用户态 CPU 持续高 | `avg(system.cpu.util[,user],5m) > 90` | 业务进程消耗大量 CPU |
| 系统态 CPU 异常 | `avg(system.cpu.util[,system],5m) > 30` | 内核态消耗过高，可能磁盘 I/O 或网络问题 |
| iowait 过高 | `avg(system.cpu.util[,iowait],5m) > 20` | 磁盘瓶颈明显 |
| 负载过高（多核） | `avg(system.cpu.load[all,avg1],5m) / last(system.cpu.num) > 2` | 负载超过 CPU 核心数 2 倍 |

#### 2. 磁盘空间不足报警

**触发器位置**：`Free disk space is less than 20% on volume`

**默认阈值 20% 对于大磁盘可能太晚**，建议分两级：

**警告级（80%）**：
```
last(vfs.fs.size[/,pused]) > 80
```

**严重级（90%）**：
```
last(vfs.fs.size[/,pused]) > 90
```

操作：
1. 在 **Triggers** 页点击 **Create trigger**
2. Name 填入：`/ 分区使用率超过 80% (Warning)`
3. Severity 选 **Warning**
4. Expression 点 **Add**，Item 选 `Used disk space on /`，Function 选 `last()`，结果写 `>80`
5. 同理再创建一个 `>90` 的，Severity 选 **High**
6. 点击 **Insert** 保存

**检验**：在触发器列表页点击表达式旁的 **Test** 按钮，输入任意值看评估结果是否正确。

#### 3. 服务进程存活监控（如 Nginx/MySQL）

模板自带的不一定覆盖你的关键服务，用自定义 Item + Trigger 实现。

**第 1 步：创建监控项（Item）**

**Configuration** → **Hosts** → 点击主机 → **Items** → **Create item**

| 字段 | 值 |
|------|-----|
| Name | `Nginx 进程存活监控` |
| Type | `Zabbix agent (active)` 或 `Zabbix agent` |
| Key | `proc.num[nginx]` |
| Update interval | `30s` |

**Key 说明**：`proc.num[进程名]` 是 Zabbix Agent 内置函数，返回匹配进程的数量。其他常用 Key：

| Key | 用途 |
|-----|------|
| `proc.num[nginx]` | Nginx 进程数 |
| `proc.num[mysqld]` | MySQL 进程数 |
| `proc.num[php-fpm]` | PHP-FPM 进程数 |
| `net.tcp.listen[80]` | 80 端口是否在监听（返回 1/0） |

**第 2 步：创建触发器**

**Configuration** → **Hosts** → 点击主机 → **Triggers** → **Create trigger**

| 字段 | 值 |
|------|-----|
| Name | `Nginx 服务进程挂掉 (紧急)` |
| Severity | **High** 或 **Disaster** |
| Expression | `last(/web-hz-138/proc.num[nginx]) = 0` |

**表达式生成器操作**：
1. 点击 **Add**
2. Item 选择刚创建的 `Nginx 进程存活监控`
3. Function 选 `last()`
4. Result 填 `= 0`
5. 点击 **Insert**

**第 3 步：测试触发器**

在被监控主机上手动停止 Nginx：
```bash
sudo systemctl stop nginx
```

回到 Zabbix 前端 **Monitoring** → **Problems**，应在 30 秒到 1 分钟内看到告警，状态为 **Problem**。

恢复 Nginx：
```bash
sudo systemctl start nginx
```

Problem 页的告警应自动变为 **Resolved**（确认 Duration 小于触发器 Recovery expression 设定的恢复时间即为正常）。

### 四、报警动作配置（Action + 邮件示例）

光有触发器不会通知人，必须配 Action。

#### 第 1 步：配置邮件媒介

**Administration** → **Media types** → **Email**

点击 **Email** 进入编辑：

| 字段 | 值 |
|------|-----|
| SMTP server | `smtp.qq.com`（或其他邮箱服务商） |
| SMTP server port | `587` |
| SMTP helo | `zabbix.example.com` |
| SMTP email | `你的发送邮箱@qq.com` |
| Connection security | `STARTTLS` |
| Authentication | `Username and password` |
| Username | `你的发送邮箱@qq.com` |
| Password | QQ 邮箱的授权码（非登录密码） |

点击 **Update**，然后点 **Test** 发送测试邮件验证。

#### 第 2 步：绑定报警接收人

**Administration** → **Users** → **Admin** → **Media** 标签

点击 **Add**：
- Type: `Email`
- Send to: `运维接收邮箱@qq.com`
- 勾选启用时间（默认全部勾选）
- 点击 **Add** → **Update**

#### 第 3 步：创建触发动作

**Configuration** → **Actions** → **Trigger actions** → **Create action**

**Action 标签页**：
| 字段 | 值 |
|------|-----|
| Name | `生产环境报警通知` |
| Conditions | Add → `Trigger severity` `>=` `Warning` |

**Operations 标签页**：
点击 **Add**：

| 操作项 | 值 |
|--------|-----|
| Operation type | `Send message` |
| Send to users | 选择 `Admin` |
| Send only to | 选择 `Email` |
| Default message | 保留或自定义 |

点击 **Add** 保存操作，再点击 **Add** 保存整个 Action。

#### 第 4 步：验证全链路

1. 手动制造一个已知会触发的告警（如停 Nginx）
2. **Monitoring** → **Problems** 观察告警产生
3. 等待 Action 执行（通常 1 分钟内）
4. **Reports** → **Action log** 查看发送记录
5. 检查邮箱是否收到报警

---

### 五、高频排错速查

| 现象 | 检查位置 | 关键排查点 |
|------|----------|------------|
| ZBX 图标红色 | Agent 主机 `zabbix_agentd.log` | `Server=` 和 `Hostname=` 配置是否正确 |
| 数据显示 No data | Server 端 `zabbix_server.log` | 监控项 Type 是否匹配（主动/被动） |
| 触发器不报警 | 触发器 Expression | 用 Test 功能验证表达式，检查阈值是否合理 |
| 触发器报警不恢复 | Recovery expression | 是否配置了恢复条件，事件是否已自动关闭 |
| 邮件收不到 | Server 端 `/var/log/zabbix/zabbix_server.log` | 搜索 `email` 关键词，查看 SMTP 连接报错 |

---
