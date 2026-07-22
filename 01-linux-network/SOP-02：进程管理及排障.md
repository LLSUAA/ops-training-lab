## SOP-02：进程管理及排障

> 覆盖技能点：`进程管理`，结合 `ps`, `top`, `kill`, `systemctl` 等，快速定位与终止问题进程。

### 1. 实时监控进程状态
```bash
top         # 交互式视图，按 CPU/MEM 排序：按 P 或 M
htop        # 更友好，需安装
```
**关注指标**：
- `load average`：1分钟负载持续超过 CPU 核心数 => CPU 瓶颈。
- 僵尸进程数 `zombie`（top 头部），不为 0 需处理。
- 某进程 `%CPU` 或 `%MEM` 异常高。

### 2. 列出并过滤进程
```bash
ps aux                     # 所有进程
ps -ef                     # 另一种格式
ps aux | grep nginx        # 查找 nginx 进程
pgrep -a nginx             # 更简洁
ps -p <PID> -o pid,cmd,%cpu,%mem  # 查看特定进程详情
```

### 3. 查找端口占用
```bash
sudo ss -tlnp              # 监听端口的进程
sudo lsof -i :80           # 哪个进程占用了 80 端口
```
这是排障 `Connection refused` 时用来确定服务是否真的在监听的关键步骤。

### 4. 终止进程标准流程
- **正常终止**
  ```bash
  kill <PID>               # 默认发送 SIGTERM（15），允许进程清理资源
  sudo systemctl stop nginx
  ```
- **强制终止**（无响应时）
  ```bash
  kill -9 <PID>            # SIGKILL，立即终止，无法捕获
  sudo systemctl kill -s SIGKILL nginx  # systemd 服务也可强制
  ```
- **按名称终止**
  ```bash
  pkill -9 nginx           # 谨慎使用，会杀所有匹配进程
  killall -9 nginx
  ```
- **批量处理**
  ```bash
  ps aux | grep 'python' | awk '{print $2}' | xargs kill -9   # 不推荐盲目杀
  ```

### 5. 后台进程及守护化
- 临时放到后台：`command &`，`Ctrl+Z` 暂停后用 `bg` 后台继续。
- 脱离终端运行：`nohup command > log 2>&1 &`，或用 `screen`/`tmux`。
- 使用 `systemd` 管理长期运行服务（更标准）。

### 6. 进程异常排查思路
| 现象 | 检查步骤 |
|------|----------|
| 进程占用 CPU 100% | `top` 找到 PID，`strace -p <PID>` 查看系统调用，`perf top` 分析热点；可能是死循环或攻击。 |
| 内存持续增长（内存泄漏） | `pmap -x <PID>` 或 `smem`，观察 `RES` 大小，结合 `valgrind` 分析。 |
| 僵尸进程 (defunct) | `ps aux | grep Z`，找出父进程，`kill` 父进程使其回收子进程；若父进程是 `init/systemd`，则重启系统。 |
| 服务起不来，状态 `exited` | `journalctl -u <service> -xe` 查看日志，检查配置文件、依赖、端口冲突。 |

