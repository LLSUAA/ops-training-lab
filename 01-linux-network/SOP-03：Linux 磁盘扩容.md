
## SOP-03：Linux 磁盘扩容（在线 / 离线）

> 覆盖技能点：`磁盘扩容`（CentOS/Ubuntu），结合 `lsblk`, `fdisk`, `resize2fs`/`xfs_growfs` 等工具。

### 适用场景
- 虚拟机磁盘或云盘已扩大容量，需在系统内识别新增空间。
- 分区或逻辑卷（LVM）需要扩充，文件系统随之扩容。

### 前置检查
```bash
lsblk                  # 查看磁盘和分区树
df -hT                 # 查看挂载及文件系统类型
sudo fdisk -l /dev/sda # 查看磁盘总大小和分区表
```
**判断关键点**：磁盘总大小 > 分区总和，说明有未分配空间。

### 情况一：标准分区扩容（非 LVM，ext4/xfs）
假设需扩容 `/dev/sda1`，挂载 `/data`，文件系统为 ext4。

1. **备份数据（重要）**
2. **扩容分区**（使用 `growpart` 或 `fdisk`）
   ```bash
   # 安装 growpart（CentOS 7+ / Ubuntu 均可用）
   sudo yum install cloud-utils-growpart -y   # CentOS
   sudo apt install cloud-guest-utils -y      # Ubuntu

   sudo growpart /dev/sda 1   # 扩容第一个分区
   ```
   如果无 `growpart`，用 `fdisk` 删除分区并重建（保持起始扇区一致，风险较高，此处不详述）。
3. **刷新分区表**
   ```bash
   sudo partprobe /dev/sda
   ```
4. **扩容文件系统**
   ```bash
   # ext4
   sudo resize2fs /dev/sda1
   # xfs
   sudo xfs_growfs /data   # 需指定挂载点
   ```
5. **验证**
   ```bash
   df -h /data
   ```

### 情况二：LVM 逻辑卷扩容（更灵活）
假设 VG 名为 `vg_data`，LV 名为 `lv_data`，挂载 `/data`。

1. **给 PV 扩容**：若新增了磁盘 `/dev/sdb`，先创建 PV
   ```bash
   sudo pvcreate /dev/sdb
   sudo vgextend vg_data /dev/sdb
   ```
   若已有空闲 PE 在 VG 内，可跳过上一步。
2. **扩容 LV**
   ```bash
   # 占用所有空闲空间
   sudo lvextend -l +100%FREE /dev/vg_data/lv_data
   # 或指定大小：-L +10G
   ```
3. **扩容文件系统**（同分区情况）
   ```bash
   # ext4
   sudo resize2fs /dev/vg_data/lv_data
   # xfs
   sudo xfs_growfs /data
   ```
4. **验证**
   ```bash
   df -h /data
   ```

### 风险控制
- **xfs 文件系统不支持缩小，只能扩容。**
- 操作前务必 **快照** 或备份。
- 若使用 `fdisk` 手动调整分区，禁止更改起始扇区，否则数据全毁。


