# 网站修改与上线

线上地址：<https://medusha.cn>。源码仓库：`Mr-Lan13/project_personal_website_01`。生产服务器上的 Nginx 从 `/home/ubuntu/project_personal_website_01/dist` 提供静态页面。

## 日常流程

1. 在本地修改源码，运行 `npm ci`（首次或依赖变更时）和 `npm run build`。
2. 提交并推送到 `master`。也可以先推送功能分支并创建拉取请求；拉取请求只运行构建检查，不发布。
3. GitHub Actions 的 `Build and deploy website` 工作流安装锁定依赖、构建并检查四个页面。
4. 构建通过后，工作流用专用 SSH 账户上传 `dist` 到服务器的 `releases/<提交哈希>`，再切换 Nginx 使用的 `dist` 链接。
5. 工作流访问 `https://medusha.cn/deploy-version.json`，核对线上提交哈希。只有核对成功才算发布成功。

查看结果：仓库的 **Actions** 标签页里打开最近一次 `Build and deploy website` 运行记录。`build` 或 `deploy` 显示失败时，先看对应步骤日志，不要仅凭 Git 推送成功判断已上线。

## 首次启用

工作流需要以下 GitHub Actions 仓库密钥（Settings → Secrets and variables → Actions）：

- `DEPLOY_SSH_KEY`：专用部署账户的私钥。只放在 GitHub 密钥中，不提交到仓库。
- `DEPLOY_KNOWN_HOSTS`：已核实的服务器 SSH 主机公钥记录，防止连接到冒充的服务器。

服务器需要一个无 sudo 权限的 `website-deploy` 账户，其 `authorized_keys` 只接受对应公钥。该账户只需在 `/home/ubuntu/project_personal_website_01` 下创建 `releases` 并切换 `dist` 链接的权限。首次发布会把现有实体 `dist` 目录改名为 `dist-before-auto-deploy`，保留回退副本。启用前先确认服务器账户、权限与两项仓库密钥都已配置，再把工作流合入 `master`。

## 回退

如果一次上线内容有问题，优先把修复提交推送到 `master`。需要立即恢复旧版本时，在服务器上查看 `releases` 目录，确认目标版本的 `index.html` 存在，再将 `dist` 链接切换到该版本。首次自动发布前的版本保存在 `dist-before-auto-deploy`。切换后访问 `https://medusha.cn` 和 `deploy-version.json` 核对结果。

## 本地命令

```powershell
git clone https://github.com/Mr-Lan13/project_personal_website_01.git
cd project_personal_website_01
npm ci
npm run build
npm run dev
```

开发完成后：

```powershell
git add .
git commit -m "说明这次修改"
git push origin master
```

不要把 `.env`、部署私钥或其他凭据提交到仓库。
