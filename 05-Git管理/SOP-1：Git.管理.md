## 场景一：从零创建一个新项目 (首次绑定远端仓库)

```
# 1. 进入你的项目根目录 (替换为你的实际路径)
cd /你的/项目/目录路径

# 2. 初始化本地 Git 仓库
git init

# 3. 将所有文件添加到暂存区
git add .


# git config --global user.email "you@example.com"
# git config --global user.name "Your Name"



# 4. 创建首次提交记录 (注意规范写明做了什么)
git commit -m "Initial commit: 项目初始化"

# 5. 将默认分支重命名为 main (对齐 GitHub 最新规范)
git branch -M main

# 6. 绑定远程仓库地址 (填入你新建的空仓库 HTTPS 链接)
git remote add origin https://github.com/你的用户名/你的仓库名.git

# 7. 首次推送代码并建立分支关联
git push -u origin main
```
**认证环节提示：** 当终端提示 `Username` 时输入 GitHub 用户名；提示 `Password` 时，**粘贴你的 Token**（输入时不可见，直接回车）。

## 场景二：日常代码更新 

_适用情况：项目已经存在，你今天新写了一段 Shell 脚本或者修改了配置，需要存档上传。_

Bash

```
# 1. (可选但建议) 拉取远端最新代码，防止多端操作冲突
git pull origin main

# 2. 将变动的文件添加到暂存区
git add .

# 3. 提交变动记录 (务必写清楚本次修改了什么，这是给面试官看的)
git commit -m "Update: 新增了 xxx 功能 / 修复了 xxx 问题"

# 4. 推送到远程仓库
git push
```

---

#### 🔧 效率提升：免密配置 (只需执行一次)

_适用情况：不想每次 `git push` 都去复制粘贴那一长串 Token。_

Bash

```
# 告诉 Git 在本地记住凭证
git config --global credential.helper store
```

**说明：** 执行这行命令后，你下一次执行 `git push` 时仍然需要手动输入一次用户名和 Token。但从那以后，Git 就会把它以明文形式保存在你系统用户目录下的 `.git-credentials` 文件中，彻底实现一键推送。

## 场景三：高频异常排错指南 (Troubleshooting)

在执行推送或拉取时，若出现阻断报错，请对号入座执行修复：

### 异常 1：推送被拒 (云端超前)

- **报错特征：** `! [rejected] main -> main (fetch first)` 或 `the remote contains work that you do not have locally`
    
- **触发原因：** 远端仓库有你本地没有的提交（例如在网页端新建了 README）。
    
- **标准解法：**
    
    Bash
    
    ```
    git pull origin main --rebase
    git push
    ```
    

### 异常 2：拉取被拒 (工作区不干净)

- **报错特征：** `error: cannot pull with rebase: You have unstaged changes.`
    
- **触发原因：** 本地有修改过的文件尚未 Commit，Git 为了防止覆盖你的心血，拒绝执行合并。
    
- **标准解法：**
    
    Bash
    
    ```
    git add .
    git commit -m "chore: 封存本地遗留修改准备合并"
    git pull origin main --rebase
    git push
    ```
    

### 异常 3：误提交超大文件导致网络阻断

- **报错特征：** 推送时卡死，最终提示 `GnuTLS recv error (-54)` 或传输极其缓慢。
    
- **触发原因：** 误将几十兆的 SQL 备份或压缩包执行了 `git commit`。
    
- **标准解法 (拆弹)：**
    
    Bash
    
    ```
    # 1. 撤销最近一次的本地 Commit (文件保留在硬盘，仅撤销 Git 记录)
    git reset HEAD~1
    
    # 2. 将大文件目录从 Git 暂存区踢出
    git rm --cached -r 误提交的目录名/
    
    # 3. 将该目录补入 .gitignore 黑名单
    echo "误提交的目录名/" >> .gitignore
    
    # 4. 重新封存并推送
    git add .
    git commit -m "fix: 移除误提交的大文件并更新 ignore 规则"
    git push
    ```
    
