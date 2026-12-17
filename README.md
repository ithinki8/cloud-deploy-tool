# cloud-deploy-tool — 轻量服务器一键部署工具集

给阿里云 / 腾讯云轻量应用服务器、ECS / CVM 准备的一组 Bash 脚本：
装 Docker、建 nginx 静态站、发布静态站、部署 WordPress、服务器体检测速。
不用面板，不用记命令，克隆下来一条命令跑完。

适用系统：Ubuntu / Debian，以及 CentOS / RHEL 系（含阿里云 Linux、腾讯云 TencentOS）。
全部脚本支持 `--help`；会改动系统的脚本支持 `--dry-run` 先看计划、`-y` 跳过询问，
且可重复运行（幂等），不会覆盖已有数据与密码。

## 快速开始

```bash
git clone https://github.com/ithinki8/cloud-deploy-tool.git
cd cloud-deploy-tool
sudo ./setup.sh          # 交互菜单，按提示选
```

也可以直接跑单个脚本（适合写进自己的自动化流程）：

```bash
# 1. 装 Docker + Compose
sudo ./scripts/install-docker.sh -y --user "$USER"

# 2. 建一个 nginx 静态站（域名先解析到本机，安全组放行 80）
sudo ./scripts/deploy-nginx-static.sh --domain example.com --open-firewall -y

# 3. 发布静态站：本地目录 / 压缩包 / git 仓库，旧版自动备份
sudo ./scripts/deploy-static-site.sh --domain example.com --source ./examples/hello -y
sudo ./scripts/deploy-static-site.sh --domain example.com --git https://github.com/you/your-site.git -y

# 4. 部署 WordPress（Docker Compose + MariaDB，nginx 反代）
sudo ./scripts/deploy-wordpress.sh --domain blog.example.com --open-firewall -y

# 5. 服务器体检 / 测速（只读，不需要 root）
./scripts/server-bench.sh --network --disk
```

## 功能一览

| 脚本 | 做什么 | 备注 |
|---|---|---|
| `setup.sh` | 交互菜单入口 | 新手从这里开始 |
| `scripts/install-docker.sh` | 官方源安装 Docker Engine + Compose 插件 | `--user` 加 docker 组，`--verify` 跑 hello-world |
| `scripts/deploy-nginx-static.sh` | 创建静态站 vhost + 占位页 + 静态缓存规则 | `--port`、`--root`、`--open-firewall` |
| `scripts/deploy-static-site.sh` | 发布目录/压缩包/git 到站点根目录 | 旧版备份到 `/var/backups/cloud-deploy-tool/`，默认留 3 份 |
| `scripts/deploy-wordpress.sh` | WordPress + MariaDB（Compose），随机强密码 | 密码在 `/opt/wordpress/.env`（600 权限）；数据在命名卷，删容器不丢 |
| `scripts/server-bench.sh` | CPU/内存/磁盘/延迟体检 + 选型参考 | `--disk`、`--network`、`--output` |

## 常见问题

**网站打不开？** 按顺序查：① 域名解析是否指向本机公网 IP；② 云控制台安全组是否放行 80/443
（WordPress 直连模式还要放行映射端口）；③ `systemctl status nginx` / `docker compose ps` 是否正常。

**怎么上 HTTPS？** 域名解析生效后装 certbot 自动申请：
`sudo apt install certbot python3-certbot-nginx && sudo certbot --nginx -d example.com`
（RHEL 系把 apt 换成 dnf）。证书会自动续期。

**WordPress 密码忘了？** 数据库密码在部署目录 `.env` 里；管理员密码在登录页用邮箱找回，
或 `docker compose exec wordpress wp user update admin --user_pass=新密码`（需先装 wp-cli）。

**换服务器怎么迁移？** 静态站重新发布即可；WordPress 备份两个数据卷
（`wordpress_db`、`wordpress_files`）和 `.env`，新机部署后恢复卷内容。

**脚本安全吗？** 全部是明文 Bash，建议先读一遍再跑；先用 `--dry-run` 看计划。
重要站点操作前请先在云控制台打快照。

## 还没有服务器？选型参考

轻量服务器选购别只看首年价，**续费价和带宽口径**才是长期成本；新客资格一个实名只有一次，
别先开按量付费把资格用掉。粗略分工：

- **个人博客 / 静态站 / 小工具**：2 核 2G 起步够用，WordPress 建议 2 核 4G 更从容；
- **多站点 / 带数据库的应用**：4G 内存起，注意带宽峰值与磁盘 IOPS；
- 详细对比（38 元轻量 vs 99 元 ECS vs 腾讯轻量，含 3 年总成本）见：
  <https://huiton-web.go.altare.global/cloud.html>（价格核对日期 2026-12-17，活动价以官网为准）。

### 推荐购买（推广链接披露）

下面两个链接是**推广链接**：你通过链接购买，作者会获得平台返佣，**你的购买价格不变**。
不想走推广链接，直接去官网买也完全一样，本工具照样能用。

- 阿里云（云大使推广链接）：<https://www.aliyun.com/?source=5176.29345612&userCode=jzfqsey9>
- 腾讯云（推广大使 CPS 链接）：<https://cloud.tencent.com/act/cps/redirect?redirect=2446&cps_key=3716ef004c0d5145c72fcf6a963862ab&from=console>

下单顺序很重要，顺序反了优惠关联不上：**先点链接 → 注册/登录 → 实名 → 再点一次链接 → 再下单**。
腾讯云只返新客户首购，首购年限选长一点更划算；阿里云关联期 90 天内新购/续费都算。
自购不返佣，请勿刷单。

## 参与贡献

Issue / PR 欢迎，尤其是其他发行版的适配与新部署场景（比如 Halo、Typecho、n8n）。
提 PR 前请跑一遍 `bash -n scripts/*.sh setup.sh lib/*.sh` 做语法检查。

## 许可证

[MIT](LICENSE)
