

# SOP-03：Linux 磁盘扩容（标准分区 / LVM / 云盘在线）

> **适用版本**：CentOS 7/8、Ubuntu 20.04/22.04 LTS
> **最后修订**：2026-08（V1：三场景合并版）

---

## 1. 前置检查（通用，每次扩容必做）

**目的：搞清楚当前磁盘结构，决定走哪条扩容路径。**

```bash
lsblk                    # 看磁盘、分区、挂载关系；观察 TYPE 列是 part 还是 lvm
df -hT                   # 看使用率 + 文件系统类型（ext4 / xfs），决定最后一步用哪个命令
pvs && vgs && lvs       # 如果用了 LVM，看卷组剩余空间
```

**判断决策树：**

| 你看到的现象 | 走哪个场景 |
|---|---|
| `lsblk` 中分区类型为 `part`，无 lvm 层 | → 场景一：标准分区扩容 |
| `lsblk` 中有 `lvm` 层，且 `vgs` 显示 VG 有剩余空间 | → 场景二：LVM 扩容（VG 有余量） |
| `lsblk` 中有 `lvm` 层，但 VG 无剩余空间，需加新盘 | → 场景二：LVM 扩容（加新盘） |
| 云控制台已扩盘，但 `lsblk` 显示容量未变 | → 场景三：云盘在线扩容 |

> ⚠️ **铁律：操作前必须备份或打快照。** 扩容失败可能丢数据，这不是建议，是前提。

---

## 2. 场景一：标准分区扩容（非 LVM）

**目的：磁盘没用 LVM，分区是裸 `part` 类型，直接把分区边界往后推，再刷文件系统。**

**典型场景**：Ubuntu 默认安装（非 LVM）、老系统未启用 LVM、云主机系统盘为普通分区。

### 操作步骤

```bash
# 1. 确认目标分区（以 /dev/vda1 为例）
lsblk
df -hT /dev/vda1       # 确认文件系统类型：ext4 还是 xfs

# 2. 安装工具（如未安装）
# CentOS/RHEL:
sudo yum install -y cloud-utils-growpart
# Ubuntu/Debian:
sudo apt install -y cloud-guest-utils

# 3. 扩展分区边界（注意：vda 和 1 之间有空格，1 是分区号）
sudo growpart /dev/vda 1

# 4. 刷新文件系统（二选一，看 df -hT 的结果）
# 如果是 ext4：
sudo resize2fs /dev/vda1
# 如果是 xfs：
sudo xfs_growfs /

# 5. 验证
df -hT /dev/vda1       # 容量应该变大了
```

**关键注意：**
- `growpart /dev/vda 1` 中 `vda` 和 `1` 之间**必须有空格**，这是分区号不是设备名。
- 如果报错 `NOCHANGE: partition 1 is size xxx. It cannot be grown`，说明磁盘本身还没扩（物理层没变大），需要先走场景三让内核识别新容量。
- 如果报错 `unexpected output in sfdisk --version`，先执行 `export LANG=en_US.UTF-8` 再重试（中文 locale 兼容问题）。

---

## 3. 场景二：LVM 逻辑卷扩容

**目的：LVM 三层结构（PV → VG → LV），把新空间灌进池子，拉大逻辑卷，刷文件系统。**

**大白话原理**：物理盘 PV → 卷组 VG（大池子）→ 逻辑卷 LV（切出来的虚拟盘）。扩容 = 加盘进池子 → 把 LV 拉大 → 让文件系统认识新容量。

### 3a. VG 有剩余空间（最常见，最简单）

```bash
# 1. 确认 VG 有余量
vgs                     # VFree 列 > 0 说明有余量

# 2. 扩展逻辑卷（吃满 VG 所有剩余空间）
sudo lvextend -l +100%FREE /dev/mapper/centos-root
# 或者指定大小：sudo lvextend -L +50G /dev/mapper/centos-root

# 3. 刷新文件系统（二选一）
sudo xfs_growfs /                       # XFS
# sudo resize2fs /dev/mapper/centos-root  # EXT4

# 4. 验证
df -hT /
```

### 3b. VG 无余量，需要加新盘

```bash
# 1. 新盘初始化为物理卷（假设新盘为 /dev/vdb）
sudo pvcreate /dev/vdb

# 2. 加入卷组（卷组名用 vgs 命令确认）
sudo vgextend centos_root /dev/vdb

# 3. 扩展逻辑卷，吃满新加入的所有空间
sudo lvextend -l +100%FREE /dev/mapper/centos-root

# 4. 刷新文件系统
sudo xfs_growfs /                       # XFS
# sudo resize2fs /dev/mapper/centos-root  # EXT4

# 5. 验证
df -hT /
pvs && vgs && lvs     # 确认 PV/VG/LV 状态正常
```

**关键注意：**
- `lvextend` 只扩 LV，**不会自动刷文件系统**，必须手动执行 `xfs_growfs` 或 `resize2fs`，否则 `df` 看到的容量不变。
- XFS **只能扩不能缩**；EXT4 才能缩。面试高频追问点。

---

## 4. 场景三：云服务器在线扩容原盘（最常用）

**目的：云控制台扩了磁盘容量，但 OS 内核还没感知到，需要让内核重新识别 → 扩分区 → 刷文件系统。**

**典型场景**：阿里云/腾讯云/华为云控制台点了"扩容"，但服务器里 `df -h` 容量没变。

### 操作步骤

