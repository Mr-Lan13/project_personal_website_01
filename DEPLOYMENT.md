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

完成修改后先运行 `npm run build`。再提交并推送到 `master`；如需先审查，可推送功能分支并创建拉取请求，通过检查后合并。

```powershell
npm run build
git add .
git commit -m "说明这次修改"
git push origin master
```

在 GitHub 仓库 **Actions** 中查看 `Build and publish website`。`build` 失败表示源码或依赖未通过构建；`publish` 失败表示发布分支更新或线上版本核对失败。推送成功不等于已经上线。

## 服务器检查与回退

```bash
systemctl status medusha-deploy.timer
systemctl status medusha-deploy.service
journalctl -u medusha-deploy.service -n 50 --no-pager
readlink -f /home/ubuntu/project_personal_website_01/dist
```

发现线上内容问题时，优先修复源码并重新推送。需要立刻回退时，在服务器确认目标目录的 `index.html` 存在，然后把 `dist` 链接切回 `releases/<旧提交哈希>`；首次自动发布前的版本在 `dist-before-auto-deploy`。切换后访问首页与 `deploy-version.json` 核对。定时器仍会尝试发布 `site-build` 的最新版本，因此人工回退后应暂时停用定时器，修复并重新发布后再启用。

不要把 `.env`、私钥或其他凭据提交到仓库。