### 异常 4：敏感文件或忽略文件误传云端 (规则失效/亡羊补牢)

**报错特征：** 包含密码的 `.env` 文件、巨大的 `.db` 数据库或 `__pycache__` 缓存文件夹出现在了 GitHub 网页上。 

**触发原因：** `.gitignore` 文件名写错（如漏了前面的点）、规则写错，或者是在文件已经被 Git 追踪之后，才去修改的 `.gitignore`（Git 不会自动忽略已经追踪的文件）。 

**标准解法 (洗脑重置法)：**

Bash

```
# 1. 确保你的 .gitignore 规则和文件名现在是绝对正确的

# 2. 清空 Git 的本地追踪缓存 (极其关键：加上 --cached 确保只删 Git 记忆，绝对不会删除你电脑硬盘里的实际文件)
git rm -r --cached .

# 3. 重新扫描全盘文件 (此时 Git 会严格按照正确的 .gitignore 规则，把敏感文件拦截在外)
git add .

# 4. 提交这次洗脑记录
git commit -m "fix: 生效 .gitignore 规则并清除云端敏感文件"

# 5. 推送覆盖云端
git push
```

**⚠️ 首席安全官警告 (Security Alert)：** 如果泄露的是包含 API Key、服务器密码等核心机密的 `.env` 文件，执行完上述命令将其从云端抹除后，**必须立刻去对应服务商后台将原密钥作废，并生成新的密钥！** 因为历史提交记录（Commits）中依然可能留存旧文件的痕迹。




## 场景四：程序版本V1.0 发布流程

### 第一阶段：代码上云（Commit & Push）

**1. 将所有改动过的文件放入暂存区**

Bash

```
git add .
```

_(注意 `add` 后面有一个空格和一个英文句号，意思是“添加当前目录下的所有变动”)_

**2. 给这次改动写上一段“提交说明”**

Bash

```
git commit -m "feat: 重构底层渲染引擎与AI演算防幻觉机制，正式升级至 V1.0"
```

_(这一步是告诉系统你改了啥，`-m` 后面必须用双引号包围你的说明)_

**3. 把代码推送到 GitHub 的主分支**

Bash

```
git push origin main
```

_(如果你的默认主分支叫 master，就把 main 换成 master。执行完这步，你的代码就已经安全躺在 GitHub 上了)_

---

### 第二阶段：封装 V1.0 里程碑（Tag & Release）

代码上去了还不够，商业软件必须有“版本号”。我们需要给当前这批代码打个“钢印”。

**4. 在本地创建一个名为 v1.0 的永久标签**

Bash

```
git tag -a v1.0 -m "Release V1.0: 商业交付级架构重构版"
```

_(`-a` 代表添加标签，`-m` 是这个标签的简介。这就相当于给这批代码刻了一块纪念碑)_

**5. 将这个 V1.0 标签推送到 GitHub**

Bash

```
git push origin v1.0
```

_(普通的 `git push` 不会推送标签，必须单独推，或者用 `git push origin --tags` 把所有本地标签全推上去)_

---

### 🏆 第三阶段：在 GitHub 页面上“挂牌营业”

前五步做完，终端里的活儿就结束了。最后一步，去 GitHub 网页上把我们上一轮写的漂亮文案贴上去：

1. 打开你 GitHub 上的 OracleMatrix 仓库主页。
    
2. 在右侧边栏找到 **"Releases"**，点击进去。
    
3. 点击右上角的 **"Draft a new release"**（起草新发布）。
    
4. 在 **"Choose a tag"** 的下拉菜单里，选择你刚刚推上来的 **`v1.0`**。
    
5. **Release title**（标题）填：`project V1.0: The "Commercial-Grade" Release`
    
6. **Describe this release**（大文本框）里，**直接把上一回合我给你写的那一大段“核心改动与更新说明”复制粘贴进去**。
    
7. 点击最下方的绿色按钮 **"Publish release"**。
    