```bash
# 1. 让内核重新识别磁盘容量（云控制台扩容后必须做这步）
echo 1 > /sys/block/vda/device/rescan
# 验证：lsblk 应该能看到新容量了

# 2. 扩展分区（vda 的第 1 个分区；如果是第 2 个分区就写 2）
sudo growpart /dev/vda 1

# 3. 判断是否有 LVM
lsblk   # 看分区类型

# --- 如果是 LVM（分区类型为 lvm）---
sudo pvresize /dev/vda1              # 扩物理卷
sudo lvextend -l +100%FREE /dev/mapper/centos-root   # 扩逻辑卷
sudo xfs_growfs /                    # 刷文件系统（XFS）
# sudo resize2fs /dev/mapper/centos-root             # 刷文件系统（EXT4）

# --- 如果是标准分区（分区类型为 part）---
sudo resize2fs /dev/vda1             # EXT4
# sudo xfs_growfs /                  # XFS

# 4. 验证
df -hT /
```

**关键注意：**
- `echo 1 > /sys/block/vda/device/rescan` 需要 root 权限，用 `sudo` 或先 `sudo su`。
- 如果 `growpart` 没装：`yum install -y cloud-utils-growpart`（CentOS）或 `apt install -y cloud-guest-utils`（Ubuntu）。
- 云盘扩容后如果 `lsblk` 仍显示旧容量，尝试重启实例（部分云厂商需要）。

---

## 5. 磁盘满了的紧急排查（高频）

**目的：磁盘 100% 时快速定位元凶，先救火再扩容。**

```bash
# 1. 看哪个挂载点满了
df -h

# 2. 逐层定位大目录
du -sh /* | sort -rh | head -10
cd /var && du -sh * | sort -rh | head -10    # 层层深入

# 3. 快速揪出超过 500M 的大文件
find / -type f -size +500M -exec ls -lh {} \;

# 4. 经典坑：df 显示满但 du 加起来对不上
#    原因：文件被 rm 删除了，但进程仍持有文件句柄，空间未释放
lsof | grep deleted
# 找到后重启对应进程即可释放空间
```

---

## 6. 验收标准

扩容完成后，逐项确认：

- [ ] `df -hT` 显示目标挂载点容量已增大，与预期一致。
- [ ] `lsblk` 显示分区/逻辑卷大小与 `df` 一致（无"分区大了但文件系统没跟上"的情况）。
- [ ] 业务服务正常运行，无报错（`systemctl status <服务名>`）。
- [ ] 写入测试：`dd if=/dev/zero of=/tmp/testfile bs=1M count=100 && rm /tmp/testfile`，确认新空间可写。

---

## 7. 避坑清单

| # | 坑 | 后果 | 对策 |
|---|---|---|---|
| 1 | 操作前没备份/快照 | 扩容失败数据丢失 | **铁律：先快照再动手** |
| 2 | `growpart` 磁盘和分区号之间没加空格 | 报错找不到设备 | `growpart /dev/vda 1`（有空格） |
| 3 | `lvextend` 后忘了刷文件系统 | `df` 容量不变，以为扩容失败 | 必须跟 `xfs_growfs` 或 `resize2fs` |
| 4 | XFS 文件系统尝试缩容 | 不支持，数据损坏 | XFS 只能扩，不能缩 |
| 5 | 中文 locale 下跑 `growpart` | 报 `unexpected output in sfdisk` | `export LANG=en_US.UTF-8` 后重试 |
| 6 | 云控制台扩了盘但没 rescan | 内核看到的还是旧容量 | 先 `echo 1 > /sys/block/vda/device/rescan` |
| 7 | `growpart` 没安装 | command not found | CentOS: `yum install cloud-utils-growpart`；Ubuntu: `apt install cloud-guest-utils` |

---

## 8. 排查流程

> "磁盘满我先用 `df -h` 定位哪个挂载点满，再用 `du -sh` 逐层找大目录，同时用 `lsof | grep deleted` 排查已删除但句柄未释放的文件。
>
> 扩容我会先 `lsblk` 判断是标准分区还是 LVM：
> - 标准分区走 `growpart` 扩分区边界，再 `resize2fs`（ext4）或 `xfs_growfs`（xfs）刷文件系统；
> - LVM 走 `pvcreate → vgextend → lvextend → xfs_growfs` 四步；
> - 云主机先在控制台扩盘，再 `echo 1 > rescan` 让内核识别，后续同上。
>
> 全程在线不卸载、业务不中断。操作前一定先打快照，XFS 只能扩不能缩，`lvextend` 之后必须手动刷文件系统否则 `df` 不变。"

---

## 附：三场景速查对照表

| 维度 | 场景一：标准分区 | 场景二：LVM | 场景三：云盘在线 |
|---|---|---|---|
| 判断依据 | `lsblk` 无 lvm 层 | `lsblk` 有 lvm 层 | 云控制台已扩但 OS 未识别 |
| 核心工具 | `growpart` + `resize2fs`/`xfs_growfs` | `pvcreate`/`vgextend`/`lvextend` + 刷文件系统 | `rescan` + 场景一或二 |
| 是否需要卸载 | 不需要（在线） | 不需要（在线） | 不需要（在线） |
| 能否缩容 | EXT4 可以，XFS 不行 | EXT4 可以，XFS 不行 | 同左 |
| 典型场景 | Ubuntu 默认安装 | CentOS 默认安装 | 阿里云/腾讯云扩盘 |

---
