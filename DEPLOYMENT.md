# medusha.cn 修改与自动上线

源码仓库：`Mr-Lan13/project_personal_website_01`。生产服务器的 Nginx 从 `/home/ubuntu/project_personal_website_01/dist` 提供静态页面。

## 为什么采用两段发布

服务器的 SSH 强制腾讯云扫码验证，不能供 GitHub Actions 无人值守登录。保留这道保护，不在 GitHub 保存服务器私钥，也不调整 SSH 验证策略。

1. 每次推送到 `master`，GitHub Actions 安装锁定依赖、构建四个页面，并把纯静态产物提交到仓库的 `site-build` 分支。该分支保留提交历史，后续服务器只需增量拉取。拉取请求只构建，不上线。
2. 服务器的 systemd 定时器约每分钟检查一次 `site-build`。发现新版本后，用现有的服务器到 GitHub 的读取通道拉取静态文件，放入 `releases/<源码提交哈希>`。
3. 服务器原子切换 `dist` 符号链接。首次自动发布前的实体 `dist` 保存在 `dist-before-auto-deploy`。
4. GitHub Actions 访问 `https://medusha.cn/deploy-version.json`，核对线上提交哈希。只有核对成功，发布任务才显示成功。

服务器只解包构建好的静态文件，不在生产服务器执行仓库中的构建脚本。服务器端拉取程序固定安装在 `/usr/local/bin/medusha-deploy-pull`，定时器文件位于 `/etc/systemd/system/`。

## 日常修改

```powershell
git clone https://github.com/Mr-Lan13/project_personal_website_01.git
cd project_personal_website_01
npm ci
npm run dev
```

完成修改后，用一条命令运行本地检查、提交、推送、等待 GitHub Actions、核对线上版本和首页。只会暂存 `-Paths` 指定的文件，不会自动把其他文件提交进去：

```powershell
.\scripts\publish.ps1 -Message "说明这次修改" -Paths src/main.js,src/project-data.js
```

只想预先检查，不提交也不上线：

```powershell
.\scripts\publish.ps1 -CheckOnly
```

脚本默认临时绕过本机 Git 的代理设置，因为这台电脑曾出现代理地址未监听而使 Git 无法连接的情况；它不会更改系统配置。如果直连不可用而代理已恢复，可加 `-UseConfiguredProxy`。运行日志和 JSON 报告保存在 `work/deploy-reports/`，不会提交到仓库。

脚本会在远端 `master` 与本地不一致、分支不是 `master`、没有指定待提交文件、构建失败或线上版本未更新时停止。它不会自动合并远端改动，也不会悄悄提交未指定的文件。推送后若网络核验失败，提交可能已经到 GitHub；先查看报告中的提交号和 Actions 链接，再决定是否重试，避免重复提交。

在 GitHub 仓库 **Actions** 中也能查看 `Build and publish website`。`build` 失败表示源码或依赖未通过构建；`publish` 失败表示发布分支更新或线上版本核对失败。推送成功不等于已经上线。

## 服务器检查与回退

```bash
systemctl status medusha-deploy.timer
systemctl status medusha-deploy.service
journalctl -u medusha-deploy.service -n 50 --no-pager
readlink -f /home/ubuntu/project_personal_website_01/dist
```

发现线上内容问题时，优先修复源码并重新推送。需要立刻回退时，在服务器确认目标目录的 `index.html` 存在，然后把 `dist` 链接切回 `releases/<旧提交哈希>`；首次自动发布前的版本在 `dist-before-auto-deploy`。切换后访问首页与 `deploy-version.json` 核对。定时器仍会尝试发布 `site-build` 的最新版本，因此人工回退后应暂时停用定时器，修复并重新发布后再启用。

不要把 `.env`、私钥或其他凭据提交到仓库。
